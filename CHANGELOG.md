# Changelog

All dates are the date of the work, not of publication. Entries describe what
changed **and what evidence exists**, because a changelog entry claiming a
number without a run directory is the same defect as a report doing it.

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); the
project does not yet have versioned releases (`## [Unreleased]` is the only
section).

## [Unreleased]

### Added — 2026-12-04 (later)

- **42 cells for the seven new adapters** (spring-boot, javalin, vertx,
  python-fastapi, python-django, python-flask, astro): W1/W2/W3, both CPU
  modes, c=50, 5 reps. Tables rebuilt; all seven appear as classified groups.
- **Harness pair re-measured at 5 reps** on the final images (axum,
  node-native, express): W1 both modes, W2/W3 single-core.
- **docs/fairness-audit.md** (P2-08): what is held constant, the runtime
  models, and the one variable that is not uniform - the connection pool
  ceiling (16 vs 64 vs library default), with the rule that no cross-adapter
  W3 ranking is claimed without it.
- **docs/adapters-overview.md** (P2-07): one row per adapter - version,
  runtime, driver/pool, worker model, port.
- **docs/integrity-checklist.md** (X-01..X-11): each rule with its
  enforcement point, plus measured image sizes.
- **CI** (.github/workflows/ci.yml): contract tests and lint only. It
  validates compose, adapter.json completeness, script parsing (UTF-8 BOM for
  PowerShell), tracked-secret hygiene, and runs the 17-assertion contract on
  the harness pair against a seeded PostgreSQL.
- **adapters/laravel-php/README.md**: why 12.75.0, the manual validation,
  the php-fpm pool, and the connection-cost finding.
- **Local git history**: git init plus two commits; nothing pushed.

### Added - 2026-12-04 (evening)

- **Isolated W3 re-measurement.** All 40 W3 cells re-run with exactly one
  adapter up; the concurrency ladder for Laravel PHP re-run the same way
  (c=1 46.3, c=5 162.0, c=10 226.1, c=25 258.3 req/s).
- **`reports/2026-12-04-cross-language.md`** - 19 adapters, W1/W2/W3, both CPU
  modes, pool ceiling beside every W3 number, unstable cells labelled.
- **Media rendered from the deck**: 14 slide PNGs, `benchmark-poster.png` and
  `benchmark-slideshow.mp4` (307 KB) via headless Chrome and ffmpeg.

### Fixed

- **Late W3 cells were invalidated by connection exhaustion.** PostgreSQL's
  default `max_connections` is 100, and the sum of every adapter's idle pool
  exceeds it. W3 throughput collapsed for adapters measured late (rocket:
  5 req/s with 100% errors) while W1/W2 were unaffected. Control: with all other
  adapters stopped (7 connections), the same rocket cell measured 12,874.8
  req/s at CV 2.33%. Every W3 cell is re-measured in isolation by
  `scripts/remeasure-w3-isolated.ps1`; superseded runs are excluded with the
  reason, never deleted. Evidence:
  `results/diagnostics/2026-12-04-connection-exhaustion.md` and
  `docs/methodology.md` §9.
- **rocket had no `adapter.json`.** The adapter was contract-verified 17/17 but
  the measurement script reads `adapter.json` for the framework version, so a
  rocket cell would have aborted. Written from the source and Dockerfile:
  Rocket 0.5.4, sqlx 0.9.1 pool at 64, manual `&str` parsing because the
  `Json<T>` guard answers malformed JSON with 400 + HTML.
- **Superseded runs are counted once.** `build-tables.ps1` now keeps a map of
  run IDs superseded by a re-measurement (or by a corrected configuration) and
  lists them under "Excluded runs" with the reason. Nothing is deleted; the raw
  directories stay.
- **Adapter identities aligned with the port map.** The Java directories were
  named `java-*` while measure-phase1.ps1 and docker-compose.yml used
  `spring-boot`/`javalin`/`vertx`; the first matrix run died on a missing
  adapter.json. Directories renamed, compose build paths updated.
- **Python adapter.json framework fields** renamed from `fastapi`/
  `django`/`flask` to match their directory and target keys.
