// language: Go, file: main.go, target: Gin v1.12 on Go 1.25, contract: adapters/CONTRACT.md v1
package main

import (
	"database/sql"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	_ "github.com/jackc/pgx/v5/stdlib"
)

// Response structs are declared in canonical key order (ascending byte order).
// encoding/json emits struct fields in declaration order, so the declaration
// order *is* the wire format. Using a map would sort keys but cost an extra
// allocation per response, which would show up as Gin overhead rather than
// measurement noise.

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
	// Release mode removes Gin's debug warnings. gin.New() is used instead of
	// gin.Default() because the default installs a per-request access logger,
	// and the contract requires access logging off during measurement.
	gin.SetMode(gin.ReleaseMode)
	router := gin.New()

	db, err := openDB()
	if err != nil {
		log.Fatalf("database: %v", err)
	}

	router.GET("/healthz", func(c *gin.Context) {
		c.JSON(http.StatusOK, healthResponse{Status: "ok"})
	})
	router.GET("/w1/minimal", func(c *gin.Context) {
		c.JSON(http.StatusOK, minimalResponse{Ok: true})
	})
	router.POST("/w2/validate", validate)
	router.GET("/w3/items", showItems(db))
	router.GET("/w3/items/:id", showItem(db))
	router.GET("/w5/customers/:id/summary", showCustomerSummary(db))

	if err := router.Run("0.0.0.0:" + port()); err != nil {
		log.Fatalf("listen: %v", err)
	}
}

// validate decodes with Gin's binder and then applies the contract rules by
// hand. Gin's `binding` tags are deliberately not used: they would run
// go-playground/validator, a different code path from every other adapter,
// and the benchmark would then compare validators instead of frameworks.
// A malformed body is a decode error, which is also a 422 here — Gin's binder
// does not have a chance to answer with its own error page.
func validate(c *gin.Context) {
	var payload struct {
		ID   *int64   `json:"id"`
		Name *string  `json:"name"`
		Tags []string `json:"tags"`
	}

	if err := c.ShouldBindJSON(&payload); err != nil {
		c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	if payload.ID == nil || *payload.ID < 1 || *payload.ID > 1_000_000 {
		c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	if payload.Name == nil || len([]rune(*payload.Name)) < 1 || len([]rune(*payload.Name)) > 64 {
		c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	if payload.Tags == nil || len(payload.Tags) > 8 {
		c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	// len(string) in Go is the byte length, which is exactly what the contract
	// asks for. A rune count here would break multi-byte tags.
	checksum := 0
	for _, tag := range payload.Tags {
		checksum += len(tag)
	}

	c.JSON(http.StatusOK, validationResponse{
		Checksum: checksum,
		ID:       *payload.ID,
		Name:     *payload.Name,
		TagCount: len(payload.Tags),
	})
}

// P3-01 variants: the same route with two shapes.
//   /w3/items?ids=1,2,3          multi-row lookup
//   /w3/items?limit=20&offset=0  pagination
// The SQL text is identical to every other adapter's.
const multiSQL = `SELECT id, name, email,
        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at
   FROM items
  WHERE id = ANY($1::bigint[])
  ORDER BY id`

const pageSQL = `SELECT id, name, email,
        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at
   FROM items
  ORDER BY id
  LIMIT $1 OFFSET $2`

// W5 (P3-07): three queries in one request. The SQL text is identical to the
// axum and express adapters', including the column aliases.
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

func showCustomerSummary(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		id, err := strconv.ParseInt(c.Param("id"), 10, 64)
		if err != nil {
			c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
			return
		}
		ctx := c.Request.Context()

		var cust customerResponse
		err = db.QueryRowContext(ctx, customerSQL, id).Scan(&cust.ID, &cust.Name, &cust.Country)
		if err == sql.ErrNoRows {
			c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
			return
		}
		if err != nil {
			c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}

		rows, err := db.QueryContext(ctx, ordersSQL, id)
		if err != nil {
			c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}
		defer rows.Close()
		orders := []orderResponse{}
		for rows.Next() {
			var o orderResponse
			if err := rows.Scan(&o.ID, &o.Amount, &o.Status, &o.CreatedAt); err != nil {
				c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
				return
			}
			orders = append(orders, o)
		}

		var orderCount int64
		var total string
		if err := db.QueryRowContext(ctx, custAggSQL, id).Scan(&orderCount, &total); err != nil {
			c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}

		c.JSON(http.StatusOK, gin.H{"customer": cust, "orderCount": orderCount, "orders": orders, "total": total})
	}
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

func showItems(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if raw, ok := c.GetQuery("ids"); ok {
			var ids []int64
			for _, part := range strings.Split(raw, ",") {
				v, err := strconv.ParseInt(strings.TrimSpace(part), 10, 64)
				if err != nil || v < 1 || v > 1_000_000 {
					c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
					return
				}
				ids = append(ids, v)
			}
			if len(ids) == 0 || len(ids) > 100 {
				c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				return
			}

			rows, err := db.QueryContext(c.Request.Context(), multiSQL, ids)
			if err != nil {
				c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
				return
			}
			defer rows.Close()

			items, err := scanItems(rows)
			if err != nil {
				c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
				return
			}
			c.JSON(http.StatusOK, gin.H{"count": len(items), "items": items})
			return
		}

		limit := int64(20)
		if raw, ok := c.GetQuery("limit"); ok {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 1 || v > 100 {
				c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				return
			}
			limit = v
		}
		offset := int64(0)
		if raw, ok := c.GetQuery("offset"); ok {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 0 || v > 1_000_000 {
				c.JSON(http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				return
			}
			offset = v
		}

		rows, err := db.QueryContext(c.Request.Context(), pageSQL, limit, offset)
		if err != nil {
			c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}
		defer rows.Close()

		items, err := scanItems(rows)
		if err != nil {
			c.JSON(http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}
		c.JSON(http.StatusOK, gin.H{"items": items, "limit": limit, "offset": offset})
	}
}

func showItem(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		id, err := strconv.ParseInt(c.Param("id"), 10, 64)
		if err != nil {
			c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
			return
		}

		var item itemResponse

		// Same SQL as every adapter: PostgreSQL formats the timestamp so no
		// adapter needs a date library and every body is byte-identical.
		err = db.QueryRowContext(c.Request.Context(),
			`SELECT id, name, email,
			        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
			   FROM items
			  WHERE id = $1`, id).
			Scan(&item.ID, &item.Name, &item.Email, &item.CreatedAt)

		switch {
		case err == sql.ErrNoRows:
			c.JSON(http.StatusNotFound, errorResponse{Error: "not_found"})
		case err != nil:
			c.JSON(http.StatusInternalServerError, errorResponse{Error: "internal_error"})
		default:
			c.JSON(http.StatusOK, item)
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

	// 64 connections, matching the php-fpm pool and the Rust pool. Pool size is
	// a deployment choice; keeping it identical across adapters keeps it out of
	// the comparison.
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
