// language: Go, file: main.go, target: Go 1.26 standard library net/http, control adapter, contract: adapters/CONTRACT.md v1
//
// This is the control for the Go group: the standard library's own router and
// server, with no framework. It answers the same four routes, with the same
// bytes, against the same database as gin, fiber and echo. A framework's
// overhead is only meaningful next to the floor it sits on.
package main

import (
	"database/sql"
	"encoding/json"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"

	// Profiling endpoint for P3-08. It is served on a separate admin port and
	// only when PPROF_ADDR is set, so the measured path is untouched.
	_ "net/http/pprof"

	_ "github.com/jackc/pgx/v5/stdlib"
)

// Structs are declared in canonical key order (ascending byte order).
// encoding/json emits fields in declaration order, so the declaration order is
// the wire format - the same technique every Go adapter here uses.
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

type validatePayload struct {
	ID   *int64   `json:"id"`
	Name *string  `json:"name"`
	Tags []string `json:"tags"`
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func main() {
	db, err := openDB()
	if err != nil {
		log.Fatalf("database: %v", err)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, healthResponse{Status: "ok"})
	})
	mux.HandleFunc("GET /w1/minimal", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, minimalResponse{Ok: true})
	})
	mux.HandleFunc("POST /w2/validate", validate)
	mux.HandleFunc("GET /w3/items", showItems(db))
	mux.HandleFunc("GET /w3/items/{id}", showItem(db))
	mux.HandleFunc("GET /w5/customers/{id}/summary", showCustomerSummary(db))

	// Profiling is opt-in and on its own port: with PPROF_ADDR unset there is
	// no second listener at all, so a measured run is identical to before.
	if addr := os.Getenv("PPROF_ADDR"); addr != "" {
		go func() {
			log.Printf("pprof on %s", addr)
			if err := http.ListenAndServe(addr, nil); err != nil {
				log.Printf("pprof: %v", err)
			}
		}()
	}

	if err := http.ListenAndServe("0.0.0.0:"+port(), mux); err != nil {
		log.Fatalf("listen: %v", err)
	}
}

// validate decodes the body itself and applies the contract rules by hand.
// net/http has no validator, so there is no framework error page to get in
// front of: a malformed body is simply a decode error and answers 422.
func validate(w http.ResponseWriter, r *http.Request) {
	var payload validatePayload

	if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	if payload.ID == nil || *payload.ID < 1 || *payload.ID > 1_000_000 {
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	if payload.Name == nil || len([]rune(*payload.Name)) < 1 || len([]rune(*payload.Name)) > 64 {
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	if payload.Tags == nil || len(payload.Tags) > 8 {
		writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
		return
	}

	// len(string) in Go is the byte length, which is exactly what the contract
	// asks for; a rune count would break multi-byte tags.
	checksum := 0
	for _, tag := range payload.Tags {
		checksum += len(tag)
	}

	writeJSON(w, http.StatusOK, validationResponse{
		Checksum: checksum,
		ID:       *payload.ID,
		Name:     *payload.Name,
		TagCount: len(payload.Tags),
	})
}

// P3-01 and P3-07 variants. The SQL text is identical to every other
// adapter's, including the column aliases.
const (
	multiSQL    = `SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at FROM items WHERE id = ANY($1::bigint[]) ORDER BY id`
	pageSQL     = `SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at FROM items ORDER BY id LIMIT $1 OFFSET $2`
	customerSQL = `SELECT id, name, country FROM bench_customers WHERE id = $1`
	ordersSQL   = `SELECT id, amount::text, status, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at FROM bench_orders WHERE customer_id = $1 ORDER BY created_at DESC, id DESC LIMIT 10`
	custAggSQL  = `SELECT count(*) AS order_count, coalesce(sum(amount), 0)::text AS total FROM bench_orders WHERE customer_id = $1`
)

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

func showItems(db *sql.DB) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()

		if q.Has("ids") {
			var ids []int64
			for _, part := range strings.Split(q.Get("ids"), ",") {
				v, err := strconv.ParseInt(strings.TrimSpace(part), 10, 64)
				if err != nil || v < 1 || v > 1_000_000 {
					writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
					return
				}
				ids = append(ids, v)
			}
			if len(ids) == 0 || len(ids) > 100 {
				writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				return
			}

			rows, err := db.QueryContext(r.Context(), multiSQL, ids)
			if err != nil {
				writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
				return
			}
			defer rows.Close()

			items, err := scanItems(rows)
			if err != nil {
				writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"count": len(items), "items": items})
			return
		}

		limit := int64(20)
		if v := q.Get("limit"); v != "" {
			n, err := strconv.ParseInt(v, 10, 64)
			if err != nil || n < 1 || n > 100 {
				writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				return
			}
			limit = n
		}
		offset := int64(0)
		if v := q.Get("offset"); v != "" {
			n, err := strconv.ParseInt(v, 10, 64)
			if err != nil || n < 0 || n > 1_000_000 {
				writeJSON(w, http.StatusUnprocessableEntity, errorResponse{Error: "validation_failed"})
				return
			}
			offset = n
		}

		rows, err := db.QueryContext(r.Context(), pageSQL, limit, offset)
		if err != nil {
			writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}
		defer rows.Close()

		items, err := scanItems(rows)
		if err != nil {
			writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"items": items, "limit": limit, "offset": offset})
	}
}

func showCustomerSummary(db *sql.DB) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil {
			writeJSON(w, http.StatusNotFound, errorResponse{Error: "not_found"})
			return
		}
		ctx := r.Context()

		var cust customerResponse
		err = db.QueryRowContext(ctx, customerSQL, id).Scan(&cust.ID, &cust.Name, &cust.Country)
		if err == sql.ErrNoRows {
			writeJSON(w, http.StatusNotFound, errorResponse{Error: "not_found"})
			return
		}
		if err != nil {
			writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}

		rows, err := db.QueryContext(ctx, ordersSQL, id)
		if err != nil {
			writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}
		orders := []orderResponse{}
		for rows.Next() {
			var o orderResponse
			if err := rows.Scan(&o.ID, &o.Amount, &o.Status, &o.CreatedAt); err != nil {
				rows.Close()
				writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
				return
			}
			orders = append(orders, o)
		}
		rows.Close()

		var orderCount int64
		var total string
		if err := db.QueryRowContext(ctx, custAggSQL, id).Scan(&orderCount, &total); err != nil {
			writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "db_error"})
			return
		}

		writeJSON(w, http.StatusOK, map[string]any{"customer": cust, "orderCount": orderCount, "orders": orders, "total": total})
	}
}

func showItem(db *sql.DB) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
		if err != nil {
			writeJSON(w, http.StatusNotFound, errorResponse{Error: "not_found"})
			return
		}

		var item itemResponse

		// Same SQL as every adapter: PostgreSQL formats the timestamp, so no
		// adapter needs a date library and every body is byte-identical.
		err = db.QueryRowContext(r.Context(),
			`SELECT id, name, email,
			        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
			   FROM items
			  WHERE id = $1`, id).
			Scan(&item.ID, &item.Name, &item.Email, &item.CreatedAt)

		switch {
		case err == sql.ErrNoRows:
			writeJSON(w, http.StatusNotFound, errorResponse{Error: "not_found"})
		case err != nil:
			writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "internal_error"})
		default:
			writeJSON(w, http.StatusOK, item)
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

	// 64 connections, identical to the other Go adapters: pool size is a
	// deployment choice and must not become the variable under test.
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
