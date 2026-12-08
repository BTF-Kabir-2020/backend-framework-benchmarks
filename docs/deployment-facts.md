# Deployment facts: image size and startup time (P3-09)

These are deployment facts, not benchmark results. They come from
`docker images` and from a restart of each container on this host (measured
2026-12-04). A first attempt used `docker compose up -d` on containers that were
already running and produced meaningless 0.02 s values; it was thrown away and
the numbers below use `docker compose restart`, which guarantees a fresh
process. Startup is measured until `/healthz` answers 200.

| adapter | image size | restart to healthy |
|---|---:|---:|
| echo | 21.2 MB | 0.02 s |
| fiber | 21.8 MB | 0.52 s |
| rocket | 135 MB | 0.03 s |
| laravel-rust | 155 MB | 0.52 s |
| python-flask | 214 MB | 0.97 s |
| python-fastapi | 259 MB | 1.72 s |
| python-django | 268 MB | 0.97 s |
| node-native | 333 MB | 0.25 s |
| fastify | 345 MB | 0.25 s |
| express | 348 MB | 0.25 s |
| nextjs | 388 MB | 0.59 s |
| vertx | 474 MB | 0.99 s |
| javalin | 475 MB | 1.16 s |
| spring-boot | 500 MB | 3.57 s |
| astro | 532 MB | 0.27 s |
| laravel-php | 772 MB | 0.55 s |
| laravel-php-persistent | 772 MB | 0.71 s |
| axum | 2.19 GB | 0.14 s |
| gin | 40.2 MB | 0.24 s |

Raw JSON: `results/diagnostics/startup-times.json`.

Reading it honestly:

- **Startup is not throughput.** `vertx` starts in about a second and `echo` in
  20 ms; that says nothing about their request rates in `tables.md`.
- **Image size is mostly toolchain, not runtime.** `axum` carries a full Rust
  build stage; the Go adapters are static binaries on minimal bases. A smaller
  image is not a faster framework.
- **Values are for this host and these images**, and are recorded for
  completeness rather than for ranking.
- The JVM adapters pay the largest startup cost (`spring-boot` 3.57 s), which is
  exactly why each measured cell discards a warm-up phase.
