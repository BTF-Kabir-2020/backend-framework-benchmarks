// language: JavaScript, file: lib/db.js, runtime: Node 22, target: pg 8.23
import pg from "pg";

const { Pool } = pg;

// One pool per server process. Next reloads modules during development, so the
// pool is cached on globalThis; in production this module is evaluated once and
// the guard is a no-op.
const globalForPg = globalThis;

export const pool =
  globalForPg.__benchPool ??
  new Pool({
    connectionString:
      process.env.DATABASE_URL ?? "postgres://bench:bench@db:5432/bench",
    // 64 connections, matching the php-fpm pool and the other adapters.
    max: 64,
  });

if (!globalForPg.__benchPool) {
  globalForPg.__benchPool = pool;
}
