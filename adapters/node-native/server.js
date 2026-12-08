// Node.js native http control adapter.
// Purpose: separate "the Node runtime is slow here" from "Express adds overhead".
// Same contract, same database access, no framework layer.

const http = require('http');
const { Pool } = require('pg');

const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  max: 16,
});

const ITEM_SQL =
  "SELECT id, name, email, " +
  "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at " +
  'FROM items WHERE id = $1';

function send(res, code, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(code, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

function validateFailed(res) {
  return send(res, 422, { error: 'validation_failed' });
}

const server = http.createServer((req, res) => {
  const path = req.url.split('?')[0];

  if (req.method === 'GET' && path === '/healthz') {
    return send(res, 200, { status: 'ok' });
  }

  if (req.method === 'GET' && path === '/w1/minimal') {
    return send(res, 200, { ok: true });
  }

  if (req.method === 'POST' && path === '/w2/validate') {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      let body;
      try {
        body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      } catch {
        return validateFailed(res);
      }

      if (!body || typeof body !== 'object' || Array.isArray(body)) return validateFailed(res);

      const { id, name, tags } = body;
      if (!Number.isInteger(id) || id <= 0 || id > 1000000) return validateFailed(res);
      if (typeof name !== 'string' || name.length < 1 || name.length > 64) return validateFailed(res);
      if (!Array.isArray(tags) || tags.length > 8) return validateFailed(res);
      if (!tags.every((t) => typeof t === 'string')) return validateFailed(res);

      const checksum = tags.reduce((sum, t) => sum + Buffer.byteLength(t, 'utf8'), 0);
      return send(res, 200, { checksum, id, name, tagCount: tags.length });
    });
    return undefined;
  }

  if (req.method === 'GET' && path.startsWith('/w3/items/')) {
    const id = Number(path.slice('/w3/items/'.length));
    if (!Number.isInteger(id)) return send(res, 404, { error: 'not_found' });

    pool
      .query(ITEM_SQL, [id])
      .then((result) => {
        if (result.rowCount === 0) return send(res, 404, { error: 'not_found' });
        const row = result.rows[0];
        return send(res, 200, {
          createdAt: row.created_at,
          email: row.email,
          id: Number(row.id),
          name: row.name,
        });
      })
      .catch(() => send(res, 500, { error: 'db_error' }));
    return undefined;
  }

  return send(res, 404, { error: 'not_found' });
});

const port = Number(process.env.PORT || 8080);
server.listen(port, '0.0.0.0', () => {
  console.log(`bench-node-native listening on ${port}`);
});
