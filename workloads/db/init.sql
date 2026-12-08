-- Shared dataset for every adapter. Identical rows, identical values,
-- identical timestamp format. Do not tune per-adapter.
CREATE TABLE IF NOT EXISTS items (
    id          BIGSERIAL PRIMARY KEY,
    name        TEXT        NOT NULL,
    email       TEXT        NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL
);

INSERT INTO items (id, name, email, created_at)
SELECT g,
       'item-' || g,
       'user' || g || '@example.test',
       TIMESTAMPTZ '2026-01-01 00:00:00+00'
FROM generate_series(1, 10000) AS g
ON CONFLICT (id) DO NOTHING;

SELECT setval('items_id_seq', 10000);

CREATE INDEX IF NOT EXISTS items_name_idx ON items (name);
