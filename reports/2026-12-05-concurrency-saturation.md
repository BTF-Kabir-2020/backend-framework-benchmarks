# Concurrency sweep and saturation (P3-03, P3-04)

The harness-validation pair (axum, express) swept at c = 1, 10, 50, 100, 200,
both CPU modes, W1 and W3, five repetitions each. Raw runs in
`results/raw/`, one row per cell in `results/processed/tables.md`.

**Saturation point** here means the smallest concurrency after which no level
improves throughput by more than 5%. It is a property of this host and these
builds, not of the frameworks in general.

## W1 (no database), all-core

| c | axum req/s | express req/s |
|---:|---:|---:|
| 1 | 6,778.3 | 4,141.5 |
| 10 | 48,632.4 | 4,208.1 |
| 50 | 118,731.5 | 4,159.9 |
| 100 | 140,520.3 | 4,138.1 |
| 200 | 168,177.6 | 4,140.2 |

- **express saturates at c = 1.** Its single event loop is already the limit at
  one client; ten times the concurrency adds 1.6%, and then it is flat.
- **axum has not saturated at c = 200.** Each level still adds throughput,
  which is what a multi-threaded runtime does with more parallel work. The
  eventual ceiling belongs to the machine and the load generator, not to axum.

## W1, single-core

| c | axum req/s | express req/s |
|---:|---:|---:|
| 1 | 6,773.2 | 4,007.5 |
| 10 | 17,868.1 | 4,013.4 |
| 50 | 18,499.7 | 3,929.8 |
| 100 | 18,030.4 | 3,922.8 |
| 200 | 17,890.0 | 3,906.0 |

On one core axum saturates at c = 50 and then does not improve; express is at
its ceiling from c = 1 and slightly declines. Same shapes, different resource.

## W3 (one row from PostgreSQL), all-core

| c | axum req/s | express req/s |
|---:|---:|---:|
| 1 | 1,714.6 | 1,539.7 |
| 10 | 10,072.5 | 2,405.8 |
| 50 | 14,849.3 | 2,495.0 |
| 100 | 14,613.7 | 2,397.5 |
| 200 | 15,510.0 | 2,353.5 |

Both saturate at c = 50 in the database path: more clients add latency, not
throughput. This is the same knee the engine-only ramp shows for PostgreSQL
(`reports/db/postgresql-vs-pgrust.md`), which is the useful cross-check: the
framework is not the limiter here, the database round trip is.

## W3, single-core

| c | axum req/s | express req/s |
|---:|---:|---:|
| 1 | 1,717.6 | 1,553.9 |
| 10 | 4,271.6 | 2,385.7 |
| 50 | 4,530.2 | 2,454.3 |
| 100 | 4,531.0 | 2,265.3 |
| 200 | 4,393.2 | 2,263.9 |

## What the latency shows

Throughput plateaus are only half the picture; p99 keeps growing past the knee.
express W1 all-core: p99 0.56 ms at c = 1, 16.3 ms at c = 50, 55.4 ms at
c = 200, while throughput stays at about 4,140 req/s. Requests are not getting
faster - they are queueing. A report that showed only req/s would hide exactly
that.

## W1 saturation across every adapter (all-core)

Knee = the smallest concurrency after which no level improves throughput by
more than 5%. From the valid W1 cells only (W1 never touches the database).

| knee | adapters |
|---|---|
| c = 1 | express |
| c = 10 | fastify, node-native, python-django, python-flask |
| c = 50 | astro |
| c = 100 | javalin, laravel-php, laravel-php-persistent, nextjs, python-fastapi, spring-boot, vertx |
| not reached at c = 200 | axum, echo, fiber, gin, go-native, hyper, laravel-rust, rocket |

Reading it:

- **The single event loop is the first ceiling.** express is at its limit with
  one client; nothing above c=1 buys throughput.
- **The frameworks that keep scaling are the ones with a thread or worker model
  behind them** (Go's goroutine schedulers, tokio, Jetty's pool up to a point).
  That is a property of the model, not a medal.
- **The knee is where latency starts growing for free.** Past it, additional
  clients only queue (see the p99 table above).
- These knees come from W1 all-core cells in the sweep of 2026-12-05. The W3
  ramp is only valid for the harness pair - the all-adapters sweep's W3 cells
  were invalidated by pool exhaustion and are excluded
  (`results/invalid-runs.txt`).

## A measured discrepancy that is not yet attributed

The same configuration - axum, W1, all-core, c = 50 - measured **59,694.3**
req/s in one sitting and **118,731.5** in another, roughly 2x, both stable
(CV 3.49% and 3.43%). The host, image and flags were the same. It is not
attributed to any cause in this project yet, so the tables keep the newest run
per cell (the older one is listed as superseded with the reason) and this note
says plainly that the cause is unknown. It is also why absolute numbers from
this project are always labelled as non-transferable: the ratios are the
product, not the magnitudes.
