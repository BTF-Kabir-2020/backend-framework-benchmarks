FROM rust:1-bookworm AS build

# Pinned to commits: neither crate has a tagged release.
ARG FRAMEWORK_SHA=dbacbfadd7e2ce1c9fc98879d6e1fdae55c30739
ARG VITE_SHA=2ade2ab34fe1482df152332703e648e93411a314

RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates pkg-config \
 && rm -rf /var/lib/apt/lists/*

# Not on crates.io. Cloned whole so the in-repo `macros` member resolves.
RUN git clone https://github.com/laravel/rust-framework /workspace/rust-framework \
 && cd /workspace/rust-framework \
 && git checkout "$FRAMEWORK_SHA"

# Required path dependency: `laravel-vite-rust = { path = "../vite-rust" }`.
RUN git clone https://github.com/laravel/vite-rust /workspace/vite-rust \
 && cd /workspace/vite-rust \
 && git checkout "$VITE_SHA"

# Optional inertia path dependency. The feature is disabled, so this stub is
# resolved but never compiled; it exists only so the manifest parses.
COPY vendor-stubs/inertia-laravel-rust /workspace/inertia-laravel-rust

# The framework manifest declares `publish = ["pilot"]` for Laravel's private
# registry. Cargo refuses to parse the manifest unless that registry exists in
# configuration. No dependency is fetched from it, so a reserved-TLD URL is
# enough and the upstream manifest stays unmodified.
ENV CARGO_REGISTRIES_PILOT_INDEX=sparse+https://invalid.local/pilot/

WORKDIR /workspace/app

# Dependency-cache layer. `cargo build` with an empty crate compiles the whole
# graph — framework, sqlx, axum, tokio — and that layer survives source edits.
# Without this, every change to a handler costs a full 4.5-minute rebuild.
COPY Cargo.toml ./
RUN mkdir -p src \
 && printf '' > src/lib.rs \
 && printf 'fn main() {}' > src/main.rs \
 && cargo build --release

# Only the adapter crate recompiles from here. `touch` is required: COPY
# preserves source mtimes, which can be older than the artifacts above, and
# cargo would then keep the stub binary and report success in 0.3s.
COPY src ./src
RUN touch src/main.rs src/lib.rs \
 && cargo build --release

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*

COPY --from=build /workspace/app/target/release/bench-laravel-rust /usr/local/bin/adapter

ENV APP_ENV=production \
    APP_DEBUG=false \
    SERVER_HOST=0.0.0.0 \
    SERVER_PORT=8080

EXPOSE 8080
CMD ["/usr/local/bin/adapter"]
