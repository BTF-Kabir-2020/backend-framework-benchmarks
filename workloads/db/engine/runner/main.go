// language: Go, file: main.go, runtime: go 1.26, target: PostgreSQL-compatible engines
//
// Database engine track — Track A client driver.
//
// One binary, one protocol, both engines. The point of writing this instead of
// using a stock tool is that both engines must receive byte-identical
// statements with real bound parameters, and the concurrency and duration must
// be exactly what the run metadata claims.
//
// Contract (workloads/db/engine/workloads.sql):
//   * one prepared statement per query, prepared once per connection
//   * warm-up phase discarded, measured phase fixed duration
//   * fixed client concurrency, no rate limiting (closed loop)
//   * every operation's latency sampled; percentiles computed from the samples
//   * parameters come from a deterministic sequence, so both engines get the
//     same distribution of ids and timestamps
//
// What this binary does NOT do: it does not load the dataset, does not relax
// durability, and does not decide which engine is "better". It reports what
// happened on the wire and exits.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"math"
	"os"
	"os/signal"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5"
)

// ---------------------------------------------------------------------------
// Workload definitions
// ---------------------------------------------------------------------------

type query struct {
	name string
	sql  string
}

// argsFor returns one argument slice per query in the workload. A single-query
// workload returns one slice; the transaction workload returns three.
type workload struct {
	id        string
	kind      string // "single" | "tx" | "mixed"
	queries   []query
	argsFor   func(seq uint64) [][]any
	readRatio string // recorded in the result, e.g. "80/20"
}

// Row-count constants, taken from workloads/db/engine/schema.sql. They are
// repeated here because the driver must not query the dataset to decide which
// ids to request — that would put a read inside the measured path.
const (
	orders          = 1000000
	customers       = 100000
	products        = 10000
	events          = 1000000
	baseOrderItems  = 2000000 // highest id already present in bench_order_items
	hoursInTwoYears = 17544
)

// baseTime is the timestamp origin used by schema.sql. Timestamps are formed by
// arithmetic rather than by reading the clock, so two runs on two engines ask
// for the same keys.
var baseTime = time.Date(2024, 1, 1, 0, 0, 0, 0, time.UTC)

func idFromSeq(seq uint64, max uint64) int64 {
	return int64(seq%max) + 1
}

// writeBaseOffset mirrors the -write-base flag for workload parameter
// generators. Workload definitions are package-level closures created before
// main runs, so they cannot read main's config struct directly.
var writeBaseOffset int64

// workerStride separates one worker's id band from the next. One million was
// too small: a repetition could finish a worker's band and a later repetition
// would start inside it, hitting duplicate keys on every attempt.
const workerStride = 100_000_000

