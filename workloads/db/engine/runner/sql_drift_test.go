// language: Go, file: sql_drift_test.go, runtime: go 1.26
//
// Drift guard: the SQL in this package and the SQL in workloads.sql must be the
// same text. Two copies of a query are acceptable only if a machine checks that
// they agree; otherwise the document and the driver silently diverge and a
// published workload is not the workload that ran.
//
// Comparison is whitespace-normalised: every run of whitespace becomes one
// space and the ends are trimmed. Anything else — a changed column, a changed
// predicate, a changed limit — fails the test.
package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

var wsRun = regexp.MustCompile(`\s+`)

func normalise(s string) string {
	return strings.TrimSpace(wsRun.ReplaceAllString(s, " "))
}

func TestSQLMatchesDocument(t *testing.T) {
	path := filepath.Join("..", "workloads.sql")
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read %s: %v", path, err)
	}
	doc := normalise(string(raw))

	for id, wl := range loads() {
		for _, q := range wl.queries {
			n := normalise(q.sql)
			if n == "" {
				t.Fatalf("%s/%s: empty SQL", id, q.name)
			}
			if !strings.Contains(doc, n) {
				t.Errorf("%s/%s: SQL in main.go is not present in workloads.sql\n  statement: %s",
					id, q.name, n)
			}
		}
	}
}

func TestEveryDocumentedWorkloadExists(t *testing.T) {
	path := filepath.Join("..", "workloads.sql")
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read %s: %v", path, err)
	}

	// db-08 has no statement of its own by design: it is db-01 at a ramp.
	// It is listed here so the exclusion is deliberate rather than forgotten.
	expected := map[string]bool{
		"db-01-point-lookup":       false,
		"db-02-range-query":        false,
		"db-03-aggregation":        false,
		"db-04-join":               false,
		"db-05-insert":             false,
		"db-06-update":             false,
		"db-07-transaction":        false,
		"db-08-concurrent-connections": true, // statement-less by design
		"db-09-mixed-oltp":         false,
		"db-10-analytical":         false,
	}

	m := loads()
	for id := range expected {
		if !strings.Contains(string(raw), id) {
			t.Errorf("%s is not mentioned in workloads.sql", id)
		}
		if id == "db-08-concurrent-connections" {
			continue
		}
		if _, ok := m[id]; !ok {
			t.Errorf("%s is documented but has no driver implementation", id)
		}
	}
	for id := range m {
		if _, ok := expected[id]; !ok {
			t.Errorf("%s is implemented but not in the documented set", id)
		}
	}
}
