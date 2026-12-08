# laravel-php

**Framework:** Laravel **12.75.0**, pinned exactly in `composer.json`.
**Runtime:** PHP 8.2-fpm (Debian bookworm) + **nginx 1.22**. Stock Laravel
deployment shape — nginx in front of php-fpm. `php artisan serve` is *not* used:
it is single-threaded and would misrepresent the framework.
**Database:** PostgreSQL, `pdo_pgsql`, Laravel query builder / `DB` facade.
**Port:** 18080-adjacent host mapping `18084 -> 8080`. See `docker-compose.yml`.
**Contract:** `sh scripts/verify-contract.sh http://localhost:18084` → **17/17**.

## Why Laravel 12.75.0, not 11.x

Every `laravel/framework` **11.x** release is blocked by Composer's advisory
policy — **33 PKSA advisories** covering `v11.0.0..v11.57.2`. Installing 11.x
requires disabling that policy, which would hide real security signal. **12.75.0**
is the latest stable that resolves cleanly. The Rust sibling mirrors Laravel's
API surface; for the four contract routes (routing, one DB select, JSON
encoding, manual validation) 11.x and 12.x share the same code path, so the
major-version gap does not confound the measurement. This is recorded here, not
hidden. See `adapter.json → versionReason`.

## What is served

Four routes, registered with `withRouting(using:)` so **no `/api` prefix** and
**no web middleware group** applies. Only `adapters/CONTRACT.md` semantics:

| route | does |
|---|---|
| `GET /healthz` | `{"status":"ok"}` |
| `GET /w1/minimal` | fixed body, no DB |
| `POST /w2/validate` | **manual** validation → `422 {"error":"validation_failed"}` |
| `GET /w3/items/{id}` | one real `SELECT` on `items`; `404` if absent |

Response bytes must be **identical across every adapter**: keys in **ascending
byte order**, `checksum` = sum of UTF-8 **byte** lengths, `Content-Type:
application/json`. Source: `app/Http/Controllers/BenchController.php`.

## Validation: manual, not the framework's

`$request->validate([...])` is **not** used. Laravel's validator short-circuits
and emits its own `422 {"message":...,"errors":...}` body, and a JSON parse
failure becomes `400`. The contract requires `422` with the fixed body
`{"error":"validation_failed"}`. The handler does `json_decode` + explicit
checks. Same lesson as every other adapter in this repo: **the framework's
error contract is not the benchmark's contract, and the framework wins unless
you get in front of it.**

## Server shape

- **nginx** `listen 8080`, `fastcgi_pass 127.0.0.1:9000` (`docker/nginx.conf`).
- **php-fpm** pool `pm=dynamic`, `max_children=64`, `start_servers=16`,
  `min_spare=8`, `max_spare=32`, `max_requests=0` (`docker/php-fpm.conf`).
- `docker/start.sh` starts `php-fpm -D` then `nginx -g 'daemon off;'`.
- **No access logging, no compression** on the measured path.

## The connection model is the headline

Default php-fpm opens **1.02 new PostgreSQL connections and runs 7.03
transactions per request** on W3 — measured from `pg_stat_database`, not
inferred. That, not the language, is what produces the **119×** W3 gap against
Laravel Rust.

**Corrected variant:** `adapters/laravel-php-persistent` (port 18091). Laravel
12's `PostgresConnector` merges only `$config['options']`, so a **top-level
`'persistent' => true` does nothing** (an inert variant measured identical to
baseline, 205 sessions / 200 requests). With
`'options' => [PDO::ATTR_PERSISTENT => true]`: **0.085 conn/req**, **2.98 stmt
req**, W3 → **1,303 req/s** all-core (CV 1.58%) / **192 req/s** single-core
(CV 2.07%). The W3 ratio falls **119× → 37×** and **98× → 44×**. See
`docs/methodology.md §8` and `reports/2026-12-04-laravel-pair.md`. **This base
adapter is untouched; both numbers remain visible.**

## Build & run

```bash
docker compose build laravel-php
docker compose up -d laravel-php
wsl -d Ubuntu -e bash -lc \
  "cd /mnt/e/backend-framework-benchmarks && sh scripts/verify-contract.sh http://localhost:18084"
```

Requires `pdo_pgsql`, a `DATABASE_*` config pointing at the seeded `bench`
database, and **row `id = 42`** present in `items` (W3 contract asserts its
exact body).

## Measured (this host, c=50, both CPU modes, 5 reps, raw in `results/raw/`)

See `reports/20261204T110115Z-...` runs and
[`reports/2026-12-04-laravel-pair.md`](../../reports/2026-12-04-laravel-pair.md).
W1 1,675.6 / 199.7, W2 1,665.9 / 198.7, W3 406.7 / 85.3 req/s
(all-core / single-core). Full table in `results/processed/tables.md`.
