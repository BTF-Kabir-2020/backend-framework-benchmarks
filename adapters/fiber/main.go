// language: Go, file: main.go, target: Fiber v2.52 on Go 1.25, contract: adapters/CONTRACT.md v1
package main

import (
	"context"
	"errors"
	"log"
	"os"
	"strconv"
	"strings"

	"github.com/gofiber/fiber/v2"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Structs are declared in canonical key order (ascending byte order). Fiber's
// default JSON encoder is encoding/json, which emits struct fields in
// declaration order, so the declaration order is the wire format.

type healthResponse struct {
	Status string `json:"status"`
}

type minimalResponse struct {
	Ok bool `json:"ok"`
}

type errorResponse struct {
	Error string `json:"error"`
}

type validationResponse struct {
	Checksum int    `json:"checksum"`
	ID       int64  `json:"id"`
	Name     string `json:"name"`
	TagCount int    `json:"tagCount"`
}

type itemResponse struct {
	CreatedAt string `json:"createdAt"`
	Email     string `json:"email"`
	ID        int64  `json:"id"`
	Name      string `json:"name"`
}

func main() {
	// DisableStartupMessage keeps stdout clean so a container log is a real
	// signal during a run. Fiber has no per-request access logger by default,
	// which matches the contract's "logging off during measurement".
	app := fiber.New(fiber.Config{
		DisableStartupMessage: true,
	})

	pool, err := openPool()
	if err != nil {
		log.Fatalf("database: %v", err)
	}

	app.Get("/healthz", func(c *fiber.Ctx) error {
		return c.JSON(healthResponse{Status: "ok"})
	})
	app.Get("/w1/minimal", func(c *fiber.Ctx) error {
		return c.JSON(minimalResponse{Ok: true})
	})
	app.Post("/w2/validate", validate)
	app.Get("/w3/items", showItems(pool))
	app.Get("/w3/items/:id", showItem(pool))
	app.Get("/w5/customers/:id/summary", showCustomerSummary(pool))

	if err := app.Listen("0.0.0.0:" + port()); err != nil {
		log.Fatalf("listen: %v", err)
	}
}

// validate uses Fiber's BodyParser for decoding only. Fiber ships no validator,
// so the contract rules are applied by hand — the same logic every adapter runs.
func validate(c *fiber.Ctx) error {
	var payload struct {
		ID   *int64   `json:"id"`
		Name *string  `json:"name"`
		Tags []string `json:"tags"`
	}

	if err := c.BodyParser(&payload); err != nil {
		return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
	}

	if payload.ID == nil || *payload.ID < 1 || *payload.ID > 1_000_000 {
		return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
	}

	if payload.Name == nil || len([]rune(*payload.Name)) < 1 || len([]rune(*payload.Name)) > 64 {
		return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
	}

	if payload.Tags == nil || len(payload.Tags) > 8 {
		return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
	}

	// len(string) is the UTF-8 byte length in Go, which is what the contract
	// requires. A rune count would under-count multi-byte tags.
	checksum := 0
	for _, tag := range payload.Tags {
		checksum += len(tag)
	}

	return c.JSON(validationResponse{
		Checksum: checksum,
		ID:       *payload.ID,
		Name:     *payload.Name,
		TagCount: len(payload.Tags),
	})
}

// P3-01 and P3-07 variants. The SQL text is identical to every other
// adapter's, including the column aliases.
const multiSQL = `SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at FROM items WHERE id = ANY($1::bigint[]) ORDER BY id`

const pageSQL = `SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at FROM items ORDER BY id LIMIT $1 OFFSET $2`

const customerSQL = `SELECT id, name, country FROM bench_customers WHERE id = $1`

const ordersSQL = `SELECT id, amount::text, status, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at FROM bench_orders WHERE customer_id = $1 ORDER BY created_at DESC, id DESC LIMIT 10`

const custAggSQL = `SELECT count(*) AS order_count, coalesce(sum(amount), 0)::text AS total FROM bench_orders WHERE customer_id = $1`

func scanItems(rows pgx.Rows) ([]itemResponse, error) {
	items := []itemResponse{}
	for rows.Next() {
		var it itemResponse
		if err := rows.Scan(&it.ID, &it.Name, &it.Email, &it.CreatedAt); err != nil {
			return nil, err
		}
		items = append(items, it)
	}
	return items, rows.Err()
}

func showItems(pool *pgxpool.Pool) fiber.Handler {
	return func(c *fiber.Ctx) error {
		if c.Context().QueryArgs().Has("ids") {
			raw := c.Query("ids")
			var ids []int64
			for _, part := range strings.Split(raw, ",") {
				v, err := strconv.ParseInt(strings.TrimSpace(part), 10, 64)
				if err != nil || v < 1 || v > 1_000_000 {
					return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
				}
				ids = append(ids, v)
			}
			if len(ids) == 0 || len(ids) > 100 {
				return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
			}

			rows, err := pool.Query(c.Context(), multiSQL, ids)
			if err != nil {
				return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
			}
			defer rows.Close()

			items, err := scanItems(rows)
			if err != nil {
				return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
			}
			return c.JSON(fiber.Map{"count": len(items), "items": items})
		}

		limit := int64(20)
		if raw := c.Query("limit"); raw != "" {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 1 || v > 100 {
				return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
			}
			limit = v
		}
		offset := int64(0)
		if raw := c.Query("offset"); raw != "" {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 0 || v > 1_000_000 {
				return c.Status(fiber.StatusUnprocessableEntity).JSON(errorResponse{Error: "validation_failed"})
			}
			offset = v
		}

		rows, err := pool.Query(c.Context(), pageSQL, limit, offset)
		if err != nil {
			return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
		}
		defer rows.Close()

		items, err := scanItems(rows)
		if err != nil {
			return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
		}
		return c.JSON(fiber.Map{"items": items, "limit": limit, "offset": offset})
	}
}

type customerResponse struct {
	Country string `json:"country"`
	ID      int64  `json:"id"`
	Name    string `json:"name"`
}

type orderResponse struct {
	Amount    string `json:"amount"`
	CreatedAt string `json:"createdAt"`
	ID        int64  `json:"id"`
	Status    int16  `json:"status"`
}

func showCustomerSummary(pool *pgxpool.Pool) fiber.Handler {
	return func(c *fiber.Ctx) error {
		id, err := strconv.ParseInt(c.Params("id"), 10, 64)
		if err != nil {
			return c.Status(fiber.StatusNotFound).JSON(errorResponse{Error: "not_found"})
		}
		ctx := c.Context()

		var cust customerResponse
		err = pool.QueryRow(ctx, customerSQL, id).Scan(&cust.ID, &cust.Name, &cust.Country)
		if errors.Is(err, pgx.ErrNoRows) {
			return c.Status(fiber.StatusNotFound).JSON(errorResponse{Error: "not_found"})
		}
		if err != nil {
			return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
		}

		rows, err := pool.Query(ctx, ordersSQL, id)
		if err != nil {
			return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
		}
		orders := []orderResponse{}
		for rows.Next() {
			var o orderResponse
			if err := rows.Scan(&o.ID, &o.Amount, &o.Status, &o.CreatedAt); err != nil {
				rows.Close()
				return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
			}
			orders = append(orders, o)
		}
		rows.Close()

		var orderCount int64
		var total string
		if err := pool.QueryRow(ctx, custAggSQL, id).Scan(&orderCount, &total); err != nil {
			return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "db_error"})
		}

		return c.JSON(fiber.Map{"customer": cust, "orderCount": orderCount, "orders": orders, "total": total})
	}
}

