# language: Python, file: main.py, runtime: python 3.12 + uvicorn, target: FastAPI
#
# *Response bytes must be identical across every adapter, so serialization is
#  pinned: json.dumps(sort_keys=True, separators=(",", ":")) with UTF-8 encode.
#  FastAPI's default JSONResponse emits the same compact form for dicts, but it
#  does not sort keys — a dict literal written in sorted order would work until
#  someone reorders a field, so the sort is enforced here instead of assumed.*
#
# *asyncpg needs a real event loop at import time only inside create_pool, which
#  is why the pool is built in the lifespan hook and not at module scope.*

import json
import os
from contextlib import asynccontextmanager

import asyncpg
from fastapi import FastAPI, Request
from fastapi.responses import Response

DSN = os.environ.get("APP_DB_DSN", "postgresql://bench:bench@db:5432/bench")
POOL_MAX = int(os.environ.get("PG_POOL_MAX", "16"))

W3_SQL = (
    "SELECT id, name, email, "
    'to_char(created_at AT TIME ZONE \'UTC\', \'YYYY-MM-DD"T"HH24:MI:SS"Z"\') AS created_at '
    "FROM items WHERE id = $1"
)

_pool: asyncpg.Pool | None = None


@asynccontextmanager
async def lifespan(_app: FastAPI):
    global _pool
    _pool = await asyncpg.create_pool(dsn=DSN, min_size=1, max_size=POOL_MAX)
    try:
        yield
    finally:
        await _pool.close()


app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)


def _json(payload, status: int = 200) -> Response:
    body = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return Response(
        content=body,
        status_code=status,
        media_type="application/json; charset=utf-8",
    )


def _failed() -> Response:
    return _json({"error": "validation_failed"}, 422)


@app.get("/healthz")
async def healthz():
    return _json({"status": "ok"})


@app.get("/w1/minimal")
async def w1_minimal():
    return _json({"ok": True})


@app.post("/w2/validate")
async def w2_validate(request: Request):
    raw = await request.body()
    try:
        payload = json.loads(raw)
    except (ValueError, UnicodeDecodeError):
        return _failed()

    if not isinstance(payload, dict):
        return _failed()

    item_id = payload.get("id")
    # bool is a subclass of int in Python; JSON true must not pass as 1.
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
        # UTF-8 byte length, not character count: the contract is bytes so that
        # every language's string-length semantics are forced to agree.
        checksum += len(tag.encode("utf-8"))

    return _json(
        {"checksum": checksum, "id": item_id, "name": name, "tagCount": len(tags)}
    )


@app.get("/w3/items/{item_id}")
async def w3_item(item_id: str):
    if not item_id.isdigit():
        return _json({"error": "not_found"}, 404)

    row = await _pool.fetchrow(W3_SQL, int(item_id))
    if row is None:
        return _json({"error": "not_found"}, 404)

    return _json(
        {
            "createdAt": row["created_at"],
            "email": row["email"],
            "id": row["id"],
            "name": row["name"],
        }
    )
