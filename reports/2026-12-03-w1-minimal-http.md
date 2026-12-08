# W1 — Minimal HTTP, first measured result

**Run date:** 2026-12-03 (UTC)
**Status:** valid under methodology v0.1, with two labelled caveats (§6)
**Adapters:** axum 0.8, node-native 22.19.0 (control), express 5.3
**Not included:** Laravel Rust, Laravel PHP, any Go adapter, any database workload

---

## 1. What was measured

`GET /w1/minimal` returning the fixed body `{"ok":true}` (11 bytes).
No database. No validation. No middleware beyond what each framework adds by
default. This isolates the HTTP stack and the runtime, nothing else.

Protocol: `oha` 1.17.0, 50 concurrent connections, 10 s per repetition, 5
repetitions, 5 s warm-up discarded, fresh process per cell, servers and load
generator on the same Docker bridge network. Median of five reported; all raw
JSON in `results/raw/<run-id>/rep*.json`.

Two modes, per `docs/methodology.md`:

- **all-core** — servers unrestricted, up to 16 vCPUs
- **single-core** — every server pinned to vCPU 0 via `--cpuset-cpus=0`

The second mode exists because Node uses one core by default and Rust uses all
of them. Comparing them unrestricted measures core count, not framework cost.

---

## 2. Results — all-core (servers unrestricted)

| Framework | Median req/s | CV | p50 | p99 | Errors |
|---|---:|---:|---:|---:|---:|
| axum | **87,276** | 7.14% ⚠ | 0.44 ms | 2.31 ms | 0% |
| node-native | 8,850 | 0.85% | 5.34 ms | 10.46 ms | 0% |
| express | 3,864 | 1.57% | 11.89 ms | 24.09 ms | 0% |

⚠ axum exceeds the 5% CV gate and is published as **unstable**. Its p50 is
stable across repetitions (0.42–0.51 ms) but throughput swings 73.7k–91.7k.
Cause not yet isolated; see §6.

## 3. Results — single-core (every server pinned to one vCPU)

| Framework | Median req/s | CV | p50 | p99 | Errors |
|---|---:|---:|---:|---:|---:|
| axum | **16,986** | 3.13% | 2.11 ms | 56.03 ms | 0% |
| node-native | 9,198 | 1.76% | 5.14 ms | 10.18 ms | 0% |
| express | 3,792 | 4.98% | 11.62 ms | 25.90 ms | 0% |

## 4. The headline that did not survive

The naive comparison — axum vs express, unrestricted — is **22.6×**.

On an equal core budget the same comparison is **4.5×**.

| Comparison | all-core | single-core |
|---|---:|---:|
| axum ÷ express | 22.59× | 4.48× |
| axum ÷ node-native | 9.86× | 1.85× |
| node-native ÷ express | 2.29× | 2.43× |

Roughly **80% of the 22.6× gap was core count, not framework design.** A
benchmark that publishes only the first number is not measuring what it claims
to measure.

## 5. What the numbers actually say

**5.1 The Express framework layer costs ~2.3–2.4× over native Node.**
Consistent across both modes (2.29× unrestricted, 2.43× pinned). This is a real
property of Express 5's request path, not a measurement artifact, because the
control shares the same runtime, the same container, the same database driver
and the same response bytes.

**5.2 Node's throughput is essentially unchanged by the core restriction**
(8,850 → 9,198 req/s; 3,864 → 3,792). That is the expected signature of a
single-threaded runtime and it validates the dual-mode design: the single-core
column is the only fair one for Node, and the all-core column is the only fair
one for a multi-threaded runtime. Neither column alone is the answer.

**5.3 Axum's tail latency collapses when pinned to one core.**
p99 goes from 2.31 ms to 56.03 ms — a 24× increase — while p50 only goes from
0.44 ms to 2.11 ms. The async runtime keeps median latency low and pushes the
cost into the tail, where 50 concurrent connections queue behind a single
executor. Node's tail is flat (10.46 ms → 10.18 ms) because its event loop
already assumes one thread and its scheduling is tuned for exactly this case.

This is the finding a throughput-only chart cannot show, and it is the kind of
result that matters in production: a service with a 56 ms p99 under 50
concurrent connections behaves differently from one with 2 ms, even when the
medians look close.

**5.4 Axum scales to 5.14× on 16 vCPUs, not 16×.** From 16,986 (one vCPU) to
87,276 (sixteen vCPUs) is 5.14× — about 32% scaling efficiency. Two candidate
explanations, and this run cannot separate them:

- the 16 vCPUs are 8 physical cores with SMT, so the ceiling is far below 16×
- the load generator runs on the same host and competes for the same silicon

The second is the more likely dominant cause at 87k req/s. **This is an open
question, not a finding.**

## 6. Limitations of this result

1. **W1 is a floor measurement, not a framework verdict.** It measures HTTP
   parsing, routing and serialization of an 11-byte constant. It says nothing
   about validation, ORM cost, connection pooling, or real application logic.
2. **The axum all-core cell is unstable** (CV 7.14%). Treat 87,276 as
   "somewhere between 74k and 92k", not as a precise figure. The single-core
   cell is stable and is the more trustworthy of the two.
3. **The load generator may be the bottleneck in all-core mode.** No
   generator-side CPU measurement was taken. Until it is, the 87k figure is an
   upper bound on what this harness can observe, not a property of Axum.
4. **Container bridge networking**, not loopback. Every adapter pays the same
   veth tax, so ratios survive, but absolute numbers are lower than a
   host-loopback measurement would give.
5. **vCPU is not a physical core.** WSL2 does not guarantee the mapping.
   `--cpuset-cpus=0` pins to one logical CPU, which is the correct definition
   for this comparison, but it is not a claim about silicon.
6. **This is not Laravel Rust.** No number in this report concerns the
   framework the project exists to evaluate.

## 7. Next

1. Measure generator-side CPU during the all-core run (`docker stats` sampled
   at 1 Hz) to settle §5.
2. Re-run axum all-core with 9 repetitions to pull CV under the gate.
3. W2 (validation) across the same three adapters.
4. W3 (database) once the pool configuration is audited per adapter.
5. Then Laravel Rust and Laravel PHP — the pair the project actually exists for.

---

### Integrity statement

Every number above is the median of five independent repetitions whose raw JSON
is retained in `results/raw/`. No run was discarded for being unflattering. The
unstable cell is labelled unstable rather than re-run until it improved. The
one comparison that flattered Rust the most (22.6×) is reported alongside the
one that does not (4.5×), and the second is identified as the fairer of the two.