- **Astro version resolved from the image**, not left as a range: 5.18.2 with
  @astrojs/node 9.5.5.
- **Vert.x SCRAM dependency**: vertx-pg-client treats SCRAM as optional and
  PostgreSQL 17 authenticates with SCRAM-SHA-256, so every query failed as a
  bare 500. The working pin is com.ongres.scram:client:2.1 +
  :common:2.1; 3.x moves the class package and does not fix it.

### Added — 2026-12-04

- **Java adapters (3).** `spring-boot` 3.4.1 (embedded Tomcat + HikariCP),
  `javalin` 6.4.0 (Jetty + HikariCP), `vertx` 4.5.11 (event loop +
  `vertx-pg-client`). One JDK (21, temurin) and one JDBC driver across all
  three, so the only variable inside the group is the framework layer.
  Ports 18092–18094.
- **Python adapters (3).** `python-fastapi` 0.115.6 (uvicorn ×4, uvloop,
  `asyncpg`), `python-django` 5.2.6 (gunicorn gthread 4×8, `psycopg` 3,
  `CONN_MAX_AGE=None`), `python-flask` 3.1.0 (gunicorn gthread 4×8,
  `psycopg_pool`). Four worker processes in all three; the differing variable is
  ASGI vs WSGI and the pool shape, not the worker count. Ports 18095–18097.
  **All three pass the 17-assertion contract.**
- **`astro`** 5.x with `@astrojs/node` in `standalone` mode, endpoints under
  `src/pages/**`. Labelled a *server-rendered site framework*, never ranked
  inside the direct API-framework table. Port 18098.
- **`docs/adapters-java-python-astro.md`** — the fairness sheet for the seven
  new adapters: what is held constant, where the group is deliberately not
  uniform (Django keeps up to 32 persistent connections; every other pool caps
  at 16), and the per-adapter deviations from the bare contract.
- **`CONTRIBUTING.md`** — the adapter gate, the `adapter.json` schema, the
  evidence rules, the PR checklist.
- **`docs/reproduce.md`** — step-by-step reproduction including the cpuset
  procedure and the database track.
- **`README.md` rewritten** to 14 sections against current facts: 18 adapters,
  the measured Laravel pair, the corrected W3 ratio, the Astro/Java/Python
  groups, and the port map.
- **`LICENSE` (MIT) and `NOTICE`** — code is MIT, benchmark data is CC BY 4.0,
  third-party attributions listed.

### Fixed — 2026-12-04

- **Astro build failure, root-caused from the log, not guessed.**
  `Could not resolve "../../lib/json" from "src/pages/healthz.ts"`. Four
  endpoint files carried one `../` too many. Corrected:
  `src/pages/healthz.ts` → `../lib/json`,
  `src/pages/w1/minimal.ts` and `src/pages/w2/validate.ts` → `../../lib/json`,
  `src/pages/w3/items/[id].ts` keeps `../../../lib/json`.
- **One failing target cancelling parallel siblings.** A single
  `docker compose build` over seven targets exited 1 on Astro and tore down the
  three in-flight Java builds with it (`rpc error: code = Unavailable ...
  EOF`). Builds are now issued per group.
- **Build cache reclaimed.** `docker builder prune` plus
  `docker container prune -f` took the host from 1.7 GB free to 12.9 GB, which
  is what a container `Read-only file system` error on `/root/.m2` turned out to
  be: the WSL2 data disk ran out of room and its ext4 went read-only.

### Changed — 2026-12-04

- **README W3 ratio corrected after the persistent variant was measured.**
  Laravel PHP W3 moved from 406.7 to 1,303.3 req/s all-core (CV 1.58%) with
  `'options' => [PDO::ATTR_PERSISTENT => true]`. The W3 headline ratio falls
  from 118.6× to 37.0× all-core and from 98.2× to 43.6× single-core. The
  baseline adapter is untouched, so both numbers remain visible.
- **Task ledger reconciled with reality.** Several rows were marked blocked whose
  work was already done, and several done rows were still open. Counted at the time: 55 done, 69 open, 11 in progress, 1 blocked, 5 awaiting an operator
  decision.

