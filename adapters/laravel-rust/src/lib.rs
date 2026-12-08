pub mod config;
pub mod routes;

use laravel::foundation::ApplicationBuilder;
use laravel::Application;

/// `routes` (not `api`) registers the route file with no URI prefix and no
/// middleware group. The contract paths are exact: `/healthz`, `/w1/minimal`,
/// `/w2/validate`, `/w3/items/{id}`.
///
/// No middleware is removed here. The framework's global stack is left exactly
/// as `MiddlewareConfig::default()` builds it, so this adapter runs the same
/// default pipeline a fresh Laravel Rust application runs. The contract's
/// malformed-body rule is met in the handler instead, by extracting `Bytes`
/// rather than `Request`: see `routes::api::validate`.
pub fn configure() -> ApplicationBuilder {
    Application::configure().with_routing(|routing, _| {
        routing.routes(routes::api::routes);
    })
}
