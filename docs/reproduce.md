# Reproducing this benchmark

Everything below is what this project actually ran, in the order it ran. Where a
step has a trap, the trap is named — every one of them produced a wrong
intermediate result at least once.

## 0. What you need

| item | why |
|---|---|
| Windows 11 + Docker Desktop (WSL2 backend) | the recorded environment |
| WSL2 Ubuntu distro | runs `scripts/verify-contract.sh` (bash) |
| PowerShell 5.1 or 7 | runs `scripts/*.ps1` |
| 60 GB free on the drive holding the Docker data disk | 18 adapter images plus build cache |
| 8+ threads | single-core mode pins to CPU 0, so the host must have more than one |

Check the data disk drive before anything else. A full data disk makes ext4 go
read-only inside the VM, and the symptom appears as a container error
(`Read-only file system` on a package manager cache), not as a disk-space
message:

```powershell
Get-PSDrive | ForEach-Object { "{0}: {1:N1} GB free" -f $_.Name, ($_.Free/1GB) }
docker system df
docker builder prune -f --keep-storage 20GB   # reclaim build cache when tight
```

## 1. Bring up the stack

```bash
docker compose build
docker compose up -d
```

Every service declares an explicit `image: bench/<name>:latest`. This is not
cosmetic: without it `docker build -t bench/x` and `docker compose build x`
write different tags and a container can keep running an old image while the
new one sits unused. That mistake produced three false 16/17 contract runs here.

The backend database is `bench-db-1` (`postgres:17-alpine`). The database track
is a separate compose profile and never starts with the backend benchmark:

```bash
docker compose --profile dbtrack up -d     # db18 (:18100), pgrust (:18101)
```

## 2. Seed the database

```bash
psql -h localhost -p 5432 -U bench -d bench -v ON_ERROR_STOP=1 \
     -f workloads/db/engine/schema.sql
```

Row `id = 42` must exist — the W3 contract asserts its exact body. Verify the
fixture before measuring anything:

```bash
psql -h localhost -p 5432 -U bench -d bench -c "select id,name,email from items where id=42"
```

## 3. Verify the contract (17/17)

The gate is bash:

```bash
wsl -d Ubuntu -e bash -lc "cd /mnt/e/backend-framework-benchmarks && \
  sh scripts/verify-contract.sh http://localhost:18080"
```

Ports: axum 18080, express 18081, node-native 18082, laravel-rust 18083,
laravel-php 18084, gin 18085, fiber 18086, echo 18087, fastify 18088,
rocket 18089, nextjs 18090, laravel-php-persistent 18091, spring-boot 18092,
javalin 18093, vertx 18094, python-fastapi 18095, python-django 18096,
python-flask 18097, astro 18098.

A failing assertion is a finding, not an obstacle. Two examples that are
structural rather than bugs:

- **Rocket** answers malformed JSON with `400` and an HTML body through its
  `Json<T>` guard. The adapter takes `&str` and parses with `serde_json` so the
  contract's `422` is reachable.
- **Vert.x** needs `com.ongres.scram:client:2.1` and `:common:2.1`. SCRAM is an
  *optional* dependency of `vertx-pg-client`, and PostgreSQL 17 authenticates
  with SCRAM-SHA-256 by default, so without them the handshake throws
  `NoClassDefFoundError: com/ongres/scram/common/stringprep/StringPreparation`
  and every query returns a bare 500. Adding scram 3.x does **not** fix it: 3.x
  moved that class to `com.ongres.scram.common.StringPreparation`, so the jar
  contains a class that the old name cannot reach and the error is identical.

## 4. Measure one cell

```powershell
pwsh scripts/run-cell.ps1 -Framework axum -BaseUrl http://axum:8080 `
    -Workload /w1/minimal -Concurrency 50 -Reps 5 -CpuMode all-core
```

`-CpuMode` is required. The recorder reads the container's real cpuset and
aborts on a mismatch, and writes `cpuMode`, `cpuSet` and `loadCpuset` into
`meta.json`. A run without those fields is excluded from every table.

Single-core, in full — the pin must be applied before the run and restored
after:

```powershell
docker update --cpuset-cpus=0 bench-axum-1
pwsh scripts/run-cell.ps1 -Framework axum -BaseUrl http://axum:8080 `
    -Workload /w1/minimal -Concurrency 50 -Reps 5 -CpuMode single-core
