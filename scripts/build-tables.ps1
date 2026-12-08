# build-tables.ps1 - turn raw run directories into comparison tables.
#
# Reads   results/raw/*/{meta.json,summary.json}
# Writes  results/processed/tables.md    (human)
#         results/processed/tables.json  (machine)
#
# Rule that this script exists to enforce: two numbers are only placed in the
# same table when workload, concurrency and cpuMode all match. A run whose
# metadata cannot prove its cpuMode is excluded and named in an appendix -
# never merged, never guessed. Dual-mode reporting is mandatory, so an
# unlabelled cell is a data defect, not a rounding decision.
#
# Usage:  .\scripts\build-tables.ps1

param(
    [string]$RawRoot = 'E:\backend-framework-benchmarks\results\raw',
    [string]$OutRoot = 'E:\backend-framework-benchmarks\results\processed'
)

$ErrorActionPreference = 'Stop'

New-Item -ItemType Directory -Force -Path $OutRoot | Out-Null

$runs = @()
$unclassified = @()

# External exclusion list: one run id per line, '#' starts the reason. It is a
# file so a whole invalid batch can be excluded with an audit trail instead of
# editing this script or deleting raw data.
$invalidList = @{}
$invalidPath = Join-Path $PSScriptRoot '..\results\invalid-runs.txt'
if (Test-Path $invalidPath) {
    foreach ($line in (Get-Content $invalidPath)) {
        $trim = $line.Trim()
        if ($trim -eq '' -or $trim.StartsWith('#')) { continue }
        $parts = $trim -split '\s*#\s*', 2
        $id = $parts[0].Trim()
        $why = if ($parts.Count -gt 1 -and $parts[1].Trim() -ne '') { $parts[1].Trim() } else { 'listed as invalid' }
        $invalidList[$id] = $why
    }
}

