# Profiling (P3-08)

What was attempted, what produced data, and what did not. Nothing here is a
ranking; a profile explains where time goes inside one adapter.

## Go: CPU profile captured

`go-native` (Go standard library control) was profiled through `net/http/pprof`
on a **separate admin port**, enabled only when `PPROF_ADDR` is set. The
measured adapter and its compose service are untouched: with the variable
unset there is no second listener at all.

Procedure:

1. A dedicated container of the same image, `bench-go-native-pprof`, with
   `PPROF_ADDR=:6060`.
2. `oha -z 25s -c 50` against `GET /w1/minimal` on its normal port.
3. `go tool pprof -top -seconds 10 http://bench-go-native-pprof:6060/debug/pprof/profile`

Result (`results/diagnostics/pprof-go-native.txt`, 10.01 s wall, 34.78 s of
samples = 347.61% CPU):

| flat | function |
|---:|---|
| 47.76% | `internal/runtime/syscall/linux.Syscall6` |
| 2.53% | `runtime.futex` |
| 0.92% | `runtime.nextFreeFast` |

Reading: for a minimal HTTP handler the time is dominated by the syscall path -
socket reads and writes - not by application code. That is what a control
adapter should look like, and it is the baseline a framework's profile would be
compared against. The 347% CPU is expected: the Go runtime runs across cores.

## Rust: perf produced no samples on this host

Two methods were tried against `axum` while `oha` loaded it:

1. `perf record -F 199 -g -p <host pid>` from a privileged container with
   `--pid=host`.
2. `perf record -a -F 199 -g` (system-wide), filtered afterwards for the adapter
   binary.

Both wrote a `perf.data` that `perf report` refuses with
**`The data has no samples!`** (files kept: `perf-axum.data`,
`perf-go-native.data`). `perf stat -e task-clock true` does work in the same
container, so perf itself is functional - it is sampling of the target that
yields nothing here. The cause is not established, so it is recorded as a
limitation rather than explained away.

A Rust CPU profile would need a different tool (for example `pprof-rs` compiled
into a profiling-only build of the adapter). That build does not exist yet, and
P3-08 stands as: **Go done, Rust open**.

## What this does not show

- No hot function of any framework is named here.
- The Go profile is of the control adapter, not of gin, fiber or echo.
- Profiles do not produce req/s numbers and are never compared to them.
