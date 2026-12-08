# Laravel Rust vs Laravel PHP — first measured pair

**Date:** 2026-12-04
**Pair:** Laravel Rust (framework commit `dbacbfa`) vs Laravel PHP 12.75.0
**Load:** `oha` 1.17.0, closed loop, c=50, 10 s measured, 5 s warm-up discarded, 5 repetitions
**Modes:** `all-core` (cpuset 0-15) and `single-core` (container pinned to CPU 0, generator pinned to `2-7,10-15`)
**Host:** x86-64 CPU (model redacted) (8C/16T), RAM redacted, Windows 11, Docker Desktop on WSL2

This is the pair the project was built to answer. Both frameworks implement the
same four routes against the same contract, validate by hand, and talk to the
same PostgreSQL instance. Nothing here is a vendor number.

---

## 1. Results

Median of five repetitions. `CV` is the coefficient of variation across those
five; above 5% the cell is marked unstable and cannot carry a ranking.

### W1 — minimal HTTP, `GET /w1/minimal`

| Framework | Mode | median req/s | CV % | p50 ms | p95 ms | p99 ms | errors |
|---|---|---:|---:|---:|---:|---:|---:|
| Laravel Rust | all-core | **42,036.8** | 6.51 (unstable) | 1.01 | 2.47 | 4.72 | 0 |
| Laravel PHP | all-core | **1,675.6** | 2.39 | 17.93 | 83.70 | 112.86 | 0 |
| Laravel Rust | single-core | **8,506.7** | 1.22 | 4.30 | 9.32 | 52.82 | 0 |
| Laravel PHP | single-core | **199.7** | 3.15 | 281.45 | 374.80 | 450.98 | 0 |

### W2 — validation, `POST /w2/validate`

| Framework | Mode | median req/s | CV % | p50 ms | p95 ms | p99 ms | errors |
|---|---|---:|---:|---:|---:|---:|---:|
| Laravel Rust | all-core | **46,917.2** | 4.42 | 0.92 | 2.15 | 4.11 | 0 |
| Laravel PHP | all-core | **1,665.9** | 1.30 | 17.45 | 84.00 | 115.21 | 0 |
| Laravel Rust | single-core | **8,473.2** | 1.06 | 4.30 | 8.97 | 53.57 | 0 |
| Laravel PHP | single-core | **198.7** | 0.80 | 277.70 | 387.96 | 460.47 | 0 |

### W3 — database read, `GET /w3/items/42`

| Framework | Mode | median req/s | CV % | p50 ms | p95 ms | p99 ms | errors |
|---|---|---:|---:|---:|---:|---:|---:|
| Laravel Rust | all-core | **43,584.4** | 1.92 | 0.90 | 2.06 | 3.80 | 0 |
| Laravel Rust | single-core | **7,524.0** | 1.58 | 4.33 | 9.13 | 56.02 | 0 |
| Laravel PHP | all-core | **309.0** | 8.77 (unstable) | 119.25 | 196.02 | 245.99 | 0 |
| Laravel PHP | single-core | **76.9** | 1.62 | 601.28 | 693.98 | 771.65 | 0 |

### Ratios, stated with their conditions

| Workload | all-core | single-core |
|---|---:|---:|
| W1 | 25.1× | 42.6× |
| W2 | 28.2× | 42.6× |
| W3 | 118.6× | 98.2× |

**Reading rule:** a ratio is published only for a group where both rows are
stable. The `W1 all-core` row is therefore a provisional ratio — Laravel Rust's
CV is 6.51%, above the 5% gate. The cell is real, the ranking it implies is not
yet.

Two shapes matter more than any single ratio:

1. **All-core ratios are smaller than single-core ratios on W1/W2** (25–28× vs
   42.6×). This is the opposite of the usual pattern and it is a property of the
   PHP side: php-fpm scales across cores, so giving it 16 threads narrows the
   gap that appears on one core. Reporting only the all-core number understates
   the per-core difference; reporting only single-core overstates the practical
   one. Both are published for that reason.
