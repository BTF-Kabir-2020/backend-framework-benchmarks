// language: Java, file: Main.java, runtime: JDK 21, target: Vert.x 4.5 (vertx-web + vertx-pg-client)
//
// *This is the only non-blocking adapter in the Java set: the event loop never
//  waits on PostgreSQL, so the pool size is the concurrency ceiling rather than
//  the thread count. It is a different concurrency model, not a tuned version of
//  the other two, and it is reported as such.*
//
// *Vert.x writes a Buffer with whatever content type the handler sets; the
//  charset is set explicitly here because w2 counts UTF-8 bytes.*
package bench;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;
import io.vertx.core.Vertx;
import io.vertx.core.buffer.Buffer;
import io.vertx.ext.web.Router;
import io.vertx.ext.web.RoutingContext;
import io.vertx.pgclient.PgConnectOptions;
import io.vertx.pgclient.PgPool;
import io.vertx.sqlclient.PoolOptions;
import io.vertx.sqlclient.Row;
import io.vertx.sqlclient.RowSet;
import io.vertx.sqlclient.Tuple;

import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

public class Main {

    private static final ObjectMapper M = new ObjectMapper()
            .configure(SerializationFeature.ORDER_MAP_ENTRIES_BY_KEYS, true);

    private static final String W3_SQL =
            "SELECT id, name, email, "
          + "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at "
          + "FROM items WHERE id = $1";

    private static void json(RoutingContext ctx, Object payload, int status) {
        try {
            byte[] body = M.writeValueAsBytes(payload);
            ctx.response()
                    .setStatusCode(status)
                    .putHeader("Content-Type", "application/json; charset=utf-8")
                    .end(Buffer.buffer(body));
        } catch (Exception e) {
            ctx.response().setStatusCode(500)
                    .putHeader("Content-Type", "application/json; charset=utf-8")
                    .end("{\"error\":\"serialize_failed\"}");
        }
    }

    private static void failed(RoutingContext ctx) {
        json(ctx, Map.of("error", "validation_failed"), 422);
    }

    private static void notFound(RoutingContext ctx) {
        json(ctx, Map.of("error", "not_found"), 404);
    }

    public static void main(String[] args) {
        Vertx vertx = Vertx.vertx();

        PgConnectOptions connect = new PgConnectOptions()
                .setHost(env("DB_HOST", "db"))
                .setPort(Integer.parseInt(env("DB_PORT", "5432")))
                .setDatabase(env("DB_DATABASE", "bench"))
                .setUser(env("DB_USERNAME", "bench"))
                .setPassword(env("DB_PASSWORD", "bench"))
                .setCachePreparedStatements(true);

        PoolOptions poolOptions = new PoolOptions()
                .setMaxSize(Integer.parseInt(env("PG_POOL_MAX", "16")));

        PgPool pool = PgPool.pool(vertx, connect, poolOptions);

        Router router = Router.router(vertx);

        router.get("/healthz").handler(ctx -> json(ctx, Map.of("status", "ok"), 200));
        router.get("/w1/minimal").handler(ctx -> json(ctx, Map.of("ok", true), 200));

        router.post("/w2/validate").handler(ctx ->
                ctx.request().body().onSuccess(buf -> validate(ctx, buf)).onFailure(err -> failed(ctx)));

        router.get("/w3/items/:id").handler(ctx -> {
            String raw = ctx.pathParam("id");
            if (raw == null || raw.isEmpty() || !raw.chars().allMatch(Character::isDigit)) {
                notFound(ctx);
                return;
            }
            long id;
            try {
                id = Long.parseLong(raw);
            } catch (NumberFormatException e) {
                notFound(ctx);
                return;
            }

            pool.preparedQuery(W3_SQL).execute(Tuple.of(id)).onComplete(ar -> {
                if (ar.failed()) {
                    // Surface the driver error once: a bare 500 with no cause makes a
                    // contract failure unattributable, and this adapter's whole job is
                    // to be attributable.
                    ar.cause().printStackTrace();
                    json(ctx, Map.of("error", "internal"), 500);
                    return;
                }
                RowSet<Row> rows = ar.result();
                if (rows.size() == 0) {
                    notFound(ctx);
                    return;
                }
                Row row = rows.iterator().next();
                Map<String, Object> out = new LinkedHashMap<>();
                out.put("createdAt", row.getString("created_at"));
                out.put("email", row.getString("email"));
                out.put("id", row.getLong("id"));
                out.put("name", row.getString("name"));
                json(ctx, out, 200);
            });
        });

        vertx.createHttpServer().requestHandler(router).listen(Integer.parseInt(env("PORT", "8080")), "0.0.0.0");
    }

    private static void validate(RoutingContext ctx, Buffer buf) {
        if (buf == null || buf.length() == 0) {
            failed(ctx);
            return;
        }
        JsonNode root;
        try {
            root = M.readTree(buf.getBytes());
        } catch (Exception e) {
            failed(ctx);
            return;
        }
        if (root == null || !root.isObject()) {
            failed(ctx);
            return;
        }

        JsonNode idNode = root.get("id");
        if (idNode == null || !idNode.isIntegralNumber() || !idNode.canConvertToLong()) {
            failed(ctx);
            return;
        }
        long id = idNode.asLong();
        if (id < 1L || id > 1_000_000L) {
            failed(ctx);
            return;
        }

        JsonNode nameNode = root.get("name");
        if (nameNode == null || !nameNode.isTextual()) {
            failed(ctx);
            return;
        }
        String name = nameNode.textValue();
        int cp = name.codePointCount(0, name.length());
        if (cp < 1 || cp > 64) {
            failed(ctx);
            return;
        }

        JsonNode tagsNode = root.get("tags");
        if (tagsNode == null || !tagsNode.isArray() || tagsNode.size() > 8) {
            failed(ctx);
            return;
        }

        int checksum = 0;
        for (JsonNode tag : tagsNode) {
            if (!tag.isTextual()) {
                failed(ctx);
                return;
            }
            checksum += tag.textValue().getBytes(StandardCharsets.UTF_8).length;
        }

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("checksum", checksum);
        out.put("id", id);
        out.put("name", name);
        out.put("tagCount", tagsNode.size());
        json(ctx, out, 200);
    }

    private static String env(String key, String fallback) {
        String v = System.getenv(key);
        return (v == null || v.isEmpty()) ? fallback : v;
    }
}