func loads() map[string]*workload {
	m := map[string]*workload{}

	m["db-01-point-lookup"] = &workload{
		id:   "db-01-point-lookup",
		kind: "single",
		queries: []query{{"db01", `
SELECT id, customer_id, amount, status,
       to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
  FROM bench_orders
 WHERE id = $1;`}},
		argsFor: func(seq uint64) [][]any {
			return [][]any{{idFromSeq(seq, orders)}}
		},
	}

	m["db-02-range-query"] = &workload{
		id:   "db-02-range-query",
		kind: "single",
		queries: []query{{"db02", `
SELECT id, customer_id, amount, created_at
  FROM bench_orders
 WHERE created_at >= $1::timestamptz
   AND created_at <  ($1::timestamptz + interval '1 hour')
 ORDER BY created_at
 LIMIT 50;`}},
		argsFor: func(seq uint64) [][]any {
			start := baseTime.Add(time.Duration(seq%hoursInTwoYears) * time.Hour)
			return [][]any{{start.Format(time.RFC3339)}}
		},
	}

	m["db-03-aggregation"] = &workload{
		id:   "db-03-aggregation",
		kind: "single",
		queries: []query{{"db03", `
SELECT status,
       count(*)              AS order_count,
       sum(amount)           AS total_amount,
       avg(amount)           AS avg_amount,
       min(amount)           AS min_amount,
       max(amount)           AS max_amount
  FROM bench_orders
 GROUP BY status
 ORDER BY status;`}},
		argsFor: func(seq uint64) [][]any { return [][]any{{}} },
	}

	m["db-04-join"] = &workload{
		id:   "db-04-join",
		kind: "single",
		queries: []query{{"db04", `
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
 LIMIT 25;`}},
		argsFor: func(seq uint64) [][]any {
			return [][]any{{idFromSeq(seq, customers)}}
		},
	}

	// db-05 single-row insert. writeBase keeps ids from colliding with a
	// previous run's rows and with the read workloads' tables; the value is
	// recorded in the run metadata.
	m["db-05-insert"] = &workload{
		id:   "db-05-insert",
		kind: "single",
		queries: []query{{"db05", `
INSERT INTO bench_writes (id, order_id, note, updated_at)
VALUES ($1, $2, $3, now());`}},
		argsFor: func(seq uint64) [][]any {
			// The base is added to the sequence, so two runs (or two
			// repetitions of the same run) never write the same primary key.
			id := idFromSeq(seq+uint64(writeBaseOffset), 1<<40)
			orderID := idFromSeq(seq*7919, orders)
			note := fmt.Sprintf("w-%010d", seq)
			return [][]any{{id, orderID, note}}
		},
	}

	m["db-06-update"] = &workload{
		id:   "db-06-update",
		kind: "single",
		queries: []query{{"db06", `
UPDATE bench_writes
   SET note = note || '-u',
       updated_at = now()
 WHERE id = $1;`}},
		argsFor: func(seq uint64) [][]any {
			// Same expression as db-05: the update must target the rows the
			// insert wrote, for the same base.
			return [][]any{{idFromSeq(seq+uint64(writeBaseOffset), 1<<40)}}
		},
	}

	m["db-07-transaction"] = &workload{
		id:   "db-07-transaction",
		kind: "tx",
		queries: []query{
			{"db07-select", `
SELECT id, amount
  FROM bench_orders
 WHERE id = $1
   FOR UPDATE;`},
			{"db07-update", `
UPDATE bench_orders SET amount = amount + 0.01 WHERE id = $1;`},
			{"db07-insert", `
INSERT INTO bench_order_items (id, order_id, product_id, quantity, unit_price)
VALUES ($1, $2, $3, 1, 1.00);`},
		},
		argsFor: func(seq uint64) [][]any {
			orderID := idFromSeq(seq*7919, orders)
			itemID := int64(baseOrderItems) + 1 + int64(seq) + writeBaseOffset
			productID := idFromSeq(seq, products)
			return [][]any{
				{orderID},
				{orderID},
				{itemID, orderID, productID},
			}
		},
	}

	// db-08 is not a separate statement: it is db-01 at a concurrency ramp.
	// The runner selects it with -workload db-01-point-lookup and a different
	// -concurrency, which is why there is no entry here.

	m["db-09-mixed-oltp"] = &workload{
		id:        "db-09-mixed-oltp",
		kind:      "mixed",
		readRatio: "80/20",
		queries: []query{
			{"db09-read", `
SELECT id, customer_id, amount, status
  FROM bench_orders
 WHERE id = $1;`},
			{"db09-write", `
UPDATE bench_orders
   SET status = status
 WHERE id = $1;`},
		},
		argsFor: func(seq uint64) [][]any {
			return [][]any{{idFromSeq(seq*7919, orders)}}
		},
	}

	m["db-10-analytical"] = &workload{
		id:   "db-10-analytical",
		kind: "single",
		queries: []query{{"db10", `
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
 LIMIT 100;`}},
		argsFor: func(seq uint64) [][]any { return [][]any{{}} },
	}

	return m
}

// ---------------------------------------------------------------------------
// Driver
// ---------------------------------------------------------------------------

type sample struct {
	mu   sync.Mutex
	data []float64
}

