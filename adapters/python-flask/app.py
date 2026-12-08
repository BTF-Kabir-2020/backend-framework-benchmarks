# language: Python, file: app.py, runtime: python 3.12 + gunicorn, target: Flask 3.1
#
# *psycopg_pool is opened lazily on first use and shared across the worker's
#  threads. Without it Flask opens a connection per request, which on
#  PostgreSQL costs a backend fork and a SCRAM handshake every time — the exact
#  cost that dominated W3 on the PHP baseline.*
#
# *Flask's error handlers turn a parse failure into 400 by default. The contract
#  wants 422 with a fixed body, so the body is parsed by hand.*

import json
import os

from flask import Flask, Response, request
from psycopg_pool import ConnectionPool

DSN = os.environ.get(
    "APP_DB_DSN",
    "postgresql://{u}:{p}@{h}:{port}/{db}".format(
        u=os.environ.get("DB_USERNAME", "bench"),
        p=os.environ.get("DB_PASSWORD", "bench"),
        h=os.environ.get("DB_HOST", "db"),
        port=os.environ.get("DB_PORT", "5432"),
        db=os.environ.get("DB_DATABASE", "bench"),
    ),
)

W3_SQL = (
    "SELECT id, name, email, "
    'to_char(created_at AT TIME ZONE \'UTC\', \'YYYY-MM-DD"T"HH24:MI:SS"Z"\') AS created_at '
    "FROM items WHERE id = %s"
)

pool = ConnectionPool(
    conninfo=DSN,
    min_size=1,
    max_size=int(os.environ.get("PG_POOL_MAX", "16")),
    open=False,
    kwargs={"autocommit": True},
)

app = Flask(__name__)
app.config["PROPAGATE_EXCEPTIONS"] = False


def _json(payload, status=200) -> Response:
    body = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return Response(body, status=status, mimetype="application/json; charset=utf-8")


def _failed() -> Response:
    return _json({"error": "validation_failed"}, 422)


@app.get("/healthz")
def healthz():
    return _json({"status": "ok"})


@app.get("/w1/minimal")
def w1_minimal():
    return _json({"ok": True})


@app.post("/w2/validate")
def w2_validate():
    try:
        payload = json.loads(request.get_data())
    except (ValueError, UnicodeDecodeError):
        return _failed()

    if not isinstance(payload, dict):
        return _failed()

    item_id = payload.get("id")
    if isinstance(item_id, bool) or not isinstance(item_id, int):
        return _failed()
    if item_id < 1 or item_id > 1_000_000:
        return _failed()

    name = payload.get("name")
    if not isinstance(name, str) or not (1 <= len(name) <= 64):
        return _failed()

    tags = payload.get("tags")
    if not isinstance(tags, list) or len(tags) > 8:
        return _failed()

    checksum = 0
    for tag in tags:
        if not isinstance(tag, str):
            return _failed()
        checksum += len(tag.encode("utf-8"))

    return _json(
        {"checksum": checksum, "id": item_id, "name": name, "tagCount": len(tags)}
    )


@app.get("/w3/items/<item_id>")
def w3_item(item_id):
    if not item_id.isdigit():
        return _json({"error": "not_found"}, 404)

    with pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute(W3_SQL, (int(item_id),))
            row = cur.fetchone()

    if row is None:
        return _json({"error": "not_found"}, 404)

    return _json(
        {
            "createdAt": row[3],
            "email": row[2],
            "id": row[0],
            "name": row[1],
        }
    )


pool.open(wait=True, timeout=30)
