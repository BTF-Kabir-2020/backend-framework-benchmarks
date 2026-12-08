# index-runs.ps1 - one traceable row per raw run directory.
#
# Purpose: a reader must be able to take any published figure,
# find the run directory behind it, and see which report cites it. This script
# produces that index from the files on disk. It derives nothing: a field is
# printed only if the run directory actually contains it.
#
# Three classes of run, and they are printed, never silently dropped:
#   classified  - meta.json carries cpuMode, so the cell can enter a table
#   excluded    - meta.json lacks cpuMode (pre-recorder runs), listed with reason
#   incomplete  - summary.json missing or a repetition failed, listed with reason
#
# Usage:
#   .\scripts\index-runs.ps1
#   .\scripts\index-runs.ps1 -OutMarkdown results\RUNS.md

param(
    [string]$RawRoot  = 'E:\backend-framework-benchmarks\results\raw',
    [string]$RepoRoot = 'E:\backend-framework-benchmarks',
    [string]$OutMarkdown = '',
    [string]$OutJson = ''
)

$ErrorActionPreference = 'Stop'

if ($OutMarkdown -eq '') { $OutMarkdown = Join-Path (Join-Path $RepoRoot 'results') 'RUNS.md' }
if ($OutJson -eq '')     { $OutJson     = Join-Path (Join-Path $RepoRoot 'results') 'RUNS.json' }

if (-not (Test-Path $RawRoot)) { throw "raw root not found: $RawRoot" }

# --- collect the citation map first ----------------------------------------
# A run is "cited" if its run id appears literally in a report or doc. This is
# the only defensible way to build the link: the alternative is guessing from
# the workload name, and two runs of the same workload are exactly the case
# where a guess is wrong.
$citationSources = @()
$searchDirs = @('reports', 'docs')
foreach ($d in $searchDirs) {
    $p = Join-Path $RepoRoot $d
    if (Test-Path $p) {
        $citationSources += Get-ChildItem -Path $p -Filter '*.md' -File -Recurse
    }
}
$readme = Join-Path $RepoRoot 'README.md'
if (Test-Path $readme) { $citationSources += Get-Item $readme }

$citationCache = @{}
function Get-Citations {
    param([string]$RunId)

    if ($citationCache.ContainsKey($RunId)) { return $citationCache[$RunId] }

    $hits = @()
    foreach ($f in $citationSources) {
        $text = Get-Content $f.FullName -Raw
        if ($null -ne $text -and $text.Contains($RunId)) {
            $rel = $f.FullName.Substring($RepoRoot.Length).TrimStart('\', '/')
            $hits += ($rel -replace '\\', '/')
        }
    }
    $citationCache[$RunId] = $hits
    return $hits
}

# --- read every run --------------------------------------------------------
$rows = @()
foreach ($dir in (Get-ChildItem -Path $RawRoot -Directory | Sort-Object Name)) {
    $runId = $dir.Name
    $metaPath = Join-Path $dir.FullName 'meta.json'
    $sumPath  = Join-Path $dir.FullName 'summary.json'

    $row = [ordered]@{
        runId        = $runId
        framework    = ''
        workload     = ''
        cpuMode      = ''
        cpuSet       = ''
        concurrency  = $null
        repetitions  = $null
        medianRps    = $null
        cvPercent    = $null
        stability    = ''
        class        = 'incomplete'
        reason       = ''
        citedBy      = @()
    }

    if (-not (Test-Path $metaPath)) {
        $row.reason = 'meta.json missing'
        $rows += New-Object psobject -Property $row
        continue
    }

    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json

    $row.framework   = [string]$meta.framework
    $row.workload    = [string]$meta.workload
    $row.concurrency = $meta.concurrency
    $row.repetitions = $meta.repetitions

    # cpuMode is present only on runs recorded after 2026-12-04. Absence is a
    # fact about the run, not an error in this script.
    $hasCpuMode = $false
    if ($null -ne $meta.PSObject.Properties['cpuMode']) {
        $row.cpuMode = [string]$meta.cpuMode
        $row.cpuSet  = [string]$meta.cpuSet
        $hasCpuMode  = ($row.cpuMode -ne '')
    }

    $exit = $null
    if ($null -ne $meta.PSObject.Properties['exitStatus']) { $exit = $meta.exitStatus }

    if (Test-Path $sumPath) {
        $sum = Get-Content $sumPath -Raw | ConvertFrom-Json
        $row.medianRps = $sum.medianRps
        $row.cvPercent = $sum.cvPercent
        $row.stability = [string]$sum.stability
    }

    if (-not $hasCpuMode) {
        $row.class  = 'excluded'
        $row.reason = 'no cpuMode in meta.json (recorded before the dual-mode recorder); cannot prove which cores ran'
    }
    elseif ($null -ne $exit -and $exit -ne 0) {
        $row.class  = 'incomplete'
        $row.reason = "exitStatus=$exit"
    }
    elseif (-not (Test-Path $sumPath)) {
        $row.class  = 'incomplete'
        $row.reason = 'summary.json missing'
    }
    else {
        $row.class = 'classified'
        if ($row.cvPercent -ne $null -and [double]$row.cvPercent -gt 5) {
            $row.reason = 'CV > 5% - unstable, publish with the caveat'
        }
    }

    $row.citedBy = @(Get-Citations -RunId $runId)
    $rows += New-Object psobject -Property $row
}

# --- emit ------------------------------------------------------------------
$classified = @($rows | Where-Object { $_.class -eq 'classified' }  | Sort-Object workload, framework, cpuMode, concurrency)
$excluded   = @($rows | Where-Object { $_.class -eq 'excluded' }    | Sort-Object runId)
$incomplete = @($rows | Where-Object { $_.class -eq 'incomplete' }  | Sort-Object runId)

function Format-MdCell {
    param($Value)
    if ($null -eq $Value -or $Value -eq '') { return '—' }
    return ([string]$Value)
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# Raw run index')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('Generated by `scripts/index-runs.ps1`. Every row below is a directory under')
[void]$sb.AppendLine('`results/raw/`. `Cited by` lists the report or doc that names the run id; a dash')
[void]$sb.AppendLine('means the run exists on disk and no published text refers to it yet.')
[void]$sb.AppendLine('')
[void]$sb.AppendLine(('Totals: **{0}** runs on disk — {1} classified, {2} excluded, {3} incomplete.' -f `
        $rows.Count, $classified.Count, $excluded.Count, $incomplete.Count))
[void]$sb.AppendLine('')

[void]$sb.AppendLine('## Classified runs')
[void]$sb.AppendLine('')
if ($classified.Count -eq 0) {
    [void]$sb.AppendLine('None. No run on disk carries a `cpuMode` field yet, so no run may enter a')
    [void]$sb.AppendLine('comparison table. This is the expected state until the re-run described in')
    [void]$sb.AppendLine('The run index is complete.')
}
else {
    [void]$sb.AppendLine('| Run | Framework | Workload | CPU mode | cpuset | c | reps | median req/s | CV % | stability | Cited by |')
    [void]$sb.AppendLine('|---|---|---|---|---|---|---|---|---|---|---|')
    foreach ($r in $classified) {
        $cite = '—'
        if ($r.citedBy.Count -gt 0) { $cite = ($r.citedBy -join '<br>') }
        [void]$sb.AppendLine(('| `{0}` | {1} | {2} | {3} | {4} | {5} | {6} | {7} | {8} | {9} | {10} |' -f `
                $r.runId, (Format-MdCell $r.framework), (Format-MdCell $r.workload), (Format-MdCell $r.cpuMode),
                (Format-MdCell $r.cpuSet), (Format-MdCell $r.concurrency), (Format-MdCell $r.repetitions),
                (Format-MdCell $r.medianRps), (Format-MdCell $r.cvPercent), (Format-MdCell $r.stability), $cite))
    }
}
[void]$sb.AppendLine('')

