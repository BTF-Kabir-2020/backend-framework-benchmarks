# measure-phase1.ps1 - the measured sweep for one set of adapters.
#
# Why a script and not a loop typed at the prompt: the sweep is the record. The
# order of cells, the pinning, the restore, the repetition count and the load
# cpuset must be the same every time it is run, or two sittings cannot be
# compared.
#
# What it does per cell:
#   1. pins the container under test according to -Mode
#   2. calls run-cell.ps1, which re-reads the live cpuset and aborts on mismatch
#   3. restores the container to all cores
#
# Single-core pinning detail: the host is an SMT machine. Logical CPU 0 and CPU 8
# are siblings, so the generator is kept off both (2-7,10-15). Putting the load
# on CPU 8 would make the "single-core" cell a two-thread cell with extra
# contention.
#
# Usage:
#   .\scripts\measure-phase1.ps1
#   .\scripts\measure-phase1.ps1 -Frameworks laravel-rust,laravel-php -Reps 5
#   .\scripts\measure-phase1.ps1 -Frameworks axum -Workloads w1 -Reps 3

param(
    [string[]]$Frameworks = @('laravel-rust', 'laravel-php'),
    [string[]]$Workloads  = @('w1', 'w2', 'w3'),
    [ValidateSet('all-core', 'single-core', 'both')][string]$Mode = 'both',
    [int]$Concurrency = 50,
    [int]$Reps = 5,
    [int]$Seconds = 10,
    [int]$WarmupSeconds = 5,
    [string]$RepoRoot = 'E:\backend-framework-benchmarks'
)

$ErrorActionPreference = 'Stop'

$runner = Join-Path (Join-Path $RepoRoot 'scripts') 'run-cell.ps1'
if (-not (Test-Path $runner)) { throw "runner not found: $runner" }

# Port on the host is only used for the contract check; measurement goes over
# the compose network by service name, which is the same path every adapter is
# measured on.
$targets = @{
    'axum'         = @{ Service = 'axum';         Port = 18080 }
    'hyper'        = @{ Service = 'hyper';        Port = 18102 }
    'express'      = @{ Service = 'express';      Port = 18081 }
    'node-native'  = @{ Service = 'node-native';  Port = 18082 }
    'laravel-rust' = @{ Service = 'laravel-rust'; Port = 18083 }
    'laravel-php'  = @{ Service = 'laravel-php';  Port = 18084 }
    'laravel-php-persistent' = @{ Service = 'laravel-php-persistent'; Port = 18091 }
    'gin'          = @{ Service = 'gin';          Port = 18085 }
    'fiber'        = @{ Service = 'fiber';        Port = 18086 }
    'echo'         = @{ Service = 'echo';         Port = 18087 }
    'go-native'    = @{ Service = 'go-native';    Port = 18099 }
    'fastify'      = @{ Service = 'fastify';      Port = 18088 }
    'rocket'       = @{ Service = 'rocket';       Port = 18089 }
    'nextjs'       = @{ Service = 'nextjs';       Port = 18090 }
    'spring-boot'  = @{ Service = 'spring-boot';  Port = 18092 }
    'javalin'      = @{ Service = 'javalin';      Port = 18093 }
    'vertx'        = @{ Service = 'vertx';        Port = 18094 }
    'python-fastapi' = @{ Service = 'python-fastapi'; Port = 18095 }
    'python-django'  = @{ Service = 'python-django';  Port = 18096 }
    'python-flask'   = @{ Service = 'python-flask';   Port = 18097 }
    'astro'        = @{ Service = 'astro';        Port = 18098 }
}

$workloadDefs = @{
    'w1' = @{ Path = '/w1/minimal';      Method = 'GET';  Body = '' }
    'w2' = @{
        Path   = '/w2/validate'
        Method = 'POST'
        Body   = '{"id":42,"name":"bench","tags":["alpha","beta"]}'
    }
    'w3' = @{ Path = '/w3/items/42';     Method = 'GET';  Body = '' }
}

$modes = if ($Mode -eq 'both') { @('all-core', 'single-core') } else { @($Mode) }

# CPU 0 is the container's core in single-core mode; 2-7 and 10-15 exclude it
# and its SMT sibling.
$singleCoreLoadCpuset = '2-7,10-15'

function Set-CpuMode {
    param([string]$Container, [string]$Mode)

    if ($Mode -eq 'single-core') {
        docker update --cpuset-cpus=0 $Container | Out-Null
    }
    else {
        docker update --cpuset-cpus=0-15 $Container | Out-Null
    }
    if ($LASTEXITCODE -ne 0) { throw "docker update failed for $Container" }
}

$started = Get-Date
$done = @()
$failed = @()

foreach ($fw in $Frameworks) {
    if (-not $targets.ContainsKey($fw)) { throw "unknown framework: $fw" }
    $t = $targets[$fw]
    $container = "bench-$($t.Service)-1"
    $baseUrl = "http://$($t.Service):8080"

    $running = (docker inspect -f '{{.State.Running}}' $container 2>$null | Out-String).Trim()
    if ($running -ne 'true') { throw "$container is not running; bring the stack up first" }

    foreach ($m in $modes) {
        Set-CpuMode -Container $container -Mode $m
        try {
            foreach ($w in $Workloads) {
                if (-not $workloadDefs.ContainsKey($w)) { throw "unknown workload: $w" }
                $d = $workloadDefs[$w]

                $label = "$fw / $w / $m / c=$Concurrency"
                Write-Host "=== $label ==="

                $argv = @(
                    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
                    '-Framework', $fw,
                    '-BaseUrl', $baseUrl,
                    '-Workload', $d.Path,
                    '-Method', $d.Method,
                    '-Concurrency', "$Concurrency",
                    '-Seconds', "$Seconds",
                    '-Reps', "$Reps",
                    '-WarmupSeconds', "$WarmupSeconds",
                    '-CpuMode', $m,
                    '-OutRoot', (Join-Path $RepoRoot 'results\raw')
                )
                if ($d.Body -ne '') { $argv += @('-Body', $d.Body) }
                if ($m -eq 'single-core') { $argv += @('-LoadCpuset', $singleCoreLoadCpuset) }

                $out = & powershell @argv 2>&1
                $code = $LASTEXITCODE
                $out | ForEach-Object { Write-Host $_ }

                if ($code -ne 0) {
                    $failed += $label
                }
                else {
                    $done += $label
                }
            }
        }
        finally {
            # Restore even if a cell threw: leaving a container pinned to one
            # core silently corrupts every later cell.
            docker update --cpuset-cpus=0-15 $container | Out-Null
        }
    }
}

$elapsed = (Get-Date) - $started

Write-Host ""
Write-Host "=== sweep complete ==="
Write-Host ("elapsed: {0:n1} min" -f $elapsed.TotalMinutes)
Write-Host ("cells ok: {0}" -f $done.Count)
foreach ($d in $done) { Write-Host "  ok   $d" }
if ($failed.Count -gt 0) {
    Write-Host ("cells failed: {0}" -f $failed.Count)
    foreach ($f in $failed) { Write-Host "  FAIL $f" }
    exit 1
}