### Added — 2026-12-03

- **Laravel pair, twelve labelled cells.** Both CPU modes, c=50, 5 measured
  repetitions after a 5 s warm-up:
  Laravel Rust W1 42,036.8 / 8,506.7, W2 46,917.2 / 8,473.2, W3 48,254.2 /
  8,374.2 (all-core / single-core); Laravel PHP W1 1,675.6 / 199.7, W2 1,665.9 /
  198.7, W3 406.7 / 85.3. Report:
  [`reports/2026-12-04-laravel-pair.md`](reports/2026-12-04-laravel-pair.md).
- **W3 cost attributed by measurement.** Laravel PHP costs **1.02 PostgreSQL
  connections and 7.03 transactions per request**, measured from
  `pg_stat_database` and the statement log: `set search_path`,
  `DEALLOCATE pdo_stmt_00000001`, the `SELECT`, `DEALLOCATE
  pdo_stmt_00000002`, plus a backend fork and a SCRAM-SHA-256 handshake.
  `pgbench` on 50 existing connections reached 41,046 tps on the same
  statement and 100,311 on `SELECT 1`, which isolates the cost to connection
  setup rather than query execution.
- **Probes kept as first-class artifacts** in `results/diagnostics/` with a
  README naming what each proved.
- **`docs/methodology.md` §8** — "Validating a configuration variant": the
  counter-delta rule, and the recorded *failure* (a `persistent` variant that
  measured identical to baseline because Laravel 12 ignores the top-level key).
- **W3 concurrency ladder re-run on the final image.** c=1 53.0, c=5 226.9,
  c=10 332.6, c=25 376.1, c=50 365.9 req/s — saturation, not per-request
  slowness.

### Added — 2026-12-03 (earlier)

- **Contract v1** (`adapters/CONTRACT.md`) and **`scripts/verify-contract.sh`**
  with 17 assertions.
- **Go trio** (gin v1.12.0, fiber v2.52.16, echo v4.16.6) — all 17/17. Echo
  refuses Go < 1.26, so all three build on `golang:1.26-bookworm` and `go.mod`
  declares `go 1.26`.
- **`fastify` 5.12.8** and **`rocket` 0.5.4** — 17/17. Rocket's `Json<T>` guard
  answers malformed JSON with 400 + HTML, so the handler parses `&str` itself.
- **`reports/2026-12-04-contract-sweep.md`** — 11 adapters, 7 real failures and
  their fixes.
- **`scripts/run-cell.ps1`** gained `-CpuMode`, `-LoadCpuset`, live cpuset
  read-back and a mode/cpuset mismatch abort.
- **`scripts/build-tables.ps1`** and **`scripts/index-runs.ps1`** — derived
  outputs that refuse unlabelled runs instead of guessing.

### Added — 2026-12-02 and earlier

- Phase 0 research: host spec, toolchain floor, risk register, and the trace of
  the "18×" claim to `laravel.com/blog/laravel-rust-benchmark` (Sam Rose,
  2026-12-01): 1,774 / 97 in each framework's best 10-second zero-failure
  window on a 20-minute ramp. (see diagnostics).
- Database track design: three independent tracks
  (A database-only, B backends on fixed PostgreSQL, C selected backend ×
  engine pairs), ten workloads as exact SQL in `workloads/db/engine/`,
  checksum queries, and gates G1–G5.
- `postgres:18.6-alpine` for Track A/C and `postgres:17-alpine` for Track B;
  PGRust v0.4-beta behind the `dbtrack` profile, generic x86-64 build only
  (this host CPU generation is older; `znver3` builds cannot execute).

### Known limitations carried forward

- The first 12 raw runs predate the recorder writing `cpuMode`; they are indexed
  as excluded, not reinterpreted, and the affected cells are re-run.
- `python-django` keeps one persistent connection per thread (up to 32) while
  every other pool caps at 16. This is Django's documented model, not a tuning
  choice, and it must be stated next to every Django number.
- No database-track measurement has been performed yet.
