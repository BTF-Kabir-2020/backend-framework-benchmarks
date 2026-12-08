# scripts/db-run.ps1 — run one database-track cell and record it the same way a
# backend cell is recorded.
#
# Track A rule: one client binary against both engines. The runner image is
# built once (bench/dbrunner:latest) and used unchanged for PostgreSQL and
# PGRust, so client behaviour is a constant. Only -dsn changes.
#
# cpuMode is mandatory and is verified against the engine container's live
# cpuset, exactly as scripts/run-cell.ps1 does for the backend adapters. A run
# that cannot prove its CPU mode is not admitted to a table.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('db18', 'pgrust')]
    [string]$Engine,

    [Parameter(Mandatory = $true)]
    [string]$Workload,

    [int]$Concurrency = 1,
    [int]$Duration = 10,
    [int]$Warmup = 3,
    [int64]$WriteBase = 0,
    [switch]$NoPrepared,

    # Required CPU features for the engine build under test, e.g. 'avx2,bmi2'.
    # Passed to the runner, which refuses to start when the host lacks one.
    [string]$RequireISA = '',

    [Parameter(Mandatory = $true)]
    [ValidateSet('all-core', 'single-core')]
    [string]$CpuMode,

    [int]$Reps = 3,
    [string]$User = 'bench',
    [string]$Database = 'bench',
    [string]$Password = 'bench'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$rawRoot = Join-Path $root 'results\raw-db'

$containerName = "bench-$Engine-1"
$runnerImage = 'bench/dbrunner:latest'

# --- engine container must exist --------------------------------------------
$exists = docker ps -a --format '{{.Names}}' | Where-Object { $_ -eq $containerName }
if (-not $exists) {
    throw "engine container '$containerName' not found. Start the profile first: docker compose --profile dbtrack up -d"
}
$running = docker ps --format '{{.Names}}' | Where-Object { $_ -eq $containerName }
if (-not $running) { throw "engine container '$containerName' is not running." }

$net = docker inspect $containerName --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' 2>$null
$net = ($net | Out-String).Trim()
if ([string]::IsNullOrWhiteSpace($net)) { throw "cannot read network of $containerName" }

# --- cpu mode: declare it, then prove it ------------------------------------
# single-core = one logical CPU. The container's real cpuset is read back and
# compared, because a stale `docker update` is invisible otherwise.
$previousCpuset = (docker inspect $containerName --format '{{.HostConfig.CpusetCpus}}' | Out-String).Trim()
$logical = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors

if ($CpuMode -eq 'single-core') {
    docker update --cpuset-cpus=0 $containerName | Out-Null
} else {
    docker update --cpuset-cpus="0-$($logical - 1)" $containerName | Out-Null
}
Start-Sleep -Seconds 1

$liveCpuset = (docker inspect $containerName --format '{{.HostConfig.CpusetCpus}}' | Out-String).Trim()
if ($CpuMode -eq 'single-core' -and $liveCpuset -ne '0') {
    throw "declared single-core but container cpuset is '$liveCpuset'"
}
if ($CpuMode -eq 'all-core') {
    $expected = "0-$($logical - 1)"
    if ($liveCpuset -ne $expected) {
        throw "declared all-core but container cpuset is '$liveCpuset' (expected $expected)"
    }
}

# --- run identity ------------------------------------------------------------
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$slug = ($Workload -replace '[^A-Za-z0-9\-]', '-')
$runId = "$stamp-$Engine-$slug-c$Concurrency"
$runDir = Join-Path $rawRoot $runId
New-Item -ItemType Directory -Path $runDir -Force | Out-Null

$dsn = "postgres://${User}:${Password}@${Engine}:5432/${Database}"

Write-Host "run      : $runId"
Write-Host "engine   : $Engine ($containerName, network $net)"
Write-Host "workload : $Workload  c=$Concurrency  ${Duration}s x$Reps  warmup ${Warmup}s"
Write-Host "cpuMode  : $CpuMode (live cpuset '$liveCpuset')"
if ($WriteBase -gt 0) { Write-Host "writeBase: $WriteBase" }

# Load-generator isolation, same principle as the backend track: in
# single-core mode the engine owns CPU 0, so the client avoids CPU 0 and its
# SMT sibling 8. Recorded in meta.json as loadCpuset.
$clientCpuset = @()
if ($CpuMode -eq 'single-core') { $clientCpuset = @('--cpuset-cpus', '2-7,10-15') }

