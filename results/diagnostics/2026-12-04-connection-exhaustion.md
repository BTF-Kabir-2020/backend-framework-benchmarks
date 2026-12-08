# Connection exhaustion invalidated late W3 cells (2026-12-04)

## What was observed

During the 36-cell sweep of gin, fiber, echo, fastify, rocket and nextjs, the
W3 (database) cells degraded as the sweep advanced, while W1 and W2 (no
database) stayed normal:

| adapter | W1 all-core | W3 all-core | W3 CV | W3 errors |
|---|---:|---:|---:|---:|
| gin | 45,370 | 2,087 | 35.9% | 0% |
| fiber | 62,285 | 2,434 | 25.8% | 0% |
| echo | 31,763 | 485 | 29.2% | 0% |
| fastify | 7,104 | 360 | 40.6% | 0% |
| rocket | 70,105 | 5 | 0% | **100%** |
| nextjs | 721 | 468 | 2.3% | 0% |

## Root cause, measured not guessed

`docker exec bench-db-1 psql ...` answered:

```
FATAL: sorry, too many clients already
```

PostgreSQL's default `max_connections` is 100. Every adapter container keeps
an idle pool: 16 (Java, Python, Node express/node-native, Astro), 32 (Django),
64 (Go trio, fastify, nextjs, php-fpm, rocket), plus library defaults for axum
and laravel-rust. With 19 adapters running, the sum of idle connections exceeds
the server limit, so the adapter being measured competes for the last slots.

## The control

All adapters were stopped except rocket, leaving **7** connections. The same
rocket W3 cell then measured:

```
median: 12,874.8 req/s   cv: 2.33% (stable)   p50: 3.37ms
```

against **5.0 req/s with 100% errors** minutes earlier. Same image, same
workload, same concurrency. The only variable was other adapters' idle pools.

## Correction

- `scripts/remeasure-w3-isolated.ps1` measures every W3 cell with exactly one
  adapter running. All W3 cells are re-measured under it.
- Superseded W3 runs stay on disk and are excluded from the tables with the
  reason, never deleted.
- Rule for the rest of the project: **a database workload is measured with one
  adapter running**. Pool ceilings are then a property of that adapter, not of
  the number of containers left up.

## What this does not change

W1 and W2 never touch the database and are unaffected. The Laravel pair was
measured early with few containers up, but its W3 cells are re-measured under
the same isolated rule so every W3 number in the report comes from one
protocol.
