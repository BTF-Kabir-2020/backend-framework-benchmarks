// language: TypeScript, file: [id].ts, target: Astro endpoint
import type { APIRoute } from 'astro';
import pg from 'pg';
import { json } from '../../../lib/json';

export const prerender = false;

// *A module-level pool, created once per server process. `pg` exports CJS, so the
//  default import is the safe form under ESM.*
const { Pool } = pg;

const pool = new Pool({
  host: process.env.DB_HOST ?? 'db',
  port: Number(process.env.DB_PORT ?? 5432),
  database: process.env.DB_DATABASE ?? 'bench',
  user: process.env.DB_USERNAME ?? 'bench',
  password: process.env.DB_PASSWORD ?? 'bench',
  max: Number(process.env.PG_POOL_MAX ?? 16),
});

const W3_SQL =
  "SELECT id, name, email, " +
  'to_char(created_at AT TIME ZONE \'UTC\', \'YYYY-MM-DD"T"HH24:MI:SS"Z"\') AS created_at ' +
  'FROM items WHERE id = $1';

export const GET: APIRoute = async ({ params }) => {
  const raw = params.id ?? '';
  if (!/^\d+$/.test(raw)) {
    return json({ error: 'not_found' }, 404);
  }

  const result = await pool.query(W3_SQL, [Number(raw)]);
  if (result.rowCount === 0) {
    return json({ error: 'not_found' }, 404);
  }

  const row = result.rows[0];
  return json({
    createdAt: row.created_at,
    email: row.email,
    id: Number(row.id),
    name: row.name,
  });
};