# Runs that were re-measured at 5 repetitions. The old run stays on disk and in
# the ledger; it is only kept out of the comparison tables so one cell is not
# counted twice. Nothing here is deleted or reinterpreted.
$superseded = @{
    '20261203T194736Z-axum-w2-validate-c50'        = '20261204T223511Z-axum-w2-validate-c50'
    '20261203T194817Z-node-native-w2-validate-c50'  = '20261204T223724Z-node-native-w2-validate-c50'
    '20261203T194857Z-express-w2-validate-c50'      = '20261204T223933Z-express-w2-validate-c50'
    '20261203T194936Z-axum-w3-items-42-c50'         = '20261204T223619Z-axum-w3-items-42-c50'
    '20261203T195016Z-node-native-w3-items-42-c50'  = '20261204T223828Z-node-native-w3-items-42-c50'
    '20261203T195056Z-express-w3-items-42-c50'      = '20261204T224038Z-express-w3-items-42-c50'
    '20261204T103156Z-laravel-php-w3-items-42-c1'   = '20261204T224142Z-laravel-php-w3-items-42-c1'
    '20261204T103220Z-laravel-php-w3-items-42-c5'   = '20261204T224246Z-laravel-php-w3-items-42-c5'
    '20261204T103242Z-laravel-php-w3-items-42-c10'  = '20261204T224350Z-laravel-php-w3-items-42-c10'
    '20261204T103305Z-laravel-php-w3-items-42-c25'  = '20261204T224455Z-laravel-php-w3-items-42-c25'
    '20261204T103329Z-laravel-php-w3-items-42-c50'  = '20261204T105344Z-laravel-php-w3-items-42-c50'
    '20261204T105945Z-laravel-php-w3-items-42-c1'   = '20261204T224142Z-laravel-php-w3-items-42-c1'
    '20261204T110008Z-laravel-php-w3-items-42-c5'   = '20261204T224246Z-laravel-php-w3-items-42-c5'
    '20261204T110030Z-laravel-php-w3-items-42-c10'  = '20261204T224350Z-laravel-php-w3-items-42-c10'
    '20261204T110052Z-laravel-php-w3-items-42-c25'  = '20261204T224455Z-laravel-php-w3-items-42-c25'
    '20261204T110115Z-laravel-php-w3-items-42-c50'  = '20261204T105344Z-laravel-php-w3-items-42-c50'
    '20261204T101644Z-laravel-php-persistent-w3-items-42-c50' = '20261204T105550Z-laravel-php-persistent-w3-items-42-c50 (the first persistent attempt was inert; the corrected options config is the measured variant)'
    '20261204T101328Z-laravel-php-w3-items-42-c50'  = '20261204T105344Z-laravel-php-w3-items-42-c50 (same configuration, final image)'
    '20261204T100713Z-laravel-php-w3-items-42-c50'  = '20261204T105344Z-laravel-php-w3-items-42-c50 (same configuration, final image)'

    # Track C runs (adapters pointed at PGRust). They are not Track B cells:
    # mixing them into these tables would silently swap the engine under the
    # same framework name. Reported in reports/db/backend-database-combinations.md.
    # The first six are the invalid attempt (axum stayed on `db`; gin and
    # laravel-rust answered 500 because `items` was absent on PGRust).
    '20261205T034416Z-axum-w3-items-42-c50'        = 'Track C, invalid: axum ignored DATABASE_URL and measured against db; see reports/db/backend-database-combinations.md'
    '20261205T034520Z-axum-w3-items-42-c50'        = 'Track C, invalid: same as above'
    '20261205T034632Z-gin-w3-items-42-c50'         = 'Track C, invalid: 500s, items absent on PGRust'
    '20261205T034734Z-gin-w3-items-42-c50'         = 'Track C, invalid: same as above'
    '20261205T034841Z-laravel-rust-w3-items-42-c50' = 'Track C, invalid: 500s, items absent on PGRust'
    '20261205T034945Z-laravel-rust-w3-items-42-c50' = 'Track C, invalid: same as above'
    # The valid Track C reruns, against PGRust.
    '20261205T040123Z-axum-w3-items-42-c50'        = 'Track C against PGRust; see reports/db/backend-database-combinations.md'
    '20261205T040225Z-axum-w3-items-42-c50'        = 'Track C against PGRust; see reports/db/backend-database-combinations.md'
    '20261205T040335Z-gin-w3-items-42-c50'         = 'Track C against PGRust; see reports/db/backend-database-combinations.md'
    '20261205T040438Z-gin-w3-items-42-c50'         = 'Track C against PGRust; see reports/db/backend-database-combinations.md'
    '20261205T040544Z-laravel-rust-w3-items-42-c50' = 'Track C against PGRust; see reports/db/backend-database-combinations.md'
    '20261205T040647Z-laravel-rust-w3-items-42-c50' = 'Track C against PGRust; see reports/db/backend-database-combinations.md'

    # Smoke test for the resource sampler: one repetition, five seconds. The
    # 5-repetition c=10 cell of the same configuration is the real one.
    '20261205T062049Z-axum-w1-minimal-c10'        = '20261205T053312Z-axum-w1-minimal-c10 (smoke test of the resource sampler, 1 rep, 5 s)'
}

