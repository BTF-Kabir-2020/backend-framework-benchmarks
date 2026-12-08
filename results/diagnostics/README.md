# Diagnostics — the measurements behind the W3 analysis

These are not benchmark results. They are the probes that were run to find out
*why* a result looked the way it did. They are kept because a cause stated
without its measurement is a guess, and because the first guess here was wrong.

All of them were run on 2026-12-04 against the `bench` compose stack
(PostgreSQL 17.11, `postgres:17-alpine`) on an x86-64 CPU (model redacted).

---

## `pgbench-select1.sql`

```
SELECT 1;
```

Ceiling check: what PostgreSQL can do on the protocol alone. Run inside the
database container with `pgbench -n -c 50 -j 4 -T 10`.

Result: **100,311 tps**, 0.498 ms average latency.

## `pgbench-w3-query.sql`

The exact statement the W3 handler issues:

```sql
SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at
FROM items WHERE id = 42;
```

Same `pgbench` invocation. This separates "the engine is slow" from "the path
to the engine is slow".

Result: **41,046 tps**, 1.218 ms average latency — on 50 connections that
already existed.

## `probe-laravel-db-call.php`

Bootstraps the Laravel app inside the adapter container and times the DB call
itself, then times raw PDO, so framework overhead and driver overhead are not
blended.

Run: `docker exec bench-laravel-php-1 php /tmp/probe-db.php`

Result on the baseline: 0.617 ms per warm `DB::selectOne`, 0.202 ms per raw
PDO prepare+execute. The framework's DB layer is not the bottleneck.

Note: the script lives at `/var/www/html` inside the image, not `/app`. That
path was found by reading the Dockerfile's final `WORKDIR`, not by guessing.

## `scripts/probe-connection-churn.ps1`

The probe that actually found the cause. Sends `oha -n 200 -c 1` and reads
`pg_stat_database` deltas around it, so it reports connections per request and
transactions per request instead of inferring them from configuration.

| Build | connections/req | transactions/req | rps (c=1) |
|---|---:|---:|---:|
| `laravel-php` (`options = []`) | 1.0200 | 7.03 | 53.4 |
| `laravel-php-persistent`, first attempt | 1.0250 | 7.03 | 54.2 |
| `laravel-php-persistent`, `PDO::ATTR_PERSISTENT` | 0.0850 | 2.98 | 140.0 |

The middle row is why the first conclusion was wrong: the variant was supposed
to have persistent connections and had none.

Statement log for one baseline request (`log_statement=all` on the `bench`
database, reset immediately after):

```
set search_path to "public"
DEALLOCATE pdo_stmt_00000001
SELECT id, name, email, to_char(...) FROM items WHERE id = $1
DEALLOCATE pdo_stmt_00000002
```

plus the backend fork and SCRAM-SHA-256 handshake that precede them.

---

## How these numbers are kept honest

- `pg_stat_database` counters are cumulative, so every comparison is a delta
  around a fixed request count, never an absolute reading.
- The probes run against the same containers the benchmark uses; no separate
  database, no separate loader.
- Anything that changes a setting on the shared stack (`log_statement`) is
  applied to the `bench` database only and reset in the same command, with the
  reset confirmed by reading `pg_db_role_setting`.
- A diagnostic that contradicts a published number means the published number
  is wrong. It gets corrected in place with the mechanism, never quietly
  re-run until it agrees.
