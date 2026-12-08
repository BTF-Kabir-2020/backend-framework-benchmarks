// language: Rust, file: src/main.rs, target: Rocket 0.5.4 on Rust 1.99, contract: adapters/CONTRACT.md v1
#[macro_use]
extern crate rocket;

use rocket::http::Status;
use rocket::serde::json::Json;
use rocket::serde::{Deserialize, Serialize};
use rocket::State;
use sqlx::postgres::PgPoolOptions;
use sqlx::PgPool;

// Structs are declared in canonical key order (ascending byte order). Rocket's
// Json responder uses serde_json, which serializes struct fields in declaration
// order, so the declaration order is the wire format.

#[derive(Serialize)]
struct Health {
    status: &'static str,
}

#[derive(Serialize)]
struct Minimal {
    ok: bool,
}

#[derive(Serialize)]
struct ErrorBody {
    error: &'static str,
}

#[derive(Serialize)]
struct Validation {
    checksum: usize,
    id: i64,
    name: String,
    #[serde(rename = "tagCount")]
    tag_count: usize,
}

#[derive(Serialize)]
struct Item {
    #[serde(rename = "createdAt")]
    created_at: String,
    email: String,
    id: i64,
    name: String,
}

#[derive(sqlx::FromRow)]
struct ItemRow {
    id: i64,
    name: String,
    email: String,
    created_at: String,
}

/// Accepts an integer whether serde_json parsed it as an integer or as a float
/// with no fractional part, matching JavaScript's `Number.isInteger`.
fn as_integer(value: &serde_json::Value) -> Option<i64> {
    if let Some(i) = value.as_i64() {
        return Some(i);
    }

    let f = value.as_f64()?;

    if f.fract() == 0.0 && f.abs() <= 9.0e15 {
        Some(f as i64)
    } else {
        None
    }
}

#[get("/healthz")]
fn healthz() -> Json<Health> {
    Json(Health { status: "ok" })
}

#[get("/w1/minimal")]
fn minimal() -> Json<Minimal> {
    Json(Minimal { ok: true })
}

// Rocket's `Json<T>` guard answers a malformed body with 400 and an HTML page,
// which is not the contract. Taking the body as &str and parsing it here puts
// the decision in the handler, the same way every other adapter parses its own
// input. `format = "json"` is kept so a non-JSON content type is rejected at the
// same point it is everywhere else.
#[post("/w2/validate", data = "<body>", format = "json")]
fn validate(body: &str) -> Result<Json<Validation>, (Status, Json<ErrorBody>)> {
    let failed = || {
        (
            Status::UnprocessableEntity,
            Json(ErrorBody {
                error: "validation_failed",
            }),
        )
    };

    let value: serde_json::Value = match serde_json::from_str(body) {
        Ok(value) => value,
        Err(_) => return Err(failed()),
    };

    let Some(object) = value.as_object() else {
        return Err(failed());
    };

    let Some(id) = object.get("id").and_then(as_integer) else {
        return Err(failed());
    };

    if !(1..=1_000_000).contains(&id) {
        return Err(failed());
    }

    let Some(name) = object.get("name").and_then(|value| value.as_str()) else {
        return Err(failed());
    };

    if !(1..=64).contains(&name.chars().count()) {
        return Err(failed());
    }

    let Some(tags) = object.get("tags").and_then(|value| value.as_array()) else {
        return Err(failed());
    };

    if tags.len() > 8 {
        return Err(failed());
    }

    let mut checksum: usize = 0;

    for tag in tags {
        let Some(tag) = tag.as_str() else {
            return Err(failed());
        };

        // `str::len` is the UTF-8 byte length, which is what the contract asks
        // for. A char count would under-count multi-byte tags.
        checksum += tag.len();
    }

    Ok(Json(Validation {
        checksum,
        id,
        name: name.to_owned(),
        tag_count: tags.len(),
    }))
}

#[get("/w3/items/<id>")]
async fn show_item(
    id: i64,
    pool: &State<PgPool>,
) -> Result<Json<Item>, (Status, Json<ErrorBody>)> {
    let row = sqlx::query_as::<_, ItemRow>(
        r#"SELECT id, name, email,
                  to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at
             FROM items
            WHERE id = $1"#,
    )
    .bind(id)
    .fetch_optional(pool.inner())
    .await
    .map_err(|_| {
        (
            Status::InternalServerError,
            Json(ErrorBody {
                error: "internal_error",
            }),
        )
    })?;

    match row {
        Some(row) => Ok(Json(Item {
            created_at: row.created_at,
            email: row.email,
            id: row.id,
            name: row.name,
        })),
        None => Err((
            Status::NotFound,
            Json(ErrorBody {
                error: "not_found",
            }),
        )),
    }
}

#[catch(422)]
fn unprocessable() -> Json<ErrorBody> {
    Json(ErrorBody {
        error: "validation_failed",
    })
}

#[catch(404)]
fn not_found() -> Json<ErrorBody> {
    Json(ErrorBody {
        error: "not_found",
    })
}

#[rocket::main]
async fn main() -> Result<(), rocket::Error> {
    let database_url = std::env::var("DATABASE_URL")
        .unwrap_or_else(|_| "postgres://bench:bench@db:5432/bench".to_owned());

    // 64 connections, matching the php-fpm pool and the other adapters.
    let pool = PgPoolOptions::new()
        .max_connections(64)
        .connect(&database_url)
        .await
        .expect("database connection");

    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(8080);

    let figment = rocket::Config::figment()
        .merge(("address", "0.0.0.0"))
        .merge(("port", port))
        // Rocket logs every request at `normal`; `critical` keeps access logging
        // off, which the contract requires during measurement.
        .merge(("log_level", "critical"));

    rocket::custom(figment)
        .manage(pool)
        .mount("/", routes![healthz, minimal, validate, show_item])
        .register("/", catchers![unprocessable, not_found])
        .launch()
        .await?;

    Ok(())
}
