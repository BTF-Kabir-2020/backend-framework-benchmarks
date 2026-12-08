//! Hyper adapter for backend-framework-benchmarks.
//!
//! This is the control for the Rust group: hyper's own HTTP/1 server and
//! service interface, with no framework (no axum, no rocket). It answers
//! adapters/CONTRACT.md v1 with the same bytes, the same SQL and the same
//! connection pool as the framework adapters, so the difference between it
//! and them is the framework layer and nothing else.

use std::convert::Infallible;

use deadpool_postgres::{Config, Pool, Runtime};
use http_body_util::{BodyExt, Full};
use hyper::body::{Bytes, Incoming};
use hyper::header::CONTENT_TYPE;
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Request, Response, StatusCode};
use hyper_util::rt::TokioIo;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::net::TcpListener;

type Body = Full<Bytes>;

#[derive(Deserialize)]
struct ValidateIn {
    id: i64,
    name: String,
    tags: Vec<String>,
}

const ITEM_SQL: &str = "SELECT id, name, email, \
    to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at \
    FROM items WHERE id = $1";

/// Every response goes through here: one Content-Type, and serde_json's
/// default map is a BTreeMap, so keys are emitted in ascending byte order -
/// the contract's canonical order - without a hand-written literal.
fn reply(status: StatusCode, body: Value) -> Response<Body> {
    let bytes = serde_json::to_vec(&body).expect("serializing a JSON value cannot fail");
    let mut res = Response::new(Full::new(Bytes::from(bytes)));
    *res.status_mut() = status;
    res.headers_mut()
        .insert(CONTENT_TYPE, "application/json".parse().expect("static header"));
    res
}

fn validation_failed() -> Response<Body> {
    reply(
        StatusCode::UNPROCESSABLE_ENTITY,
        json!({ "error": "validation_failed" }),
    )
}

async fn route(req: Request<Incoming>, pool: Pool) -> Result<Response<Body>, Infallible> {
    let method = req.method().clone();
    let path = req.uri().path().to_string();
    let query = req.uri().query().unwrap_or("").to_string();

    let res = match (method.as_str(), path.as_str()) {
        ("GET", "/healthz") => reply(StatusCode::OK, json!({ "status": "ok" })),
        ("GET", "/w1/minimal") => reply(StatusCode::OK, json!({ "ok": true })),
        ("POST", "/w2/validate") => validate(req).await,
        ("GET", "/w3/items") => items(pool, &query).await,
        ("GET", p) if p.starts_with("/w3/items/") => {
            let raw = &p["/w3/items/".len()..];
            match raw.parse::<i64>() {
                Ok(id) => item(pool, id).await,
                Err(_) => reply(StatusCode::NOT_FOUND, json!({ "error": "not_found" })),
            }
        }
        ("GET", p) if p.starts_with("/w5/customers/") && p.ends_with("/summary") => {
            let raw = &p["/w5/customers/".len()..p.len() - "/summary".len()];
            match raw.parse::<i64>() {
                Ok(id) => customer_summary(pool, id).await,
                Err(_) => reply(StatusCode::NOT_FOUND, json!({ "error": "not_found" })),
            }
        }
        _ => reply(StatusCode::NOT_FOUND, json!({ "error": "not_found" })),
    };

    Ok(res)
}

