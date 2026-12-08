# Track A: PostgreSQL 18.6 vs PGRust v0.4-beta

Engine against engine, no framework. This is the report named `DB-18` in the
plan; it is filled from `results/raw-db/` only, and a section is written only
after its cells exist.

**Status: read shapes measured. Write, mixed-OLTP, analytical, cold-cache and
concurrency-ramp cells are still being measured and are marked pending.**

## Conditions

| item | value |
|---|---|
| PostgreSQL | `postgres:18.6-alpine` |
| PGRust | `malisper/pgrust:v0.4-beta`, generic `linux-x86_64` build (`select version()` → `PostgreSQL 18.6 (pgrust 0.4-beta, build 20911cc)`) |
| host | x86-64 CPU (model redacted), 8C/16T |
| client | one binary, `bench/dbrunner` (Go, pgx, CGO off), prepared statements on |
| dataset | identical on both engines: 4,110,000 rows; content checksums match exactly (`docs/db-runbook.md`) |
| durability | PostgreSQL defaults on both, recorded per run: `synchronous_commit=on`, `fsync=on`, `full_page_writes=on`, `read committed` |
| concurrency | 8 clients, 10 s per rep, 3 reps, 3 s warm-up discarded |
| CPU modes | `all-core` and `single-core` measured separately, never averaged. In single-core mode the engine owns CPU 0 and the client is pinned to `2-7,10-15` |
| PGRust startup flags | `io_method=sync`, `max_stack_depth=60000`, `RUST_MIN_STACK=33554432`, stack ulimit 64 MB. These are its documented startup, recorded in `meta.json` |

PGRust is **pre-production**: its own README targets production readiness in
Q1 2027. Nothing in this report is a production recommendation for PGRust.

## Read shapes (measured)

ops/s, median of 3 repetitions. Ratio is PGRust ÷ PostgreSQL on the same CPU mode.

| workload | PG all-core | PG single-core | PGRust all-core | PGRust single-core | ratio all-core | ratio single-core |
|---|---:|---:|---:|---:|---:|---:|
| db-01 point lookup | 20,150.0 | 8,337.7 | 27,232.3 | 13,047.6 | 1.35x | 1.56x |
| db-02 range query | 22,667.4 | 8,361.9 | 27,268.3 | 13,696.3 | 1.20x | 1.64x |
| db-03 aggregation | 37.5 | 4.0 | 188.3 | 18.5 | 5.02x | 4.63x |
| db-04 join | 12,712.1 | 3,846.5 | 16,242.0 | 4,471.1 | 1.28x | 1.16x |

All sixteen cells are stable (CV below 5%; the largest is 3.55%).

What it shows, and what it does not:

- On these four shapes PGRust is faster on every one, and the gap is largest on
  the aggregation, which matches its documented design (a vectorized,
  JIT-compiled executor).
- The point-lookup gap is the smallest kind of surprise: even a primary-key
  probe goes through the same client and wire, so the difference is the
  engine's per-statement cost, not the query plan.
- One host, one build, three repetitions. The ratios are the transferable part;
  the absolute numbers are not.
- This does **not** say PGRust is ready for production, and it does not
  generalize past these shapes.

## Write shapes (measured)

c=8, 3 reps, warm-up 0: a write workload's warm-up rows persist and would collide
with the measured rows, so it is not run. Each repetition uses its own id band.

| workload | PG all-core | PG single-core | PGRust all-core | PGRust single-core |
|---|---:|---:|---:|---:|
| db-05 insert | 2,966.3 (stable) | 1,511.0 (unstable) | 1,637.8 (unstable) | 1,598.7 (unstable) |
| db-06 update | 3,771.7 (unstable) | 1,536.7 (unstable) | 1,604.7 (stable) | 1,588.8 (unstable) |
| db-07 transaction | 1,913.3 (unstable) | 1,254.6 (stable) | 1,832.1 (unstable) | 912.7 (stable) |

**Unlike the read shapes, the write path does not favour PGRust.** PostgreSQL is
faster all-core on insert (1.81x), update (2.35x) and roughly equal on the
transaction; PGRust is faster single-core on insert (1.06x) and PostgreSQL on
the transaction (1.37x). Many of these cells are unstable (CV above 5%), so they
support a direction, not a fine ranking.

