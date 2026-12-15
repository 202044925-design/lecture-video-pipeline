# 后台跑 · 把一个下载+转写任务托管给独立进程，脱离对话独立运行
# 用法：
#   .\scripts\后台跑.ps1 -Csv "<学习根>\<课程名>\初始资料\抓流清单\<课程名>_<日期>.csv" -Course "<课程名>" -Prompt "本课术语：……"
# 为什么要它：对话里的后台任务会在本轮结束时被回收，长任务必须交给独立进程。
# 日志与控制文件的路径不要带中文（中文经 Start-Process 传参会被吞）

param(
    [Parameter(Mandatory = $true)][string]$Csv,
    [string]$Course,
    [string]$Out,
    [string]$AsrOut,
    [string]$Prompt = '',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Csv)) { throw "清单不存在：$Csv" }
. (Join-Path $PSScriptRoot 'paths.ps1')
# 独立进程的工作目录不确定，所有路径必须先转绝对路径
$Csv = (Resolve-Path -LiteralPath $Csv).Path
if (-not $Course) { $Course = [IO.Path]::GetFileNameWithoutExtension((Split-Path $Csv -Leaf)) -replace '_\d{4}-\d{2}-\d{2}$', '' }
if (-not $Out) { $Out = Get-LpVideoDir $Course }
if (-not $AsrOut) { $AsrOut = Join-Path (Get-LpProcessDir $Course) '字幕' }
$Out = [IO.Path]::GetFullPath($Out)
$AsrOut = [IO.Path]::GetFullPath($AsrOut)

$bin = $PSScriptRoot
$jobDir = if (Test-Path -LiteralPath 'D:\') { 'D:\temp\doubao_jobs' } else { Join-Path $env:PUBLIC 'doubao_jobs' }
New-Item -ItemType Directory -Path $jobDir -Force | Out-Null
# 并发锁：同一门课同时只能有一个托管任务，避免两个进程写同一个目录。
# 锁按课程名分开，所以不同的课可以各跑各的。
$key = ($Course -replace '[\\/:*?"<>|\s]', '_')
$lock = Join-Path $jobDir ("lock_$key.txt")
if (Test-Path -LiteralPath $lock) {
    $oldPid = (Get-Content -LiteralPath $lock -ErrorAction SilentlyContinue | Select-Object -First 1)
    $oldNum = 0
    $alive = $false
    if ($oldPid -and [int]::TryParse(([string]$oldPid).Trim(), [ref]$oldNum)) {
        $op = Get-Process -Id $oldNum -ErrorAction SilentlyContinue
        # PID 会被系统复用，只有同名宿主进程才算「真的还在跑」
        if ($op -and $op.ProcessName -match '^(pwsh|powershell)$') { $alive = $true }
    }
    if ($alive) { throw "「$Course」已有托管任务在跑（PID=$oldNum）。等它结束，或先确认停掉再启动。" }
    # 锁是坏的或进程早没了，直接接手
    Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
}
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$runner = Join-Path $jobDir ("run_$stamp.ps1")
$logDir = Get-LpProcessDir $Course
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$log = Join-Path $logDir ("后台日志_$stamp.txt")

$tpl = @'
# 由 后台跑.ps1 生成，独立进程执行；不要手工改
$ErrorActionPreference = 'Continue'
$tool   = '__BIN__'
$csv    = '__CSV__'
$dir    = '__OUT__'
$asrOut = '__ASROUT__'
$course = '__COURSE__'
$prompt = '__PROMPT__'
$log    = '__LOG__'

function Log($m) { Add-Content -LiteralPath $log -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) -Encoding UTF8 }

New-Item -ItemType Directory -Path $dir -Force | Out-Null
New-Item -ItemType Directory -Path $asrOut -Force | Out-Null
Log "启动：$course"

. (Join-Path $tool 'paths.ps1')
$rows = @(Import-Csv -LiteralPath $csv)
$minOk = Get-LpMinOk $dir 300MB $rows.Count
Log ("完整性阈值 " + [math]::Round($minOk / 1MB, 0) + " MB")

