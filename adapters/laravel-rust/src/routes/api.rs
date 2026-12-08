use laravel::axum::body::Bytes;
use laravel::db;
use laravel::prelude::*;
use serde::Serialize;
use serde_json::Value;

pub fn routes(route: &mut Router) {
    route.get("/healthz", healthz);
    route.get("/w1/minimal", minimal);
    route.post("/w2/validate", validate);
    route.get("/w3/items/{id}", show_item);
}

// Response structs, not `json!`. Serialization follows field declaration
// order, so the key order is canonical even if another crate in the graph
// enables serde_json's `preserve_order` feature.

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
    checksum: u64,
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

#[derive(db::FromRow)]
struct ItemRow {
    id: i64,
    name: String,
    email: String,
    created_at: String,
}

fn validation_failed() -> Response {
    (
        StatusCode::UNPROCESSABLE_ENTITY,
        Json(ErrorBody {
            error: "validation_failed",
        }),
    )
        .into_response()
}

fn not_found() -> Response {
    (
        StatusCode::NOT_FOUND,
        Json(ErrorBody {
            error: "not_found",
        }),
    )
        .into_response()
}

async fn healthz() -> Json<Health> {
    Json(Health { status: "ok" })
}

async fn minimal() -> Json<Minimal> {
    Json(Minimal { ok: true })
}

/// Accepts an integer whether serde_json parsed it as an integer or as a
/// float with no fractional part, matching JavaScript's `Number.isInteger`.
fn as_integer(value: &Value) -> Option<i64> {
    if let Some(i) = value.as_i64() {
        return Some(i);
    }

    let f = value.as_f64()?;

    if f.fract() == 0.0 && f >= -9.0e15 && f <= 9.0e15 {
        Some(f as i64)
    } else {
        None
    }
}

// Takes `Bytes`, not `Request`. The framework's `Request` extractor loads and
// parses the JSON body eagerly and answers malformed JSON with `400` plus an
// HTML error page — before this handler runs. The contract requires `422` with
// `{"error":"validation_failed"}`, so the body is taken raw and decoded here,
// the same way the Laravel PHP adapter calls `json_decode` itself.
async fn validate(body: Bytes) -> Response {
    let Ok(value) = serde_json::from_slice::<Value>(&body) else {
        return validation_failed();
    };

    let Some(object) = value.as_object() else {
        return validation_failed();
    };

    let Some(id) = object.get("id").and_then(as_integer) else {
        return validation_failed();
    };

    if !(1..=1_000_000).contains(&id) {
        return validation_failed();
    }

    let Some(name) = object.get("name").and_then(Value::as_str) else {
        return validation_failed();
    };

    let name_len = name.chars().count();

    if !(1..=64).contains(&name_len) {
        return validation_failed();
    }

    let Some(tags) = object.get("tags").and_then(Value::as_array) else {
        return validation_failed();
    };

    if tags.len() > 8 {
        return validation_failed();
    }

    let mut checksum: u64 = 0;

    for tag in tags {
        let Some(tag) = tag.as_str() else {
            return validation_failed();
        };

        checksum += tag.len() as u64;
    }

    Json(Validation {
        checksum,
        id,
        name: name.to_owned(),
        tag_count: tags.len(),
    })
    .into_response()
}

async fn show_item(Params(id): Params<i64>) -> laravel::Result<Response> {
    // Same SQL as the other adapters: the timestamp is formatted by PostgreSQL
    // so every language returns identical bytes without a date library.
    let row: Option<ItemRow> = db::query!(
        "SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at FROM items WHERE id = {id}"
    )
    .select_one_as()
    .await?;

    Ok(match row {
        Some(row) => Json(Item {
            created_at: row.created_at,
            email: row.email,
            id: row.id,
            name: row.name,
        })
        .into_response(),
        None => not_found(),
    })
}