docker update --cpuset-cpus=0-15 bench-axum-1
```

The load generator avoids CPU 0 (the single-core target) and its SMT sibling 8,
i.e. it runs on `2-7,10-15`. On a host with a different topology, derive the
sibling pair from `Get-CimInstance Win32_Processor` or the coreinfo map rather
than copying those numbers.

## 5. Measure a matrix

```powershell
& .\scripts\measure-phase1.ps1 -Frameworks @('axum','python-fastapi','spring-boot') `
    -Workloads @('w1','w2','w3') -Mode both -Reps 5
```

`&` invocation, not `-File`: PowerShell passes an array argument to `-File` as
one string.

## 6. Regenerate derived data

```powershell
pwsh scripts/build-tables.ps1
pwsh scripts/index-runs.ps1
```

`build-tables.ps1` refuses to place a run without `cpuMode` into a table; it
lists it under "Excluded runs" with the reason. `index-runs.ps1` writes
`results/RUNS.md` and `results/RUNS.json` and resolves citations.

## 7. Validate a configuration variant before believing it

A variant that claims to change connection behaviour must move a **server-side
counter**. The procedure that caught an inert variant here:

```powershell
# connections and transactions attributable to the workload
psql -h localhost -p 5432 -U bench -d bench -c \
  "select numbackends, xact_commit from pg_stat_database where datname='bench'"
```

Measure before and after 200 requests and divide the delta by 200. Baseline
Laravel PHP measured **1.02 connections and 7.03 transactions per request**;
the corrected persistent variant measured **0.085 and 2.98**. The first
persistent attempt measured 1.025 — identical to baseline — because Laravel 12's
`PostgresConnector` merges only `$config['options']`, so a top-level
`'persistent' => true` does nothing. That negative result is kept in
`docs/methodology.md` §8 and in the variant's `adapter.json`.

To read the statement log for a specific database:

```sql
ALTER DATABASE bench SET log_statement = 'all';
-- run the workload, then:
ALTER DATABASE bench RESET log_statement;
```

Reset in the same session you set it; leaving it on changes the measured path.

## 8. Database track

Tracks are separate and never merged:

| track | engines | purpose |
|---|---|---|
| A | PostgreSQL 18.6 vs PGRust v0.4-beta | engine only, no framework |
| B | backends on fixed PostgreSQL 17 | framework cost with a DB in the path |
| C | Laravel Rust / Axum / Gin × {PostgreSQL 18.6, PGRust} | interaction |

PGRust publishes `znver3`-tuned builds. This host CPU (x86-64, model redacted) is of an older generation, which
cannot execute them; only the generic x86-64 build is admissible and the runner
refuses a mismatched variant. Verify the engine answers before any workload:

```bash
psql -h localhost -p 18101 -U bench -d bench -c "select version()"
```

PGRust is pre-production by its own documentation (production readiness is
targeted for Q1 2027). No number from Track A or C is a recommendation to run
it with real data.

## 9. Common traps, each already hit once

1. **Two image tags, one container** — always declare `image:`.
2. **Runs without `cpuMode`** — the first 12 raw runs cannot prove their mode
   and are excluded, not reinterpreted.
3. **One failing build target cancels its parallel siblings** — a single
   `docker compose build` over seven targets exited on Astro and tore down three
   in-flight Java builds. Build per group.
4. **`npm`/`pip`/`mvn` caches live inside the Docker VM** — freeing space on the
   Windows drive does not free it inside. Use `docker system df`.
5. **PowerShell 5.1 reads a BOM-less `.ps1` as ANSI** — em dashes become `�?"`.
   Save every script as UTF-8 **with BOM**.
6. **`wsl -e bash -lc` mangles nested quoting** — put multi-step shell in a
   script file rather than inlining it.

## 10. What a finished run looks like

```
results/raw/20261204T110115Z-laravel-php-w3-items-42-c50/
├── meta.json      # framework, workload, c, reps, cpuMode, cpuSet, loadCpuset, image, timestamps
├── rep1.json      # raw oha JSON
├── rep2.json
├── rep3.json
└── summary.json   # medianRps, meanRps, minRps, maxRps, cvPercent, stability,
                   # medianP50ms, medianP95ms, medianP99ms, maxErrorsPct
```

If `summary.json` reports `stability: unstable` (CV above the gate), the cell is
reported as provisional or re-run. It is never silently averaged into a
comparison.
