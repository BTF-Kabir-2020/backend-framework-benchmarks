#!/usr/bin/env bash
# Variant assertions for the P3-01 shapes:
#   GET /w3/items?ids=1,2,3          multi-row lookup
#   GET /w3/items?limit=20&offset=0  pagination
# Usage: verify-variant.sh <base-url>   Exit 0 only if every assertion passes.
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
  CODE=$(curl -sS -m 10 -o "$TMP" -w '%{http_code}' "$BASE$1" 2>/dev/null)
  BODY=$(cat "$TMP")
}

ok()  { echo "PASS  $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL  $1"; echo "      expected: $2"; echo "      actual  : $3"; FAIL=$((FAIL + 1)); }

expect_code() {
  local name="$1" want="$2"
  if [ "$CODE" = "$want" ]; then ok "$name ($CODE)"; else bad "$name" "$want" "$CODE body=$BODY"; fi
}

expect_body() {
  local name="$1" want="$2"
  if [ "$BODY" = "$want" ]; then ok "$name"; else bad "$name" "$want" "$BODY"; fi
}

ROW1='{"createdAt":"2026-01-01T00:00:00Z","email":"user1@example.test","id":1,"name":"item-1"}'
ROW2='{"createdAt":"2026-01-01T00:00:00Z","email":"user2@example.test","id":2,"name":"item-2"}'
ROW42='{"createdAt":"2026-01-01T00:00:00Z","email":"user42@example.test","id":42,"name":"item-42"}'

# --- multi-row lookup -------------------------------------------------------
req "/w3/items?ids=42,1"
expect_code "multi two ids" 200
expect_body "multi two ids body (ordered by id, keys sorted)" "{\"count\":2,\"items\":[$ROW1,$ROW42]}"

req "/w3/items?ids=42"
expect_code "multi one id" 200
expect_body "multi one id body" "{\"count\":1,\"items\":[$ROW42]}"

req "/w3/items?ids=999999"
expect_code "multi no rows" 200
expect_body "multi no rows body" '{"count":0,"items":[]}'

req "/w3/items?ids=abc"
expect_code "multi non-numeric" 422
expect_body "multi non-numeric body" '{"error":"validation_failed"}'

req "/w3/items?ids=0"
expect_code "multi id out of range" 422

req "/w3/items?ids="
expect_code "multi empty" 422

MANY=$(seq -s, 1 101)
req "/w3/items?ids=$MANY"
expect_code "multi more than 100 ids" 422

# --- pagination -------------------------------------------------------------
req "/w3/items?limit=2&offset=0"
expect_code "page two rows" 200
expect_body "page two rows body" "{\"items\":[$ROW1,$ROW2],\"limit\":2,\"offset\":0}"

req "/w3/items"
expect_code "page defaults" 200
case "$BODY" in
  *'"limit":20,"offset":0'*) ok "page defaults limit=20 offset=0" ;;
  *) bad "page defaults limit=20 offset=0" '"limit":20,"offset":0' "$BODY" ;;
esac
N=$(printf '%s' "$BODY" | grep -o '"id":' | wc -l)
if [ "$N" = "20" ]; then ok "page defaults returns 20 rows"; else bad "page defaults returns 20 rows" "20" "$N"; fi

req "/w3/items?limit=0"
expect_code "page limit 0" 422
req "/w3/items?limit=101"
expect_code "page limit 101" 422
req "/w3/items?offset=-1"
expect_code "page offset negative" 422
req "/w3/items?offset=abc"
expect_code "page offset non-numeric" 422

# --- W5: one request, three round trips -------------------------------------
req "/w5/customers/42/summary"
expect_code "w5 customer 42" 200
case "$BODY" in
  '{"customer":{"country":"GB","id":42,"name":"customer-000042"},'*)
    ok "w5 customer body" ;;
  *) bad "w5 customer body" '{"customer":{"country":"GB","id":42,"name":"customer-000042"},...' "$BODY" ;;
esac
case "$BODY" in
  *'"orderCount":10'*) ok "w5 orderCount" ;;
  *) bad "w5 orderCount" '"orderCount":10' "$BODY" ;;
esac
case "$BODY" in
  *'"total":"20161.70"'*) ok "w5 total" ;;
  *) bad "w5 total" '"total":"20161.70"' "$BODY" ;;
esac
ORDERS=$(printf '%s' "$BODY" | grep -o '"amount":' | wc -l)
if [ "$ORDERS" = "10" ]; then ok "w5 lists 10 orders"; else bad "w5 lists 10 orders" "10" "$ORDERS"; fi
# top-level keys must be in ascending byte order
case "$BODY" in
  '{"customer":'*',"orderCount":'*',"orders":'*',"total":'*'}')
    ok "w5 top-level key order" ;;
  *) bad "w5 top-level key order" 'customer, orderCount, orders, total' "$BODY" ;;
esac

req "/w5/customers/999999/summary"
expect_code "w5 missing customer" 404
expect_body "w5 missing customer body" '{"error":"not_found"}'

req "/w5/customers/abc/summary"
expect_code "w5 non-numeric customer" 404

echo ""
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ]