# 1. 只清明显碎片（几十 MB 以下、或 0 字节）。真正的「残片 vs 短讲」之争交给下载器按播放列表时长判，
#    这里不要按大小删，否则会把 1 小时的真实短讲当残片删掉。
Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in '.ts', '.mp4' -and $_.Length -lt 50MB } |
    ForEach-Object { Log ("删除碎片 " + $_.Name + " (" + [math]::Round($_.Length / 1MB, 0) + " MB)"); Remove-Item -LiteralPath $_.FullName -Force }

# 2. 磁盘预检（按输出目录所在的盘算，不是固定 D 盘；每讲按 1.6GB 估）
$need = [math]::Round($rows.Count * 1.6, 0)
$qual = Split-Path -Qualifier $dir
$free = -1
if ($qual) {
    try { $free = [math]::Round((Get-PSDrive $qual.TrimEnd(':')).Free / 1GB, 0) } catch { $free = -1 }
}
if ($free -ge 0) {
    Log ("磁盘可用 $free GB（$qual），预计需要 $need GB")
    if ($free -lt $need) { Log '磁盘不足，停止'; exit 1 }
} else {
    Log "没能读到 $dir 所在磁盘的剩余空间，跳过预检继续（写满会由下载器报错）"
}

# 3. 下载（最多 3 轮，只补缺）
for ($i = 1; $i -le 3; $i++) {
    Log "下载第 $i 轮"
    & (Join-Path $tool '跑.ps1') -Step Down -Csv $csv -Out $dir -Yes -NoPause *>> $log
    $dm = Read-LpDone $dir
    $done = @($rows | Where-Object { $null -ne $dm[$_.name] }).Count
    Log "已完成 $done / $($rows.Count)"
    if ($done -ge $rows.Count) { break }
    Start-Sleep -Seconds 30
}

# 4. 转写（最多 2 轮，重跑只补缺）
for ($i = 1; $i -le 2; $i++) {
    Log "转写第 $i 轮"
    & (Join-Path $tool '转写.ps1') -InDir $dir -OutDir $asrOut -Course $course -Prompt $prompt -Yes -NoPause *>> (Join-Path (Split-Path $log -Parent) '转写_console.txt')
    $rc = $LASTEXITCODE
    $json = @(Get-ChildItem -LiteralPath $asrOut -Filter '*.json' -File -ErrorAction SilentlyContinue).Count
    Log "字幕 JSON $json 份（转写退出码 $rc）"
    if ($rc -ne 0) { Log '转写报错，看 转写_console.txt'; break }
    if ($json -ge $done) { break }
    Start-Sleep -Seconds 20
}

Log '全部结束'
Remove-Item -LiteralPath '__LOCK__' -Force -ErrorAction SilentlyContinue
'@

$rep = @{
    '__BIN__'    = $bin
    '__CSV__'    = $Csv
    '__OUT__'    = $Out
    '__ASROUT__' = $AsrOut
    '__COURSE__' = $Course
    '__PROMPT__' = $Prompt
    '__LOG__'    = $log
    '__LOCK__'   = $lock
}
foreach ($k in $rep.Keys) { $tpl = $tpl.Replace($k, ([string]$rep[$k]).Replace("'", "''")) }
Set-Content -LiteralPath $runner -Value $tpl -Encoding UTF8

if ($DryRun) {
    Write-Host "（-DryRun）只生成作业脚本，不启动：$runner" -ForegroundColor Yellow
    return
}

$psExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }
$p = Start-Process -FilePath $psExe -ArgumentList '-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner -WindowStyle Hidden -PassThru
Set-Content -LiteralPath $lock -Value $p.Id -Encoding UTF8
Write-Host "已托管到独立进程 PID=$($p.Id)" -ForegroundColor Green
Write-Host "作业脚本：$runner"
Write-Host "日志：$log"
Write-Host '关掉对话、息屏都不影响；机器睡眠才会停。'
