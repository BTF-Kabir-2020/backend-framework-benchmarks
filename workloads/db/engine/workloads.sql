-- Database engine track — the ten measured workloads.
--
-- Every statement below is the exact text both engines receive. Parameters are
-- positional ($1, $2, ...) and supplied by the driver; nothing is interpolated,
-- so no engine sees a different statement.
--
-- Naming: db-01-point-lookup ... db-10-analytical.
-- Read workloads run against a loaded, ANALYZEd dataset. Write workloads run
-- against bench_writes, which no read workload touches.
--
-- Driver contract (scripts/db-run.ps1):
--   * one prepared statement per workload, prepared once before warm-up
--   * warm-up phase discarded
--   * measured phase: fixed duration, fixed client concurrency
--   * every write workload is followed by the correctness check in
--     workloads/db/engine/checksum.sql

-- ---------------------------------------------------------------------------
-- db-01-point-lookup
-- One row by primary key. Isolates B-tree probe + tuple fetch + wire round trip.
-- Parameter: $1 = order id, 1..1000000
-- ---------------------------------------------------------------------------
SELECT id, customer_id, amount, status,
       to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
  FROM bench_orders
 WHERE id = $1;

-- ---------------------------------------------------------------------------
-- db-02-range-query
-- Index range scan on a timestamp column, ordered, limited.
-- Parameter: $1 = start timestamptz (e.g. '2024-06-01T00:00:00Z')
-- ---------------------------------------------------------------------------
SELECT id, customer_id, amount, created_at
  FROM bench_orders
 WHERE created_at >= $1::timestamptz
   AND created_at <  ($1::timestamptz + interval '1 hour')
 ORDER BY created_at
 LIMIT 50;

-- ---------------------------------------------------------------------------
-- db-03-aggregation
-- Full-table scan with a hash aggregate. No parameter.
-- ---------------------------------------------------------------------------
SELECT status,
       count(*)              AS order_count,
       sum(amount)           AS total_amount,
       avg(amount)           AS avg_amount,
       min(amount)           AS min_amount,
       max(amount)           AS max_amount
  FROM bench_orders
 GROUP BY status
 ORDER BY status;

-- ---------------------------------------------------------------------------
-- db-04-join
-- Three-table inner join with a filter and a limit. Exercises join order and
-- the choice between hash and nested loop.
-- Parameter: $1 = customer id, 1..100000
-- ---------------------------------------------------------------------------
SELECT c.id            AS customer_id,
       c.country,
       o.id            AS order_id,
       o.amount,
       count(i.id)     AS item_count,
       sum(i.quantity * i.unit_price) AS items_total
  FROM bench_customers c
  JOIN bench_orders      o ON o.customer_id = c.id
  JOIN bench_order_items i ON i.order_id    = o.id
 WHERE c.id = $1
   AND o.status IN (1, 2, 3)
 GROUP BY c.id, c.country, o.id, o.amount
 ORDER BY o.id
 LIMIT 25;

-- ---------------------------------------------------------------------------
-- db-05-insert
-- Two shapes, measured separately:
--   db-05a  single-row insert, one transaction per row
--   db-05b  batch insert, 100 rows per transaction
-- Parameters for the batch: $1..$300 (id, order_id, note triples) — the driver
-- builds the tuple list from the same arithmetic the dataset uses, so the
-- inserted content is identical on both engines.
-- ---------------------------------------------------------------------------
INSERT INTO bench_writes (id, order_id, note, updated_at)
VALUES ($1, $2, $3, now());

-- ---------------------------------------------------------------------------
-- db-06-update
-- Single-row update by primary key on an existing row. Parameter: $1 = id
-- ---------------------------------------------------------------------------
UPDATE bench_writes
   SET note = note || '-u',
       updated_at = now()
 WHERE id = $1;

-- ---------------------------------------------------------------------------
-- db-07-transaction
-- One logical unit per client iteration:
--   BEGIN;
--     SELECT ... FOR UPDATE on one order
--     UPDATE that order's amount
--     INSERT one order item
--   COMMIT;
-- Commit latency is the measured quantity; this workload is where
-- synchronous_commit and fsync policy show up. Durability settings are recorded
-- per engine and left at their defaults.
-- Parameters: $1 = order id, $2 = item id, $3 = product id
-- ---------------------------------------------------------------------------
BEGIN;
SELECT id, amount
  FROM bench_orders
 WHERE id = $1
   FOR UPDATE;
UPDATE bench_orders SET amount = amount + 0.01 WHERE id = $1;
INSERT INTO bench_order_items (id, order_id, product_id, quantity, unit_price)
VALUES ($1, $2, $3, 1, 1.00);
COMMIT;

-- ---------------------------------------------------------------------------
-- db-08-concurrent-connections
-- Not a single statement: N client connections, each running db-01 once, with
-- N ramped 1, 8, 32, 64, 128, 256. Measures connection cost and memory per
-- connection. PGRust uses threads where PostgreSQL forks a process, so this
-- cell measures an architectural difference on purpose and is reported as such.
-- Statement: identical to db-01.
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- db-09-mixed-oltp
-- 80% reads / 20% writes against the same rows, driven by the client so the
-- ratio is enforced by the harness rather than by a server-side random().
-- Read:  db-01 with a rotating id
-- Write: UPDATE bench_orders SET status = status WHERE id = $1  (no-op write,
--        same row, same value: measures write path without changing data)
-- The ratio is recorded in meta.json as readWriteRatio.
-- ---------------------------------------------------------------------------
SELECT id, customer_id, amount, status
  FROM bench_orders
 WHERE id = $1;

UPDATE bench_orders
   SET status = status
 WHERE id = $1;

-- ---------------------------------------------------------------------------
-- db-10-analytical
-- Wide scan with a window function and multiple aggregates. This is the shape
-- PGRust's vectorized executor is built for. Row tables only: pgrcolumnar is a
-- separate, labelled experiment and is never folded into this cell.
-- No parameter.
-- ---------------------------------------------------------------------------
WITH per_customer AS (
    SELECT customer_id,
           count(*)      AS events,
           sum(value)    AS total_value,
           avg(value)    AS avg_value,
           max(created_at) AS last_seen
      FROM bench_events
     WHERE kind BETWEEN 0 AND 19
     GROUP BY customer_id
)
SELECT customer_id,
       events,
       total_value,
       avg_value,
       row_number() OVER (ORDER BY total_value DESC) AS value_rank,
       last_seen
  FROM per_customer
 ORDER BY total_value DESC
 LIMIT 100;