foreach ($dir in (Get-ChildItem $RawRoot -Directory | Sort-Object Name)) {
    $metaPath = Join-Path $dir.FullName 'meta.json'
    $sumPath = Join-Path $dir.FullName 'summary.json'

    if (-not (Test-Path $metaPath)) { continue }
    if (-not (Test-Path $sumPath)) { continue }

    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json
    $sum = Get-Content $sumPath -Raw | ConvertFrom-Json

    if ($invalidList.ContainsKey($meta.runId)) {
        $unclassified += [pscustomobject]@{
            runId     = $meta.runId
            framework = $meta.framework
            workload  = $meta.workload
            reason    = $invalidList[$meta.runId]
        }
        continue
    }

    # A run with failed requests is not a measurement, whatever the median
    # says: a 100%-error run reports a stable 20 req/s. This is checked
    # mechanically so no invalid batch has to be remembered by hand.
    if ($null -ne $sum.maxErrorsPct -and [double]$sum.maxErrorsPct -gt 0) {
        $unclassified += [pscustomobject]@{
            runId     = $meta.runId
            framework = $meta.framework
            workload  = $meta.workload
            reason    = "maxErrorsPct=$($sum.maxErrorsPct): failed requests, not a measurement"
        }
        continue
    }

    if ($superseded.ContainsKey($meta.runId)) {
        $unclassified += [pscustomobject]@{
            runId     = $meta.runId
            framework = $meta.framework
            workload  = $meta.workload
            reason    = "superseded by $($superseded[$meta.runId])"
        }
        continue
    }

    $cpuMode = $meta.cpuMode
    if ([string]::IsNullOrWhiteSpace($cpuMode)) {
        $unclassified += [pscustomobject]@{
            runId    = $meta.runId
            framework = $meta.framework
            workload = $meta.workload
            reason   = 'meta.json has no cpuMode (recorded before the field existed)'
        }
        continue
    }

    if ($null -eq $meta.exitStatus -or $meta.exitStatus -ne 0) {
        $unclassified += [pscustomobject]@{
            runId     = $meta.runId
            framework = $meta.framework
            workload  = $meta.workload
            reason    = "exitStatus=$($meta.exitStatus) error=$($meta.error)"
        }
        continue
    }

    $runs += [pscustomobject]@{
        runId      = $meta.runId
        framework  = $meta.framework
        version    = $meta.frameworkVersion
        workload   = $meta.workload
        method     = $meta.method
        cpuMode    = $cpuMode
        cpuSet     = $meta.cpuSet
        concurrency = $meta.concurrency
        reps       = $meta.repetitions
        seconds    = $meta.durationSeconds
        medianRps  = $sum.medianRps
        meanRps    = $sum.meanRps
        cv         = $sum.cvPercent
        stability  = $sum.stability
        p50        = $sum.medianP50ms
        p95        = $sum.medianP95ms
        p99        = $sum.medianP99ms
        errorsPct  = $sum.maxErrorsPct
        hostCpu    = $meta.cpu
        hostCores  = $meta.physicalCores
    }
}

# One row per cell rule: for the same framework, workload, cpuMode and
# concurrency, only the newest run is placed in a table. The old ones stay on
# disk and in the excluded list. This is not cosmetic: the same configuration
# measured 59,694 and 118,731 req/s for axum w1 c=50 in two sittings on this
# host, so showing both rows as separate cells would invite picking one.
$measurable = @($runs)
if ($measurable.Count -gt 0) {
    $keepers = @{}
    foreach ($g in ($measurable | Group-Object -Property framework, workload, cpuMode, concurrency)) {
        $newest = $g.Group | Sort-Object runId | Select-Object -Last 1
        $keepers[$g.Name] = $newest.runId
    }
    $drop = @()
    foreach ($r in $measurable) {
        $key = "$($r.framework), $($r.workload), $($r.cpuMode), $($r.concurrency)"
        if ($keepers[$key] -ne $r.runId) {
            $drop += $r
            $unclassified += [pscustomobject]@{
                runId     = $r.runId
                framework = $r.framework
                workload  = $r.workload
                reason    = "superseded by $($keepers[$key]) (same configuration, newer measurement)"
            }
        }
    }
    if ($drop.Count -gt 0) {
        $runs = @($runs | Where-Object { $drop.runId -notcontains $_.runId })
    }
}

$groups = $runs | Group-Object -Property workload, cpuMode, concurrency | Sort-Object Name

$md = New-Object System.Text.StringBuilder
[void]$md.AppendLine('# Comparison tables')
[void]$md.AppendLine('')
[void]$md.AppendLine("Generated by ``scripts/build-tables.ps1`` from ``results/raw/``.")
[void]$md.AppendLine('')
[void]$md.AppendLine('A row is a single run directory. Cells are only compared inside one')
[void]$md.AppendLine('`workload x cpuMode x concurrency` group. `median` is the median of the')
[void]$md.AppendLine('per-repetition `requests_per_sec` values; `CV` is their coefficient of')
[void]$md.AppendLine('variation, and anything above 5% is marked `unstable` because the cell')
[void]$md.AppendLine('cannot support a ranking at that spread.')
[void]$md.AppendLine('')

