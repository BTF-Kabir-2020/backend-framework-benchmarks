# Laravel Rust adapter

HTTP contract v1 implementation for `laravel/rust-framework`, served by its own
Axum-based server. This directory exists to measure Laravel Rust under the same
request, payload and database as every other adapter.

**Status:** pre-1.0 framework, no tagged release. Everything here is pinned to a
commit so a result can be reproduced.

---

## 1. Pins

| Component | Pin | Why |
|---|---|---|
| `laravel/rust-framework` | commit `dbacbfadd7e2ce1c9fc98879d6e1fdae55c30739` (2026-11-14) | no tagged release exists |
| `laravel/vite-rust` | commit `2ade2ab34fe1482df152332703e648e93411a314` | required path sibling, no release consumed |
| `inertia-laravel-rust` | manifest stub, never compiled | not public; feature is disabled |
| Rust toolchain | `rust:1-bookworm` (rustc 1.99.1) | framework declares `rust-version = "1.99"` |
| sqlx | 0.9.1, `tls-rustls-ring` | no OpenSSL in the runtime image |

`Cargo.toml` uses `default-features = false` plus `database-postgres`. That drops
`inertia` and `minijinja`, which this adapter does not use and which would pull
the stub and extra compile time.

---

## 2. Build blockers and how they are resolved

These are properties of the upstream project, not of this adapter. They are
recorded so the next person does not rediscover them.

### 2.1 `publish = ["pilot"]` breaks manifest parsing

The framework manifest declares a private registry:

```toml
publish = ["pilot"]
```

Cargo refuses to parse any manifest that names a registry missing from its
configuration, and the error points at the dependency rather than the cause:

```
failed to parse manifest at `/workspace/rust-framework/Cargo.toml`
Caused by: registry index was not found in any configuration: `pilot`
```

**Resolution:** define the registry. No crate is fetched from it, so a reserved
TLD is sufficient and the upstream manifest stays byte-identical:

```dockerfile
ENV CARGO_REGISTRIES_PILOT_INDEX=sparse+https://invalid.local/pilot/
```

Editing the upstream manifest would have worked too, but it would make this
adapter's build diverge from what any other consumer of the framework sees.

### 2.2 Required sibling: `../vite-rust`

```toml
laravel-vite-rust = { path = "../vite-rust", version = "0.1.0", registry = "pilot" }
```

A path dependency resolves outside the clone, so a plain `git clone` of the
framework is not buildable on its own:

```
error: no matching package named `laravel-vite-rust` found
location searched: /workspace/vite-rust
```

**Resolution:** clone `laravel/vite-rust` at a pinned SHA into `/workspace/vite-rust`.
The framework's own `Cargo.lock` records `laravel-vite-rust` as a workspace member,
which confirms the intended layout.

### 2.3 Optional sibling: `../inertia-laravel-rust`

```toml
inertia-laravel-rust = { path = "../inertia-laravel-rust", version = "0.1.0",
                         registry = "pilot", default-features = false,
                         features = ["axum", "ssr"], optional = true }
```

The repository is not publicly reachable, but the dependency is `optional = true`
and this adapter disables the `inertia` feature. Cargo still resolves the path
before feature selection, so the directory must exist.

**Resolution:** `vendor-stubs/inertia-laravel-rust/` is a manifest-only crate
with an empty `lib.rs`. It is copied into `/workspace/inertia-laravel-rust` and
is never compiled. If the real repository becomes public, delete the stub and
clone it at a pin instead — nothing else changes.

---

## 3. Runtime configuration

| Variable | Value | Note |
|---|---|---|
| `SERVER_HOST` | `0.0.0.0` | framework default is `127.0.0.1`, unreachable from the load generator |
| `SERVER_PORT` | `8080` | mapped to `18083` on the host |
| `DATABASE_URL` | `postgres://bench:bench@db:5432/bench` | same database as every other adapter |
| `APP_KEY` | throwaway base64 constant | framework requires one; it protects nothing in this adapter |

Routes are registered with `routing.routes(...)`, which applies no URI prefix and
no middleware group. The contract paths are exact: `/healthz`, `/w1/minimal`,
`/w2/validate`, `/w3/items/{id}`.

---

## 4. Contract deviations

None in the response body. Two deliberate implementation choices:

1. **Response bodies are `#[derive(Serialize)]` structs, not `json!` macros.**
   Key order is then declaration order regardless of whether any dependency
   enables `serde_json/preserve_order`. A macro-based body would order keys by
   feature unification, which changes between builds.
2. **Manual JSON decode and explicit checks instead of `Valid<T>`.** The
   framework's validation failure body differs from the contract's
   `{"error":"validation_failed"}` with status 422, and the contract is the
   comparison surface. Validation logic is identical to every other adapter.

---

## 5. Build and run

```sh
docker build -t bench/laravel-rust:latest adapters/laravel-rust
docker compose up -d laravel-rust
docker run --rm --network host ghcr.io/hatoo/oha:latest \
  -z 5s -c 10 http://localhost:18083/w1/minimal
```

Contract check:

```sh
sh scripts/verify-contract.sh http://localhost:18083
```

Expect `passed: 17 failed: 0` before any measurement is taken.

---

## 6. Known fragility

The framework has 336 open issues and no tagged release. Every item below is a
place where an upgrade will break this adapter, and each one is contained in a
single file:

| Surface | File | Breaks when |
|---|---|---|
| Application bootstrap and routing | `src/lib.rs` | `Application::configure().with_routing(...)` changes |
| Request body access | `src/routes/api.rs` | `Request::content()` returns a different type |
| Path parameters | `src/routes/api.rs` | `Params<T>` extractor changes |
| Database access | `src/routes/api.rs` | `db::query!`, `select_one_as`, `FromRow` change |
| Server binding | `src/main.rs` | `SERVER_HOST` / `SERVER_PORT` handling changes |

An API change is a repair to one file, not a rewrite. That is the whole point of
keeping the adapter thin.
