-- Database engine track — dataset and correctness checksums.
--
-- Two jobs:
--   1. prove both engines received the identical dataset before measuring
--   2. prove write workloads left the expected state behind
--
-- Every expression here is deterministic and uses only functions both engines
-- must provide (md5, string_agg, lpad, to_char). If PGRust diverges on one of
-- these, the divergence is itself a compatibility finding and is recorded.
--
-- Run: psql -v ON_ERROR_STOP=1 -f workloads/db/engine/checksum.sql

\timing off
\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- 1. Structural fingerprint
-- ---------------------------------------------------------------------------
SELECT 'bench_products'    AS table_name, count(*) AS rows FROM bench_products
UNION ALL SELECT 'bench_customers',   count(*) FROM bench_customers
UNION ALL SELECT 'bench_orders',      count(*) FROM bench_orders
UNION ALL SELECT 'bench_order_items', count(*) FROM bench_order_items
UNION ALL SELECT 'bench_events',      count(*) FROM bench_events
ORDER BY table_name;

-- Aggregate values. A single differing row in a summed column changes the sum,
-- so this catches generator drift between engines.
SELECT 'orders' AS table_name,
       sum(id)             AS sum_id,
       sum(amount)         AS sum_amount,
       sum(status)         AS sum_status,
       min(created_at)     AS min_created,
       max(created_at)     AS max_created
  FROM bench_orders
UNION ALL
SELECT 'order_items',
       sum(id),
       sum(unit_price),
       sum(quantity),
       NULL,
       NULL
  FROM bench_order_items
UNION ALL
SELECT 'events',
       sum(id),
       sum(value),
       sum(kind),
       min(created_at),
       max(created_at)
  FROM bench_events
ORDER BY table_name;

-- Content checksum over a fixed sample: every 1000th row, in primary-key order,
-- all fields concatenated and hashed. Ordering matters — string_agg without
-- ORDER BY is not stable across engines and would produce a false mismatch.
SELECT 'bench_orders' AS sample_checksum,
       md5(string_agg(
             id || '|' || customer_id || '|' || amount || '|' || status || '|' ||
             to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
             ',' ORDER BY id
           )) AS checksum,
       count(*) AS sampled_rows
  FROM bench_orders
 WHERE id % 1000 = 0
UNION ALL
SELECT 'bench_events',
       md5(string_agg(
             id || '|' || customer_id || '|' || kind || '|' || value || '|' || payload,
             ',' ORDER BY id
           )),
       count(*)
  FROM bench_events
 WHERE id % 1000 = 0
UNION ALL
SELECT 'bench_customers',
       md5(string_agg(
             id || '|' || name || '|' || email || '|' || country,
             ',' ORDER BY id
           )),
       count(*)
  FROM bench_customers
 WHERE id % 100 = 0;

-- ---------------------------------------------------------------------------
-- 2. Write correctness
-- Run after db-05 (insert) and db-06 (update). Expected values depend on the
-- client's parameters, so the driver compares these against what it inserted
-- rather than against a hard-coded constant.
-- ---------------------------------------------------------------------------
SELECT count(*)          AS written_rows,
       count(DISTINCT id) AS distinct_ids,
       sum(id)           AS sum_id,
       md5(string_agg(id || '|' || order_id || '|' || note, ',' ORDER BY id)) AS write_checksum
  FROM bench_writes;

-- db-06 appends '-u' once per successful update. A count above zero with no
-- matching suffix means the update path silently failed while reporting success.
SELECT count(*) FILTER (WHERE note LIKE '%-u')   AS updated_rows,
       count(*) FILTER (WHERE note NOT LIKE '%-u') AS untouched_rows
  FROM bench_writes;

-- ---------------------------------------------------------------------------
-- 3. Engine identity, recorded with every result set
-- ---------------------------------------------------------------------------
SELECT version() AS engine_version;
SHOW server_version;
SHOW synchronous_commit;
SHOW fsync;
SHOW full_page_writes;
SHOW default_transaction_isolation;
SHOW max_connections;