foreach ($g in $groups) {
    $parts = $g.Name -split ', '
    $workload = $parts[0]; $cpuMode = $parts[1]; $conc = $parts[2]

    [void]$md.AppendLine("## $workload - $cpuMode - c=$conc")
    [void]$md.AppendLine('')
    [void]$md.AppendLine('| Framework | Version | median req/s | mean | CV % | stability | p50 ms | p95 ms | p99 ms | err % | reps | run |')
    [void]$md.AppendLine('|---|---|---:|---:|---:|---|---:|---:|---:|---:|---:|---|')

    foreach ($r in ($g.Group | Sort-Object medianRps -Descending)) {
        [void]$md.AppendLine(('| {0} | {1} | {2:N1} | {3:N1} | {4} | {5} | {6} | {7} | {8} | {9} | {10} | `{11}` |' -f `
            $r.framework, $r.version, $r.medianRps, $r.meanRps, $r.cv, $r.stability, `
            $r.p50, $r.p95, $r.p99, $r.errorsPct, $r.reps, $r.runId))
    }

    [void]$md.AppendLine('')

    # Ratio against the fastest stable row, only when a stable row exists.
    $stable = @($g.Group | Where-Object { $_.stability -eq 'stable' })
    if ($stable.Count -ge 2) {
        $fastest = ($stable | Sort-Object medianRps -Descending)[0]
        [void]$md.AppendLine("Relative to ``$($fastest.framework)`` ($($fastest.medianRps) req/s):")
        [void]$md.AppendLine('')
        foreach ($r in ($stable | Sort-Object medianRps -Descending | Where-Object { $_.runId -ne $fastest.runId })) {
            $ratio = [math]::Round($fastest.medianRps / $r.medianRps, 2)
            [void]$md.AppendLine("- ``$($r.framework)`` is $ratio x slower")
        }
        [void]$md.AppendLine('')
    }
    elseif ($g.Group.Count -ge 2) {
        [void]$md.AppendLine('No ratio is published for this group: fewer than two rows are `stable`,')
        [void]$md.AppendLine('and a ratio built on an unstable cell is noise.')
        [void]$md.AppendLine('')
    }
}

[void]$md.AppendLine('## Excluded runs')
[void]$md.AppendLine('')
if ($unclassified.Count -eq 0) {
    [void]$md.AppendLine('None.')
}
else {
    [void]$md.AppendLine('These runs exist on disk but cannot be placed in a table without inventing')
    [void]$md.AppendLine('metadata. They stay here, named, until they are re-run with a recorder that')
    [void]$md.AppendLine('writes `cpuMode`.')
    [void]$md.AppendLine('')
    [void]$md.AppendLine('| run | framework | workload | reason |')
    [void]$md.AppendLine('|---|---|---|---|')
    foreach ($u in $unclassified) {
        [void]$md.AppendLine(('| `{0}` | {1} | {2} | {3} |' -f $u.runId, $u.framework, $u.workload, $u.reason))
    }
}
[void]$md.AppendLine('')

Set-Content -Path (Join-Path $OutRoot 'tables.md') -Value $md.ToString() -Encoding utf8

[ordered]@{
    generatedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    groups      = @($groups | ForEach-Object {
        $parts = $_.Name -split ', '
        [ordered]@{
            workload    = $parts[0]
            cpuMode     = $parts[1]
            concurrency = [int]$parts[2]
            rows        = @($_.Group | Sort-Object medianRps -Descending)
        }
    })
    excluded    = @($unclassified)
} | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $OutRoot 'tables.json') -Encoding utf8

Write-Host ("runs classified: {0}   groups: {1}   excluded: {2}" -f $runs.Count, $groups.Count, $unclassified.Count)
Write-Host "written: $(Join-Path $OutRoot 'tables.md')"
Write-Host "written: $(Join-Path $OutRoot 'tables.json')"
