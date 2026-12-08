import { NextResponse } from "next/server";
import { pool } from "../../../../lib/db";

export const dynamic = "force-dynamic";

function notFound() {
  return NextResponse.json({ error: "not_found" }, { status: 404 });
}

export async function GET(_request, { params }) {
  // In the App Router, `params` is a Promise from Next 15 onward.
  const { id: raw } = await params;
  const id = Number(raw);

  if (!Number.isInteger(id)) {
    return notFound();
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
    return notFound();
  }

  const row = rows[0];

  return NextResponse.json({
    createdAt: row.created_at,
    email: row.email,
    // `pg` returns BIGINT (int8) as a string to avoid precision loss. The
    // contract's id is a JSON number, so it is converted explicitly.
    id: Number(row.id),
    name: row.name,
  });
}
