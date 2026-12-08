// language: Go, file: main.go, target: Echo v4.16 on Go 1.25, contract: adapters/CONTRACT.md v1
package main

import (
	"database/sql"
	"errors"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"

	_ "github.com/jackc/pgx/v5/stdlib"
	"github.com/labstack/echo/v4"
)

// Canonical key order is declaration order: encoding/json emits struct fields
// in the order they are written here.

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
	e := echo.New()
	// HideBanner and HidePort stop Echo from printing on startup; the banner is
	// not an access log, but keeping stdout empty makes a container log useful.
	e.HideBanner = true
	e.HidePort = true

	db, err := openDB()
	if err != nil {
		log.Fatalf("database: %v", err)
	}

	e.GET("/healthz", func(c echo.Context) error {
		return c.JSON(http.StatusOK, healthResponse{Status: "ok"})
	})
	e.GET("/w1/minimal", func(c echo.Context) error {
		return c.JSON(http.StatusOK, minimalResponse{Ok: true})
	})
	e.POST("/w2/validate", validate)
	e.GET("/w3/items", showItems(db))
	e.GET("/w3/items/:id", showItem(db))
	e.GET("/w5/customers/:id/summary", showCustomerSummary(db))

	if err := e.Start("0.0.0.0:" + port()); err != nil {
		log.Fatalf("listen: %v", err)
	}
}

// validate decodes with echo.Bind and applies the contract rules by hand.
// Echo's validator is optional and not registered here: registering one would
// run a different code path from every other adapter, and the benchmark would
// then compare validators instead of frameworks.
func validate(c echo.Context) error {
	var payload struct {
		ID   *int64   `json:"id"`
		Name *string  `json:"name"`
		Tags []string `json:"tags"`
	}

	if err := c.Bind(&payload); err != nil {
		return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
	}

	if payload.ID == nil || *payload.ID < 1 || *payload.ID > 1_000_000 {
		return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
	}

	if payload.Name == nil || len([]rune(*payload.Name)) < 1 || len([]rune(*payload.Name)) > 64 {
		return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
	}

	if payload.Tags == nil || len(payload.Tags) > 8 {
		return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
	}

	// Byte length, not rune count: the contract's checksum is UTF-8 bytes.
	checksum := 0
	for _, tag := range payload.Tags {
		checksum += len(tag)
	}

	return c.JSON(http.StatusOK, validationResponse{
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

func scanItems(rows *sql.Rows) ([]itemResponse, error) {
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

func showItems(db *sql.DB) echo.HandlerFunc {
	return func(c echo.Context) error {
		ctx := c.Request().Context()

		if c.Request().URL.Query().Has("ids") {
			var ids []int64
			for _, part := range strings.Split(c.QueryParam("ids"), ",") {
				v, err := strconv.ParseInt(strings.TrimSpace(part), 10, 64)
				if err != nil || v < 1 || v > 1_000_000 {
					return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				}
				ids = append(ids, v)
			}
			if len(ids) == 0 || len(ids) > 100 {
				return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
			}

			rows, err := db.QueryContext(ctx, multiSQL, ids)
			if err != nil {
				return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			}
			defer rows.Close()

			items, err := scanItems(rows)
			if err != nil {
				return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			}
			return c.JSON(http.StatusOK, echo.Map{"count": len(items), "items": items})
		}

		limit := int64(20)
		if raw := c.QueryParam("limit"); raw != "" {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 1 || v > 100 {
				return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
			}
			limit = v
		}
		offset := int64(0)
		if raw := c.QueryParam("offset"); raw != "" {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 0 || v > 1_000_000 {
				return c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
			}
			offset = v
		}

		rows, err := db.QueryContext(ctx, pageSQL, limit, offset)
		if err != nil {
			return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
		}
		defer rows.Close()

		items, err := scanItems(rows)
		if err != nil {
			return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
		}
		return c.JSON(http.StatusOK, echo.Map{"items": items, "limit": limit, "offset": offset})
	}
}

func showCustomerSummary(db *sql.DB) echo.HandlerFunc {
	return func(c echo.Context) error {
		id, err := strconv.ParseInt(c.Param("id"), 10, 64)
		if err != nil {
			return c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
		}
		ctx := c.Request().Context()

		var cust customerResponse
		err = db.QueryRowContext(ctx, customerSQL, id).Scan(&cust.ID, &cust.Name, &cust.Country)
		if errors.Is(err, sql.ErrNoRows) {
			return c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
		}
		if err != nil {
			return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
		}

		rows, err := db.QueryContext(ctx, ordersSQL, id)
		if err != nil {
			return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
		}
		orders := []orderResponse{}
		for rows.Next() {
			var o orderResponse
			if err := rows.Scan(&o.ID, &o.Amount, &o.Status, &o.CreatedAt); err != nil {
				rows.Close()
				return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			}
			orders = append(orders, o)
		}
		rows.Close()

		var orderCount int64
		var total string
		if err := db.QueryRowContext(ctx, custAggSQL, id).Scan(&orderCount, &total); err != nil {
			return c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
		}

		return c.JSON(http.StatusOK, echo.Map{"customer": cust, "orderCount": orderCount, "orders": orders, "total": total})
	}
}

func showItem(db *sql.DB) echo.HandlerFunc {
	return func(c echo.Context) error {
		id, err := strconv.ParseInt(c.Param("id"), 10, 64)
		if err != nil {
			return c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
		}

		var item itemResponse

		err = db.QueryRowContext(c.Request().Context(),
			`SELECT id, name, email,
			        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
			   FROM items
			  WHERE id = $1`, id).
			Scan(&item.ID, &item.Name, &item.Email, &item.CreatedAt)

		switch {
		case errors.Is(err, sql.ErrNoRows):
			return c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
		case err != nil:
			return c.JSON(http.StatusInternalServerError, errorResponse{Error: "internal_error"})
		default:
			return c.JSON(http.StatusOK, item)
		}
	}
}

func openDB() (*sql.DB, error) {
	dsn := os.Getenv("DATABASE_URL")
	if dsn == "" {
		dsn = "postgres://bench:bench@db:5432/bench"
	}

	db, err := sql.Open("pgx", dsn)
	if err != nil {
		return nil, err
	}

	// 64 connections, matching the php-fpm pool and the other adapters.
	db.SetMaxOpenConns(64)
	db.SetMaxIdleConns(64)
	db.SetConnMaxLifetime(0)

	if err := db.Ping(); err != nil {
		return nil, err
	}

	return db, nil
}

func port() string {
	if p := os.Getenv("PORT"); p != "" {
		return p
	}
	return "8080"
}
