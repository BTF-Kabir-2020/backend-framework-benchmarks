FROM rust:1.98.1-bookworm AS build
WORKDIR /app
COPY Cargo.toml ./
COPY src ./src
RUN cargo build --release

FROM rust:1.98.1-bookworm
COPY --from=build /app/target/release/bench-hyper /usr/local/bin/adapter
ENV BIND=0.0.0.0:8080
EXPOSE 8080
CMD ["/usr/local/bin/adapter"]
