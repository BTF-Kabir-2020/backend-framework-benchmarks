# run-cell.ps1 - one measured cell: N repetitions of one workload against one adapter.
# Writes an immutable run directory under results/raw/<run-id>/.
#
# oha 1.17 JSON shape (verified against a real run):
#   .metrics.requests_per_sec
#   .metrics.success_rate
#   .metrics.latency_ms.{min,mean,p50,p95,p99,max}
# There is no p90 field in oha's JSON; p90 is reported as unavailable rather
# than silently derived.
#
# Usage:
#   .\scripts\run-cell.ps1 -Framework axum -BaseUrl http://axum:8080 `
#       -Workload /w1/minimal -Concurrency 50 -Seconds 10 -Reps 3

param(
    [Parameter(Mandatory = $true)][string]$Framework,
    [Parameter(Mandatory = $true)][string]$BaseUrl,
    [Parameter(Mandatory = $true)][string]$Workload,
    [int]$Concurrency = 50,
    [int]$Seconds = 10,
    [int]$Reps = 3,
    [int]$WarmupSeconds = 5,
    [string]$Method = 'GET',
    [string]$Body = '',
    [string]$Network = 'bench_benchnet',
    [string]$LoadImage = 'bench/oha:latest',
    # Which engine the adapter under test was pointed at, recorded in
    # meta.json. It defaults to the backend track's engine; Track C runs pass
    # the engine they actually measured, so a mixed-engine table cannot happen
    # by accident.
    [string]$DatabaseVersion = 'postgres:17-alpine',
    [string]$OutRoot = 'E:\backend-framework-benchmarks\results\raw',
    # Dual-mode reporting is mandatory (docs/methodology.md). The mode is a
    # declared intent; the cpuset is read back from the running container and
    # the two must agree, or the run aborts. A mislabelled cell is worse than
    # a missing one.
    [ValidateSet('all-core', 'single-core')][string]$CpuMode = 'all-core',
    # Optional cpuset for the load generator, e.g. '8-15'. In single-core mode
    # the generator must not share the core under test, otherwise the cell
    # measures contention instead of the adapter.
    [string]$LoadCpuset = ''
)

$ErrorActionPreference = 'Stop'

$ts = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$workloadId = ($Workload -replace '^/', '' -replace '/', '-')
$runId = "$ts-$Framework-$workloadId-c$Concurrency"
$dir = Join-Path $OutRoot $runId
New-Item -ItemType Directory -Force -Path $dir | Out-Null

$adapterMeta = Get-Content (Join-Path (Join-Path 'E:\backend-framework-benchmarks\adapters' $Framework) 'adapter.json') -Raw | ConvertFrom-Json

# --- metadata (methodology.md section 3) -----------------------------------
$os = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1

# Compose names containers `<project>-<service>-1`; the project name is `bench`
# in docker-compose.yml. The cpuset is read from the live container rather than
# assumed, because the whole point of the field is to prove what actually ran.
$containerName = "bench-$Framework-1"
$targetCpuset = ''
try {
    $targetCpuset = (& docker inspect $containerName --format '{{.HostConfig.CpusetCpus}}' 2>$null | Out-String).Trim()
} catch {
    throw "cannot inspect $containerName; is the adapter running? ($($_.Exception.Message))"
}
if ($LASTEXITCODE -ne 0) { throw "docker inspect failed for $containerName" }

$kernel = (& docker version --format '{{.Server.KernelVersion}}' 2>$null | Out-String).Trim()

# The declared mode and the observed cpuset must agree. On a 16-thread host,
# `docker update --cpuset-cpus=0-15` is the full CPU set — the same condition as
# an empty cpuset — so it is accepted as all-core rather than rejected for not
# being empty.
$fullCpuset = '0-' + ($cpu.NumberOfLogicalProcessors - 1)
if ($CpuMode -eq 'single-core' -and ($targetCpuset -eq '' -or $targetCpuset.Contains(',') -or $targetCpuset.Contains('-'))) {
    throw "CpuMode=single-core but $containerName has cpuset '$targetCpuset'. Pin it first: docker update --cpuset-cpus=0 $containerName"
}
if ($CpuMode -eq 'all-core' -and $targetCpuset -ne '' -and $targetCpuset -ne $fullCpuset) {
    throw "CpuMode=all-core but $containerName is pinned to cpuset '$targetCpuset' (full set here is '$fullCpuset'). Restore it first: docker update --cpuset-cpus=$fullCpuset $containerName"
}

