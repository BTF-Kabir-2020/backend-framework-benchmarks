use laravel::config::database::{ConnectionConfig, Database};
use laravel::config::{self, Env};

/// Registers the `postgres` connection. `apply_env` lets `DATABASE_URL`
/// override the placeholder, so the container's environment decides the host.
#[config::section]
fn database(env: &Env) -> Database {
    let mut database = Database::from_env(env);

    database
        .add_connection(
            "postgres",
            ConnectionConfig::new("postgres://postgres@127.0.0.1/laravel"),
        )
        .apply_env(env);

    database
}