func (s *sample) add(v float64) {
	s.mu.Lock()
	s.data = append(s.data, v)
	s.mu.Unlock()
}

func (s *sample) merge(other []float64) {
	s.mu.Lock()
	s.data = append(s.data, other...)
	s.mu.Unlock()
}

func percentile(sorted []float64, p float64) float64 {
	if len(sorted) == 0 {
		// No successful sample. A percentile would be a made-up number, and
		// math.NaN() cannot be encoded as JSON at all: encoding/json refuses it,
		// so a run where every operation failed would crash instead of
		// reporting failedOps. 0 together with latencySamples = 0 says "no
		// data", which is the truth.
		return 0
	}
	idx := int(math.Ceil(p/100*float64(len(sorted)))) - 1
	if idx < 0 {
		idx = 0
	}
	if idx >= len(sorted) {
		idx = len(sorted) - 1
	}
	return sorted[idx]
}

type outcome struct {
	completed int64
	failed    int64
	latencies []float64
	errs      []string
}

func runWorker(ctx context.Context, cfg config, wl *workload, seqStart uint64,
	deadline time.Time, usePrepared bool) outcome {

	res := outcome{}

	connCtx, cancel := context.WithCancel(ctx)
	defer cancel()

	conn, err := pgx.Connect(connCtx, cfg.dsn)
	if err != nil {
		res.errs = append(res.errs, "connect: "+err.Error())
		return res
	}
	defer conn.Close(context.Background())

	// Used only where a real transaction is needed; otherwise the driver runs
	// in implicit-commit mode, which is what a normal client does.
	_ = pgx.TxOptions{}

	nameOf := make(map[int]string)
	for i, q := range wl.queries {
		name := fmt.Sprintf("wl_%s_%d", wl.id, i)
		nameOf[i] = name
		if usePrepared {
			if _, err := conn.Prepare(connCtx, name, q.sql); err != nil {
				res.errs = append(res.errs, "prepare "+q.name+": "+err.Error())
				return res
			}
		}
	}

	seq := seqStart
	for {
		if ctx.Err() != nil || time.Now().After(deadline) {
			break
		}

		start := time.Now()
		var opErr error

		switch wl.kind {
		case "tx":
			opErr = runTx(connCtx, conn, wl, nameOf, seq, usePrepared)
		case "mixed":
			opErr = runMixed(connCtx, conn, wl, nameOf, seq, usePrepared)
		default:
			opErr = runSingle(connCtx, conn, wl, nameOf, seq, usePrepared)
		}

		elapsed := float64(time.Since(start).Microseconds()) / 1000.0

		if opErr != nil {
			res.failed++
			if len(res.errs) < 5 {
				res.errs = append(res.errs, opErr.Error())
			}
			// A failing engine that is also timing out must not spin.
			if ctx.Err() != nil {
				break
			}
			continue
		}

		res.completed++
		res.latencies = append(res.latencies, elapsed)
		seq++
	}

	return res
}

func drain(rows pgx.Rows) error {
	defer rows.Close()
	for rows.Next() {
		if _, err := rows.Values(); err != nil {
			return err
		}
	}
	return rows.Err()
}

func execOne(ctx context.Context, conn *pgx.Conn, q query, name string, args []any, prepared bool) error {
	if prepared {
		_, err := conn.Exec(ctx, name, args...)
		return err
	}
	_, err := conn.Exec(ctx, q.sql, args...)
	return err
}

func queryOne(ctx context.Context, conn *pgx.Conn, q query, name string, args []any, prepared bool) error {
	var rows pgx.Rows
	var err error
	if prepared {
		rows, err = conn.Query(ctx, name, args...)
	} else {
		rows, err = conn.Query(ctx, q.sql, args...)
	}
	if err != nil {
		return err
	}
	return drain(rows)
}

func isReadQuery(name string) bool {
	switch name {
	case "db05", "db06", "db07-update", "db07-insert", "db09-write":
		return false
	}
	return true
}

