-- Database engine track — baseline schema and deterministic dataset.
-- Applies identically to PostgreSQL 18.6 and PGRust 0.4-beta.
--
-- Determinism rule: no random(), no setseed(), no clock. Every generated value
-- is an arithmetic function of the row number, so both engines receive exactly
-- the same bytes regardless of session state or execution order. A dataset that
-- depends on RNG is a dataset that cannot be checksum-compared.
--
-- Row counts (fixed, recorded in meta.json as datasetRows):
--   bench_products    10,000
--   bench_customers  100,000
--   bench_orders   1,000,000
--   bench_order_items 2,000,000
--   bench_events   1,000,000
--   bench_writes           0  (write target, filled by the write workloads)
--
-- Load:  psql -v ON_ERROR_STOP=1 -f workloads/db/engine/schema.sql

\timing off
\set ON_ERROR_STOP on

DROP TABLE IF EXISTS bench_order_items;
DROP TABLE IF EXISTS bench_orders;
DROP TABLE IF EXISTS bench_events;
DROP TABLE IF EXISTS bench_customers;
DROP TABLE IF EXISTS bench_products;
DROP TABLE IF EXISTS bench_writes;

CREATE TABLE bench_products (
    id        bigint PRIMARY KEY,
    name      text   NOT NULL,
    category  integer NOT NULL,
    price     numeric(10, 2) NOT NULL
);

CREATE TABLE bench_customers (
    id         bigint PRIMARY KEY,
    name       text   NOT NULL,
    email      text   NOT NULL,
    country    char(2) NOT NULL,
    created_at timestamptz NOT NULL
);

CREATE TABLE bench_orders (
    id          bigint PRIMARY KEY,
    customer_id bigint NOT NULL REFERENCES bench_customers (id),
    amount      numeric(12, 2) NOT NULL,
    status      smallint NOT NULL,
    created_at  timestamptz NOT NULL
);

CREATE TABLE bench_order_items (
    id         bigint PRIMARY KEY,
    order_id   bigint NOT NULL REFERENCES bench_orders (id),
    product_id bigint NOT NULL REFERENCES bench_products (id),
    quantity   smallint NOT NULL,
    unit_price numeric(10, 2) NOT NULL
);

CREATE TABLE bench_events (
    id          bigint PRIMARY KEY,
    customer_id bigint NOT NULL REFERENCES bench_customers (id),
    kind        smallint NOT NULL,
    value       integer NOT NULL,
    payload     text NOT NULL,
    created_at  timestamptz NOT NULL
);

-- Write target. Kept out of every read workload so insert and update timing is
-- not distorted by read-driven cache warming of the same pages.
CREATE TABLE bench_writes (
    id         bigint PRIMARY KEY,
    order_id   bigint NOT NULL,
    note       text NOT NULL,
    updated_at timestamptz NOT NULL
);

-- ---------------------------------------------------------------------------
-- Deterministic data
-- ---------------------------------------------------------------------------

INSERT INTO bench_products (id, name, category, price)
SELECT g,
       'product-' || lpad(g::text, 5, '0'),
       (g % 50)::integer,
       ((g % 9973) + 1)::numeric(10, 2) / 100
  FROM generate_series(1, 10000) AS g;

INSERT INTO bench_customers (id, name, email, country, created_at)
SELECT g,
       'customer-' || lpad(g::text, 6, '0'),
       'customer' || g || '@example.test',
       (ARRAY['US','DE','GB','FR','NL','JP','BR','IN','CA','AU'])[(g % 10) + 1],
       timestamptz '2024-01-01 00:00:00+00' + ((g % 63072000) * interval '1 second')
  FROM generate_series(1, 100000) AS g;

INSERT INTO bench_orders (id, customer_id, amount, status, created_at)
SELECT g,
       (g % 100000) + 1,
       (((g * 37) % 500000) + 100)::numeric(12, 2) / 100,
       (g % 6)::smallint,
       timestamptz '2024-01-01 00:00:00+00' + ((g % 63072000) * interval '1 second')
  FROM generate_series(1, 1000000) AS g;

INSERT INTO bench_order_items (id, order_id, product_id, quantity, unit_price)
SELECT g,
       (g % 1000000) + 1,
       ((g * 13) % 10000) + 1,
       ((g % 9) + 1)::smallint,
       ((((g * 13) % 10000) + 1) % 9973 + 1)::numeric(10, 2) / 100
  FROM generate_series(1, 2000000) AS g;

INSERT INTO bench_events (id, customer_id, kind, value, payload, created_at)
SELECT g,
       (g % 100000) + 1,
       (g % 20)::smallint,
       ((g::bigint * 7919) % 100000)::integer,
       'event-' || lpad(g::text, 7, '0') || '-payload-' || lpad(((g * 31) % 1000)::text, 3, '0'),
       timestamptz '2024-01-01 00:00:00+00' + ((g % 63072000) * interval '1 second')
  FROM generate_series(1, 1000000) AS g;

-- ---------------------------------------------------------------------------
-- Indexes — identical on both engines, created after the load so the load
-- itself is not part of any measured workload.
-- ---------------------------------------------------------------------------

CREATE INDEX bench_orders_customer_idx   ON bench_orders (customer_id);
CREATE INDEX bench_orders_created_idx    ON bench_orders (created_at);
CREATE INDEX bench_orders_status_idx     ON bench_orders (status);
CREATE INDEX bench_items_order_idx       ON bench_order_items (order_id);
CREATE INDEX bench_items_product_idx     ON bench_order_items (product_id);
CREATE INDEX bench_events_customer_idx   ON bench_events (customer_id);
CREATE INDEX bench_events_created_idx    ON bench_events (created_at);
CREATE INDEX bench_events_kind_idx       ON bench_events (kind);

-- ---------------------------------------------------------------------------
-- Statistics. ANALYZE is run explicitly on both engines before measuring so
-- the planner starts from the same information.
-- ---------------------------------------------------------------------------

ANALYZE bench_products;
ANALYZE bench_customers;
ANALYZE bench_orders;
ANALYZE bench_order_items;
ANALYZE bench_events;
ANALYZE bench_writes;
