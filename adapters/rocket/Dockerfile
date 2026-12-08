FROM rust:1-bookworm AS build

WORKDIR /src

# Dependency-cache layer: an empty main compiles the whole graph (rocket, sqlx,
# tokio) once. `touch` after COPY is required because COPY preserves source
# mtimes, which can be older than the artifacts and would leave the stub binary.
COPY Cargo.toml ./
RUN mkdir -p src \
 && printf 'fn main() {}' > src/main.rs \
 && cargo build --release

COPY src ./src
RUN touch src/main.rs \
 && cargo build --release

FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*

COPY --from=build /src/target/release/bench-rocket /usr/local/bin/adapter

ENV PORT=8080
EXPOSE 8080
CMD ["/usr/local/bin/adapter"]