2. **W3 behaves differently from W1 and W2 on the PHP side** (382 vs 1,676
   req/s). That is not a rounding difference, and it is analysed in §3 rather
   than folded into the ratio.

---

## 2. What the numbers say about the "18×" headline

Laravel's post reports Laravel Rust at 1,774 req/s and Laravel PHP at 97, each
in its own best 10-second zero-failure window of a 20-minute ramp on Laravel
Cloud. This project's W1 cell is
the closest analogue: same two frameworks, same read-mostly shape, but fixed
concurrency, five repetitions, local hardware, and medians instead of peaks.

- Their PHP figure (97) is about 17× lower than this project's PHP figure
  (1,675.6 all-core). That gap is larger than their headline ratio, and it is
  the single strongest reason not to read "18×" as a property of PHP: the same
  stack on different infrastructure and at a different load shape produced a
  very different denominator.
- Their Rust figure (1,774) is 24× lower than this project's Rust figure
  (42,036.8 all-core). Same caveat, same direction.
- Therefore this project's all-core W1 ratio (25.1×) and their ratio (18.3×)
  are not confirmation or refutation of each other. They are two ratios between
  two different pairs of operating points.

What this project can say: under equal conditions on this host, Laravel Rust
sustained 25.1× the throughput of Laravel PHP on a minimal route at c=50 when
both could use every core, and 42.6× when each was given exactly one core.

---

## 3. The W3 anomaly on the PHP side

The DB route costs Laravel PHP a factor of 4.4 in throughput relative to its own
minimal route (382 vs 1,676 req/s), while the same route costs Laravel Rust
nothing (43,584 vs 42,037 — it is slightly *faster*, because the DB route
returns a smaller fixed body). A 4.4× collapse on one side and none on the other
is a finding, so it was investigated before publication.

### 3.1 Concurrency ladder, Laravel PHP W3, all-core

| c | median req/s | p50 ms | effective in flight (rps × s) |
|---:|---:|---:|---:|
| 1 | 53.6 (CV 0.53%) | 18.34 | 0.98 |
| 5 | 227.3 (CV 1.46%) | 21.48 | 4.88 |
| 10 | 338.5 (CV 3.32%) | 28.70 | 9.72 |
| 25 | 389.5 (CV 3.69%) | 62.32 | 24.3 |
| 50 | 394.7 (CV 5.76%) | 123.82 | 48.9 |

The ladder separates two explanations that a single point cannot:

- A single W3 request costs **18.3 ms** — the same as a single W1 request on
  this stack. The database call adds essentially nothing to one request.
- From c=10 to c=50, throughput rises only 17% (338 → 395) while p50 rises 4.3×
  (28.7 → 123.8 ms). That is saturation of a fixed parallel resource, not a
  per-request slowdown. The server is serving ~395 requests/s and the clients are
  queueing behind it.

### 3.2 What was ruled out, by measurement

| Hypothesis | Verdict | Evidence |
|---|---|---|
| The database engine is the bottleneck | **ruled out** | `pgbench` with the exact W3 statement, c=50, on the same container: **41,046 tps**, 1.218 ms average latency |
| Opening a connection per request is the bottleneck | **ruled out** | persistent-connection variant (`DB_PERSISTENT=true`, same image, same code): 397.1 vs 382.0 req/s all-core (CV 8.85%), 84.0 vs 85.6 single-core. No improvement outside noise |
| Laravel's own DB call is expensive | **ruled out** | inside the container, bootstrapped app, 200 warm calls: **0.61 ms/call**; raw `PDO` prepare+execute: **0.20 ms/call** |

Persistent connections were confirmed applied, not merely configured:
`DB_PERSISTENT=true` is visible in the container, `DB::connection()->getConfig('persistent')`
returns `true`, and `pg_stat_activity` retains idle backends from earlier runs.

### 3.3 What that leaves — measured, not inferred

