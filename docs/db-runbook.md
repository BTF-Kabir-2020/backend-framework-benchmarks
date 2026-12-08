# Database track runbook

Exact commands for Track A. Run nothing here while a backend measurement is in
flight: the two tracks must not share the machine.

## 0. Prerequisites

```powershell
# images (once)
docker pull postgres:18.6-alpine
docker pull malisper/pgrust:v0.4-beta
# runner image
docker compose build dbrunner
```

## 1. Start the engines (G5)

```powershell
docker compose --profile dbtrack up -d db18 pgrust
docker compose --profile dbtrack ps
```

PGRust is `malisper/pgrust:v0.4-beta` with the startup flags recorded in
`docker-compose.yml` (`io_method=sync`, `max_stack_depth=60000`, plus the
documented `ulimit`/`RUST_MIN_STACK` environment). The tuned `znver3` build is
not admissible on this host.

**The stack limit is bytes in Docker.** The quickstart says `ulimit -s 65520`,
which is kilobytes in bash (about 64 MB). Docker ulimits are bytes, so the
compose value is `67092480` (65520 x 1024). Passing `65520` directly gives a
64 KB stack; `initdb` then clamps `max_stack_depth` to its 100 KB minimum and
the server dies inside the bootstrap script with
`failed to initialize max_stack_depth to Int(100)`. Stock PostgreSQL fails the
same way, which proves it is the unit and not PGRust.

```powershell
# G5: PGRust answers
docker run --rm --network bench_default -e PGPASSWORD=bench postgres:18.6-alpine `
  psql -h pgrust -p 5432 -U bench -d bench -c "select version()"
```

If this fails, the exact error is the outcome; the track stops here.

## 2. Load the dataset and capture checksums (G3/G4)

```powershell
& .\scripts\db-load.ps1 -Engine db18
& .\scripts\db-load.ps1 -Engine pgrust
```

Compare `results/db/dataset-db18.txt` with `results/db/dataset-pgrust.txt`.
A mismatch stops the track: the engines did not receive identical data.

Gate G4 additionally requires PostgreSQL 18.6 to reproduce the checksum on a
second, independent load (drop the volume, load again, compare).

## 3. Measure Track A (DB-13 .. DB-17)

Workload ids, exactly as registered in the runner:

| id | shape |
|---|---|
| `db-01-point-lookup` | single-row primary-key read |
| `db-02-range-query` | range scan + order + limit |
| `db-03-aggregation` | group by with count/sum/avg |
| `db-04-join` | three-table inner join |
| `db-05-insert` | single-row insert |
| `db-06-update` | single-row update |
| `db-07-transaction` | multi-statement transaction |
| `db-08-concurrent-connections` | connection ramp 1/8/32/64/128/256 |
| `db-09-mixed-oltp` | fixed 80/20 read/write |
| `db-10-analytical` | analytical scan, row tables only |

```powershell
# read shapes, both CPU modes, warm
foreach ($w in @('db-01-point-lookup','db-02-range-query','db-03-aggregation','db-04-join')) {
  foreach ($e in @('db18','pgrust')) {
    & .\scripts\db-run.ps1 -Engine $e -Workload $w -Concurrency 8 -Duration 10 -Warmup 3 -Reps 3 -CpuMode all-core
  }
}
```

For an engine build with a published minimum microarchitecture, pass it
explicitly; the runner refuses to start when the host lacks a feature:

```powershell
& .\scripts\db-run.ps1 -Engine pgrust -Workload db-01-point-lookup `
    -Concurrency 8 -Duration 10 -Warmup 3 -Reps 3 -CpuMode all-core -RequireISA 'avx2'
```

Cold-cache cells are separate runs: restart the engine container between the
warm-up and the measurement is not allowed, so a cold cell is a fresh container
with no warm-up (`-Warmup 0`). It is reported as its own cell, never averaged
with warm.

Write shapes need correctness verification after every run (DB-25): compare
row counts and a content checksum against the expected state.

```powershell
# concurrency ramp (DB-15)
foreach ($c in @(1,8,32,64,128,256)) {
  foreach ($e in @('db18','pgrust')) {
    & .\scripts\db-run.ps1 -Engine $e -Workload db-08-concurrent-connections -Concurrency $c -Duration 10 -Warmup 3 -Reps 3 -CpuMode all-core
  }
}
```

## 4. Record per run (DB-23)

`scripts/db-run.ps1` writes `meta.json` with engine, container, network, runner
image, workload, concurrency, `cpuMode`, `cpuSet`, prepared statements, and the
engine identity from `-emit-meta`. The report additionally records
`synchronous_commit`, `fsync`, `full_page_writes`, isolation level, autovacuum
and pool size, read from each engine, never assumed.

```sql
show synchronous_commit; show fsync; show full_page_writes;
show default_transaction_isolation; show autovacuum;
```

## 5. Report (DB-18)

`reports/db/postgresql-vs-pgrust.md`: per workload, per cache state, per CPU
mode. No aggregate score. No production recommendation for PGRust anywhere:
it is experimental by its own README.
