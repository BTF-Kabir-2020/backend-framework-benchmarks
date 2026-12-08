# Methodology v0.1 (draft, not yet signed off)

A benchmark is only as credible as its methodology. This document is the
contract the numbers must satisfy before they are published.

## 1. Execution environment

One environment for every adapter. Mixing environments invalidates the run.

**Decision: WSL2 Ubuntu is the single execution environment.** Rationale:

- PHP, Go, PostgreSQL and load generators are absent on the Windows host;
  installing four toolchains on Windows multiplies setup drift.
- Docker Desktop on Windows routes container traffic through a WSL2 virtual
  switch, adding latency that distorts small-request benchmarks and would
  penalize every containerized adapter differently than a native one.
- Inside a single Linux VM, loopback traffic to `127.0.0.1` avoids the virtual
  switch entirely and every adapter shares one kernel, one scheduler, one page
  cache.

The Windows host is the editor and the viewer only. Nothing is measured there.

### Caveat: a vCPU is not a physical core

WSL2 exposes 16 vCPUs for an 8-core / 16-thread CPU, but the hypervisor does not
guarantee that vCPU *n* maps to physical core *n*. `taskset` inside WSL pins to
vCPUs, not to silicon. Consequences, all of which must appear in any published
report:

- Core pinning reduces contention but cannot be proven to isolate a physical core.
- The load-generator utilisation gate (§2) measures vCPU time. That is the
  correct proxy, and it must be labelled as a proxy, not as core isolation.
- `scaling_governor` is not exposed inside WSL. The host CPU runs without a
  configurable governor. This is recorded as a fixed, uncontrollable condition.
- Absolute throughput figures carry this caveat. **Ratios between adapters remain
  valid**, because every adapter is subject to the same mapping in the same VM —
  which is precisely why this project reports ratios and refuses to publish
  absolute "requests per second on a specific redacted machine" claims as general truths.

## 2. Fairness matrix

For every measured cell, all rows below must be identical:

| Dimension | Fixed to |
|---|---|
| Hardware | x86-64 CPU (model redacted), 8C/16T, RAM redacted DDR4 |
| OS / kernel | Ubuntu on WSL2, kernel version recorded per run |
| CPU governor | `performance` |
| Worker count | 8 (one per physical core) |
| Port | loopback, same port per cell |
| Response bytes | byte-identical bodies across adapters (enforced by contract) |
| Input payload | one fixture file, checksummed |
| Database | PostgreSQL, same version, same schema, same indexes, same dataset |
| Connection pool | per-framework documented default; deviation recorded |
| Logging | off during measurement |
| Load tool | same binary, same version, same arguments |
| Warm-up | 30 s discarded |
| Measurement | 3 × 60 s per cell |
| Cool-down | 20 s between repetitions |

### The concurrency-model problem

Node.js is single-threaded by default; Rust and Go use all cores. A single
number would therefore compare a runtime model, not a framework.

**Solution: report two modes, never one.**

- `single-core` — every server pinned to one physical core, one worker. This
  measures framework and HTTP-stack overhead with the runtime model removed.
- `all-core` — every server given 8 workers or `GOMAXPROCS=8` /
  `UV_THREADPOOL_SIZE` as applicable, or clustered Node. This measures
  realistic deployment capacity.

Tables are never merged across modes. Most public benchmarks collapse these
into one chart; that is the flaw this project avoids.

### Load generator isolation

The load generator is pinned to cores 8–15, servers to cores 0–7. The runner
aborts any run where the generator process exceeds 70% of its assigned cores —
that means the instrument became the bottleneck and the number is meaningless.

## 3. Run identity

Every measurement is an immutable run directory.

```
results/raw/<run-id>/
  meta.json        # everything needed to reproduce
  load.json        # raw tool output, unmodified
  load.txt         # human-readable tool output
  server.log       # server stdout/stderr, timestamps included
  adapter.json     # copy of the adapter's declaration
  env.txt          # uname, nproc, governor, versions
```

Run ID: `YYYYMMDDTHHMMSSZ-<framework>-<version>-<workload>-c<concurrency>-r<NN>`

Example: `20261203T201500Z-axum-0.8.9-w1-c64-r01`

