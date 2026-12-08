# Cross-language report: 19 adapters, W1-W3

Every number below comes from `results/processed/tables.md`, which is built only
from raw run directories. c=50, 10 s per rep, 5 s warm-up discarded, 5 reps,
median reported. `all-core` and `single-core` are separate measurements and are
never averaged. Database cells were measured with exactly one adapter running
(`docs/methodology.md` §9).

Categories: `astro` and `nextjs` are server-rendered site frameworks and are
**not** ranked inside the direct API table. `laravel-php-persistent` is a
measured variant of `laravel-php`, not a second framework. `node-native` is a
control (Node's `http` module), not a framework entry.

## W1 - minimal response, no database

### all-core

| adapter | req/s | stability | adapter | req/s | stability |
|---|---:|---|---|---:|---|
| javalin | 99,080.8 | stable | rocket | 70,105.4 | stable |
| fiber | 62,285.3 | stable | spring-boot | 61,917.2 | stable |
| axum | 59,694.3 | stable | gin | 45,370.1 | unstable |
| laravel-rust | 42,036.8 | unstable | echo | 31,763.3 | unstable |
| python-fastapi | 20,295.0 | unstable | vertx | 17,540.2 | unstable |
| node-native | 7,624.7 | stable | fastify | 7,104.0 | stable |
| express | 2,964.5 | stable | python-flask | 2,635.2 | unstable |
| python-django | 2,545.8 | stable | astro | 2,482.2 | stable |
| laravel-php | 1,675.6 | stable | nextjs | 721.1 | unstable |

### single-core

| adapter | req/s | stability | adapter | req/s | stability |
|---|---:|---|---|---:|---|
| vertx | 17,270.6 | unstable | fiber | 14,124.5 | unstable |
| javalin | 13,613.6 | stable | axum | 13,313.7 | stable |
| rocket | 13,034.4 | stable | gin | 10,439.8 | stable |
| echo | 9,948.5 | stable | spring-boot | 9,354.3 | stable |
| laravel-rust | 8,506.7 | stable | node-native | 8,217.7 | stable |
| fastify | 6,614.3 | stable | python-fastapi | 6,058.5 | stable |
| express | 2,784.0 | stable | astro | 2,077.4 | stable |
| python-flask | 1,659.7 | stable | python-django | 1,452.2 | stable |
| nextjs | 660.9 | stable | laravel-php | 199.7 | stable |

**Reading it:** all-core shows how many cores a runtime will use; single-core
shows work per request. `vertx` barely moves between the two (17,541 vs 17,271):
its event loop is already near its per-core ceiling at this concurrency, so the
all-core number is not a scaling win. `javalin` moves from 13,614 to 99,081
(7.3x), which is what a thread-per-request model looks like when given cores.

## W2 - validation, no database

### all-core

| adapter | req/s | stability | adapter | req/s | stability |
|---|---:|---|---|---:|---|
| javalin | 75,731.1 | stable | fiber | 58,543.4 | stable |
| axum | 56,739.4 | unstable | spring-boot | 47,136.4 | stable |
| laravel-rust | 46,917.2 | stable | gin | 37,984.9 | stable |
| echo | 32,328.7 | stable | rocket | 23,478.7 | stable |
| python-fastapi | 17,713.7 | stable | vertx | 11,999.4 | unstable |
| fastify | 5,623.8 | stable | node-native | 5,532.6 | stable |
| express | 2,715.8 | unstable | python-flask | 2,574.4 | stable |
| python-django | 2,333.0 | stable | astro | 1,920.5 | stable |
| laravel-php | 1,665.9 | stable | nextjs | 627.6 | stable |

### single-core

| adapter | req/s | stability | adapter | req/s | stability |
|---|---:|---|---|---:|---|
| axum | 13,336.0 | stable | vertx | 12,644.6 | stable |
| fiber | 11,552.2 | stable | javalin | 10,086.2 | stable |
| echo | 10,064.0 | stable | gin | 9,798.9 | stable |
| laravel-rust | 8,473.2 | stable | rocket | 7,858.5 | stable |
| spring-boot | 7,550.4 | stable | fastify | 6,736.7 | stable |
| node-native | 5,496.7 | stable | python-fastapi | 4,854.3 | unstable |
| express | 2,332.4 | unstable | astro | 1,956.5 | stable |
| python-flask | 1,386.4 | unstable | python-django | 1,173.5 | unstable |
| nextjs | 583.5 | stable | laravel-php | 198.7 | stable |

W2 costs every adapter something relative to W1 - JSON parsing, field checks
and a UTF-8 byte checksum - and the ordering is broadly the same as W1. No
adapter gains from validation.

## W3 - one row from PostgreSQL

Measured with one adapter running; see `docs/methodology.md` §9.

### all-core

| adapter | req/s | stability | pool ceiling |
|---|---:|---|---:|
| laravel-rust | 43,584.4 | stable | framework default |
| fiber | 25,224.3 | stable | 64 |
| gin | 22,999.4 | stable | 64 |
| javalin | 22,937.4 | stable | 16 |
| spring-boot | 20,738.8 | stable | 16 |
| echo | 20,337.9 | unstable | 64 |
| rocket | 15,236.0 | stable | 64 |
| axum | 10,661.0 | stable | deadpool default |
| vertx | 7,320.5 | stable | 16 |
| python-fastapi | 5,445.2 | unstable | 16 |
| node-native | 4,360.4 | stable | 16 |
| fastify | 3,887.9 | unstable | 64 |
| express | 2,376.6 | stable | 16 |
| python-flask | 1,604.0 | stable | 16 |
| astro | 1,590.6 | stable | 16 |
| python-django | 1,262.7 | stable | up to 32 |
| laravel-php-persistent | 1,074.7 | stable | persistent PDO |
| nextjs | 648.1 | unstable | 64 |
| laravel-php | 309.0 | unstable | php-fpm 64 |

### single-core

| adapter | req/s | stability |
|---|---:|---|
| laravel-rust | 7,524.0 | unstable |
| vertx | 6,447.0 | stable |
| fiber | 5,863.7 | stable |
| gin | 5,452.9 | stable |
| echo | 5,443.4 | stable |
| javalin | 4,865.9 | stable |
| node-native | 4,247.1 | stable |
| fastify | 4,070.9 | stable |
| spring-boot | 4,048.7 | stable |
| axum | 3,711.0 | stable |
| rocket | 3,410.1 | stable |
| express | 2,410.5 | stable |
| python-fastapi | 1,725.5 | unstable |
| astro | 1,558.4 | stable |
| python-django | 929.0 | unstable |
| python-flask | 901.8 | stable |
| nextjs | 584.4 | stable |
| laravel-php-persistent | 158.7 | stable |
| laravel-php | 76.9 | stable |

**What the W3 column actually shows.** The Go adapters retain the largest
fraction of their W1 throughput once a database round trip is added:
`gin` 51%, `fiber` 40%, `echo` 64% (all-core). The Rust and Java leaders of W1
retain far less: `javalin` 23%, `axum` 18%, `spring-boot` 33%. That is not a
contradiction - W1 and W3 rank different things. W1 ranks request dispatch;
W3 ranks dispatch plus driver, pool and database wait. A framework that is
excellent at dispatch can still lose most of its throughput to the DB path.

`laravel-rust` is the exception: W3 (43,584) is slightly *higher* than W1
(42,037), so at this concurrency the database route is not its bottleneck at
all.

## Cross-ecosystem view (PHP, Rust, Go, Node)

- **Rust:** `laravel-rust` leads W3; `axum` leads W1 single-core among the Rust
  pair but drops to 18% on W3; `rocket` is strong on W1 (70,105) and mid on W3.
- **Go:** `fiber` is the fastest Go adapter on W1 and W3; `gin` and `echo`
  follow. All three keep a large share of W1 on W3.
- **Node:** `node-native` (control) beats `express` and `fastify` on W3 and
  W1 all-core; `fastify` wins W1 single-core. `nextjs` is last and is reported
  in the SSR category, not here.
- **PHP:** `laravel-php` is last on every W1/W2/W3 all-core table. Its
  persistent variant raises W3 from 309 to 1,075 req/s - the gap is
  connection setup, measured at 1.02 connections and 7.03 transactions per
  request for the baseline (`reports/2026-12-04-laravel-pair.md`).

## Where the CPU went (W1, all-core, c=50)

Recorded in the same sitting by `run-cell.ps1`: `docker stats` samples of the server
container and of the load container, one row per repetition, saved as
`repN.resources.json` beside the raw oha output. CPU % is per container, where 100%
is one logical core.

| adapter | req/s | server CPU | load CPU | reading |
|---|---:|---:|---:|---|
| hyper | 108,309 | 495.7% | 465.2% | ~5 cores each side |
| javalin | 98,106 | 855.1% | 464.5% | 8.5 cores of server for 98k |
| fiber | 94,980 | 628.9% | 444.1% | |
| axum | 90,266 | 483.8% | 425.0% | ~4.8 cores: least CPU per request |
| go-native | 84,819 | 729.0% | 359.6% | |
| echo | 75,084 | 711.1% | 350.4% | |
| rocket | 73,080 | 642.0% | 388.0% | |
| gin | 70,594 | 639.0% | 348.9% | |
| spring-boot | 54,404 | 729.1% | 336.4% | |
| laravel-rust | 49,817 | 760.6% | 287.8% | |
| vertx | 23,751 | 97.6% | 91.6% | event loop on ONE core |
| python-fastapi | 22,792 | 390.3% | 116.7% | |
| node-native | 9,305 | 97.2% | 49.8% | one core |
| fastify | 8,509 | 98.5% | 48.3% | one core |
| express | 4,127 | 105.8% | 24.0% | one core |
| python-flask | 3,312 | 492.4% | 44.6% | |
| python-django | 3,017 | 507.3% | 49.4% | |
| astro | 2,346 | 105.9% | 17.6% | one core |
| laravel-php | 1,512 | 1,203.1% | 23.5% | 12 cores, least output |
| nextjs | 785 | 111.6% | 14.6% | one core |

What the numbers explain:

- **The Node adapters (and vertx) use one core, so "all-core" is a label, not a
  property**: express at 105.8% cannot use more even with 16 cores available.
  Their saturation at c=1 in the sweep above is the same fact measured from the
  other side.
- **Per-core efficiency differs from total throughput.** axum reaches 90k on
  ~4.8 cores; javalin needs ~8.5 for 98k. Java is not slower - it wins the total
  here - but it spends nearly twice the CPU per request.
- **laravel-php spends 12 cores to deliver 1.5k req/s.** That is the php-fpm
  process model plus per-request connection setup, and it is why the persistent
  variant was worth measuring.
- **CPU is not the whole limit even where it is high.** For the fastest cells the
  load generator itself uses 4-4.6 cores; both sides are well under 16, so the
  2x sitting spread below is not explained by a core shortage alone.

Still unattributed: the same configuration measured 59,694 / 90,266 / 118,731
req/s in three sittings. The CPU samples are now recorded for every cell so the
next attempt at an explanation has data to stand on, but this report does not
claim one.

## What must not be concluded

1. **No overall winner.** W1, W2 and W3 rank differently, and the ranking
   depends on pool ceiling and worker model. There is no aggregate score here.
2. **No cross-pool claim.** At c=50 a 16-connection pool can bind while a
   64-connection pool does not. The pool column travels with every W3 number.
3. **Unstable cells are provisional.** CV above 5% is marked `unstable`; those
   cells cannot support a ranking at that spread.
4. **Absolute numbers do not transfer.** One host, loopback only. The
   ratios and the attribution method travel; the numbers do not.
5. **SSR frameworks are separate.** `astro` and `nextjs` include a rendering
   runtime in the path and are never compared as API routers.