func showItem(pool *pgxpool.Pool) fiber.Handler {
	return func(c *fiber.Ctx) error {
		id, err := strconv.ParseInt(c.Params("id"), 10, 64)
		if err != nil {
			return c.Status(fiber.StatusNotFound).JSON(errorResponse{Error: "not_found"})
		}

		var item itemResponse

		// fasthttp's RequestCtx implements context.Context, so it can be handed
		// to pgx directly and the query is cancelled when the client goes away.
		err = pool.QueryRow(c.Context(),
			`SELECT id, name, email,
			        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
			   FROM items
			  WHERE id = $1`, id).
			Scan(&item.ID, &item.Name, &item.Email, &item.CreatedAt)

		switch {
		case errors.Is(err, pgx.ErrNoRows):
			return c.Status(fiber.StatusNotFound).JSON(errorResponse{Error: "not_found"})
		case err != nil:
			return c.Status(fiber.StatusInternalServerError).JSON(errorResponse{Error: "internal_error"})
		default:
			return c.JSON(item)
		}
	}
}

func openPool() (*pgxpool.Pool, error) {
	dsn := os.Getenv("DATABASE_URL")
	if dsn == "" {
		dsn = "postgres://bench:bench@db:5432/bench"
	}

	config, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		return nil, err
	}

	// 64 connections, matching the php-fpm pool and the other adapters.
	config.MaxConns = 64
	config.MinConns = 0

	pool, err := pgxpool.NewWithConfig(context.Background(), config)
	if err != nil {
		return nil, err
	}

	if err := pool.Ping(context.Background()); err != nil {
		return nil, err
	}

	return pool, nil
}

func port() string {
	if p := os.Getenv("PORT"); p != "" {
		return p
	}
	return "8080"
}