Correctness after all write runs (checked, not sampled): `bench_writes` on
PostgreSQL 135,853 rows with 135,853 distinct ids, 134,404 updated, 0 malformed
notes; on PGRust 99,379 rows, 99,379 distinct, 95,437 updated, 0 malformed. The
row counts differ because the fixed duration produced different op counts - the
per-row content is what the invariants check, and the parameter generator is
deterministic for a given base.

## Mixed OLTP and analytical (measured)

db-09 at the fixed 80/20 ratio enforced by the client, db-10 analytical on row
tables only.

| workload | PG all-core | PG single-core | PGRust all-core | PGRust single-core |
|---|---:|---:|---:|---:|
| db-09 mixed OLTP | 8,525.7 (unstable) | 5,046.8 (stable) | 6,526.7 (unstable) | 6,387.8 (stable) |
| db-10 analytical | 13.0 (stable) | 2.1 (stable) | 14.7 (unstable) | 2.4 (stable) |

Mixed OLTP favours PostgreSQL all-core (1.31x) and PGRust single-core (1.27x).
The analytical shape is close (1.13x all-core, 1.14x single-core) - note that the
5x aggregation gap of db-03 does not repeat here: db-03 is a plain GROUP BY,
db-10 is a heavier scan-and-aggregate, and the engines differ by shape, not in a
single "PGRust is faster" way.

`pgrcolumnar` runs are a separately labelled experiment and are never folded
into this table.

## Concurrency ramp (measured)

db-08 is db-01 at a ramp - the runner has no separate statement for it by
design (the drift test asserts that). all-core, 3 reps, 10 s each.

| concurrency | PG ops/s | PGRust ops/s |
|---:|---:|---:|
| 1 | 3,738.5 | 4,461.0 |
| 8 | 23,255.7 | 26,795.2 |
| 32 | 45,870.8 | 60,902.3 |
| 64 | 54,826.2 | 75,053.6 |
| 128 | 56,267.0 | 70,684.5 (unstable) |
| 256 | 55,012.6 | 65,662.1 |

- **PostgreSQL** saturates at c=64 (54,826) and stays flat: 56,267 at 128,
  55,013 at 256. More clients do not buy throughput; they buy queueing.
- **PGRust** peaks at c=64 (75,054) and then *declines* (70,685 at 128, 65,662
  at 256) while p99 grows. Its per-connection cost is a thread, and the decline
  is what a scheduler under oversubscription looks like. It is a real result of
  this run, not a claim about its design.
- Neither engine gains from 256 clients. The useful operating point is the
  knee, not the maximum.

Memory per connection is measured separately and recorded below when written;
PGRust uses threads and PostgreSQL processes, and that difference is the point
of this workload rather than a defect of either.

**Memory per connection, measured at c=64** (container memory under load minus
idle, divided by 64):

| engine | idle | at c=64 | delta per connection |
|---|---:|---:|---:|
| PostgreSQL 18.6 (processes) | 695.8 MB | 816.2 MB | **1.88 MB** |
| PGRust (threads) | 738.0 MB | 1,037.3 MB | **4.68 MB** |

PGRust used *more* memory per connection here, which contradicts the usual
"threads are lighter than processes" expectation. That is what was measured, so
that is what is reported. Caveats: the delta includes query working memory and
per-connection buffers, not only the connection object, and container memory is
coarse. It is not evidence about PGRust's architecture, only about this run.

## Cold cache (measured, engine buffer pool only)

Cold cells are separate runs with no warm-up on a freshly restarted engine
container, and are never averaged with warm cells. **OS page cache is not
dropped** - that is not possible from inside the container on this host - so
this is a cold *engine buffer pool*, not a fully cold system, and it is labelled
that way.

db-01 point lookup, c=8, all-core, 3 reps:

| engine | warm (c=8) | cold engine buffer pool | change |
|---|---:|---:|---:|
| PostgreSQL 18.6 | 23,255.7 | 21,464.3 (CV 1.68%) | -7.7% |
| PGRust | 26,795.2 | 26,597.9 (CV 0.61%) | -0.7% |

The dataset is 4.1 M rows and the engines' buffer pools are far smaller than
the working set, so a warm run is already mostly a page-cache run; that is why
the cold penalty is small and why this cannot be called a fully cold result.
