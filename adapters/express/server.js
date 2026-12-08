// Express adapter for backend-framework-benchmarks.
// Implements adapters/CONTRACT.md v1 exactly. No framework-specific shortcuts.

const express = require('express');
const { Pool } = require('pg');

const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '64kb' }));

const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  max: 16,
});

const ITEM_SQL =
  "SELECT id, name, email, " +
  "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at " +
  'FROM items WHERE id = $1';

// P3-01 variants: multi-row lookup and
// pagination on the same route, chosen by which query parameter is present.
const MULTI_SQL =
  "SELECT id, name, email, " +
  "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at " +
  'FROM items WHERE id = ANY($1::bigint[]) ORDER BY id';

const PAGE_SQL =
  "SELECT id, name, email, " +
  "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at " +
  'FROM items ORDER BY id LIMIT $1 OFFSET $2';

// W5 (P3-07): three queries in one request. SQL is identical to the axum
// adapter's, including the column aliases.
const CUSTOMER_SQL = 'SELECT id, name, country FROM bench_customers WHERE id = $1';

const ORDERS_SQL =
  "SELECT id, amount::text, status, " +
  "to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at " +
  'FROM bench_orders WHERE customer_id = $1 ' +
  'ORDER BY created_at DESC, id DESC LIMIT 10';

const CUSTOMER_AGG_SQL =
  'SELECT count(*) AS order_count, coalesce(sum(amount), 0)::text AS total ' +
  'FROM bench_orders WHERE customer_id = $1';

// Keys in ascending byte order, id as a number (pg returns bigint as string).
function rowBody(row) {
  return { createdAt: row.created_at, email: row.email, id: Number(row.id), name: row.name };
}

function validationFailed(res) {
  return res.status(422).json({ error: 'validation_failed' });
}

app.get('/healthz', (req, res) => res.json({ status: 'ok' }));

app.get('/w1/minimal', (req, res) => res.json({ ok: true }));

app.post('/w2/validate', (req, res) => {
  const body = req.body;
  if (!body || typeof body !== 'object' || Array.isArray(body)) return validationFailed(res);

  const { id, name, tags } = body;

  if (!Number.isInteger(id) || id <= 0 || id > 1000000) return validationFailed(res);
  if (typeof name !== 'string' || name.length < 1 || name.length > 64) return validationFailed(res);
  if (!Array.isArray(tags) || tags.length > 8) return validationFailed(res);
  if (!tags.every((t) => typeof t === 'string')) return validationFailed(res);

  const checksum = tags.reduce((sum, t) => sum + Buffer.byteLength(t, 'utf8'), 0);

  // Canonical key order: ascending byte order, matching every other adapter.
  return res.json({ checksum, id, name, tagCount: tags.length });
});

app.get('/w3/items', async (req, res) => {
  try {
    if (req.query.ids !== undefined) {
      const ids = [];
      for (const part of String(req.query.ids).split(',')) {
        const v = Number(part.trim());
        if (!Number.isInteger(v) || v < 1 || v > 1000000) return validationFailed(res);
        ids.push(v);
      }
      if (ids.length === 0 || ids.length > 100) return validationFailed(res);

      const result = await pool.query(MULTI_SQL, [ids]);
      const items = result.rows.map(rowBody);
      return res.json({ count: items.length, items });
    }

    const limit = req.query.limit === undefined ? 20 : Number(req.query.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > 100) return validationFailed(res);
    const offset = req.query.offset === undefined ? 0 : Number(req.query.offset);
    if (!Number.isInteger(offset) || offset < 0 || offset > 1000000) return validationFailed(res);

    const result = await pool.query(PAGE_SQL, [limit, offset]);
    return res.json({ items: result.rows.map(rowBody), limit, offset });
  } catch (err) {
    return res.status(500).json({ error: 'db_error' });
  }
});

app.get('/w3/items/:id', async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id)) return res.status(404).json({ error: 'not_found' });

  try {
    const result = await pool.query(ITEM_SQL, [id]);
    if (result.rowCount === 0) return res.status(404).json({ error: 'not_found' });

    const row = result.rows[0];
    return res.json({
      createdAt: row.created_at,
      email: row.email,
      id: Number(row.id),
      name: row.name,
    });
  } catch (err) {
    return res.status(500).json({ error: 'db_error' });
  }
});

app.get('/w5/customers/:id/summary', async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id)) return res.status(404).json({ error: 'not_found' });

  try {
    const customer = await pool.query(CUSTOMER_SQL, [id]);
    if (customer.rowCount === 0) return res.status(404).json({ error: 'not_found' });
    const c = customer.rows[0];

    const orders = await pool.query(ORDERS_SQL, [id]);
    const agg = await pool.query(CUSTOMER_AGG_SQL, [id]);

    return res.json({
      customer: { country: c.country, id: Number(c.id), name: c.name },
      orderCount: Number(agg.rows[0].order_count),
      orders: orders.rows.map((o) => ({
        amount: o.amount,
        createdAt: o.created_at,
        id: Number(o.id),
        status: o.status,
      })),
      total: agg.rows[0].total,
    });
  } catch (err) {
    return res.status(500).json({ error: 'db_error' });
  }
});

// Malformed JSON must surface as 422 per the contract, not Express's default 400.
app.use((err, req, res, next) => {
  if (err && (err.type === 'entity.parse.failed' || err.status === 400)) {
    return res.status(422).json({ error: 'validation_failed' });
  }
  return res.status(500).json({ error: 'internal' });
});

const port = Number(process.env.PORT || 8080);
app.listen(port, '0.0.0.0', () => {
  console.log(`bench-express listening on ${port}`);
});
