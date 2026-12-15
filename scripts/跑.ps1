# 录播下载 · 一键入口
# 用法（都通过同目录的 .bat 双击或拖拽触发，不需要手敲命令）

param(
    [Parameter(Mandatory = $true)][ValidateSet('Grab', 'Down')][string]$Step,
    [string]$Csv,
    [string]$Out,
    [int]$MaxSeconds = 0,
    [int]$Parallel = 4,
    [string]$Headers,
    [switch]$Force,
    [switch]$NoPause,
    [switch]$Yes
)

$bin = $PSScriptRoot
$app = Split-Path $bin -Parent
$ErrorActionPreference = 'Stop'
. (Join-Path $bin 'paths.ps1')
$box = $LP_MANIFEST_DIR

function Wait-End { if (-not $NoPause) { Read-Host '按回车关闭' } }

function Show-Head($t) {
    Write-Host ''
    Write-Host ('=' * 56) -ForegroundColor DarkGray
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ('=' * 56) -ForegroundColor DarkGray
}

if ($Step -eq 'Grab') {
    Show-Head '第 1 步：抓取地址'
    $js = Get-Content -LiteralPath (Join-Path $bin '抓地址.js') -Raw -Encoding UTF8
    Set-Clipboard -Value $js
    Write-Host '  抓取代码已放进剪贴板。' -ForegroundColor Green
    Write-Host ''
    Write-Host '  接下来三步：' -ForegroundColor Yellow
    Write-Host '   1. 在你的浏览器里打开学校录播门户，登录，进到某门课的「学习资料 → 录播视频」'
    Write-Host '   2. 按 F12 打开控制台（Console），Ctrl+V 粘贴，回车'
    Write-Host '   3. 等它跑完（每讲约 3 秒）：CSV 会自动下载；Chrome 若拦下载，CSV 已同时复制到剪贴板'
    Write-Host '      → 到 清单\ 新建 <课程名>_<日期>.csv，Ctrl+V 存盘'
    Write-Host ''
    Write-Host '  跑完把 CSV 拖到「② 下载视频」上即可。' -ForegroundColor Yellow
Write-Host '  （本工具不绑定具体学校：门户地址你自己开，地址格式由 抓地址.js 决定）' -ForegroundColor DarkGray
    Write-Host ''
    Wait-End
    return
}

Show-Head '第 2 步：下载视频'

if ($NoPause -and -not $Yes) {
    throw '非交互下载必须同时传入 -Yes -NoPause；-NoPause 只关闭结束等待，不代表确认开始下载。'
}

# 没拖 CSV 就自动找最新的清单（抓地址脚本产出的是 <课程名>_<日期>.csv，早期版本是 清单_<日期>.csv，两种都认）
if (-not $Csv) {
    $picks = @(
        foreach ($d in @(Get-LpManifestSearchDirs) + @((Join-Path $env:USERPROFILE 'Downloads'))) {
            if (Test-Path -LiteralPath $d) {
                Get-ChildItem -LiteralPath $d -Filter '*.csv' -File |
                    Where-Object { $_.Name -notlike '_tmp*' }
            }
        }
    ) | Sort-Object LastWriteTime -Descending
    if ($picks.Count -eq 0) {
        Write-Host '  没找到清单。请把「抓地址」导出的 CSV 拖到 ② 上，或放进「清单」文件夹。' -ForegroundColor Red
        Wait-End; return
    }
    $Csv = $picks[0].FullName
    Write-Host "  使用清单：$Csv" -ForegroundColor Gray
}

if (-not (Test-Path -LiteralPath $Csv)) {
    Write-Host "  找不到清单：$Csv" -ForegroundColor Red; Wait-End; return
}

$csvItem = Get-Item -LiteralPath $Csv
$rows = @(Import-Csv -LiteralPath $csvItem.FullName)
Write-Host ("  共 " + $rows.Count + ' 讲') -ForegroundColor Gray

if (-not $Out) {
    # 目录名只取课程名：去掉 CSV 名里的日期尾巴，避免同一门课出现 <课程名> 和 <课程名>_<日期> 两个文件夹
    $stem = [IO.Path]::GetFileNameWithoutExtension($csvItem.Name) -replace '_\d{4}-\d{2}-\d{2}$', '' -replace '^清单_', ''
    $Out = Get-LpVideoDir $stem
    # v2.11：已有目录是「课程名 + 括注/后缀」时要复用，
    # 不能另建一个裸课程名目录把整门课重下一遍。只在完全同名目录不存在时才走这里。
    $legacy = Get-LpLegacyVideoDir $stem
    if (-not (Test-Path -LiteralPath $Out) -and (Test-Path -LiteralPath $legacy)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $Out) -Force | Out-Null
        Move-Item -LiteralPath $legacy -Destination $Out
    }
}
if (-not (Test-Path -LiteralPath $Out)) { New-Item -ItemType Directory -Path $Out -Force | Out-Null }
Write-Host "  输出到：$Out" -ForegroundColor Gray
Write-Host ''

$downArgs = @{
    Manifest = $csvItem.FullName
    OutDir   = $Out
    Camera   = 'Teacher'
    Parallel = $Parallel
}
if ($MaxSeconds -gt 0) { $downArgs.MaxSeconds = $MaxSeconds }
if ($Force) { $downArgs.Force = $true }
if ($Headers) { $downArgs.Headers = $Headers }

if (-not $Yes) {
    Write-Host ''
    Write-Host ("  将要下载 " + $rows.Count + " 讲（并行 " + $Parallel + " 路），输出到上面这个目录。") -ForegroundColor Yellow
    $ans = Read-Host '  回车开始，输入 n 取消'
    if ($ans -eq 'n') { Write-Host '  已取消。' -ForegroundColor Red; Wait-End; return }
}

# 只有从清单文件名确定课程时才自动归档；显式 -Out 可能对应不同课程。
if ($stem) {
    $courseManifest = Get-LpManifestDir $stem
    if ((Split-Path -Parent $csvItem.FullName) -ne $courseManifest) {
        New-Item -ItemType Directory -Path $courseManifest -Force | Out-Null
        $targetCsv = Join-Path $courseManifest $csvItem.Name
        if (-not (Test-Path -LiteralPath $targetCsv)) { Copy-Item -LiteralPath $csvItem.FullName -Destination $targetCsv }
        elseif ((Get-FileHash -LiteralPath $csvItem.FullName).Hash -ne (Get-FileHash -LiteralPath $targetCsv).Hash) {
            throw "课程清单已有同名不同内容文件，请先核对：$targetCsv"
        }
        $csvItem = Get-Item -LiteralPath $targetCsv
        $downArgs.Manifest = $csvItem.FullName
    }
}

& (Join-Path $bin 'Get-LectureVideo.ps1') @downArgs

Write-Host ''
Write-Host '  下载结束。' -ForegroundColor Green
Wait-End
