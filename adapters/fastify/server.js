// language: JavaScript, file: server.js, runtime: Node 22, target: Fastify 5.12, contract: adapters/CONTRACT.md v1
import Fastify from "fastify";
import pg from "pg";

const { Pool } = pg;

const pool = new Pool({
  connectionString:
    process.env.DATABASE_URL ?? "postgres://bench:bench@db:5432/bench",
  // 64 connections, matching the php-fpm pool and the other adapters.
  max: 64,
});

const app = Fastify({
  // The contract requires access logging off during measurement.
  logger: false,
  disableRequestLogging: true,
});

// Fastify parses the JSON body before the handler runs and answers a malformed
// body with `FST_ERR_CTP_INVALID_JSON_BODY` and status 400. The contract wants
// 422 with {"error":"validation_failed"}, so that one error code is remapped.
// Nothing else is rewritten: a real failure stays a 500.
app.setErrorHandler((error, request, reply) => {
  if (error.code === "FST_ERR_CTP_INVALID_JSON_BODY") {
    return reply.code(422).send({ error: "validation_failed" });
  }

  return reply.code(error.statusCode ?? 500).send({ error: "internal_error" });
});

app.get("/healthz", async () => ({ status: "ok" }));

app.get("/w1/minimal", async () => ({ ok: true }));

app.post("/w2/validate", async (request, reply) => {
  const payload = request.body;

  const failed = () =>
    reply.code(422).send({ error: "validation_failed" });

  if (payload === null || typeof payload !== "object" || Array.isArray(payload)) {
    return failed();
  }

  const { id, name, tags } = payload;

  if (!Number.isInteger(id) || id < 1 || id > 1_000_000) {
    return failed();
  }

  // Code-point count, matching PHP's mb_strlen and Go's rune count. A plain
  // `name.length` would be UTF-16 code units and disagree on astral characters.
  if (typeof name !== "string" || [...name].length < 1 || [...name].length > 64) {
    return failed();
  }

  if (!Array.isArray(tags) || tags.length > 8) {
    return failed();
  }

  let checksum = 0;

  for (const tag of tags) {
    if (typeof tag !== "string") {
      return failed();
    }

    // Byte length, not code units: the contract's checksum is UTF-8 bytes.
    checksum += Buffer.byteLength(tag, "utf8");
  }

  // Key insertion order is the canonical order: checksum, id, name, tagCount.
  return { checksum, id, name, tagCount: tags.length };
});

app.get("/w3/items/:id", async (request, reply) => {
  const id = Number(request.params.id);

  if (!Number.isInteger(id)) {
    return reply.code(404).send({ error: "not_found" });
  }

  // Same SQL as every adapter: PostgreSQL formats the timestamp, so no adapter
  // needs a date library and every body is byte-identical.
  const { rows } = await pool.query(
    `SELECT id, name, email,
            to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS created_at
       FROM items
      WHERE id = $1`,
    [id],
  );

  if (rows.length === 0) {
    return reply.code(404).send({ error: "not_found" });
  }

  const row = rows[0];

  return {
    createdAt: row.created_at,
    email: row.email,
    // `pg` returns BIGINT (int8) as a string to avoid precision loss. The
    // contract's id is a JSON number, so it is converted explicitly.
    id: Number(row.id),
    name: row.name,
  };
});

const port = Number(process.env.PORT ?? 8080);

await app.listen({ host: "0.0.0.0", port });