$meta = [ordered]@{
    runId           = $runId
    timestampUtc    = $ts
    framework       = $Framework
    frameworkVersion = $adapterMeta.version
    runtime         = $adapterMeta.runtime
    workload        = $workloadId
    method          = $Method
    mode            = 'container-bridge'
    cpuMode         = $CpuMode
    cpuSet          = $targetCpuset
    loadCpuset      = $LoadCpuset
    concurrency     = $Concurrency
    durationSeconds = $Seconds
    repetitions     = $Reps
    warmupSeconds   = $WarmupSeconds
    loadTool        = 'oha'
    loadToolVersion = '1.17.0'
    loadArgs        = "-z ${Seconds}s -c $Concurrency --output-format json --no-tui"
    targetUrl       = "$BaseUrl$Workload"
    hostOs          = $os.Caption
    hostBuild       = $os.BuildNumber
    cpu             = $cpu.Name.Trim()
    physicalCores   = $cpu.NumberOfCores
    logicalCpus     = $cpu.NumberOfLogicalProcessors
    ramGb           = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
    dockerVmKernel  = $kernel
    databaseVersion = $DatabaseVersion
    hostCpuLoadPct = [math]::Round((Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average, 1)
    hostFreeMemMB  = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1024, 0)
    datasetRows     = 10000
    exitStatus      = 0
    error           = $null
}
$meta | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $dir 'meta.json') -Encoding utf8

Write-Host "run: $runId"
Write-Host "target: $BaseUrl$Workload  c=$Concurrency  ${Seconds}s x$Reps"

$common = @('run', '--rm', '--name', "bench-load-$runId", '--network', $Network)
# A recorded-but-unapplied cpuset would make the metadata a lie: single-core
# cells are only meaningful if the generator is not competing for the core under
# test. The flag is applied when given, and meta.json records the same string.
if ($LoadCpuset -ne '') { $common += @('--cpuset-cpus', $LoadCpuset) }
$common += @($LoadImage,
    '-z', "${Seconds}s", '-c', "$Concurrency", '-m', $Method, '--no-tui')
if ($Body -ne '') { $common += @('-d', $Body) }
$common += "$BaseUrl$Workload"

# --- warm-up (discarded) ---------------------------------------------------
Write-Host "warm-up ${WarmupSeconds}s (discarded)"
$warm = @('run', '--rm', '--network', $Network)
if ($LoadCpuset -ne '') { $warm += @('--cpuset-cpus', $LoadCpuset) }
$warm += @($LoadImage,
    '-z', "${WarmupSeconds}s", '-c', "$Concurrency", '-m', $Method, '--no-tui')
if ($Body -ne '') { $warm += @('-d', $Body) }
$warm += "$BaseUrl$Workload"
& docker @warm 2>&1 | Out-Null

