#!/usr/bin/env bash
# Contract verifier for adapters/CONTRACT.md v1.
# Usage: verify-contract.sh <base-url>
# Exit 0 only if every check passes.
set -u

BASE="${1:-}"
if [ -z "$BASE" ]; then
  echo "usage: $0 <base-url>   e.g. http://localhost:18080"
  exit 2
fi

PASS=0
FAIL=0
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

CODE=""
BODY=""

req() {
  local method="$1" path="$2" data="${3-}"
  if [ -n "$data" ]; then
    CODE=$(curl -sS -m 10 -o "$TMP" -w '%{http_code}' -X "$method" \
      -H 'Content-Type: application/json' --data-binary "$data" "$BASE$path" 2>/dev/null)
  else
    CODE=$(curl -sS -m 10 -o "$TMP" -w '%{http_code}' -X "$method" "$BASE$path" 2>/dev/null)
  fi
  BODY=$(cat "$TMP")
}

ok()   { echo "PASS  $1"; PASS=$((PASS + 1)); }
bad()  { echo "FAIL  $1"; echo "      expected: $2"; echo "      actual  : $3"; FAIL=$((FAIL + 1)); }

expect_code() {
  local name="$1" want="$2"
  if [ "$CODE" = "$want" ]; then ok "$name ($CODE)"; else bad "$name" "$want" "$CODE body=$BODY"; fi
}

expect_body() {
  local name="$1" want="$2"
  if [ "$BODY" = "$want" ]; then ok "$name body"; else bad "$name body" "$want" "$BODY"; fi
}

echo "== contract verification against $BASE =="

req GET /healthz
expect_code "healthz status" 200
expect_body "healthz" '{"status":"ok"}'

req GET /w1/minimal
expect_code "w1 status" 200
expect_body "w1" '{"ok":true}'

VALID='{"id":12345,"name":"alpha-beta","tags":["a","b","c"]}'
req POST /w2/validate "$VALID"
expect_code "w2 valid status" 200
expect_body "w2 valid" '{"checksum":3,"id":12345,"name":"alpha-beta","tagCount":3}'

req POST /w2/validate '{"id":0,"name":"x","tags":[]}'
expect_code "w2 reject id=0" 422

req POST /w2/validate '{"id":12345,"name":"","tags":[]}'
expect_code "w2 reject empty name" 422

req POST /w2/validate '{"id":12345,"name":"x","tags":["1","2","3","4","5","6","7","8","9"]}'
expect_code "w2 reject 9 tags" 422

req POST /w2/validate '{"id":"not-a-number","name":"x","tags":[]}'
expect_code "w2 reject wrong type" 422

req POST /w2/validate '{not json'
expect_code "w2 reject malformed json" 422

# \u00e9 is ASCII on the wire and decodes to a 2-byte UTF-8 character, so this
# tests byte-length semantics without depending on shell encoding.
req POST /w2/validate '{"id":12345,"name":"x","tags":["\u00e9"]}'
expect_code "w2 multibyte tag accepted" 200
expect_body "w2 multibyte checksum (utf8 bytes)" '{"checksum":2,"id":12345,"name":"x","tagCount":1}'

req GET /w3/items/42
expect_code "w3 existing row" 200
expect_body "w3 row 42" '{"createdAt":"2026-01-01T00:00:00Z","email":"user42@example.test","id":42,"name":"item-42"}'

req GET /w3/items/999999
expect_code "w3 missing row" 404
expect_body "w3 missing" '{"error":"not_found"}'

echo "-----------------------------------------"
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ] || exit 1
