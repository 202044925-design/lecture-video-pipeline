# 合并抓流.ps1 · 把接收目录里的 batch_NN.json 合成 merged.json（v2.12 配合断点续传）
# 用法：pwsh -File 合并抓流.ps1 -Dir <grab 目录> [-Out merged.json] [-MinRows 1]
# 只读批次文件，不改、不删；按日期排序，重复日期只留第一条并报告。
param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [string]$Out,
    [int]$MinRows = 1
)

$ErrorActionPreference = 'Stop'
$dirPath = [IO.Path]::GetFullPath($Dir)
if (-not (Test-Path -LiteralPath $dirPath)) { [Console]::Error.WriteLine("目录不存在：$dirPath"); exit 2 }
if (-not $Out) { $Out = Join-Path $dirPath 'merged.json' }
$utf8 = New-Object System.Text.UTF8Encoding($false)

$files = @(Get-ChildItem -LiteralPath $dirPath -Filter 'batch_*.json' -File | Where-Object { $_.Name -match '^batch_(\d{1,2})\.json$' } | Sort-Object { [int]($_.Name -replace '^batch_0*(\d+)\.json$', '$1') })
if ($files.Count -eq 0) { [Console]::Error.WriteLine("没有 batch_NN.json：$dirPath"); exit 2 }

$rows = New-Object System.Collections.ArrayList
$seenDate = @{}
$dupDate = 0
foreach ($f in $files) {
    $parsed = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($f.FullName, $utf8))
    if ($parsed -is [System.Array]) { $items = $parsed } else { $items = @($parsed) }
    $empty = 0
    foreach ($it in $items) {
        if ([string]$it.date -notmatch '^\d{4}-\d{2}-\d{2}$') { [Console]::Error.WriteLine("$($f.Name) 里有非法日期：$($it.date)"); exit 2 }
        if (-not $it.url) { $empty++ }
        if ($seenDate.ContainsKey([string]$it.date)) { $dupDate++; continue }
        $seenDate[[string]$it.date] = 1
        [void]$rows.Add([ordered]@{ date = [string]$it.date; url = [string]$it.url })
    }
    Write-Output ("{0} rows={1} empty={2}" -f $f.Name, $items.Count, $empty)
}

$sorted = @($rows | Sort-Object { $_.date })
$json = ConvertTo-Json -InputObject $sorted -Depth 4
[IO.File]::WriteAllText($Out, $json, $utf8)
$emptyTotal = @($sorted | Where-Object { -not $_.url }).Count
Write-Output "MERGED batches=$($files.Count) rows=$($sorted.Count) uniqueDates=$($seenDate.Count) empty=$emptyTotal dupDate=$dupDate out=$Out"
if ($sorted.Count -lt $MinRows) { Write-Warning "行数 $($sorted.Count) 少于 -MinRows $MinRows"; exit 1 }
exit 0