`meta.json` required keys (as written by `scripts/run-cell.ps1`):

```json
{
  "runId": "", "timestampUtc": "", "framework": "", "frameworkVersion": "",
  "runtime": "", "workload": "", "method": "",
  "mode": "container-bridge",
  "cpuMode": "all-core | single-core",
  "cpuSet": "", "loadCpuset": "",
  "concurrency": 50, "durationSeconds": 10, "repetitions": 3, "warmupSeconds": 5,
  "loadTool": "oha", "loadToolVersion": "1.17.0", "loadArgs": "",
  "targetUrl": "",
  "hostOs": "", "hostBuild": "", "cpu": "", "physicalCores": 0,
  "logicalCpus": 0, "ramGb": 0, "dockerVmKernel": "",
  "databaseVersion": "", "datasetRows": 0,
  "exitStatus": 0, "error": null
}
```

**`cpuMode` is the field that makes dual-mode reporting real.** It is not
copied from a command line: `run-cell.ps1` reads `HostConfig.CpusetCpus` from
the live target container and aborts when the declared mode and the observed
cpuset disagree. A run labelled `single-core` on an unpinned container, or
`all-core` on a pinned one, never reaches `results/raw/`.

**`cpuSet` is the observed cpuset**, recorded verbatim. `loadCpuset` records
the generator's pin when one was used; in `single-core` mode the generator
must not share the core under test, or the cell measures contention.

Runs recorded before this field existed carry no `cpuMode`. They are not
merged, not guessed at, and not published: `scripts/build-tables.ps1` lists
them under `Excluded runs` with the reason. Re-running the cell is the only
way back into a table.

A run missing any of these keys is deleted, not published.

## 4. Statistical protocol

- Warm-up 30 s, discarded entirely.
- 3 independent measured repetitions per cell, fresh server process per
  repetition (no shared state, no warm JIT carrying over).
- Report per repetition, then the median of the three.
- Report p50, p90, p95, p99 and max latency, plus requests/sec and error rate.
- Compute the coefficient of variation across repetitions. If CV > 5%, the cell
  is marked `unstable` and published with that label — not retried until it
  looks good.
- Never select the best run. The median is the result; all three repetitions
  ship in `results/raw/`.
- A difference between two frameworks is only called out as a difference when
  it exceeds the spread of their repetitions. Otherwise the report says
  "not distinguishable at this sample size".

## 5. Integrity checklist — gate before any number is published

- [ ] `adapter.json` present and version-matches the running binary
- [ ] Contract verification passed for all four routes
- [ ] Invalid-input probes return the specified status codes
- [ ] Response bodies byte-identical across adapters for the same workload
- [ ] Server logging confirmed off during measurement
- [ ] Generator utilisation below threshold during the run
- [ ] Three repetitions recorded, none discarded except for documented
      infrastructure failure
- [ ] `meta.json` complete
- [ ] `meta.json.cpuMode` present and equal to the observed `cpuSet`
- [ ] `all-core` and `single-core` results reported in separate tables, never
      merged and never averaged together
- [ ] The container under test runs the image this build produced: the compose
      service declares an explicit `image:` tag and the build went through
      `docker compose build`, so `docker inspect` and the built tag agree
- [ ] Raw output retained
- [ ] Dataset checksum matches across adapters

Any unchecked box means the number is not a result.

**Image-tag gate, recorded after a real failure.** `docker build -t bench/X:latest`
and `docker compose build X` write two different tags unless the service
declares `image:`. A container then keeps restarting the old tag while the new
image sits unused, and every "passing" check is a check of the previous binary.
This happened to `laravel-rust`: three contract runs reported 16/17 against a
13-minute-old image. Every service now declares `image:` explicitly, and a
contract result is only evidence for the source that produced that tag.

## 6. What is explicitly out of scope

