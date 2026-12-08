//! Axum adapter for backend-framework-benchmarks.
//! Implements adapters/CONTRACT.md v1 exactly. No framework-specific shortcuts.

use axum::{
    extract::{rejection::JsonRejection, Path, Query, State},
    http::StatusCode,
    routing::{get, post},
    Json, Router,
};
use deadpool_postgres::{Config, Pool, Runtime};
use serde::Deserialize;
use std::collections::HashMap;

#[derive(Clone)]
struct AppState {
    pool: Pool,
}

#[derive(Deserialize)]
struct ValidateIn {
    id: i64,
    name: String,
    tags: Vec<String>,
}

async fn healthz() -> Json<serde_json::Value> {
    Json(serde_json::json!({ "status": "ok" }))
}

async fn w1_minimal() -> Json<serde_json::Value> {
    Json(serde_json::json!({ "ok": true }))
}

fn validation_failed() -> (StatusCode, Json<serde_json::Value>) {
    (
        StatusCode::UNPROCESSABLE_ENTITY,
        Json(serde_json::json!({ "error": "validation_failed" })),
    )
}

async fn w2_validate(
    payload: Result<Json<ValidateIn>, JsonRejection>,
) -> (StatusCode, Json<serde_json::Value>) {
    let input = match payload {
        Ok(Json(v)) => v,
        Err(_) => return validation_failed(),
    };

    if input.id <= 0
        || input.id > 1_000_000
        || input.name.is_empty()
        || input.name.chars().count() > 64
        || input.tags.len() > 8
    {
        return validation_failed();
    }

    let checksum: i64 = input.tags.iter().map(|t| t.len() as i64).sum();

    (
        StatusCode::OK,
        Json(serde_json::json!({
            "id": input.id,
            "name": input.name,
            "tagCount": input.tags.len(),
            "checksum": checksum
        })),
    )
}

const ITEM_SQL: &str = "SELECT id, name, email, \
    to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at \
    FROM items WHERE id = $1";

async fn w3_item(
    State(st): State<AppState>,
    Path(id): Path<i64>,
) -> (StatusCode, Json<serde_json::Value>) {
    let client = match st.pool.get().await {
        Ok(c) => c,
        Err(e) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_unavailable", "detail": e.to_string() })),
            )
        }
    };

    match client.query_opt(ITEM_SQL, &[&id]).await {
        Ok(Some(row)) => {
            let body = serde_json::json!({
                "id": row.get::<_, i64>(0),
                "name": row.get::<_, String>(1),
                "email": row.get::<_, String>(2),
                "createdAt": row.get::<_, String>(3),
            });
            (StatusCode::OK, Json(body))
        }
        Ok(None) => (
            StatusCode::NOT_FOUND,
            Json(serde_json::json!({ "error": "not_found" })),
        ),
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(serde_json::json!({ "error": "db_error", "detail": e.to_string() })),
        ),
    }
}

const MULTI_SQL: &str = "SELECT id, name, email, \
    to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at \
    FROM items WHERE id = ANY($1::bigint[]) ORDER BY id";

const PAGE_SQL: &str = "SELECT id, name, email, \
    to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at \
    FROM items ORDER BY id LIMIT $1 OFFSET $2";

fn row_json(row: &tokio_postgres::Row) -> serde_json::Value {
    // Keys are written in ascending byte order: serde_json's Map is a BTreeMap
    // by default, so the literal order does not matter, but keeping it sorted
    // makes the intent readable.
    serde_json::json!({
        "createdAt": row.get::<_, String>(3),
        "email": row.get::<_, String>(2),
        "id": row.get::<_, i64>(0),
        "name": row.get::<_, String>(1),
    })
}

// P3-01 variants, one route with two shapes:
//   /w3/items?ids=1,2,3          multi-row lookup
//   /w3/items?limit=20&offset=0  pagination
async fn w3_items(
    State(st): State<AppState>,
    Query(q): Query<HashMap<String, String>>,
) -> (StatusCode, Json<serde_json::Value>) {
    let client = match st.pool.get().await {
        Ok(c) => c,
        Err(_) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_unavailable" })),
            )
        }
    };

    if let Some(raw) = q.get("ids") {
        let mut ids: Vec<i64> = Vec::new();
        for part in raw.split(',') {
            match part.trim().parse::<i64>() {
                Ok(v) if (1..=1_000_000).contains(&v) => ids.push(v),
                _ => return validation_failed(),
            }
        }
        if ids.is_empty() || ids.len() > 100 {
            return validation_failed();
        }
        return match client.query(MULTI_SQL, &[&ids]).await {
            Ok(rows) => {
                let items: Vec<serde_json::Value> = rows.iter().map(row_json).collect();
                (
                    StatusCode::OK,
                    Json(serde_json::json!({ "count": items.len(), "items": items })),
                )
            }
            Err(e) => (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_error", "detail": e.to_string() })),
            ),
        };
    }

    let limit = match q.get("limit") {
        Some(v) => match v.parse::<i64>() {
            Ok(n) if (1..=100).contains(&n) => n,
            _ => return validation_failed(),
        },
        None => 20,
    };
    let offset = match q.get("offset") {
        Some(v) => match v.parse::<i64>() {
            Ok(n) if (0..=1_000_000).contains(&n) => n,
            _ => return validation_failed(),
        },
        None => 0,
    };

    match client.query(PAGE_SQL, &[&limit, &offset]).await {
        Ok(rows) => {
            let items: Vec<serde_json::Value> = rows.iter().map(row_json).collect();
            (
                StatusCode::OK,
                Json(serde_json::json!({ "items": items, "limit": limit, "offset": offset })),
            )
        }
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(serde_json::json!({ "error": "db_error", "detail": e.to_string() })),
        ),
    }
}