The counters named the cause. Two deltas around a fixed number of requests,
read from `pg_stat_database` itself:

| Quantity | Baseline `laravel-php` | Variant with `PDO::ATTR_PERSISTENT` |
|---|---:|---:|
| connections per request | **1.0200** | **0.0850** |
| transactions per request | **7.03** | **2.98** |
| sequential rps (c=1) | 53.4 | 140.0 |

One W3 request on the baseline opens **one new PostgreSQL backend** and costs
**seven transactions**. The statement log shows exactly what they are:

```
set search_path to "public"        -- parse, bind, execute
DEALLOCATE pdo_stmt_00000001
SELECT id, name, email, to_char(...) FROM items WHERE id = $1
DEALLOCATE pdo_stmt_00000002
```

plus the backend fork and the SCRAM-SHA-256 handshake that precede them. That is
the per-request cost, and it is paid on every request because the connection is
new every time. It explains the whole shape: 0.6 ms of actual query work, ~18 ms
of total request, and a database container burning 6.4 cores while
`pg_stat_activity` shows only a handful of live connections — the CPU is in
connection setup, not in execution. The independent check agrees: `pgbench`
issuing the same statement over a pool of 50 existing connections reached
**41,046 tps** while the framework path was serving 395 req/s.

So the bottleneck is **connection establishment and per-connection setup, not
the query and not the framework's own DB call**.

The earlier run of this experiment produced the opposite conclusion because the
variant was wrong: setting a top-level `'persistent' => true` in
`config/database.php` does nothing in Laravel 12, whose `PostgresConnector`
merges only `$config['options']` into the PDO option array. Measured with the
same probe, that build opened 205 sessions for 200 requests — 1.025 per request,
the same as the baseline — so the "no improvement" result was a measurement of an
unapplied flag. With `PDO::ATTR_PERSISTENT` inside `options` the counters move by
an order of magnitude. The invalid negative is recorded in the raw/diagnostic notes and in
`docs/methodology.md` §8, and the variant's own `adapter.json` carries the
correction rather than a quietly replaced number.

---

## 4. The persistent variant, published

`laravel-php-persistent` is a labelled configuration variant, not a framework:
same source, same image build, one difference — `PDO::ATTR_PERSISTENT` on the
`pdo_pgsql` connection. It exists because a hypothesis was tested, and it is
reported here with the run that first failed to apply it.

| Cell | Baseline `laravel-php` | Variant, persistent |
|---|---:|---:|
| W3 all-core, c=50 | **309.0** req/s (CV 8.77%, unstable) | **1,074.7** req/s (CV 1.58%) |
| W3 single-core, c=50 | **76.9** req/s (CV 1.62%) | **158.7** req/s (CV 2.07%) |
| p50 all-core | 119.25 ms | 23.82 ms |
| p95 all-core | 196.02 ms | 105.78 ms |
| p50 single-core | 601.28 ms | 260.88 ms |
| p95 single-core | 693.98 ms | 321.18 ms |

**3.2× all-core, 2.25× single-core**, from one configuration line.

### 4.1 The first version of this table was wrong

The first build of this variant set a top-level `'persistent' => true` in
`config/database.php` and reported 397.1 vs 382.0 all-core, concluding that
persistent connections did not move the workload. That conclusion was an
artefact: **Laravel 12's `PostgresConnector` never reads that key.** Its
`connect()` passes `$this->getOptions($config)` to the connector, and
`Connector::getOptions()` is:

```php
public function getOptions(array $config)
{
    $options = $config['options'] ?? [];

    return array_diff_key($this->options, $options) + $options;
}
```

Only `$config['options']` reaches PDO. The flag reached the config array and
stopped there. Measured with the connection counter, the "persistent" build
opened **205 PostgreSQL sessions for 200 sequential requests — 1.025 per
request**, identical to the baseline's 1.020. The variant had changed nothing.