func runSingle(ctx context.Context, conn *pgx.Conn, wl *workload, nameOf map[int]string, seq uint64, prepared bool) error {
	args := wl.argsFor(seq)
	q := wl.queries[0]
	if isReadQuery(q.name) {
		return queryOne(ctx, conn, q, nameOf[0], args[0], prepared)
	}
	return execOne(ctx, conn, q, nameOf[0], args[0], prepared)
}

func runMixed(ctx context.Context, conn *pgx.Conn, wl *workload, nameOf map[int]string, seq uint64, prepared bool) error {
	args := wl.argsFor(seq)
	// 80/20 by construction: eight iterations out of ten are reads. The ratio is
	// enforced here, not by a server-side random(), so both engines see the same
	// interleaving.
	if seq%10 < 8 {
		return queryOne(ctx, conn, wl.queries[0], nameOf[0], args[0], prepared)
	}
	return execOne(ctx, conn, wl.queries[1], nameOf[1], args[0], prepared)
}

func runTx(ctx context.Context, conn *pgx.Conn, wl *workload, nameOf map[int]string, seq uint64, prepared bool) error {
	args := wl.argsFor(seq)

	tx, err := conn.Begin(ctx)
	if err != nil {
		return err
	}
	// Rollback is a no-op after a successful commit; on any early return it
	// closes the transaction so the next iteration starts clean.
	defer tx.Rollback(context.Background())

	// SELECT ... FOR UPDATE must be drained inside the transaction.
	rows, err := func() (pgx.Rows, error) {
		if prepared {
			return tx.Query(ctx, nameOf[0], args[0]...)
		}
		return tx.Query(ctx, wl.queries[0].sql, args[0]...)
	}()
	if err != nil {
		return err
	}
	if err := drain(rows); err != nil {
		return err
	}

	if _, err := tx.Exec(ctx, func() string {
		if prepared {
			return nameOf[1]
		}
		return wl.queries[1].sql
	}(), args[1]...); err != nil {
		return err
	}

	if _, err := tx.Exec(ctx, func() string {
		if prepared {
			return nameOf[2]
		}
		return wl.queries[2].sql
	}(), args[2]...); err != nil {
		return err
	}

	return tx.Commit(ctx)
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

type config struct {
	dsn        string
	workloadID string
	concurrency int
	duration   int
	warmup     int
	writeBase  int64
	prepared   bool
	verbose    bool
	requireISA string
}

type resultDoc struct {
	Workload        string             `json:"workload"`
	Kind            string             `json:"kind"`
	ReadWriteRatio  string             `json:"readWriteRatio,omitempty"`
	Concurrency     int                `json:"concurrency"`
	DurationSeconds int                `json:"durationSeconds"`
	WarmupSeconds   int                `json:"warmupSeconds"`
	Prepared        bool               `json:"preparedStatements"`
	CompletedOps    int64              `json:"completedOps"`
	FailedOps       int64              `json:"failedOps"`
	RPS             float64            `json:"requestsPerSec"`
	LatencyMs       map[string]float64 `json:"latencyMs"`
	Samples         int                `json:"latencySamples"`
	Errors          []string           `json:"errors,omitempty"`
	EngineVersion   string             `json:"engineVersion,omitempty"`
	StartedUtc      string             `json:"startedUtc"`
	EndedUtc        string             `json:"endedUtc"`
}

// checkISA refuses to run when the host lacks a CPU feature the engine build
// needs. PGRust publishes znver3-tuned binaries that cannot execute on older
// microarchitectures; this host is Zen+, so only the generic build is
// admissible. The guard turns a mismatch into a clean refusal instead of a
// SIGILL halfway through a measurement.
func checkISA(required string) error {
	if required == "" {
		return nil
	}
	data, err := os.ReadFile("/proc/cpuinfo")
	if err != nil {
		return fmt.Errorf("cannot read /proc/cpuinfo: %w", err)
	}
	have := map[string]bool{}
	for _, line := range strings.Split(string(data), "\n") {
		if !strings.HasPrefix(line, "flags") {
			continue
		}
		parts := strings.SplitN(line, ":", 2)
		if len(parts) != 2 {
			continue
		}
		for _, f := range strings.Fields(parts[1]) {
			have[f] = true
		}
	}
	for _, need := range strings.Split(required, ",") {
		need = strings.TrimSpace(need)
		if need != "" && !have[need] {
			return fmt.Errorf("host CPU lacks required feature %q", need)
		}
	}
	return nil
}

func main() {
	var cfg config
	var emitMeta bool

	flag.StringVar(&cfg.dsn, "dsn", "", "PostgreSQL connection string (required)")
	flag.StringVar(&cfg.workloadID, "workload", "", "workload id, e.g. db-01-point-lookup (required)")
	flag.IntVar(&cfg.concurrency, "concurrency", 1, "client concurrency (connections)")
	flag.IntVar(&cfg.duration, "duration", 10, "measured duration in seconds")
	flag.IntVar(&cfg.warmup, "warmup", 3, "warm-up duration in seconds, discarded")
	flag.Int64Var(&cfg.writeBase, "write-base", 0, "offset added to write ids so runs never collide")
	flag.BoolVar(&cfg.prepared, "prepared", true, "use server-side prepared statements")
	flag.BoolVar(&cfg.verbose, "verbose", false, "print per-worker errors to stderr")
	flag.StringVar(&cfg.requireISA, "require-isa", "", "comma-separated CPU features the host must have (e.g. avx2); refuses to run otherwise")
	flag.BoolVar(&emitMeta, "emit-meta", false, "print engine identity and durability settings and exit")
	flag.Parse()

	writeBaseOffset = cfg.writeBase

	if cfg.dsn == "" {
		fmt.Fprintln(os.Stderr, "-dsn is required")
		os.Exit(2)
	}

	if err := checkISA(cfg.requireISA); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}

	wls := loads()

	if emitMeta {
		printMeta(cfg.dsn)
		return
	}

	wl, ok := wls[cfg.workloadID]
	if !ok {
		fmt.Fprintf(os.Stderr, "unknown workload %q; known: ", cfg.workloadID)
		ids := make([]string, 0, len(wls))
		for k := range wls {
			ids = append(ids, k)
		}
		sort.Strings(ids)
		fmt.Fprintln(os.Stderr, ids)
		os.Exit(2)
	}

	// db-08 is db-01 at a different concurrency. Recording it under its own
	// name would imply a different statement; it is not.
	label := wl.id
	if cfg.workloadID == "db-08-concurrent-connections" {
		label = "db-08-concurrent-connections (db-01 statement)"
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	started := time.Now().UTC()

	// --- warm-up (discarded) -------------------------------------------------
	if cfg.warmup > 0 {
		warmDeadline := time.Now().Add(time.Duration(cfg.warmup) * time.Second)
		var wg sync.WaitGroup
		for i := 0; i < cfg.concurrency; i++ {
			wg.Add(1)
			go func(worker int) {
				defer wg.Done()
				// Warm-up results are dropped on purpose: a cold plan cache and a
				// cold page cache are not part of the measured cell.
				runWorker(ctx, cfg, wl, uint64(worker)*workerStride, warmDeadline, cfg.prepared)
			}(i)
		}
		wg.Wait()
	}

	// --- measured phase ------------------------------------------------------
	measuredStart := time.Now()
	deadline := measuredStart.Add(time.Duration(cfg.duration) * time.Second)

	var wg sync.WaitGroup
	outs := make([]outcome, cfg.concurrency)
	for i := 0; i < cfg.concurrency; i++ {
		wg.Add(1)
		go func(worker int) {
			defer wg.Done()
			// Each worker walks a disjoint slice of the id space, so N workers
			// do not all hammer the same row and turn the cell into a lock test.
			outs[worker] = runWorker(ctx, cfg, wl, uint64(worker)*workerStride, deadline, cfg.prepared)
		}(i)
	}
	wg.Wait()

	elapsed := time.Since(measuredStart).Seconds()

	var completed, failed int64
	var latencies []float64
	var errs []string
	for _, o := range outs {
		completed += o.completed
		failed += o.failed
		latencies = append(latencies, o.latencies...)
		for _, e := range o.errs {
			if len(errs) < 10 {
				errs = append(errs, e)
			}
		}
	}

	sort.Float64s(latencies)

	var mean float64
	for _, v := range latencies {
		mean += v
	}
	if len(latencies) > 0 {
		mean /= float64(len(latencies))
	}

	doc := resultDoc{
		Workload:        label,
		Kind:            wl.kind,
		ReadWriteRatio:  wl.readRatio,
		Concurrency:     cfg.concurrency,
		DurationSeconds: cfg.duration,
		WarmupSeconds:   cfg.warmup,
		Prepared:        cfg.prepared,
		CompletedOps:    completed,
		FailedOps:       failed,
		RPS:             math.Round(float64(completed)/elapsed*10) / 10,
		LatencyMs: map[string]float64{
			"min":  math.Round(percentile(latencies, 0)*1000) / 1000,
			"mean": math.Round(mean*1000) / 1000,
			"p50":  math.Round(percentile(latencies, 50)*1000) / 1000,
			"p95":  math.Round(percentile(latencies, 95)*1000) / 1000,
			"p99":  math.Round(percentile(latencies, 99)*1000) / 1000,
			"max":  math.Round(percentile(latencies, 100)*1000) / 1000,
		},
		Samples:       len(latencies),
		Errors:        errs,
		EngineVersion: queryVersion(ctx, cfg.dsn),
		StartedUtc:    started.Format(time.RFC3339),
		EndedUtc:      time.Now().UTC().Format(time.RFC3339),
	}

	if cfg.verbose {
		for _, e := range errs {
			fmt.Fprintln(os.Stderr, "err:", e)
		}
	}

	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(doc); err != nil {
		fmt.Fprintln(os.Stderr, "encode:", err)
		os.Exit(1)
	}
}

func queryVersion(ctx context.Context, dsn string) string {
	conn, err := pgx.Connect(ctx, dsn)
	if err != nil {
		return "unavailable: " + err.Error()
	}
	defer conn.Close(context.Background())

	var v string
	if err := conn.QueryRow(ctx, "select version()").Scan(&v); err != nil {
		return "unavailable: " + err.Error()
	}
	return v
}

// printMeta records the settings a reader needs in order to judge the cell.
// It prints what the engine reports, never what the benchmark wishes were true.
func printMeta(dsn string) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	conn, err := pgx.Connect(ctx, dsn)
	if err != nil {
		fmt.Fprintln(os.Stderr, "connect:", err)
		os.Exit(1)
	}
	defer conn.Close(context.Background())

	meta := map[string]any{}
	rows, err := conn.Query(ctx, `
SELECT 'version', version()
UNION ALL SELECT 'server_version', current_setting('server_version')
UNION ALL SELECT 'synchronous_commit', current_setting('synchronous_commit')
UNION ALL SELECT 'fsync', current_setting('fsync')
UNION ALL SELECT 'full_page_writes', current_setting('full_page_writes')
UNION ALL SELECT 'default_transaction_isolation', current_setting('default_transaction_isolation')
UNION ALL SELECT 'max_connections', current_setting('max_connections')
UNION ALL SELECT 'shared_buffers', current_setting('shared_buffers')
UNION ALL SELECT 'work_mem', current_setting('work_mem')`)
	if err != nil {
		fmt.Fprintln(os.Stderr, "settings query:", err)
		os.Exit(1)
	}
	for rows.Next() {
		var k, v string
		if err := rows.Scan(&k, &v); err != nil {
			continue
		}
		meta[k] = v
	}
	rows.Close()

	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	enc.Encode(meta)
}

// keep slot for future counters
var _ = atomic.AddInt64
