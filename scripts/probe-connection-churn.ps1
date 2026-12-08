# probe-connection-churn.ps1
#
# Measures how many PostgreSQL connections and how many transactions a single
# HTTP request actually costs, by reading pg_stat_database deltas around a fixed
# number of *sequential* requests.
#
# Why sequential: with c=1 the client is the ceiling, so the counters describe the
# server-side cost of one request instead of a queueing mixture. Why deltas
# instead of config inspection: a configuration key that the framework ignores
# looks identical to one that works when you only read the config.
#
#   pwsh scripts/probe-connection-churn.ps1 -Service laravel-php
#   pwsh scripts/probe-connection-churn.ps1 -Service laravel-php-persistent
#
# Writes nothing. Prints the numbers it read.

param(
    [Parameter(Mandatory = $true)][string]$Service,
    [int]$Requests = 200,
    [string]$Path = '/w3/items/42',
    [string]$DbContainer = 'bench-db-1',
    [string]$Network = 'bench_benchnet',
    [string]$DbName = 'bench',
    [string]$DbUser = 'bench'
)

$ErrorActionPreference = 'Stop'

function Get-Counters {
    $sql = "select coalesce(sum(xact_commit),0) || ' ' || coalesce(sum(sessions),0) " +
           "from pg_stat_database where datname = '$DbName';"
    $raw = docker exec $DbContainer psql -U $DbUser -d $DbName -t -A -c $sql 2>&1
    $parts = ($raw | Out-String).Trim() -split '\s+'
    if ($parts.Count -ne 2) { throw "unexpected pg_stat_database output: $raw" }
    return @{ Xact = [double]$parts[0]; Sessions = [double]$parts[1] }
}

$health = & curl.exe -s -o NUL -w "%{http_code}" "http://$Service`:8080/healthz"
if ($health -ne '200') { throw "$Service is not answering /healthz (http=$health). Start the stack first." }

Start-Sleep -Seconds 2
$before = Get-Counters

$raw = docker run --rm --network $Network bench/oha:latest `
    -n $Requests -c 1 --output-format json "http://$Service`:8080$Path" 2>&1
if ($LASTEXITCODE -ne 0) { throw "oha failed: $raw" }
$result = (($raw | Out-String) | ConvertFrom-Json)

Start-Sleep -Seconds 2
$after = Get-Counters

$dXact = $after.Xact - $before.Xact
$dSess = $after.Sessions - $before.Sessions

"service       : $Service"
"requests      : $Requests sequential, c=1, $Path"
"rps           : {0:N2}" -f $result.metrics.requests_per_sec
"success rate  : {0}" -f $result.metrics.success_rate
"p50           : {0:N2} ms" -f $result.metrics.latency_ms.p50
""
"connections   : {0,10:N0}  -> {1,8:N4} per request" -f $dSess, ($dSess / $Requests)
"transactions  : {0,10:N0}  -> {1,8:N4} per request" -f $dXact, ($dXact / $Requests)
"
Reference points measured on this host, PostgreSQL 17.11, x86-64 CPU (model redacted):
  laravel-php            (options = [])                     1.0200 conn/req, 7.03 stmt/req, 53.4 rps
  laravel-php-persistent (PDO::ATTR_PERSISTENT = true)      0.0850 conn/req, 2.98 stmt/req, 140.0 rps
"