const CUSTOMER_SQL: &str = "SELECT id, name, country FROM bench_customers WHERE id = $1";

const ORDERS_SQL: &str = "SELECT id, amount::text, status, \
    to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at \
    FROM bench_orders WHERE customer_id = $1 \
    ORDER BY created_at DESC, id DESC LIMIT 10";

const CUSTOMER_AGG_SQL: &str = "SELECT count(*) AS order_count, coalesce(sum(amount), 0)::text AS total FROM bench_orders WHERE customer_id = $1";

// W5 (P3-07): one request, three round trips, one composed body.
// The id is parsed by hand, not with Path<i64>: a typed extractor answers a
// non-numeric segment with its own 400, while every adapter's documented
// behaviour for an unknown id is 404.
async fn w5_summary(
    State(st): State<AppState>,
    Path(raw): Path<String>,
) -> (StatusCode, Json<serde_json::Value>) {
    let id: i64 = match raw.parse() {
        Ok(v) => v,
        Err(_) => {
            return (
                StatusCode::NOT_FOUND,
                Json(serde_json::json!({ "error": "not_found" })),
            )
        }
    };

    let client = match st.pool.get().await {
        Ok(c) => c,
        Err(_) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_unavailable" })),
            )
        }
    };

    let customer = match client.query_opt(CUSTOMER_SQL, &[&id]).await {
        Ok(Some(row)) => serde_json::json!({
            "country": row.get::<_, String>(2),
            "id": row.get::<_, i64>(0),
            "name": row.get::<_, String>(1),
        }),
        Ok(None) => {
            return (
                StatusCode::NOT_FOUND,
                Json(serde_json::json!({ "error": "not_found" })),
            )
        }
        Err(e) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_error", "detail": e.to_string() })),
            )
        }
    };

    let orders = match client.query(ORDERS_SQL, &[&id]).await {
        Ok(rows) => rows
            .iter()
            .map(|row| {
                serde_json::json!({
                    "amount": row.get::<_, String>(1),
                    "createdAt": row.get::<_, String>(3),
                    "id": row.get::<_, i64>(0),
                    "status": row.get::<_, i16>(2),
                })
            })
            .collect::<Vec<_>>(),
        Err(e) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_error", "detail": e.to_string() })),
            )
        }
    };

    let (order_count, total) = match client.query_one(CUSTOMER_AGG_SQL, &[&id]).await {
        Ok(row) => (row.get::<_, i64>(0), row.get::<_, String>(1)),
        Err(e) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "error": "db_error", "detail": e.to_string() })),
            )
        }
    };

    (
        StatusCode::OK,
        Json(serde_json::json!({
            "customer": customer,
            "orderCount": order_count,
            "orders": orders,
            "total": total,
        })),
    )
}

fn env_or(key: &str, default: &str) -> String {
    std::env::var(key).unwrap_or_else(|_| default.to_string())
}

#[tokio::main]
async fn main() {
    let mut cfg = Config::new();
    cfg.host = Some(env_or("DB_HOST", "db"));
    cfg.port = Some(env_or("DB_PORT", "5432").parse().expect("DB_PORT is not a u16"));
    cfg.user = Some(env_or("DB_USER", "bench"));
    cfg.password = Some(env_or("DB_PASSWORD", "bench"));
    cfg.dbname = Some(env_or("DB_NAME", "bench"));

    let pool = cfg
        .create_pool(Some(Runtime::Tokio1), tokio_postgres::NoTls)
        .expect("failed to build pool");

    let app = Router::new()
        .route("/healthz", get(healthz))
        .route("/w1/minimal", get(w1_minimal))
        .route("/w2/validate", post(w2_validate))
        .route("/w3/items/{id}", get(w3_item))
        .route("/w3/items", get(w3_items))
        .route("/w5/customers/{id}/summary", get(w5_summary))
        .with_state(AppState { pool });

    let addr = std::env::var("BIND").unwrap_or_else(|_| "0.0.0.0:8080".to_string());
    let listener = tokio::net::TcpListener::bind(&addr)
        .await
        .expect("failed to bind");
    println!("bench-axum listening on {addr}");
    axum::serve(listener, app).await.expect("server error");
}
