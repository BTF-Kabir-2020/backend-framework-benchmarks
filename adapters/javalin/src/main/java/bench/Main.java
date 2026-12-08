// language: Java, file: Main.java, runtime: JDK 21, target: Javalin 6.4 (embedded Jetty)
//
// *Javalin writes strings with the platform default charset unless the content
//  type carries one. Setting it once on the context keeps the UTF-8 byte counts
//  in w2 correct for multi-byte tags.*
package bench;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;
import com.zaxxer.hikari.HikariConfig;
import com.zaxxer.hikari.HikariDataSource;
import io.javalin.Javalin;
import io.javalin.http.Context;

import java.nio.charset.StandardCharsets;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public class Main {

    private static final ObjectMapper M = new ObjectMapper()
            .configure(SerializationFeature.ORDER_MAP_ENTRIES_BY_KEYS, true);

    private static final String W3_SQL =
            "SELECT id, name, email, "
          + "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at "
          + "FROM items WHERE id = ?";

    private static final String MULTI_SQL =
            "SELECT id, name, email, "
          + "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at "
          + "FROM items WHERE id = ANY(?::bigint[]) ORDER BY id";

    private static final String PAGE_SQL =
            "SELECT id, name, email, "
          + "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at "
          + "FROM items ORDER BY id LIMIT ? OFFSET ?";

    private static final String CUSTOMER_SQL =
            "SELECT id, name, country FROM bench_customers WHERE id = ?";

    private static final String ORDERS_SQL =
            "SELECT id, amount::text, status, "
          + "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at "
          + "FROM bench_orders WHERE customer_id = ? ORDER BY created_at DESC, id DESC LIMIT 10";

    private static final String AGG_SQL =
            "SELECT count(*) AS order_count, coalesce(sum(amount), 0)::text AS total "
          + "FROM bench_orders WHERE customer_id = ?";

    private static HikariDataSource ds;

    private static void json(Context ctx, Object payload, int status) {
        try {
            ctx.status(status);
            ctx.contentType("application/json; charset=utf-8");
            ctx.result(M.writeValueAsBytes(payload));
        } catch (Exception e) {
            ctx.status(500);
            ctx.contentType("application/json; charset=utf-8");
            ctx.result("{\"error\":\"serialize_failed\"}".getBytes(StandardCharsets.UTF_8));
        }
    }

    private static void failed(Context ctx) {
        json(ctx, Map.of("error", "validation_failed"), 422);
    }

    private static Map<String, Object> itemMap(ResultSet rs) throws Exception {
        Map<String, Object> row = new LinkedHashMap<>();
        row.put("createdAt", rs.getString("created_at"));
        row.put("email", rs.getString("email"));
        row.put("id", rs.getLong("id"));
        row.put("name", rs.getString("name"));
        return row;
    }

    public static void main(String[] args) {
        HikariConfig cfg = new HikariConfig();
        cfg.setJdbcUrl("jdbc:postgresql://" + env("DB_HOST", "db") + ":" + env("DB_PORT", "5432")
                + "/" + env("DB_DATABASE", "bench"));
        cfg.setUsername(env("DB_USERNAME", "bench"));
        cfg.setPassword(env("DB_PASSWORD", "bench"));
        cfg.setMaximumPoolSize(Integer.parseInt(env("PG_POOL_MAX", "16")));
        cfg.setMinimumIdle(1);
        cfg.setAutoCommit(true);
        cfg.setPoolName("bench-pool");
        ds = new HikariDataSource(cfg);

        Javalin app = Javalin.create(config -> {
            config.showJavalinBanner = false;
            config.http.defaultContentType = "application/json; charset=utf-8";
            config.jetty.modifyServer(server -> server.setStopAtShutdown(false));
        });

        app.get("/healthz", ctx -> json(ctx, Map.of("status", "ok"), 200));
        app.get("/w1/minimal", ctx -> json(ctx, Map.of("ok", true), 200));

        app.post("/w2/validate", ctx -> {
            byte[] body = ctx.bodyAsBytes();
            if (body == null || body.length == 0) {
                failed(ctx);
                return;
            }
            JsonNode root;
            try {
                root = M.readTree(body);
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
        });

        app.get("/w3/items/{id}", ctx -> {
            String raw = ctx.pathParam("id");
            if (raw.isEmpty() || !raw.chars().allMatch(Character::isDigit)) {
                json(ctx, Map.of("error", "not_found"), 404);
                return;
            }

            long id;
            try {
                id = Long.parseLong(raw);
            } catch (NumberFormatException e) {
                json(ctx, Map.of("error", "not_found"), 404);
                return;
            }

            Map<String, Object> row = null;
            try (Connection c = ds.getConnection();
                 PreparedStatement ps = c.prepareStatement(W3_SQL)) {
                ps.setLong(1, id);
                try (ResultSet rs = ps.executeQuery()) {
                    if (rs.next()) {
                        row = new LinkedHashMap<>();
                        row.put("createdAt", rs.getString("created_at"));
                        row.put("email", rs.getString("email"));
                        row.put("id", rs.getLong("id"));
                        row.put("name", rs.getString("name"));
                    }
                }
            } catch (Exception e) {
                json(ctx, Map.of("error", "internal"), 500);
                return;
            }

            if (row == null) {
                json(ctx, Map.of("error", "not_found"), 404);
                return;
            }
            json(ctx, row, 200);
        });

        app.get("/w3/items", ctx -> {
            String ids = ctx.queryParam("ids");
            if (ids != null) {
                String[] parts = ids.split(",", -1);
                if (parts.length == 0 || parts.length > 100) {
                    failed(ctx);
                    return;
                }
                Long[] arr = new Long[parts.length];
                for (int i = 0; i < parts.length; i++) {
                    long v;
                    try {
                        v = Long.parseLong(parts[i].trim());
                    } catch (NumberFormatException e) {
                        failed(ctx);
                        return;
                    }
                    if (v < 1 || v > 1_000_000) {
                        failed(ctx);
                        return;
                    }
                    arr[i] = v;
                }
                try (Connection c = ds.getConnection();
                     PreparedStatement ps = c.prepareStatement(MULTI_SQL)) {
                    ps.setArray(1, c.createArrayOf("bigint", arr));
                    try (ResultSet rs = ps.executeQuery()) {
                        List<Map<String, Object>> items = new ArrayList<>();
                        while (rs.next()) items.add(itemMap(rs));
                        Map<String, Object> out = new LinkedHashMap<>();
                        out.put("count", items.size());
                        out.put("items", items);
                        json(ctx, out, 200);
                    }
                } catch (Exception e) {
                    json(ctx, Map.of("error", "internal"), 500);
                }
                return;
            }

            int limit = 20;
            String l = ctx.queryParam("limit");
            if (l != null) {
                try {
                    limit = Integer.parseInt(l);
                } catch (NumberFormatException e) {
                    failed(ctx);
                    return;
                }
                if (limit < 1 || limit > 100) {
                    failed(ctx);
                    return;
                }
            }
            int offset = 0;
            String o = ctx.queryParam("offset");
            if (o != null) {
                try {
                    offset = Integer.parseInt(o);
                } catch (NumberFormatException e) {
                    failed(ctx);
                    return;
                }
                if (offset < 0 || offset > 1_000_000) {
                    failed(ctx);
                    return;
                }
            }

            try (Connection c = ds.getConnection();
                 PreparedStatement ps = c.prepareStatement(PAGE_SQL)) {
                ps.setInt(1, limit);
                ps.setInt(2, offset);
                try (ResultSet rs = ps.executeQuery()) {
                    List<Map<String, Object>> items = new ArrayList<>();
                    while (rs.next()) items.add(itemMap(rs));
                    Map<String, Object> out = new LinkedHashMap<>();
                    out.put("items", items);
                    out.put("limit", limit);
                    out.put("offset", offset);
                    json(ctx, out, 200);
                }
            } catch (Exception e) {
                json(ctx, Map.of("error", "internal"), 500);
            }
        });

        app.get("/w5/customers/{id}/summary", ctx -> {
            long id;
            try {
                id = Long.parseLong(ctx.pathParam("id"));
            } catch (NumberFormatException e) {
                json(ctx, Map.of("error", "not_found"), 404);
                return;
            }

            try (Connection c = ds.getConnection()) {
                Map<String, Object> customer = null;
                try (PreparedStatement ps = c.prepareStatement(CUSTOMER_SQL)) {
                    ps.setLong(1, id);
                    try (ResultSet rs = ps.executeQuery()) {
                        if (rs.next()) {
                            customer = new LinkedHashMap<>();
                            customer.put("country", rs.getString("country"));
                            customer.put("id", rs.getLong("id"));
                            customer.put("name", rs.getString("name"));
                        }
                    }
                }
                if (customer == null) {
                    json(ctx, Map.of("error", "not_found"), 404);
                    return;
                }

                List<Map<String, Object>> orders = new ArrayList<>();
                try (PreparedStatement ps = c.prepareStatement(ORDERS_SQL)) {
                    ps.setLong(1, id);
                    try (ResultSet rs = ps.executeQuery()) {
                        while (rs.next()) {
                            Map<String, Object> o = new LinkedHashMap<>();
                            o.put("amount", rs.getString(2));
                            o.put("createdAt", rs.getString(4));
                            o.put("id", rs.getLong(1));
                            o.put("status", rs.getShort(3));
                            orders.add(o);
                        }
                    }
                }

                long orderCount;
                String total;
                try (PreparedStatement ps = c.prepareStatement(AGG_SQL)) {
                    ps.setLong(1, id);
                    try (ResultSet rs = ps.executeQuery()) {
                        rs.next();
                        orderCount = rs.getLong(1);
                        total = rs.getString(2);
                    }
                }

                Map<String, Object> out = new LinkedHashMap<>();
                out.put("customer", customer);
                out.put("orderCount", orderCount);
                out.put("orders", orders);
                out.put("total", total);
                json(ctx, out, 200);
            } catch (Exception e) {
                json(ctx, Map.of("error", "internal"), 500);
            }
        });

        app.start("0.0.0.0", Integer.parseInt(env("PORT", "8080")));
    }

    private static String env(String key, String fallback) {
        String v = System.getenv(key);
        return (v == null || v.isEmpty()) ? fallback : v;
    }
}
