# Track B - backends on fixed PostgreSQL

This is the framework ranking with the database engine held constant. It is
**Track B** of the database plan and it is built
entirely from the backend measurements that already exist.

- Engine: `postgres:17-alpine` (the backend track's database).
- Load: one real row read per request (`/w3/items/42`), c=50, 5 reps, both CPU
  modes reported separately.
- Protocol and caveats: `reports/2026-12-04-cross-language.md`,
  `docs/fairness-audit.md`, `docs/methodology.md`.

**Not comparable to Track A or Track C.** Those run on PostgreSQL 18.6 and
PGRust. Different engine version, different track. No number here is placed
next to an engine-vs-engine number.

## W3 all-core, PostgreSQL 17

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

Single-core, W1 and W2 tables: `results/processed/tables.md`.

## What this track answers

"How do the frameworks rank when every one of them talks to the same
database?" Nothing more. It does not answer whether one engine is faster than
another, and it does not attribute the differences to the framework alone: the
pool ceiling and the worker model are part of each adapter and are recorded
next to it.

## What it already shows

- The W1 leader (`javalin`) is not the W3 leader (`laravel-rust`). Dispatch
  speed and database-path speed are different properties.
- The Go adapters keep the largest share of their W1 throughput on W3.
- The PHP baseline is last on W3; its persistent variant is 3.5x faster,
  because the gap is connection setup, not query execution
  (`reports/2026-12-04-laravel-pair.md`).