# --- engine identity ---------------------------------------------------------
$metaArgs = @('run', '--rm', '--network', $net) + $clientCpuset + @(
    $runnerImage,
    '-dsn', $dsn, '-emit-meta'
)
$engineMeta = (& docker @metaArgs 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) {
    Write-Warning "emit-meta failed; recording the raw output instead"
    $engineMeta = "emit-meta exit $LASTEXITCODE`n$engineMeta"
}

# --- repetitions -------------------------------------------------------------
$results = @()
for ($i = 1; $i -le $Reps; $i++) {
    # Each repetition is a fresh process with the same id sequence, so an
    # insert workload would collide with the rows its previous repetition
    # wrote. Every repetition gets its own base, deterministically derived from
    # -WriteBase, and both engines receive the same sequence of bases.
    $repBase = $WriteBase + ($i - 1) * 1000000000
    $argsList = @('run', '--rm', '--network', $net) + $clientCpuset + @(
        $runnerImage,
        '-dsn', $dsn,
        '-workload', $Workload,
        '-concurrency', "$Concurrency",
        '-duration', "$Duration",
        '-warmup', "$Warmup"
    )
    if ($WriteBase -gt 0) { $argsList += @('-write-base', "$repBase") }
    if ($NoPrepared) { $argsList += @('-prepared=false') }
    if ($RequireISA) { $argsList += @('-require-isa', $RequireISA) }

    $out = (& docker @argsList 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
        $out | Set-Content -Path (Join-Path $runDir ("rep{0}-failed.txt" -f $i)) -Encoding UTF8
        throw "rep $i failed on $Engine (exit $LASTEXITCODE); see rep$i-failed.txt"
    }

    $repPath = Join-Path $runDir ("rep{0}.json" -f $i)
    $out.Trim() | Set-Content -Path $repPath -Encoding UTF8

    try {
        $doc = $out.Trim() | ConvertFrom-Json
    } catch {
        throw "rep $i produced non-JSON output; saved at $repPath"
    }

    if ([int64]$doc.failedOps -gt 0) {
        # A run with failed operations is not a measurement. Keeping it would
        # put a 0 ops/s median into a table next to real numbers.
        throw "rep $i had $($doc.failedOps) failed operations on $Engine; not a measurement (saved at $repPath)"
    }

    $p50 = $null; $p95 = $null; $p99 = $null
    if ($doc.latencyMs) {
        if ($doc.latencyMs.PSObject.Properties['p50']) { $p50 = [double]$doc.latencyMs.p50 }
        if ($doc.latencyMs.PSObject.Properties['p95']) { $p95 = [double]$doc.latencyMs.p95 }
        if ($doc.latencyMs.PSObject.Properties['p99']) { $p99 = [double]$doc.latencyMs.p99 }
    }

    $results += [pscustomobject]@{
        Rep      = $i
        Rps      = [double]$doc.requestsPerSec
        Completed = [int64]$doc.completedOps
        Failed   = [int64]$doc.failedOps
        P50      = $p50
        P95      = $p95
        P99      = $p99
    }

    Write-Host ("  rep{0}: {1,10:N1} ops/s  completed={2} failed={3}  p50={4}ms p99={5}ms" -f `
        $i, [double]$doc.requestsPerSec, $doc.completedOps, $doc.failedOps, $p50, $p99)
}

# --- summary -----------------------------------------------------------------
function Get-Median($values) {
    $sorted = $values | Sort-Object
    $n = $sorted.Count
    if ($n -eq 0) { return $null }
    if ($n % 2 -eq 1) { return $sorted[[int](($n - 1) / 2)] }
    return ($sorted[$n / 2 - 1] + $sorted[$n / 2]) / 2
}

$rpsValues = $results | ForEach-Object { $_.Rps }
$medianRps = Get-Median $rpsValues
$meanRps = ($rpsValues | Measure-Object -Average).Average
$minRps = ($rpsValues | Measure-Object -Minimum).Minimum
$maxRps = ($rpsValues | Measure-Object -Maximum).Maximum

$sd = $null
if ($rpsValues.Count -gt 1) {
    $sumSq = 0.0
    foreach ($v in $rpsValues) { $sumSq += [Math]::Pow(($v - $meanRps), 2) }
    $sd = [Math]::Sqrt($sumSq / ($rpsValues.Count - 1))
}
$cv = $null
if ($meanRps -gt 0 -and $sd -ne $null) { $cv = ($sd / $meanRps) * 100 }

$stability = 'unknown'
if ($cv -ne $null) {
    if ($cv -le 5) { $stability = 'stable' } else { $stability = 'unstable' }
}

$failedTotal = ($results | Measure-Object -Property Failed -Sum).Sum

$summary = [ordered]@{
    runId          = $runId
    engine         = $Engine
    workload       = $Workload
    concurrency    = $Concurrency
    reps           = $Reps
    durationSeconds = $Duration
    warmupSeconds  = $Warmup
    cpuMode        = $CpuMode
    cpuSet         = $liveCpuset
    prepared       = (-not $NoPrepared)
    writeBase      = $WriteBase
    medianRps      = [Math]::Round($medianRps, 1)
    meanRps        = [Math]::Round($meanRps, 1)
    minRps         = [Math]::Round($minRps, 1)
    maxRps         = [Math]::Round($maxRps, 1)
    cvPercent      = if ($cv -eq $null) { $null } else { [Math]::Round($cv, 2) }
    stability      = $stability
    totalFailedOps = [int64]$failedTotal
    medianP50ms    = Get-Median ($results | Where-Object { $_.P50 -ne $null } | ForEach-Object { $_.P50 })
    medianP95ms    = Get-Median ($results | Where-Object { $_.P95 -ne $null } | ForEach-Object { $_.P95 })
    medianP99ms    = Get-Median ($results | Where-Object { $_.P99 -ne $null } | ForEach-Object { $_.P99 })
}
$summary | ConvertTo-Json | Set-Content -Path (Join-Path $runDir 'summary.json') -Encoding UTF8

# DB-23: everything a reader needs to know which binary ran and under what
# settings, read from the running engine rather than assumed.
$engineImageId = ((docker inspect $containerName --format '{{.Image}}') | Out-String).Trim()
$hostMicro = ((docker exec $containerName sh -c "grep -m1 'model name' /proc/cpuinfo" 2>$null) | Out-String).Trim()
$autovacuum = ((docker exec $containerName psql -U $User -d $Database -tAc "show autovacuum" 2>$null) | Out-String).Trim()
$binaryVariant = if ($RequireISA) { "requires ISA: $RequireISA (refused when the host lacks one)" } else { 'generic x86-64 (no ISA requirement declared)' }

$meta = [ordered]@{
    runId        = $runId
    track        = 'A'
    engine       = $Engine
    container    = $containerName
    network      = $net
    runnerImage  = $runnerImage
    clientLibrary = 'libpq via pgx (CGO disabled), bench/dbrunner'
    workload     = $Workload
    concurrency  = $Concurrency
    durationSeconds = $Duration
    warmupSeconds = $Warmup
    cpuMode      = $CpuMode
    cpuSet       = $liveCpuset
    loadCpuset   = if ($clientCpuset.Count -gt 0) { $clientCpuset[1] } else { "0-$($logical - 1)" }
    previousCpuset = $previousCpuset
    prepared     = (-not $NoPrepared)
    poolSize     = "one connection per client; concurrency $Concurrency"
    binaryVariant = $binaryVariant
    hostMicroarchitecture = $hostMicro
    engineImageDigest = $engineImageId
    autovacuum   = $autovacuum
    dsnRedacted  = "postgres://${User}:****@${Engine}:5432/${Database}"
    engineMeta   = $engineMeta.Trim()
    recordedUtc  = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    psVersion    = $PSVersionTable.PSVersion.ToString()
}
$meta | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $runDir 'meta.json') -Encoding UTF8

Write-Host ""
Write-Host ("median: {0:N1} ops/s   cv: {1:N2}% ({2})   p50: {3}ms   p99: {4}ms" -f `
    $medianRps, $cv, $stability, $summary.medianP50ms, $summary.medianP99ms)
Write-Host "dir: $runDir"

# Keep the engine pinned for the next cell of the same mode; the caller restores
# all-core explicitly. Recorded so a forgotten restore is visible in the ledger.
if ($CpuMode -eq 'single-core') {
    Write-Host "note: $containerName is still pinned to CPU 0; restore with"
    Write-Host "      docker update --cpuset-cpus=0-$($logical - 1) $containerName"
}
