# scripts/remeasure-w3-isolated.ps1 - re-measure every W3 cell with exactly one
# adapter running.
#
# Why: PostgreSQL defaults to max_connections = 100. Every adapter container
# keeps an idle pool (16 to 64 connections), so with 19 adapters up the database
# hit its ceiling and later W3 cells were starved. The symptom was not an error
# in every case: rocket W3 returned 100% errors at 5 req/s, echo fell to
# 485 req/s, fastify to 360 req/s - while the same adapters were fine on W1/W2
# (no database). In isolation rocket W3 measured 12,875 req/s, stable.
#
# This script stops every other adapter before measuring one, so a W3 number
# reflects the adapter against the database, not the adapter against the other
# eighteen idle pools.

[CmdletBinding()]
param(
    [string[]]$Frameworks = @(
        'axum','express','node-native','laravel-rust','laravel-php',
        'laravel-php-persistent','gin','fiber','echo','fastify','rocket',
        'nextjs','spring-boot','javalin','vertx','python-fastapi',
        'python-django','python-flask','astro'
    ),
    [int]$Reps = 5
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$ports = @{
    'axum'=18080; 'express'=18081; 'node-native'=18082; 'laravel-rust'=18083;
    'laravel-php'=18084; 'gin'=18085; 'fiber'=18086; 'echo'=18087;
    'fastify'=18088; 'rocket'=18089; 'nextjs'=18090; 'laravel-php-persistent'=18091;
    'spring-boot'=18092; 'javalin'=18093; 'vertx'=18094; 'python-fastapi'=18095;
    'python-django'=18096; 'python-flask'=18097; 'astro'=18098
}

$log = Join-Path $root '.local-scratch\remeasure-w3-isolated.log'
New-Item -ItemType Directory -Force -Path (Split-Path $log) | Out-Null
"started $(Get-Date -Format o)" | Tee-Object -FilePath $log

foreach ($fw in $Frameworks) {
    $others = $Frameworks | Where-Object { $_ -ne $fw }
    Write-Host "=== $fw : stopping $($others.Count) other adapters ==="
    if ($others.Count -gt 0) { docker compose stop @others 2>$null | Out-Null }
    docker compose up -d $fw 2>$null | Out-Null

    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        try {
            $r = Invoke-WebRequest -Uri "http://localhost:$($ports[$fw])/healthz" -UseBasicParsing -TimeoutSec 4
            if ($r.StatusCode -eq 200) { $ready = $true; break }
        } catch { Start-Sleep -Seconds 3 }
    }
    if (-not $ready) { Write-Warning "$fw did not become healthy; skipping"; continue }

    & (Join-Path $PSScriptRoot 'measure-phase1.ps1') -Frameworks @($fw) -Workloads @('w3') -Mode both -Reps $Reps 2>&1 |
        Tee-Object -FilePath $log -Append
}

docker compose stop @Frameworks 2>$null | Out-Null
"finished $(Get-Date -Format o)" | Tee-Object -FilePath $log -Append
