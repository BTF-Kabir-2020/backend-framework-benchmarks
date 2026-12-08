# Adapters — Java, Python, and the site framework

Written 2026-12-04. Companion to `adapters/CONTRACT.md` (the four routes) and
`docs/methodology.md` (how a cell is measured). Every adapter here passes or will
pass the same 17-assertion gate in `scripts/verify-contract.sh` before any number
is recorded, and each carries an `adapter.json` with the exact build command,
run command, driver, pool and worker model.

## 1. What is being held constant

The comparison is only meaningful if the variables that are *not* the framework
are pinned. For this group:

| held constant | value |
|---|---|
| CPU | host, same cpuset per CPU mode (`run-cell.ps1` records it) |
| Database | `postgres:17-alpine` (`bench-db-1`), same `bench` database |
| Schema and row | `items` table, row `id = 42` for `w3` |
| Request and payload | identical paths and `w2` body from `workloads/` |
| Load generator | `oha` 1.17.0, `-c 50`, 5 s, 5 reps, 5 s warm-up (except the ladder) |
| Response bytes | keys sorted by ascending byte order; UTF-8; compact separators |
| Access logging | off in every runtime |
| Compression | off in every runtime |
| Connection pool max | `PG_POOL_MAX` default 16 in every adapter that has a pool |
| Worker/process count | 4 for the Python trio, one Node process for Astro, one JVM each for the Java trio |

## 2. Where the group is deliberately *not* uniform, and why that is disclosed

These are real differences in the frameworks' concurrency models. Flattening them
would mean measuring a shape the framework does not ship.

| adapter | port | concurrency model | request slots | DB driver | pool |
|---|---|---|---|---|---|
| `spring-boot` | 18092 | Tomcat NIO, blocking JDBC | 200 threads | PostgreSQL JDBC over HikariCP | 16 |
| `javalin` | 18093 | Jetty, blocking JDBC | Jetty default pool | JDBC over HikariCP | 16 |
| `vertx` | 18094 | event loop, non-blocking pg client | pool size is the ceiling | `vertx-pg-client`, prepared-statement cache | 16 |
| `python-fastapi` | 18095 | ASGI, async | 4 uvicorn workers, async per worker | `asyncpg` | 16 per worker |
| `python-django` | 18096 | WSGI, threads | 4 gunicorn gthread workers × 8 threads = 32 | `psycopg` 3, `CONN_MAX_AGE=None` | 1 per thread, persistent |
| `python-flask` | 18097 | WSGI, threads | 4 gunicorn gthread workers × 8 threads = 32 | `psycopg` 3 + `psycopg_pool` | 16 per worker |
| `astro` | 18098 | Node single process, async | event loop + pg pool | `pg` (node-postgres) | 16 |

Consequences that must appear next to any number from this group:

1. **Pool arithmetic is not equal in absolute terms.** `python-django` keeps one
   persistent connection per thread (up to 32), the others cap at 16. This is
   Django's documented persistence model, not a tuning choice. A `w3` comparison
   between Django and Flask is therefore bounded by 32 vs 16 server-side
   connections as well as by the framework layer.
2. **Vert.x is a different concurrency model, not a faster Javalin.** Its ceiling
   is the 16-connection pool, and its latency behaviour under `c=50` reflects
   queueing at the pool, not thread starvation. It is labelled that way in every
   table.
3. **Astro is a server-rendered site framework.** `output: 'server'` with
   `@astrojs/node` in `standalone` mode means the request path includes the SSR
   runtime. It is not comparable to a bare router and the report says so.
4. **Java is measured untuned.** JVM flags are `-XX:MaxRAMPercentage=75
   -XX:+UseG1GC` only — no benchmark-specific GC or JIT tuning, so the number
   describes a default Spring Boot / Javalin / Vert.x deployment.

## 3. Container setup the report must state

- Every adapter runs as its own compose service with an explicit
  `image: bench/<name>:latest` tag, built through `docker compose build`.
- Python trio builds on `python:3.12-slim-bookworm` (glibc, not musl) so libc is
  not a second variable.
- Java trio builds on `maven:3.9-eclipse-temurin-21` and runs on
  `eclipse-temurin:21-jre` (JDK 21), two-stage so the runtime image carries no
  build toolchain. The JDK is constant across the three, which is what makes them
  comparable to each other.
- Astro builds and runs on `node:22-bookworm-slim`; the runtime image carries
  `dist/` and `node_modules/` only.

## 4. Known deviations from the bare contract, per adapter

Recorded in each `adapter.json`; repeated here because a reader of the tables
should not have to open seven files.

- **All seven** parse the request body manually. A typed binding in Spring,
  Javalin, FastAPI (pydantic), Django (forms) or Astro would answer a malformed
  body with the framework's own status and body; the contract requires
  `422 {"error":"validation_failed"}`.
- **All seven** sum UTF-8 **byte** lengths for `checksum`. Two of them need an
  explicit conversion to get there: Java uses
  `getBytes(StandardCharsets.UTF_8).length` (not `String.length()`, which is
  UTF-16 units) and JavaScript uses `TextEncoder` (not `.length`).
- **All seven** sort object keys at serialization time: Jackson
  `ORDER_MAP_ENTRIES_BY_KEYS`, Python `json.dumps(sort_keys=True)`, and a
  `stable()` rewriter over `JSON.stringify` for Astro.
- **Django** does not use the ORM for `w3`. A `QuerySet` keeps an identity map
  and can serve a repeated primary-key read without a round trip, which the
  contract forbids for this workload. The handler runs a parameterized statement
  through `connection.cursor()`.
- **Django** runs with empty `INSTALLED_APPS` and `MIDDLEWARE`: no sessions, no
  CSRF, no messages. The other adapters also run without a middleware stack.
- **Spring Boot** has `server.compression.enabled=false` and the whitelabel error
  page off, because the contract compares response bytes.

## 5. Build failures that were fixed, not worked around

The first combined build of all seven targets exited 1 and, because the targets
were built in one command, the parallel Java builds were torn down with it.
Recorded from the build log:

```
Could not resolve "../../lib/json" from "src/pages/healthz.ts"
```

Cause: four Astro endpoint files had one `../` too many in the `lib/json`
import. `src/pages/healthz.ts` needs `../lib/json`; `src/pages/w1/minimal.ts`
and `src/pages/w2/validate.ts` need `../../lib/json`;
`src/pages/w3/items/[id].ts` correctly keeps `../../../lib/json`.

Fix: paths corrected; the rebuild was then split per group (`python-*`, then
`spring-boot javalin vertx`, then `astro`) so a single failure can no longer
cancel an unrelated target. This is the same failure-recording rule as
`docs/methodology.md §8`: the invalid attempt stays in the ledger.