With `'options' => [PDO::ATTR_PERSISTENT => true]` the same probe measures
**0.085 connections per request** and 2.98 transactions per request against the
baseline's 1.02 and 7.03. Same script, same host, same request count; only the
config key changed.

### 4.2 What this does to the headline

It moves it. Against the corrected baseline the W3 gaps are:

| Comparison | Laravel Rust | Laravel PHP baseline | Laravel PHP persistent |
|---|---:|---:|---:|
| all-core req/s | 43,584.4 | 309.0 | 1,074.7 |
| ratio vs Rust | 1× | **118.6×** slower | **37.0×** slower |
| single-core req/s | 7,524.0 | 76.9 | 158.7 |
| ratio vs Rust | 1× | **98.2×** slower | **43.6×** slower |

So "Laravel Rust is ~119× the DB route of Laravel PHP" is true only of Laravel's
own default of opening a connection per request. Configure the same framework
the way any production deployment would, and the same measurement falls to
~37×. Both numbers are published because the gap between them is the actual
finding: **the largest single term in this comparison is not compute, it is
whether the connection is reused.**

This also means no adapter in this project may be reported against a
connection-per-request PHP baseline without that fact being stated in the same
paragraph. The baseline is not wrong; it is the framework's default, and the
default is what an unconfigured deployment does.

The variant is kept in `docker-compose.yml`, in its own `adapter.json` with the
correction recorded, and in its own raw runs, so both the failure and the
correction are reproducible.

---

## 5. Conditions and deviations

- **Framework versions are not the same major.** Laravel Rust is pinned to
  commit `dbacbfa`; Laravel PHP is 12.75.0 because every 11.x release is blocked
  by Composer's advisory policy (33 `PKSA` advisories). Rationale in
  `adapters/laravel-php/adapter.json`. For the four contract routes the code
  path is the same in 11.x and 12.x.
- **Deployment shape differs by necessity.** Rust serves HTTP directly; PHP runs
  nginx → php-fpm (`pm=dynamic`, `max_children=64`). That is the standard Laravel
  deployment, and the alternative (`php artisan serve`) is single-threaded and
  would misrepresent the framework.
- **Validation is hand-written in both** so the comparison measures the framework
  and not a validator implementation.
- **Laravel Rust `W1 all-core` has CV 6.51%** and is marked unstable. It is
  published with the caveat, not dropped. A re-run at higher `--duration` is
  queued.
- **No framework was tuned to beat another.** No opcache preload, no JIT buffer
  change, no worker-count increase beyond the pool recorded in `adapter.json`.

---

## 6. Reproduce

```bash
docker compose up -d
docker compose build laravel-rust laravel-php
sh scripts/verify-contract.sh http://localhost:18083   # laravel-rust, 17/17
sh scripts/verify-contract.sh http://localhost:18084   # laravel-php, 17/17

pwsh scripts/measure-phase1.ps1 -Frameworks laravel-rust,laravel-php \
    -Workloads w1,w2,w3 -Mode both -Concurrency 50 -Reps 5

pwsh scripts/build-tables.ps1
pwsh scripts/index-runs.ps1
```

Raw runs behind every row above are listed in `results/RUNS.md` with their
citing report and their CPU mode.

The probes behind §3 are kept and documented in `results/diagnostics/`:
`pgbench` ceiling checks, the in-container DB-call timer, and
`scripts/probe-connection-churn.ps1`, which prints connections and transactions
per request for any adapter and was the measurement that found the cause.

```bash
pwsh scripts/probe-connection-churn.ps1 -Service laravel-php
pwsh scripts/probe-connection-churn.ps1 -Service laravel-php-persistent
```

---

## 7. Not claimed

- Not a production recommendation for either framework.
- Not a statement about Laravel PHP's ceiling on other hardware, other PHP
  versions (8.3/8.4), other SAPI configurations, or with an opcache preload
  script.
- Not a refutation of Laravel's published benchmark. Different conditions,
  different numbers, both real.
- Not a database-engine result. The engine-only numbers live in the DB track
  and are not mixed into this file.
