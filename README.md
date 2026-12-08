# backend-framework-benchmarks

> **Where does Laravel Rust actually stand among modern backend frameworks?**
> An independent, reproducible benchmark. Not affiliated with Laravel, the Rust
> Foundation, or any framework vendor.

**Watch:** [Full benchmark video (4:55)](https://www.youtube.com/watch?v=YtknMtpTw3Y) · [57-second Short](https://www.youtube.com/shorts/dMg3siA11Xo)

Status: **21 adapters, one measured pair, contract gate live.**
Every adapter directory (except `oha`, the shared load generator) is
contract-verified 17/17 with a complete `adapter.json`: 20 framework
implementations plus the measured `laravel-php-persistent` variant. Laravel
Rust and Laravel PHP have a complete twelve-cell measured pair with raw data
behind every number. Nothing on this page is published as a verdict before its
raw run passes the integrity checklist in
[`docs/methodology.md`](docs/methodology.md) §5.

---

## 1. Project Overview

A local-first, reproducibility-first benchmark suite that measures backend
frameworks across PHP, Rust, Go, Node.js, Java, Python and full-stack JavaScript
on identical hardware, identical workloads and identical load conditions.

The project answers four questions, in this order:

1. Does the "Laravel Rust is dramatically faster" claim survive independent
   measurement under a fair protocol?
2. Where exactly does the difference come from — runtime, HTTP stack, ORM,
   serialization, or configuration?
3. How much of it matters for a real API at a real concurrency level?
4. What does it cost to migrate a real endpoint from Laravel PHP to Laravel Rust?

A fifth question is tracked separately, because it cannot be answered by a
framework benchmark: **how much of a backend's performance is the database
engine rather than the framework?** That is
a separate track with its own
workloads, its own report, and no shared leaderboard.

## 2. Research Questions

| ID  | Question | Answered by |
|-----|----------|-------------|
| RQ1 | What is the base HTTP overhead of each framework at fixed concurrency? | Workload 1 |
| RQ2 | What does typed input validation + JSON serialization cost per framework? | Workload 2 |
| RQ3 | How does each framework behave once a database is in the path? | Workload 3 |
| RQ4 | At what concurrency does each one saturate, and how does latency degrade? | Workload 4 |
| RQ5 | What does a real multi-step endpoint cost end to end? | Workload 5 |
| RQ6 | What breaks when an existing Laravel PHP endpoint is ported to Laravel Rust? | Case Study |
| RQ7 | How much of an end-to-end result is the database engine? | Database track (Track A/C) |
| RQ8 | Does the engine choice change the framework ranking? | Database track (Track C) |

## 3. Frameworks Compared

Versions below are the ones **pinned in each adapter** and written to
`adapter.json`; they are read from the adapter, not from a memory of "latest".

### Rust

| Framework | Runtime | Pinned version | Notes |
|---|---|---|---|
| Laravel Rust | Rust 1.99.1 (`rust:1-bookworm`) | adapter 0.1.0, framework `dbacbfa` | Beta; no tagged release. Pinned to a commit, not a version. |
| Axum | Rust 1.98.1 | 0.8 | Harness-validation pair with Express |
| Rocket | Rust 1.99.1 | 0.5.4 | 0.6.0-rc.1 exists and is not used — a release candidate is not a baseline |
| Hyper | Rust 1.98.1 | 1.x (Cargo-resolved) | Control: low-level HTTP library under the Rust adapters, not a framework |

### PHP

| Framework | Runtime | Pinned version | Notes |
|---|---|---|---|
| Laravel (PHP) | PHP 8.2-fpm + nginx 1.22 | `laravel/framework` 12.75.0 | Every 11.x release is blocked by Composer's advisory policy (33 PKSA advisories). Why in `adapters/laravel-php/adapter.json`. |
| Laravel (PHP), persistent | same image, `DB_PERSISTENT=true` | — | A **measured configuration variant**, not a separate framework. See §8. |

### Go

| Framework | Runtime | Pinned version | Notes |
|---|---|---|---|
| Gin | Go 1.26 | v1.12.0 | |
| Fiber | Go 1.26 | v2.52.16 | fasthttp-based, not `net/http` |
| Echo | Go 1.26 | v4.16.6 | Requires Go ≥ 1.26, which sets the Go toolchain for the Go adapters |
| Go `net/http` (native) | Go 1.26 | — (standard library) | Floor reference, no framework |

### Node.js

| Framework | Runtime | Pinned version | Notes |
|---|---|---|---|
| Express | Node 22 | 5.3 | Baseline |
| Node `http` (native) | Node 22.19.0 | — | Floor reference, no framework |
| Fastify | Node 22 | 5.12.8 | Optimized competitor |
| Next.js Route Handlers | Node 22, production build | 16.5.0 | **Separate category.** Never ranked against standalone API frameworks. |
| Astro | Node 22, `@astrojs/node` standalone | `astro@^5`, `@astrojs/node@^9` | **Separate category.** Server-rendered site framework; the request path includes the SSR runtime. |

### Java

One runtime (OpenJDK 21, temurin) and one JDBC driver across all three, so the
only variable inside this group is the framework layer.

| Framework | Runtime | Pinned version | Concurrency model |
|---|---|---|---|
| Spring Boot | JDK 21, embedded Tomcat 10.1 | 3.4.1 | Blocking JDBC over HikariCP, 200 Tomcat threads |
| Javalin | JDK 21, embedded Jetty | 6.4.0 | Blocking JDBC over HikariCP, no Spring context |
| Vert.x | JDK 21 | 4.5.11 | Event loop + `vertx-pg-client`, non-blocking |

### Python

One runtime (CPython 3.12, glibc) and four worker processes in all three.

| Framework | Runtime | Pinned version | Driver / model |
|---|---|---|---|
| FastAPI | 3.12, uvicorn ×4, uvloop | 0.115.6 | `asyncpg` pool, ASGI |
| Django | 3.12, gunicorn gthread 4×8 | 5.2.6 | `psycopg` 3, `CONN_MAX_AGE=None`, raw cursor for W3 |
| Flask | 3.12, gunicorn gthread 4×8 | 3.1.0 | `psycopg` 3 + `psycopg_pool` |

Licenses: all MIT except Rocket (dual **MIT / Apache-2.0** — both `LICENSE-MIT`
and `LICENSE-APACHE` are present; the GitHub API returns `NOASSERTION` only
because SPDX is not parsed from a dual-license tree) and PGRust (AGPL-3.0,
pulled as an image, never vendored).

### Databases

| Track | Engine | Pinned version | Notes |
|---|---|---|---|
| Backend (Track B) | PostgreSQL | `postgres:17-alpine` | The version every backend cell was measured on. Not comparable to Track A/C numbers. |
| Database (Track A/C) | PostgreSQL | `postgres:18.6-alpine` | 18.6, not the newest 18.7, for version parity with PGRust's declared compatibility. |
| Database (Track A/C) | PGRust | `malisper/pgrust:v0.4-beta` | Experimental Rust reimplementation, AGPL-3.0, pre-production. |

## 4. Workloads

| ID | Name | Shape | What it isolates |
|---|---|---|---|
| W1 | minimal-http | `GET /w1/minimal` → fixed JSON | Framework + HTTP stack overhead |
| W2 | json-processing | `POST /w2/validate` → parse, validate, transform, serialize | Input + validation + serialization cost |
| W3 | database-api | `GET /w3/items/:id` → single-row lookup | DB driver, pool, ORM cost |
| W4 | concurrent-load | W1 and W3 replayed at escalating concurrency | Saturation point, error rate, tail latency |
| W5 | realistic-api | multi-step composite endpoint | Real-world relevance |

Every adapter implements the same four routes against
[`adapters/CONTRACT.md`](adapters/CONTRACT.md), including exact status codes and
byte-identical response bodies. Validation is implemented by hand in every
adapter — a framework's own validator would make the comparison a comparison of
validators. The contract's two non-obvious rules:

- object keys are emitted in **ascending byte order**, sorted by the serializer,
  not by source order;
- `checksum` is the sum of UTF-8 **byte** lengths, so Java cannot use
  `String.length()` (UTF-16 units) and JavaScript cannot use `.length()`.

W1 is not a verdict on a framework. It measures floor cost only.

Ten database workloads (point lookup, range, aggregation, join, insert, update,
transaction, concurrent connections, mixed OLTP, analytical) are defined as
exact SQL in [`workloads/db/engine/`](workloads/db/engine/). They are not measured yet.

## 5. Methodology

See [`docs/methodology.md`](docs/methodology.md). In summary: fixed hardware,
one execution environment, release/production builds, warm-up discarded,
minimum three measured repetitions per cell, median with coefficient of
variation reported, raw output stored per run, and no run admitted to a table
unless its metadata is complete.

Three rules do most of the work:

- **Dual-mode reporting is mandatory.** Every cell is measured `all-core` and
  `single-core` and reported in separate tables. The naive all-core ratio
  measures parallel machine width; the single-core ratio measures per-core work.
- **A run must prove its own conditions.** `scripts/run-cell.ps1` reads the
  container's real cpuset and aborts if the declared `cpuMode` disagrees with
  it. `scripts/build-tables.ps1` refuses to place a run without `cpuMode` into
  any table and lists it as excluded instead.
- **A configuration variant must be validated by counters, not by belief.** A
  variant that changes connection behaviour is accepted only if the server-side
  measurement moves: connections per request and statements per request, read
  from PostgreSQL's own logs. §8 of the methodology records the case where this
  rule caught a variant that was inert.

## 6. Environment

Headline: x86-64 CPU (model redacted)
(8 cores / 16 threads), RAM redacted, Windows 11, Docker Desktop on WSL2,
loopback networking inside a single Docker bridge network.

The host CPU generation is a hard constraint on the database track: PGRust
publishes `znver3`-tuned builds which that CPU cannot execute, so only the
generic x86-64 build is admissible and the runner refuses a mismatched variant.

The load generator runs on `2-7,10-15` — it avoids CPU 0, which is the
single-core target, and its SMT sibling 8.

## 7. How to Run

```bash
# 1. Build and start the backend adapters (PostgreSQL 17 included)
docker compose up -d --build

# 2. Verify one adapter against the contract — must be 17/17
sh scripts/verify-contract.sh http://localhost:18080   # axum
sh scripts/verify-contract.sh http://localhost:18083   # laravel-rust
sh scripts/verify-contract.sh http://localhost:18085   # gin
sh scripts/verify-contract.sh http://localhost:18095   # python-fastapi

# 3. Measure one cell. `-CpuMode` is required and checked.
pwsh scripts/run-cell.ps1 -Framework axum -BaseUrl http://axum:8080 `
    -Workload /w1/minimal -Concurrency 50 -Reps 5 -CpuMode all-core

# Single-core: pin the container first, then declare the mode
docker update --cpuset-cpus=0 bench-axum-1
pwsh scripts/run-cell.ps1 -Framework axum -BaseUrl http://axum:8080 `
    -Workload /w1/minimal -Concurrency 50 -Reps 5 -CpuMode single-core
docker update --cpuset-cpus=0-15 bench-axum-1   # restore

# 4. Measure a whole matrix from the target map
pwsh scripts/measure-phase1.ps1 -Frameworks @('axum','gin','python-fastapi') `
    -Workloads @('w1','w2','w3') -Mode both -Reps 5

# 5. Regenerate comparison tables from raw runs
pwsh scripts/build-tables.ps1
pwsh scripts/index-runs.ps1

# Database track is profile-gated and never starts with the backend benchmark
docker compose --profile dbtrack up -d
psql -h localhost -p 18100 -U bench -d bench -v ON_ERROR_STOP=1 -f workloads/db/engine/schema.sql
```

Adapter ports:

| Port | Adapter | Port | Adapter |
|---|---|---|---|
| 18080 | axum | 18090 | nextjs |
| 18081 | express | 18091 | laravel-php-persistent |
| 18082 | node-native | 18092 | spring-boot |
| 18083 | laravel-rust | 18093 | javalin |
| 18084 | laravel-php | 18094 | vertx |
| 18085 | gin | 18095 | python-fastapi |
| 18086 | fiber | 18096 | python-django |
| 18087 | echo | 18097 | python-flask |
| 18088 | fastify | 18098 | astro |
| 18089 | rocket | 18100 / 18101 | db18 / pgrust (dbtrack) |

## 8. Results

### The Laravel pair — twelve labelled cells

Same host, same database, same payloads, both CPU modes, c=50, 5 measured
repetitions after a 5 s warm-up. Median req/s.

| Workload | Laravel Rust all-core | Laravel PHP all-core | Laravel Rust single-core | Laravel PHP single-core |
|---|---|---|---|---|
| W1 minimal | 42,036.8 | 1,675.6 | 8,506.7 | 199.7 |
| W2 validate | 46,917.2 | 1,665.9 | 8,473.2 | 198.7 |
| W3 items/42 | 43,584.4 | 309.0 | 7,524.0 | 76.9 |

Ratios: W1 **25.1×** all-core and **42.6×** single-core; W2 **28.2×** / **42.6×**;
W3 **118.6×** / **98.2×**.

The W3 ratio is the one that had to be explained before it could be published.
It is not a framework property — it was **1.02 new PostgreSQL connections and
7.03 transactions per request** on the PHP side, measured from
`pg_stat_database` and the statement log, not asserted. `pgbench` running the
same statement on 50 existing connections reached 41,046 tps, which isolates the
cost to connection setup and per-request transaction machinery:

```
set search_path         -> 1 transaction
DEALLOCATE pdo_stmt_... -> part of it
SELECT ... WHERE id = $1
DEALLOCATE pdo_stmt_...
backend fork + SCRAM-SHA-256 handshake
```

With `'options' => [PDO::ATTR_PERSISTENT => true]` the PHP baseline moves to
**0.085 connections/req and 2.98 statements/req**, W3 **1,074.7 req/s all-core
(CV 1.58%)** and **158.7 single-core (CV 2.07%)**. The headline falls from
118.6× to **37.0×** all-core and from 98.2× to **43.6×** single-core. The
variant is a separate adapter (`laravel-php-persistent`, :18091) so the baseline
number stays intact and both are reported.

Full report: [`reports/2026-12-04-laravel-pair.md`](reports/2026-12-04-laravel-pair.md).

### The harness pair — provisional

| Cell | Frameworks | Mode | Median |
|---|---|---|---|
| W1 minimal | axum / node-native / express | all-core, c=50 | 87,276 / 8,850 / 3,864 req/s |
| W1 minimal | axum / node-native / express | single-core, c=50 | 16,986 / 9,198 / 3,792 req/s |
| W2 validate | axum / node-native / express | all-core, c=50 | 99,016 / 7,409 / 3,980 req/s |
| W3 items/42 | axum / node-native / express | all-core, c=50 | 14,076 / 4,402 / 2,540 req/s |

The one result worth reading twice: the naive all-core W1 comparison gives a
**22.6×** gap between Axum and Express, and the same comparison on **one core
each** gives **4.5×**. The first number mostly measures how many cores a runtime
will use; the second measures per-core work.

**These cells are not in `results/processed/tables.md` and that is deliberate.**
Their 12 run directories predate the recorder writing `cpuMode`, so their
metadata cannot prove which cells were single-core. `scripts/build-tables.ps1`
lists all 12 under "Excluded runs" with that reason. They are reported as
provisional until re-run by the fixed recorder.

Reports: [`reports/2026-12-03-w1-minimal-http.md`](reports/2026-12-03-w1-minimal-http.md),
[`reports/2026-12-03-w2-w3.md`](reports/2026-12-03-w2-w3.md).

### On the "18×" claim

The claim has a primary source and this project quotes it exactly:
`laravel.com/blog/laravel-rust-benchmark`, published 2026-12-01. Laravel Rust
1,774 successful req/s vs Laravel PHP 97 in each framework's *best* 10-second
zero-failure window on a 20-minute ramp — 1,774 / 97 = 18.3. It is a ratio
between two different operating points on two different curves, measured once
each (raw evidence: `results/diagnostics/2026-12-04-connection-exhaustion.md`).
This project does not restate it as "Laravel Rust is 18× faster", and does not
treat its own numbers as a refutation of that experiment.

## 9. Raw Data

`results/raw/<run-id>/` — one directory per run, never overwritten, never
replaced by processed output. Each contains `meta.json`, one `rep*.json` per
repetition, and `summary.json`. A run with an incomplete metadata set is indexed
as incomplete rather than deleted.

`results/processed/` is regenerated by `scripts/build-tables.ps1` and
`scripts/index-runs.ps1`; it is derived, never authoritative. If a run is
missing from a table, it is listed in that file's "Excluded runs" section with
the reason.

`results/diagnostics/` holds the probes that produced the W3 attribution — the
pgbench scripts, the PHP timing probe, and a README explaining what each proved.

Documentation that ships next to the data:

- [`docs/fairness-audit.md`](docs/fairness-audit.md) — what is held constant and
  what is not (the pool ceiling is the honest variable).
- [`docs/adapters-overview.md`](docs/adapters-overview.md) — one row per adapter:
  runtime, driver, pool, worker model, port.
- [`docs/integrity-checklist.md`](docs/integrity-checklist.md) — every evidence
  rule with the place that enforces it.
- [`docs/db-runbook.md`](docs/db-runbook.md) — exact commands for the database
  track, gate by gate.

## 10. Limitations

- Single host, single CPU generation. Absolute numbers do not
  transfer to other hardware; ratios may.
- Loopback traffic only. Real networks add latency and packet behaviour this
  suite does not model.
- Load generator and server share a host. Core pinning reduces but does not
  eliminate contention; the harness itself has a measured ceiling (oha consumed
  4.8 of 8 physical cores at 87k req/s).
- Laravel Rust is pre-1.0 and its hot paths are still changing upstream; any
  result is a snapshot of commit `dbacbfa`, not a property of the project.
- PGRust is explicitly pre-production (its own README targets Q1 2027). No
  result of this project is a production recommendation for it.
- The database track runs on PostgreSQL 18.6 while the backend track's existing
  cells run on 17.x. They are reported separately and never compared.
- Pool arithmetic is not uniform across the whole set: `python-django` keeps one
  persistent connection per thread (up to 32), every other pool caps at 16. This
  is Django's documented persistence model, and it is stated next to every
  Django number rather than normalized away.
- SSR frameworks (Next.js, Astro) include a server-rendering runtime in the
  request path. They are reported in their own category, never inside the direct
  API-framework ranking.

## 11. Known Issues

Recorded because each one already produced a wrong intermediate result:

1. **Two image tags, one container.** `docker build -t bench/X` and
   `docker compose build X` write different tags unless the service declares
   `image:`. A container then restarts the old image while the new one sits
   unused. This made three Laravel Rust contract runs report 16/17 against a
   13-minute-old binary. Every service now declares `image:` explicitly.
2. **Runs without `cpuMode`.** The first 12 raw runs cannot prove their CPU
   mode. The recorder now reads the live cpuset and refuses a mismatch; the
   affected cells are re-run rather than reinterpreted.
3. **Echo needs Go ≥ 1.26.** `echo v4.16.6` refuses to build on Go 1.25. The Go
   toolchain is pinned to `golang:1.26-bookworm` for all three Go adapters so
   the runtime stays constant across them.
4. **Laravel 11 is unavailable to Composer.** Every 11.x release is blocked by
   advisory policy. The PHP baseline is Laravel 12.75.0; the reasoning is in the
   adapter's `adapter.json`, not in a commit message.
5. **`persistent` in Laravel 12 is not a top-level database key.** The first
   persistent variant was inert — 205 sessions for 200 requests, identical to
   baseline — because `PostgresConnector` merges only `$config['options']`. The
   invalid attempt is kept in `docs/methodology.md` §8 and in the variant's
   `adapter.json`. The corrected form is `'options' => [PDO::ATTR_PERSISTENT => true]`.
6. **One failing target cancels parallel siblings.** A single
   `docker compose build` of seven targets exited 1 on Astro and tore down the
   three in-flight Java builds with it. Builds are now issued per group.
7. **Astro endpoint imports were one level too deep.** `Could not resolve
   "../../lib/json" from "src/pages/healthz.ts"`. Four files had an extra `../`;
   fixed, and the failure is recorded in
   [`docs/adapters-java-python-astro.md`](docs/adapters-java-python-astro.md) §5.
8. **Idle connection pools exhausted PostgreSQL.** With nineteen adapters up,
   the sum of their idle pools exceeded `max_connections` (default 100), so
   late W3 cells were starved: rocket measured 5 req/s with 100% errors, echo
   485 req/s, fastify 360 req/s, while W1/W2 stayed normal. With the other
   adapters stopped, rocket W3 measured 12,874.8 req/s at CV 2.33%. Database
   workloads are now measured with exactly one adapter running
   ([`docs/methodology.md`](docs/methodology.md) §9, evidence in
   `results/diagnostics/2026-12-04-connection-exhaustion.md`).

## 12. Contributing

A new adapter must satisfy [`adapters/CONTRACT.md`](adapters/CONTRACT.md) and
pass `scripts/verify-contract.sh` (17/17) before it may enter a measured run. An
adapter that cannot pass is not "close enough" — the failing assertion is the
finding. Details in [`CONTRIBUTING.md`](CONTRIBUTING.md).

## 13. License

Code: MIT. Benchmark data: CC BY 4.0. Third-party attribution in `NOTICE`.
Rocket is dual MIT/Apache-2.0. PGRust is AGPL-3.0 and is pulled as a container
image, never vendored into this repository.

---

### Principles

Accuracy over hype. Reproducibility over impressive numbers.
Engineering evidence over marketing.
