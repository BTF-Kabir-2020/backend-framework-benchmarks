# scripts/db-load.ps1 — load the deterministic dataset into one engine and
# record its checksum.
#
# Why a separate script: the schema and dataset must be byte-identical on both
# engines before a single workload runs. This script applies the same
# schema.sql through the same psql binary from the same image, so the loading
# path is a constant across engines, not a variable. Only the target host and
# port change.
#
# The checksum output is written to results/db/dataset-<engine>.txt and is the
# proof that both engines received the same data (gate G3/G4 of the DB track).

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('db18', 'pgrust')]
    [string]$Engine,

    [string]$User = 'bench',
    [string]$Database = 'bench',
    [string]$Password = 'bench',

    # Container-side port. Both engines listen on 5432 inside the bridge network.
    [int]$EnginePort = 5432,

    # Recorded but not used for routing: the external mapping, for the report.
    [int]$HostPort = 0
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$schemaPath = Join-Path $root 'workloads\db\engine\schema.sql'
$checksumPath = Join-Path $root 'workloads\db\engine\checksum.sql'
$outDir = Join-Path $root 'results\db'

if (-not (Test-Path $schemaPath)) { throw "missing schema: $schemaPath" }
if (-not (Test-Path $checksumPath)) { throw "missing checksum file: $checksumPath" }
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

if ($HostPort -eq 0) {
    if ($Engine -eq 'db18') { $HostPort = 18100 } else { $HostPort = 18101 }
}

# The network name depends on the compose project name, so it is read from an
# existing container instead of being guessed. A wrong network produces a psql
# connection timeout, which reads like a broken engine rather than a wrong flag.
$net = docker inspect bench-db-1 --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' 2>$null
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($net)) {
    throw "cannot determine the compose network; is bench-db-1 running?"
}
$net = $net.Trim()

# Client image: the same major version as the engine target where possible, and
# always the official postgres image so psql semantics do not vary by package.
$clientImage = 'postgres:18.6-alpine'

$psqlArgs = @(
    'run', '--rm', '-i',
    '--network', $net,
    '-e', "PGPASSWORD=$Password",
    $clientImage,
    'psql', '-h', $Engine, '-p', "$EnginePort", '-U', $User, '-d', $Database,
    '-v', 'ON_ERROR_STOP=1', '--quiet', '-f', '-'
)

Write-Host "engine   : $Engine (container host, port $EnginePort; host port $HostPort)"
Write-Host "network  : $net"
Write-Host "client   : $clientImage"
Write-Host "schema   : $schemaPath"

# PowerShell 5.1 encodes native-command stdin as ASCII by default, which would
# strip any non-ASCII character in the SQL. Force UTF-8 without a BOM.
$prevEncoding = $OutputEncoding
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

try {
    Write-Host "`n=== applying schema + dataset ==="
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Get-Content $schemaPath -Raw | docker @psqlArgs
    if ($LASTEXITCODE -ne 0) { throw "schema load failed on $Engine (exit $LASTEXITCODE)" }
    $sw.Stop()
    Write-Host ("schema applied in {0:N1}s" -f $sw.Elapsed.TotalSeconds)

    Write-Host "`n=== checksum ==="
    $checksumOut = Get-Content $checksumPath -Raw | docker @psqlArgs
    if ($LASTEXITCODE -ne 0) { throw "checksum query failed on $Engine (exit $LASTEXITCODE)" }

    $checksumOut | ForEach-Object { Write-Host $_ }

    $target = Join-Path $outDir ("dataset-{0}.txt" -f $Engine)
    $header = @(
        "# dataset checksum record",
        "# engine        : $Engine",
        "# enginePort    : $EnginePort",
        "# hostPort      : $HostPort",
        "# clientImage   : $clientImage",
        "# schemaSha256  : $((Get-FileHash $schemaPath -Algorithm SHA256).Hash)",
        "# recordedUtc   : $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))",
        ""
    )
    $header + $checksumOut | Set-Content -Path $target -Encoding UTF8
    Write-Host "`nwritten: $target"
}
finally {
    $OutputEncoding = $prevEncoding
}
