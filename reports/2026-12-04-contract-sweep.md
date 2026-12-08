# Contract sweep — 2026-12-04

Every adapter that is built must answer the same four routes with the same
status codes and the same bytes before it may be measured. This file records
the sweep as it happened: which adapters passed, on which port, against which
image, and what failed along the way.

Verification is `scripts/verify-contract.sh`, 17 assertions defined in
`adapters/CONTRACT.md`. There is no partial credit: an adapter is either 17/17
or it is not measurable.

## Result

| Adapter | Port | Passed | Failed | Image |
|---|---|---|---|---|
| axum | 18080 | 17 | 0 | `bench/axum:latest` |
| express | 18081 | 17 | 0 | `bench/express:latest` |
| node-native | 18082 | 17 | 0 | `bench/node-native:latest` |
| laravel-rust | 18083 | 17 | 0 | `bench/laravel-rust:latest` |
| laravel-php | 18084 | 17 | 0 | `bench/laravel-php:latest` |
| gin | 18085 | 17 | 0 | `bench/gin:latest` |
| fiber | 18086 | 17 | 0 | `bench/fiber:latest` |
| echo | 18087 | 17 | 0 | `bench/echo:latest` |
| fastify | 18088 | 17 | 0 | `bench/fastify:latest` |
| rocket | 18089 | 17 | 0 | `bench/rocket:latest` |
| nextjs | 18090 | 17 | 0 | `bench/nextjs:latest` |

Eleven adapters, eleven 17/17 lines. Rocket needed one fix before it passed;
the finding is item 6 below.

## Assertions, and why each one exists

| # | Assertion | What it prevents |
|---|---|---|
| 1 | `GET /healthz` returns 200 | A container that started but is not serving |
| 2 | `/healthz` body is exactly `{"status":"ok"}` | A framework adding a header, timestamp or whitespace to a "simple" response |
| 3 | `GET /w1/minimal` returns 200 | Route registered with the wrong method or prefix |
| 4 | `/w1/minimal` body is byte-identical | A serializer that reorders keys or omits defaults |
| 5 | `POST /w2/validate` valid input returns 200 | Body parsing wired to the wrong content type |
| 6 | `/w2/validate` valid response is byte-identical | Per-framework number formatting (`1.0` vs `1`) |
| 7 | reject `id=0` → 422 | Missing range validation |
| 8 | reject empty `name` → 422 | Missing presence validation |
| 9 | reject 9 tags → 422 | Missing collection bound |
| 10 | reject wrong type → 422 | A validator that coerces instead of rejecting |
| 11 | reject malformed JSON → 422 | The framework's own parser returning 400 with an HTML body |
| 12 | multibyte tag accepted → 200 | Rejecting non-ASCII input |
| 13 | multibyte checksum matches UTF-8 **byte** length | Counting characters instead of bytes |
| 14 | `GET /w3/items/42` returns 200 | DB route not wired |
| 15 | item 42 body is byte-identical | Column order or type mapping differing per driver |
| 16 | missing row → 404 | A driver returning 200 with an empty body |
| 17 | missing row body is byte-identical | An error page instead of the contract body |

## What broke on the way

Each of these produced a wrong intermediate result, so each is recorded rather
than swept up.

1. **Laravel Rust reported 16/17 three times against a stale image.**
   `docker build -t bench/laravel-rust:latest` and `docker compose build`
   created two different tags, so `compose up` restarted a 13-minute-old
   container. Fix: every service declares `image:` explicitly and every build
   goes through `docker compose build`. Assertion 11 passed on the first run
   after the stale image was eliminated.

2. **Assertion 11 failed for a real reason before the stale image was found.**
   The `Request` extractor eagerly parses JSON, so malformed input never
   reached the handler. Fix: `/w2/validate` takes
   `laravel::axum::body::Bytes` and parses it in the handler, which is what the
   other adapters do with their own parsers. The framework's global middleware
   stack is left at its defaults — removing `SpoofMethods` / `TrimStrings` /
   `ConvertEmptyStringsToNull` was a wrong hypothesis and would have measured a
   configuration no Laravel user ships.

3. **`echo v4.16.6` refuses to build on Go 1.25.** `go mod tidy` exits with
   `requires go >= 1.26.0 (running go 1.25.14; GOTOOLCHAIN=local)`. Fix: all
   three Go adapters build on `golang:1.26-bookworm`, so the Go runtime is a
   constant across Gin, Fiber and Echo rather than a per-adapter variable.

4. **Composer refuses every Laravel 11.x release.** Thirty-three `PKSA`
   advisories cover `v11.0.0 … v11.57.2`, so `composer install` exits 2 without
   ever resolving. Disabling the advisory policy to force 11.x would mean
   shipping a baseline with known vulnerabilities to make the PHP side look
   worse. Fix: pin `laravel/framework 12.75.0`. The reasoning is in
   `adapters/laravel-php/adapter.json` because it is a decision about the
   benchmark, not a build detail.

5. **Fastify parses JSON itself.** Malformed input raises
   `FST_ERR_CTP_INVALID_JSON_BODY` before any route handler runs. Fix: a
   `setErrorHandler` maps that code to 422 and the contract body.

6. **Rocket's `Json<T>` guard answers malformed JSON with 400 and an HTML
   page.** The `#[catch(422)]` catcher never fires because the rejection is a
   400, not a 422 — measured directly: `status=400 ctype=text/html`. Fix: the
   handler takes `&str` and calls `serde_json::from_str` itself, so a parse
   failure becomes the contract's 422 body. This is the same manual-validation
   rule every other adapter follows; Rocket's automatic guard is simply the one
   that disagreed with it.

7. **`pg` returns `BIGINT` as a string.** Fix: explicit `Number()` conversion,
   otherwise item 42's body fails assertion 15.

## Rule going forward

A new adapter enters measurement only with a 17/17 line in this file naming the
date, the port and the image. "Close enough" is not a category — the failing
assertion is the finding, and it is published.