- Absolute throughput claims that generalise beyond this host
- Synthetic microbenchmarks of functions no HTTP request ever calls
- Framework features that only exist to win benchmarks (hand-tuned
  serialization that bypasses the framework's own path)
- Any tuning applied to one adapter and not the others
- Production-readiness claims about pre-1.0 software

## 7. Reporting a negative result

If Laravel Rust fails to build, fails the contract, or is unstable, that is
recorded as the outcome of the phase with the exact error output. A failed
experiment reported honestly is a valid result; a worked-around experiment
reported as a success is fraud.

## 8. Validating a configuration variant

A labelled variant exists to isolate one variable. Before its numbers mean
anything, the variant has to be shown to actually differ — otherwise the report
publishes a negative result for a change that was never applied.

**The rule: a variant is validated by a counter delta, never by reading its
configuration.** A key the framework ignores is indistinguishable from a key
that works when you only inspect the config, and a variant that silently did
nothing produces a clean-looking "no effect" conclusion.

Procedure, as used for `laravel-php-persistent`:

1. Send a fixed number of **sequential** requests (`oha -n 200 -c 1`). At c=1
   the client is the ceiling, so the server-side counters describe one request
   instead of a queueing mixture.
2. Read `pg_stat_database` (`xact_commit`, `sessions`) before and after.
3. Compute connections and transactions per request.
4. Compare against the baseline. A connection-reuse variant must move
   `sessions`/request by an order of magnitude, or it is not in effect.

Command: `pwsh scripts/probe-connection-churn.ps1 -Service <adapter>`

**Recorded failure.** The first `laravel-php-persistent` build set a top-level
`'persistent' => true` in `config/database.php`. Laravel 12's
`PostgresConnector` reads only `$config['options']`, so the flag reached the
config array and stopped there. Measured: 205 sessions for 200 requests —
1.025 per request against the baseline's 1.020. The cell was reported as
"persistent connections do not help", which was false. With
`PDO::ATTR_PERSISTENT` inside `options` the same probe measures 0.085
connections and 2.98 transactions per request against the baseline's 1.02 and
7.03.

**Corollary for every adapter.** The same check applies to any per-request
setup cost claimed in a report: measure the counters, not the intent. On
PostgreSQL a single W3 request on the PHP baseline costs one backend fork, one
SCRAM-SHA-256 handshake, `set search_path`, the query, and two `DEALLOCATE`
statements — seven transactions for one row read. That is a property of the
deployment, and it is stated as such rather than attributed to the framework's
own code.

---

## 9. Environment saturation

A database workload is measured with **one adapter running**. This is not a
preference; it is a correction bought by a wrong result.

PostgreSQL's default `max_connections` is 100. Every adapter container keeps an
idle pool: 16 for the Java, Python, Node and Astro adapters, 32 for Django, 64
for the Go trio, fastify, Next.js, php-fpm and rocket, plus library defaults for
axum and laravel-rust. With nineteen adapters up, the sum of idle connections
exceeds the server limit, and the adapter being measured competes for the last
slots.

The symptom is not always an error. In the 36-cell sweep of 2026-12-04, W3
throughput collapsed progressively while W1/W2 stayed normal: gin 2,087,
fiber 2,434, echo 485, fastify 360, rocket **5 req/s with 100% errors**,
Next.js 468. `psql` itself answered `FATAL: sorry, too many clients already`.
The control: with every other adapter stopped (7 connections), the same rocket
cell measured **12,874.8 req/s, CV 2.33%, zero errors**.

Rules that follow:

1. Before a database cell, confirm the connection count is sane:
   `select count(*) from pg_stat_activity;`
2. A W3 cell measured with other adapters' pools open is superseded and
   re-measured, never reinterpreted.
3. The pool ceiling remains a property of the adapter under test, which is why
   `docs/fairness-audit.md` still records it.

Evidence: `results/diagnostics/2026-12-04-connection-exhaustion.md`.
## 10. One row per cell

For the same framework, workload, cpuMode and concurrency, only the newest run
is placed in a table; older runs are listed under "Excluded runs" as
superseded. This is a correctness rule, not tidiness: axum W1 c=50 measured
59,694.3 req/s in one sitting and 118,731.5 in another on the same host with
the same image and flags, both stable. The cause is unattributed, so the
tables must not show both rows as if they were independent cells, and no
report may pick the prettier one. scripts/build-tables.ps1 applies the rule
mechanically.
Re-measurement: `scripts/remeasure-w3-isolated.ps1`.
