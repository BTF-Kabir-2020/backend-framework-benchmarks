// language: Java, file: BenchController.java, runtime: JDK 21, target: Spring Boot 3.4
//
// *Byte identity is the hard part in Java. Jackson sorts map entries only when
//  ORDER_MAP_ENTRIES_BY_KEYS is enabled; Map.of() has no meaningful iteration
//  order, so without that flag two builds of the same code can emit different
//  key orderings and the response stops being byte-comparable with the other
//  adapters.*
//
// *@RequestBody byte[] is used instead of a DTO on purpose: a typed binding
//  throws HttpMessageNotReadableException on malformed JSON, and Spring's
//  default handler answers 400 with its own body. The contract requires 422
//  with {"error":"validation_failed"}.*
package bench;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.SerializationFeature;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

@RestController
public class BenchController {

    private static final MediaType JSON = MediaType.parseMediaType("application/json; charset=utf-8");

    private static final String W3_SQL =
            "SELECT id, name, email, "
          + "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at "
          + "FROM items WHERE id = ?";

    private final JdbcTemplate jdbc;
    private final ObjectMapper mapper;

    public BenchController(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
        this.mapper = new ObjectMapper()
                .configure(SerializationFeature.ORDER_MAP_ENTRIES_BY_KEYS, true);
    }

    private ResponseEntity<byte[]> json(Object payload, int status) {
        try {
            return ResponseEntity.status(status).contentType(JSON).body(mapper.writeValueAsBytes(payload));
        } catch (Exception e) {
            return ResponseEntity.status(500).contentType(JSON)
                    .body("{\"error\":\"serialize_failed\"}".getBytes(StandardCharsets.UTF_8));
        }
    }

    private ResponseEntity<byte[]> failed() {
        return json(Map.of("error", "validation_failed"), 422);
    }

    @GetMapping("/healthz")
    public ResponseEntity<byte[]> healthz() {
        return json(Map.of("status", "ok"), 200);
    }

    @GetMapping("/w1/minimal")
    public ResponseEntity<byte[]> w1Minimal() {
        return json(Map.of("ok", true), 200);
    }

    @PostMapping("/w2/validate")
    public ResponseEntity<byte[]> w2Validate(@RequestBody(required = false) byte[] body) {
        if (body == null || body.length == 0) {
            return failed();
        }

        JsonNode root;
        try {
            root = mapper.readTree(body);
        } catch (Exception e) {
            return failed();
        }
        if (root == null || !root.isObject()) {
            return failed();
        }

        JsonNode idNode = root.get("id");
        if (idNode == null || !idNode.isIntegralNumber() || !idNode.canConvertToLong()) {
            return failed();
        }
        long id = idNode.asLong();
        if (id < 1L || id > 1_000_000L) {
            return failed();
        }

        JsonNode nameNode = root.get("name");
        if (nameNode == null || !nameNode.isTextual()) {
            return failed();
        }
        String name = nameNode.textValue();
        int codePoints = name.codePointCount(0, name.length());
        if (codePoints < 1 || codePoints > 64) {
            return failed();
        }

        JsonNode tagsNode = root.get("tags");
        if (tagsNode == null || !tagsNode.isArray() || tagsNode.size() > 8) {
            return failed();
        }

        int checksum = 0;
        for (JsonNode tag : tagsNode) {
            if (!tag.isTextual()) {
                return failed();
            }
            // UTF-8 byte length. String.length() is UTF-16 units and would count
            // an emoji as 2 where every other adapter counts 4.
            checksum += tag.textValue().getBytes(StandardCharsets.UTF_8).length;
        }

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("checksum", checksum);
        out.put("id", id);
        out.put("name", name);
        out.put("tagCount", tagsNode.size());
        return json(out, 200);
    }

    @GetMapping("/w3/items/{id}")
    public ResponseEntity<byte[]> w3Item(@PathVariable("id") String rawId) {
        if (rawId.isEmpty() || !rawId.chars().allMatch(Character::isDigit)) {
            return json(Map.of("error", "not_found"), 404);
        }

        long id;
        try {
            id = Long.parseLong(rawId);
        } catch (NumberFormatException e) {
            return json(Map.of("error", "not_found"), 404);
        }

        List<Map<String, Object>> rows = jdbc.query(
                W3_SQL,
                (rs, rowNum) -> {
                    Map<String, Object> row = new LinkedHashMap<>();
                    row.put("createdAt", rs.getString("created_at"));
                    row.put("email", rs.getString("email"));
                    row.put("id", rs.getLong("id"));
                    row.put("name", rs.getString("name"));
                    return row;
                },
                id);

        if (rows.isEmpty()) {
            return json(Map.of("error", "not_found"), 404);
        }
        return json(rows.get(0), 200);
    }
}
