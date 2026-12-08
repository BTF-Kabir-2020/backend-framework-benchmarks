# Contributing

This project publishes numbers. That single fact drives every rule below: a
contribution that cannot be reproduced is not accepted, and a contribution that
changes a number without changing the evidence behind it is rejected.

## 1. The one hard gate: the adapter contract

Every adapter must satisfy [`adapters/CONTRACT.md`](adapters/CONTRACT.md) and pass

```bash
sh scripts/verify-contract.sh http://localhost:<port>
```

with **17/17**. An adapter that passes 16 is not "close" — the failing assertion
is the finding, and it is recorded as such (see
[`reports/2026-12-04-contract-sweep.md`](reports/2026-12-04-contract-sweep.md),
where seven real failures are documented with their fixes).

The contract's two rules that break naive implementations:

1. **Keys are emitted in ascending byte order**, sorted by the serializer — not
   by source order. In Java that means
   `SerializationFeature.ORDER_MAP_ENTRIES_BY_KEYS`; in Python
   `json.dumps(..., sort_keys=True)`; in JavaScript a stable rewriter over
   `JSON.stringify`, because that function preserves insertion order.
2. **`checksum` is the sum of UTF-8 byte lengths.** `String.length()` in Java is
   UTF-16 units; `String.prototype.length` in JavaScript is the same. Both
   disagree with the contract on emoji and astral characters.

## 2. Adding an adapter

```
adapters/<name>/
├── Dockerfile
├── adapter.json        # required, see §3
└── ... source
```

Then:

1. Add a compose service with an **explicit `image:` tag**:
   `image: bench/<name>:latest`. Without it, `docker build -t` and
   `docker compose build` write different tags and a container can restart an
   older image while the new one sits unused. That mistake already produced
   three false 16/17 contract runs in this repository.
2. Pick the next free port. Current map:

   | ports | group |
   |---|---|
   | 18080–18082 | Rust (axum), Node (express, node-native) |
   | 18083–18084, 18091 | PHP (laravel-rust, laravel-php, persistent variant) |
   | 18085–18087 | Go (gin, fiber, echo) |
   | 18088–18090 | Node (fastify), Rust (rocket), Next.js |
   | 18092–18094 | Java (spring-boot, javalin, vertx) |
   | 18095–18097 | Python (fastapi, django, flask) |
   | 18098 | Astro |
   | 18100–18101 | Database track (db18, pgrust) |

3. Add the entry to the `$targets` map in
   [`scripts/measure-phase1.ps1`](scripts/measure-phase1.ps1) **before** any
   measurement, so the adapter can be measured by name.
4. Write `adapter.json` (§3).
5. Open the pull request with the contract output pasted in full.

### Rules for the adapter source itself

- **Validate by hand.** A framework's own validator makes the comparison a
  comparison of validators, and it usually answers a malformed body with the
  framework's status and body (`400` + HTML in Rocket, Spring, Django forms).
  The contract requires `422 {"error":"validation_failed"}`.
- **No caching of `w3`.** No identity map, no result cache, no ORM-level
  primary-key cache. One real round trip per request. This is why the Django
  adapter uses `connection.cursor()` instead of a `QuerySet`.
- **No access logging, no compression.** Both change the measured path.
- **Declare the deviation** in `adapter.json` when one is unavoidable, with the
  reason. Hiding a deviation invalidates the cell.

## 3. `adapter.json`

Every adapter carries one. Minimum fields:

```json
{
  "framework": "...",
  "version": "...",
  "runtime": "language + base image + server",
  "databaseDriver": "driver, pool library, pool size",
  "validationFacility": "what validates, and why it is manual if it is",
  "serialization": "how key order and encoding are guaranteed",
  "buildCommand": "...",
  "runCommand": "...",
  "workerModel": "...",
  "notes": "..."
}
```

`version` is read from the pinned dependency, not from memory. A range such as
`^5` is acceptable **only** if the resolved version from the build is written
into the file afterwards.

## 4. Evidence rules

These are not style preferences; each one caught a wrong result in this repo.

1. **No number without a raw run.** A figure may appear in a report only if
   `results/raw/<run-id>/` exists with `meta.json`, `rep*.json` and
   `summary.json`.
2. **No unlabelled CPU mode.** `scripts/run-cell.ps1` reads the container's live
   cpuset and aborts on a mismatch with the declared `-CpuMode`.
   `scripts/build-tables.ps1` refuses to place a run without `cpuMode` into a
   table and lists it as excluded, with the reason.
3. **A configuration variant needs a counter.** If a change claims to alter
   connection behaviour, prove it from the database side — connections per
   request, statements per request — before believing it. See
   [`docs/methodology.md`](docs/methodology.md) §8, where a `persistent`
   variant was measured as inert (205 sessions / 200 requests, identical to
   baseline) because Laravel 12's `PostgresConnector` merges only
   `$config['options']`.
4. **Do not merge tracks.** Database-only measurements, backends-on-PostgreSQL
   measurements, and backend×engine measurements are three separate reports and
   never one leaderboard. PostgreSQL 17.x (backend track) and 18.6 (database
   track) are never compared.
5. **Do not restate a vendor claim as this project's result.** The "18×" figure
   is quoted with its primary source and analysed
   (recorded in diagnostics), never adopted.
6. **Gzip, HTTP/2 and keep-alive are variables, not defaults.** If you change
   one, it is a new measured variant with its own adapter directory and its own
   `adapter.json`.

## 5. Scripts

PowerShell scripts must be **UTF-8 with BOM**; PowerShell 5.1 reads a BOM-less
file as ANSI and mangles em dashes into `�?"`. Verify before committing:

```powershell
$p = 'scripts/whatever.ps1'
$enc = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($p, [System.IO.File]::ReadAllText($p), $enc)
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errors) | Out-Null
if ($errors.Count) { $errors | ForEach-Object { $_.Message } } else { 'parse: ok' }
```

`-File` passes an array argument as a single string. Invoke scripts from a
session instead:

```powershell
& .\scripts\measure-phase1.ps1 -Frameworks @('axum','gin') -Workloads @('w1') -Mode all-core
```

## 6. Pull request checklist

- [ ] `sh scripts/verify-contract.sh` → 17/17, output pasted in the PR
- [ ] `adapter.json` present and every field filled with a real value
- [ ] compose service has an explicit `image:` tag
- [ ] port registered in the `README.md` table and in `measure-phase1.ps1`
- [ ] any deviation from the contract declared in `adapter.json` with its reason
- [ ] if a number changed: the raw run directory is included, `cpuMode` is set,
      and the report says which run it cites
- [ ] `.ps1` files are UTF-8 with BOM and parse clean

## 7. What is not accepted

- A benchmark number without a run directory behind it.
- A "faster" claim produced by measuring two different operating points and
  calling the ratio a framework property.
- An adapter that disables durability, changes isolation level, or reduces the
  database's work to look better, without that being its own labelled variant.
- Deleting an inconvenient run. Incomplete runs are indexed as incomplete; the
  invalid attempt stays in the ledger.

Accuracy over hype. Reproducibility over impressive numbers.