[void]$sb.AppendLine('## Excluded runs')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('Present on disk, not admissible to any table. The reason is the exclusion')
[void]$sb.AppendLine('reason, not a judgement about the number.')
[void]$sb.AppendLine('')
if ($excluded.Count -eq 0) {
    [void]$sb.AppendLine('None.')
}
else {
    [void]$sb.AppendLine('| Run | Framework | Workload | c | reps | median req/s (unpublished) | Reason |')
    [void]$sb.AppendLine('|---|---|---|---|---|---|---|')
    foreach ($r in $excluded) {
        [void]$sb.AppendLine(('| `{0}` | {1} | {2} | {3} | {4} | {5} | {6} |' -f `
                $r.runId, (Format-MdCell $r.framework), (Format-MdCell $r.workload),
                (Format-MdCell $r.concurrency), (Format-MdCell $r.repetitions),
                (Format-MdCell $r.medianRps), $r.reason))
    }
}
[void]$sb.AppendLine('')

[void]$sb.AppendLine('## Incomplete runs')
[void]$sb.AppendLine('')
if ($incomplete.Count -eq 0) {
    [void]$sb.AppendLine('None.')
}
else {
    [void]$sb.AppendLine('| Run | Framework | Workload | Reason |')
    [void]$sb.AppendLine('|---|---|---|---|')
    foreach ($r in $incomplete) {
        [void]$sb.AppendLine(('| `{0}` | {1} | {2} | {3} |' -f `
                $r.runId, (Format-MdCell $r.framework), (Format-MdCell $r.workload), $r.reason))
    }
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('---')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('A run enters a table through `scripts/build-tables.ps1`, which applies the')
[void]$sb.AppendLine('same rules independently. Two scripts agreeing is a check; one script')
[void]$sb.AppendLine('trusting the other is not.')

$outDir = Split-Path -Parent $OutMarkdown
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
Set-Content -Path $OutMarkdown -Value $sb.ToString() -Encoding utf8

# JSON is the machine-readable twin: same records, no markdown formatting.
$jsonDoc = [ordered]@{
    generatedUtc = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    totals       = [ordered]@{
        runs       = $rows.Count
        classified = $classified.Count
        excluded   = $excluded.Count
        incomplete = $incomplete.Count
    }
    classified   = $classified
    excluded     = $excluded
    incomplete   = $incomplete
}
$jsonDoc | ConvertTo-Json -Depth 6 | Set-Content -Path $OutJson -Encoding utf8

Write-Host ("runs: {0}  classified: {1}  excluded: {2}  incomplete: {3}" -f `
        $rows.Count, $classified.Count, $excluded.Count, $incomplete.Count)
Write-Host "markdown: $OutMarkdown"
Write-Host "json:     $OutJson"
