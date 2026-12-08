# Adapter HTTP Contract v1

Every adapter MUST implement exactly these four routes with exactly these
semantics. An adapter that cannot meet the contract is reported as failing the
contract — never silently adjusted, never given a private shortcut.

## Global rules

- Listen on `0.0.0.0`, port from `PORT` env var (default `8080`).
- No TLS, no compression, no HTTP/2 requirement, no reverse proxy in front.
- Access logging: **off** during measurement, **on** only for debugging.
- Response bodies: `Content-Type: application/json; charset=utf-8`.
- **JSON object keys MUST be emitted in ascending byte order** (canonical form).
  This makes response bodies byte-identical across languages without forcing any
  framework to enable a special serializer feature: Rust's default map is already
  ordered, JavaScript must construct the object in sorted key order. Byte
  identity matters because a difference in body size would mean two frameworks
  are being measured on different work.
- No framework banner headers (`X-Powered-By`, `Server` customization) added
  for the benchmark; leave whatever the framework emits by default and record it.
- Build in release / production mode.
- No caches warmed between runs unless the run is explicitly labelled `warm`.

## `GET /healthz`

Returns `200` with `{"status":"ok"}`. Used by the runner to gate measurement.
Must not touch the database.

## `GET /w1/minimal`

Returns `200` with exactly:

```json
{"ok":true}
```

No timestamps, no request ids, no version strings — the response must be
byte-identical across all adapters, otherwise the serializer is being measured
on different output sizes.

## `POST /w2/validate`

Request body:

```json
{"id":12345,"name":"alpha-beta","tags":["a","b","c"]}
```

Validation rules (must be enforced by the framework's own validation facility
where one exists; record which facility was used):

| Field | Rule |
|---|---|
| `id` | required, integer, `0 < id <= 1000000` |
| `name` | required, string, length 1..64 |
| `tags` | required, array of strings, 0..8 items |

On valid input, return `200`:

```json
{"checksum":3,"id":12345,"name":"alpha-beta","tagCount":3}
```

`checksum` = sum of byte lengths of all tag strings, as an integer.
(`"a"+"b"+"c"` = 1+1+1 = 3. Byte length, not character count — a multi-byte
tag must contribute its UTF-8 byte length so that every language's string
length semantics are forced to agree. `"\u00e9"` is 2 bytes in every adapter.)

On invalid input, return `422` with `{"error":"validation_failed"}`.
The runner separately probes four invalid payloads and asserts `422` each time.

## `GET /w3/items/:id`

Looks up a row in the shared `items` table by primary key and returns `200`:

```json
{"createdAt":"2026-01-01T00:00:00Z","email":"user42@example.test","id":42,"name":"item-42"}
```

Missing row → `404` with `{"error":"not_found"}`.

The query must be a parameterized primary-key lookup. No ORM caching layer may
short-circuit the database round trip; if the framework's ORM has an identity
map or query cache, it must be disabled for this workload and that must be
recorded in the adapter's `README`.

Minimum 100h/s sustained (including DB round trip) required for `oha` to
report stable percentiles; below that, the runner refuses to record a result.

## `GET /w5/order/:id` (Phase 3)

Composite: one `items` lookup, one `orders` lookup, one computed total, one
serialized response. Defined in Phase 3; adapters are not required to implement
it before then.

## Failure behaviour

All adapters must return errors as JSON with a stable shape. A framework that
panics or drops the connection on invalid input is recorded as such in the
report — that is a finding, not a reason to hide the input class.

## Adapter metadata

Each adapter directory ships `adapter.json`:

```json
{
  "framework": "axum",
  "version": "0.8.9",
  "runtime": "rust 1.99.0",
  "databaseDriver": "sqlx 0.8 (postgres)",
  "validationFacility": "custom extractor",
  "buildCommand": "cargo build --release",
  "runCommand": "./target/release/adapter",
  "notes": ""
}
```

The runner refuses to start an adapter whose `adapter.json` is missing or whose
declared framework version does not match the binary that answers `/healthz`
with its build-time version string.
