# Track C: does the engine change the framework ranking?

Three selected frameworks, each measured against two engines with the same
adapter image, the same workload (`/w3/items/42`), c=50, 5 reps, and one adapter
running at a time. Every cell below passed the 17-assertion contract against the
engine it was measured on.

- **PostgreSQL side:** `postgres:17-alpine` (Track B, isolated W3 runs).
- **PGRust side:** `malisper/pgrust:v0.4-beta`, generic x86-64 build.
- PGRust is pre-production (its README targets Q1 2027). Nothing here is a
  production recommendation for it.

## The cells

W3, one row read, ops/s (requests per second), median of 5 repetitions.

| adapter | PostgreSQL all-core | PGRust all-core | change | PostgreSQL 1-core | PGRust 1-core | change |
|---|---:|---:|---:|---:|---:|---:|
| laravel-rust | 43,584.4 | 52,253.8 | +19.9% | 7,524.0 | 8,484.2 | +12.8% |
| gin | 22,999.4 | 34,920.1 | +51.8% | 5,452.9 | 6,021.3 | +10.4% |
| axum | 10,661.0 | 13,756.8 | +29.0% | 3,711.0 | 4,642.9 | +25.1% |

All six PGRust cells are stable (CV 0.5% to 1.8%). The PostgreSQL cells are from
`reports/db/backends-with-postgresql.md`.

## The answer

**No - the ranking is unchanged.** On PostgreSQL the order is
laravel-rust > gin > axum; on PGRust it is the same order. With three pairs and
one workload this answers only for these three frameworks on this host, and the
report says exactly that rather than generalizing.

What the engine changes is the *size* of the gap, not the order:

- laravel-rust gains the least (+20% all-core), gin the most (+52%).
- In single-core mode the gains compress (+10% to +25%): one core leaves less
  room for any engine to show its advantage.
- PGRust is faster here for every framework, which is consistent with the
  engine-only read results in `reports/db/postgresql-vs-pgrust.md`.

## Attribution (four layers)

```
end-to-end latency = framework + driver/pool + engine + network
```

What this run can attribute:

- **Engine:** measured directly - the same adapter, same image, only the
  target engine changed. The deltas above are engine-side (as seen through one
  driver).
- **Framework:** measured in Track B, with the engine held constant.
- **Network:** loopback only, identical for both engines.
- **Driver/pool:** **unattributed.** Each adapter keeps its own pool, and the
  driver's behaviour against each engine was not separately instrumented. The
  differences above therefore cannot be split between "the engine is faster"
  and "this driver uses the engine better". That split is published as
  unattributed rather than assigned to the more convenient layer.

## Recorded correction: the first Track C attempt was invalid

The first attempt measured axum, gin and laravel-rust against PGRust and was
discarded. Two reasons, both found by checking rather than assuming:

1. **axum never connected to PGRust.** Its adapter reads `DB_HOST` and friends,
   not `DATABASE_URL` (`adapters/axum/src/main.rs`). The override set only the
   URL, so axum stayed on the default `db` host and its 17/17 result was a
   PostgreSQL result wearing a PGRust label.
2. **`items` did not exist on PGRust.** gin and laravel-rust did read the URL,
   reached PGRust, and answered 500. Their recorded numbers (21,604 and 51,742
   req/s) looked plausible and were meaningless.

Fixed by seeding the backend fixture into PGRust (`workloads/db/init.sql`, row
42 verified) and overriding `DB_HOST` as well. The invalid runs stay on disk and
are excluded from the tables with this reason.