# --- measured repetitions --------------------------------------------------
$rows = @()
for ($r = 1; $r -le $Reps; $r++) {
    $args = $common[0..($common.Count - 2)]
    $args += @('--output-format', 'json')
    $args += $common[-1]

    # Resource sampling (P3-05): the load runs in a background job while this
    # loop reads docker stats. `docker stats --no-stream` takes about a second
    # on this host, so the effective rate is roughly 1 Hz; the samples are
    # recorded, not a claimed rate.
    $samples = @()
    $job = Start-Job -ScriptBlock { param($a) & docker @a 2>$null } -ArgumentList (, $args)
    while ($job.State -eq 'Running') {
        # Both sides of the conversation: the server container and the load
        # container. Without the load side, a slow number cannot be split
        # between "the server is slow" and "the generator ran out of CPU".
        foreach ($target in @($containerName, "bench-load-$runId")) {
            # A container that has just exited (the load finishes first) makes
            # docker stats print EOF on stderr; that is a lost sample, not a
            # failed run, so it is swallowed here on purpose.
            $stat = $null
            try { $stat = docker stats --no-stream --format '{{json .}}' $target 2>$null } catch { $stat = $null }
            if ($LASTEXITCODE -ne 0) { $stat = $null }
            if ($stat) {
                $obj = $stat | ConvertFrom-Json
                $obj | Add-Member -NotePropertyName target -NotePropertyValue $target -Force
                $samples += $obj
            }
        }
        Start-Sleep -Milliseconds 200
    }
    $out = Receive-Job $job
    Remove-Job $job
    if (-not $out) { throw "oha produced no output on rep $r" }

    if ($samples.Count -gt 0) {
        $samples | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $dir ("rep{0}.resources.json" -f $r)) -Encoding utf8
    }

    $file = Join-Path $dir ("rep{0}.json" -f $r)
    ($out -join "`n") | Set-Content -Path $file -Encoding utf8

    $j = Get-Content $file -Raw | ConvertFrom-Json
    $m = $j.metrics
    if ($null -eq $m) { throw "rep $r has no .metrics block: $file" }

    $rows += [pscustomobject]@{
        rep    = $r
        rps    = [math]::Round([double]$m.requests_per_sec, 1)
        p50    = [math]::Round([double]$m.latency_ms.p50, 2)
        p95    = [math]::Round([double]$m.latency_ms.p95, 2)
        p99    = [math]::Round([double]$m.latency_ms.p99, 2)
        max    = [math]::Round([double]$m.latency_ms.max, 2)
        errors = [math]::Round((1 - [double]$m.success_rate) * 100, 3)
        cpu    = if ($samples.Count -gt 0) { [math]::Round((($samples | Where-Object { $_.target -eq $containerName } | ForEach-Object { [double]($_.CPUPerc -replace '%', '') }) | Measure-Object -Average).Average, 1) } else { $null }
        loadCpu = if ($samples.Count -gt 0) { [math]::Round((($samples | Where-Object { $_.target -like 'bench-load-*' } | ForEach-Object { [double]($_.CPUPerc -replace '%', '') }) | Measure-Object -Average).Average, 1) } else { $null }
        mem    = if ($samples.Count -gt 0) { (($samples | Where-Object { $_.target -eq $containerName } | Select-Object -Last 1).MemUsage) } else { '' }
    }
    Write-Host ("  rep{0}: {1,10:N1} req/s   p50={2,7:N2}ms  p99={3,8:N2}ms  err={4}%" -f `
            $r, $rows[-1].rps, $rows[-1].p50, $rows[-1].p99, $rows[-1].errors)
}

# --- summary ---------------------------------------------------------------
function Get-Median {
    param([double[]]$Values)
    $s = @($Values | Sort-Object)
    if ($s.Count -eq 0) { return $null }
    if ($s.Count % 2 -eq 1) { return $s[[int](($s.Count - 1) / 2)] }
    return ($s[$s.Count / 2 - 1] + $s[$s.Count / 2]) / 2
}

$rpsValues = [double[]]@($rows.rps)
$mean = ($rpsValues | Measure-Object -Average).Average
$variance = (($rpsValues | ForEach-Object { [math]::Pow($_ - $mean, 2) } | Measure-Object -Sum).Sum) / $rpsValues.Count
$sd = [math]::Sqrt($variance)
$cv = if ($mean -gt 0) { [math]::Round(($sd / $mean) * 100, 2) } else { 999 }

$summary = [ordered]@{
    runId        = $runId
    framework    = $Framework
    workload     = $workloadId
    concurrency  = $Concurrency
    repetitions  = $Reps
    medianRps    = [math]::Round((Get-Median $rpsValues), 1)
    meanRps      = [math]::Round($mean, 1)
    minRps       = ($rpsValues | Measure-Object -Minimum).Minimum
    maxRps       = ($rpsValues | Measure-Object -Maximum).Maximum
    cvPercent    = $cv
    stability    = if ($cv -gt 5) { 'unstable' } else { 'stable' }
    medianP50ms  = Get-Median ([double[]]@($rows.p50))
    medianP95ms  = Get-Median ([double[]]@($rows.p95))
    medianP99ms  = Get-Median ([double[]]@($rows.p99))
    maxErrorsPct = ($rows.errors | Measure-Object -Maximum).Maximum
}
$summary | ConvertTo-Json -Depth 3 | Set-Content -Path (Join-Path $dir 'summary.json') -Encoding utf8

Write-Host ""
Write-Host ("median: {0:N1} req/s   cv: {1}% ({2})   p50: {3}ms   p99: {4}ms" -f `
        $summary.medianRps, $summary.cvPercent, $summary.stability, $summary.medianP50ms, $summary.medianP99ms)
Write-Host "dir: $dir"
