param(
    [Parameter(Mandatory = $true)][string]$Course,
    [Parameter(Mandatory = $true)][string]$Json,
    [string]$Out
)

# 把 [{date,url}] 写成 一键.ps1 认的标准清单 CSV（首行 url,name）

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'paths.ps1')
# 清单是课程原始输入，默认与该课程放在一起；-Out 仍可显式覆盖。
if (-not $Out) { $Out = Get-LpManifestDir $Course }
if (-not (Test-Path -LiteralPath $Out)) { New-Item -ItemType Directory -Path $Out -Force | Out-Null }

$parsed = Get-Content -LiteralPath $Json -Raw -Encoding UTF8 | ConvertFrom-Json
if ($parsed -is [System.Array]) { $items = $parsed } else { $items = @($parsed) }
if (-not $items.Count) { throw "JSON 里没有课次：$Json" }

$items = @($items | Sort-Object { $_.date })
$lines = @('url,name')
$miss = @()
for ($i = 0; $i -lt $items.Count; $i++) {
    $name = ('{0:D2}' -f ($i + 1)) + '_' + $items[$i].date
    if ([string]::IsNullOrWhiteSpace($items[$i].url)) { $miss += $name }
    $lines += (([string]$items[$i].url) + ',' + $name)
}

$csv = Join-Path $Out (($Course -replace '[\\/:*?"<>|]', '_') + '_' + (Get-Date -Format 'yyyy-MM-dd') + '.csv')
Set-Content -LiteralPath $csv -Value $lines -Encoding UTF8

Write-Host "清单：$csv" -ForegroundColor Green
Write-Host "共 $($items.Count) 讲"
if ($miss.Count) {
    Write-Host "缺地址（该讲没教师机位，或需要回播放页重抓）：" -ForegroundColor Yellow
    $miss | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
}
$csv
