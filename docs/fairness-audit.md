# Fairness audit (P2-08)

Every adapter answers the same four routes with byte-identical bodies, against
the same PostgreSQL 17 instance, with the same fixture row, measured by the
same load generator. That is the part held constant. This document records the
part that is **not** constant, because a benchmark that hides its variables is
worse than one that does not exist.

Sources: `adapters/*/adapter.json`, `docker-compose.yml`, adapter source as
read on 2026-12-04. Nothing here is inferred from documentation.

## 1. Held constant

| item | value |
|---|---|
| database | `postgres:17-alpine`, database `bench`, user `bench`, row `id = 42` |
| SQL | `SELECT id, name, email, to_char(created_at AT TIME ZONE 'UTC', ...) FROM items WHERE id = $1` |
| contract | `adapters/CONTRACT.md` v1, 17 assertions, byte-identical bodies, keys sorted ascending, `checksum` = sum of UTF-8 byte lengths |
| validation | manual in **every** adapter, because every framework's own validator answers with a different status or body |
| load generator | `oha` 1.17.0, c=50, 10 s per rep, 5 s warm-up discarded, 5 reps |
| payloads | identical W2 body and W3 path across adapters |
| compression | off everywhere |
| access logging | off everywhere |
| CPU modes | `all-core` and `single-core`, reported separately, never merged; the pin is read back from the container and a mismatch aborts the run |
| load generator CPU | avoids CPU 0 (the single-core target) and its SMT sibling 8: `2-7,10-15` |

## 2. Deliberately different: the runtime model

These are the frameworks. Making them identical would delete the subject.

| adapter | worker model (recorded) |
|---|---|
| axum | one tokio multi-thread runtime, async tasks |
| laravel-rust | one tokio process, axum routes, framework sqlx layer |
| gin / echo / fiber | one Go process, one goroutine per request, GOMAXPROCS = all cores |
| express / fastify / node-native / nextjs / astro | one Node process, single event loop |
| laravel-php / laravel-php-persistent | nginx + php-fpm, pm=dynamic, max_children=64 |
| spring-boot | Tomcat NIO, up to 200 worker threads, blocking JDBC |
| javalin | Jetty thread pool, blocking JDBC |
| vertx | Vert.x event loop, non-blocking pg client |
| python-fastapi | 4 uvicorn workers, async |
| python-django / python-flask | 4 gunicorn gthread workers × 8 threads |

## 3. Not held constant: connection pool ceilings

This is the one variable that can materially change a W3 number, and it is
**not uniform**. Recorded values:

| pool ceiling | adapters |
|---|---|
| 64 | fastify, nextjs, gin, echo, fiber, laravel-php (php-fpm max_children), laravel-php-persistent |
| 16 | express, node-native, astro, spring-boot, javalin, vertx, python-fastapi, python-flask |
| 32 (8 threads × 4 workers) | python-django (`CONN_MAX_AGE=None`, one persisted connection per thread) |
| library default, not configured | axum (deadpool default), laravel-rust (framework sqlx default) |

`PG_POOL_MAX: "16"` is set explicitly on six compose services (the Java trio and
the Python trio). The rest carry their own literal or their framework's default.

**Why this is not silently "fixed":** a pool ceiling is part of a deployment. A
64-connection Go service and a 16-connection Node service are both ordinary. But
at c=50 the ceiling can bind, and a W3 comparison across the boundary is
comparing pools as much as frameworks.

**Rule applied to the report:** any cell where the pool could bind is reported
with its pool size next to it, and the cross-language ranking at c=50 is labelled
"pool as configured per adapter", not "framework only". A uniform-pool re-run is
tracked as a separate task; until it exists, no claim about W3 ranking across
adapters is made without this table.

## 4. Recorded deviations, per adapter

| adapter | deviation | reason |
|---|---|---|
| python-django | up to 32 persistent connections; raw cursor instead of the ORM | Django's documented connection model; the ORM identity map would serve repeated reads without a round trip, which W3 must not allow |
| astro | SSR runtime is inside the measured path | it is a site framework, not a bare router; reported in its own category |
| nextjs | production build, `output: standalone` | dev server would misrepresent it; also its own category |
| vertx | `com.ongres.scram:client:2.1` + `:common:2.1` added | SCRAM is an optional dependency of `vertx-pg-client`; PostgreSQL 17 authenticates with SCRAM-SHA-256. scram 3.x does not work: the class moved package |
| spring-boot / javalin / vertx | JVM flags `-XX:+UseG1GC -XX:MaxRAMPercentage=75` only | measured untuned; one JDK and one driver shared across the trio so the framework layer is the only variable |
| laravel-php | 12.75.0, not 11.x | every 11.x release is blocked by 33 PKSA advisories |
| laravel-rust | framework pinned to a commit, no tagged release | pre-1.0 upstream |
| rocket | handler parses `&str` itself | its `Json<T>` guard answers malformed JSON with 400 + HTML |

## 5. What a reader must not conclude

- A ranking that crosses the pool boundary is not a pure framework ranking.
- Single-core numbers measure work per request; all-core numbers largely
  measure how many cores a runtime will use. They answer different questions.
- Absolute numbers from this host (x86-64 CPU (model redacted)) do not transfer. The
  ratios and the attribution method do.