async fn validate(req: Request<Incoming>) -> Response<Body> {
    let body = match req.collect().await {
        Ok(b) => b.to_bytes(),
        Err(_) => return validation_failed(),
    };

    let input: ValidateIn = match serde_json::from_slice(&body) {
        Ok(v) => v,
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

    // t.len() is the UTF-8 byte length, which is what the contract counts.
    let checksum: i64 = input.tags.iter().map(|t| t.len() as i64).sum();

    reply(
        StatusCode::OK,
        json!({
            "checksum": checksum,
            "id": input.id,
            "name": input.name,
            "tagCount": input.tags.len()
        }),
    )
}

// P3-01 and P3-07 variants. The SQL text is identical to every other
// adapter's, including the column aliases.
const MULTI_SQL: &str = "SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at FROM items WHERE id = ANY($1::bigint[]) ORDER BY id";

const PAGE_SQL: &str = "SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at FROM items ORDER BY id LIMIT $1 OFFSET $2";

const CUSTOMER_SQL: &str = "SELECT id, name, country FROM bench_customers WHERE id = $1";

const ORDERS_SQL: &str = "SELECT id, amount::text, status, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at FROM bench_orders WHERE customer_id = $1 ORDER BY created_at DESC, id DESC LIMIT 10";

const CUST_AGG_SQL: &str = "SELECT count(*) AS order_count, coalesce(sum(amount), 0)::text AS total FROM bench_orders WHERE customer_id = $1";

/// First value for a key in a raw query string. Values are not
/// percent-decoded: every parameter here is digits, commas or a dash.
fn query_param(q: &str, key: &str) -> Option<String> {
    for pair in q.split('&') {
        let mut it = pair.splitn(2, '=');
        if it.next().unwrap_or("") == key {
            return Some(it.next().unwrap_or("").to_string());
        }
    }
    None
}

fn row_json(row: &tokio_postgres::Row) -> Value {
    json!({
        "createdAt": row.get::<_, String>(3),
        "email": row.get::<_, String>(2),
        "id": row.get::<_, i64>(0),
        "name": row.get::<_, String>(1),
    })
}

async fn items(pool: Pool, query: &str) -> Response<Body> {
    let client = match pool.get().await {
        Ok(c) => c,
        Err(_) => return reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_unavailable" })),
    };

    if let Some(raw) = query_param(query, "ids") {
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
                let items: Vec<Value> = rows.iter().map(row_json).collect();
                reply(StatusCode::OK, json!({ "count": items.len(), "items": items }))
            }
            Err(_) => reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_error" })),
        };
    }

    let limit = match query_param(query, "limit") {
        Some(v) => match v.parse::<i64>() {
            Ok(n) if (1..=100).contains(&n) => n,
            _ => return validation_failed(),
        },
        None => 20,
    };
    let offset = match query_param(query, "offset") {
        Some(v) => match v.parse::<i64>() {
            Ok(n) if (0..=1_000_000).contains(&n) => n,
            _ => return validation_failed(),
        },
        None => 0,
    };

    match client.query(PAGE_SQL, &[&limit, &offset]).await {
        Ok(rows) => {
            let items: Vec<Value> = rows.iter().map(row_json).collect();
            reply(
                StatusCode::OK,
                json!({ "items": items, "limit": limit, "offset": offset }),
            )
        }
        Err(_) => reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_error" })),
    }
}

async fn customer_summary(pool: Pool, id: i64) -> Response<Body> {
    let client = match pool.get().await {
        Ok(c) => c,
        Err(_) => return reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_unavailable" })),
    };

    let customer = match client.query_opt(CUSTOMER_SQL, &[&id]).await {
        Ok(Some(row)) => json!({
            "country": row.get::<_, String>(2),
            "id": row.get::<_, i64>(0),
            "name": row.get::<_, String>(1),
        }),
        Ok(None) => return reply(StatusCode::NOT_FOUND, json!({ "error": "not_found" })),
        Err(_) => return reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_error" })),
    };

    let orders = match client.query(ORDERS_SQL, &[&id]).await {
        Ok(rows) => rows
            .iter()
            .map(|row| {
                json!({
                    "amount": row.get::<_, String>(1),
                    "createdAt": row.get::<_, String>(3),
                    "id": row.get::<_, i64>(0),
                    "status": row.get::<_, i16>(2),
                })
            })
            .collect::<Vec<_>>(),
        Err(_) => return reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_error" })),
    };

    let (order_count, total) = match client.query_one(CUST_AGG_SQL, &[&id]).await {
        Ok(row) => (row.get::<_, i64>(0), row.get::<_, String>(1)),
        Err(_) => return reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_error" })),
    };

    reply(
        StatusCode::OK,
        json!({ "customer": customer, "orderCount": order_count, "orders": orders, "total": total }),
    )
}

async fn item(pool: Pool, id: i64) -> Response<Body> {
    let client = match pool.get().await {
        Ok(c) => c,
        Err(_) => return reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_unavailable" })),
    };

    match client.query_opt(ITEM_SQL, &[&id]).await {
        Ok(Some(row)) => reply(
            StatusCode::OK,
            json!({
                "createdAt": row.get::<_, String>(3),
                "email": row.get::<_, String>(2),
                "id": row.get::<_, i64>(0),
                "name": row.get::<_, String>(1),
            }),
        ),
        Ok(None) => reply(StatusCode::NOT_FOUND, json!({ "error": "not_found" })),
        Err(_) => reply(StatusCode::INTERNAL_SERVER_ERROR, json!({ "error": "db_error" })),
    }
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

    let addr = env_or("BIND", "0.0.0.0:8080");
    let listener = TcpListener::bind(&addr).await.expect("failed to bind");
    println!("bench-hyper listening on {addr}");

    loop {
        let (stream, _) = match listener.accept().await {
            Ok(v) => v,
            Err(_) => continue,
        };
        let pool = pool.clone();
        tokio::spawn(async move {
            let service = service_fn(move |req| route(req, pool.clone()));
            let _ = http1::Builder::new()
                .serve_connection(TokioIo::new(stream), service)
                .await;
        });
    }
}
