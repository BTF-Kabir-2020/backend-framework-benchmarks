# language: Python, file: views.py, runtime: python 3.12 + gunicorn, target: Django 5.2
#
# *The ORM is deliberately not used for w3. Django's QuerySet layer keeps an
#  identity map on the connection and can serve a repeated primary-key read
#  without touching the database, which the contract forbids for this workload.
#  Raw cursor = one real round trip per request.*
#
# *Django's own validators are forms, and a form failure produces an HTML error
#  page. The contract requires a JSON 422 body, so validation is manual here and
#  that is recorded in adapter.json.*

import json

from django.db import connection
from django.http import HttpResponse

W3_SQL = (
    "SELECT id, name, email, "
    'to_char(created_at AT TIME ZONE \'UTC\', \'YYYY-MM-DD"T"HH24:MI:SS"Z"\') AS created_at '
    "FROM items WHERE id = %s"
)


def _json(payload, status=200):
    body = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return HttpResponse(
        body, status=status, content_type="application/json; charset=utf-8"
    )


def _failed():
    return _json({"error": "validation_failed"}, 422)


def healthz(request):
    return _json({"status": "ok"})


def w1_minimal(request):
    return _json({"ok": True})


def w2_validate(request):
    try:
        payload = json.loads(request.body)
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


def w3_item(request, item_id):
    if not item_id.isdigit():
        return _json({"error": "not_found"}, 404)

    with connection.cursor() as cursor:
        cursor.execute(W3_SQL, [int(item_id)])
        row = cursor.fetchone()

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
