<#
.SYNOPSIS
    校内录播（HLS）教师版下载器：一条地址 → 一个完整视频文件，按批并行。

.DESCRIPTION
    v2.0 相对 v1 只做三件事，不加功能：
      ① 并行：同时开 N 路 ffmpeg（默认 4），本机实测单路 2.1 MB/s、4 路合计 ≈7 MB/s；
      ② 稳态：-nostdin / -rw_timeout / -reconnect，后台进程不会因为等 stdin 或连接挂死；
      ③ 交付可核验：每讲记 MB/s 与用时，结束时逐个探时长与音轨，异常讲次单独列出。

.PARAMETER Url
    单条 playlist.m3u8 地址。

.PARAMETER Manifest
    批量清单 CSV（列：url,name）。与 -Url 二选一。

.PARAMETER OutDir
    输出文件夹，默认 <视频根>。

.PARAMETER Name
    输出文件名（不含扩展名）。省略时自动用「日期_课程」。

.PARAMETER Camera
    Teacher（默认）= 自动换成教师机位；AsIs = 原样下载。

.PARAMETER MaxSeconds
    只下前 N 秒，用于试跑。0 = 完整下载。

.PARAMETER Force
    已存在时覆盖；默认跳过。

.PARAMETER Parallel
    同时下载几讲，默认 4。网络被占满时调小，机器吃力时调小。

.PARAMETER Rounds
    整轮最多跑几遍（只补缺），默认 3。

.PARAMETER Headers
    需要 Referer / Cookie / User-Agent 才能拉流时，把整段请求头传进来。多条用 `r`n 分隔，
    写成 ffmpeg 认的格式，例如：
        -Headers "Referer: https://example.edu/`r`nCookie: a=1; b=2"

.EXAMPLE
    .\Get-LectureVideo.ps1 -Manifest .\清单.csv -OutDir "<视频目录>\<课程名>" -Parallel 4
#>
param(
    [string]$Url,
    [string]$Manifest,
    [string]$OutDir,
    [string]$Name,
    [ValidateSet('Teacher', 'AsIs')][string]$Camera = 'Teacher',
    [int]$MaxSeconds = 0,
    [switch]$Force,
    [int]$Parallel = 4,
    [int]$Rounds = 3,
    [string]$Headers
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'paths.ps1')
if (-not $OutDir) {
    $courseHint = if ($Manifest) { [IO.Path]::GetFileNameWithoutExtension($Manifest) -replace '_\d{4}-\d{2}-\d{2}$', '' -replace '^清单_', '' } else { $Name }
    if (-not $courseHint) { throw '未指定课程名，请传 -OutDir 或使用带课程名的清单' }
    $OutDir = Get-LpVideoDir $courseHint
}
if ($Parallel -lt 1) { $Parallel = 1 }
if ($Parallel -gt 8) { $Parallel = 8 }

# 试跑模式产物只有几十 MB，不能按 300MB 判完整；完整模式的阈值在下面按目录自校准
$minOk = if ($MaxSeconds -gt 0) { 1MB } else { 300MB }

function Get-Ffmpeg { return (Get-LpFfmpeg) }

function Get-UrlInfo([string]$u) {
    # 门户给的地址里中文是原样（未百分号编码）的，两种形态都要认
    $m = [regex]::Match($u, '_(教师|学生|课件)_(\d{6,})\.mp4')
    if (-not $m.Success) { $m = [regex]::Match($u, '_(%E6%95%99%E5%B8%88|%E5%AD%A6%E7%94%9F|%E8%AF%BE%E4%BB%B6)_(\d{6,})\.mp4') }
    $date = [regex]::Match($u, '/(\d{4})/(\d{2})/(\d{2})/')
    $d = if ($date.Success) { '{0}-{1}-{2}' -f $date.Groups[1].Value, $date.Groups[2].Value, $date.Groups[3].Value } else { '' }
    [pscustomobject]@{
        Cam    = if ($m.Success) { $m.Groups[1].Value } else { '' }
        Suffix = if ($m.Success) { $m.Groups[2].Value } else { '' }
        Date   = $d
    }
}

function Switch-ToTeacher([string]$u) {
    if ($u -match '_教师_') { return $u }
    if ($u -match '_%E6%95%99%E5%B8%88_') { return $u }
    if ($u -match '%E5%AD%A6%E7%94%9F_|%E8%AF%BE%E4%BB%B6_') {
        return ($u -replace '_(%E5%AD%A6%E7%94%9F|%E8%AF%BE%E4%BB%B6)_', '_%E6%95%99%E5%B8%88_')
    }
    return ($u -replace '_(学生|课件)_', '_教师_')
}

function Test-Playlist([string]$u) {
    # 该服务器对不存在的路径也返回 200 + 224 字节欢迎页，只能看响应体是不是 #EXTM3U
    $curl = "$env:SystemRoot\system32\curl.exe"
    if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
    $body = (& $curl -sS --connect-timeout 8 --max-time 25 -r 0-200 $u 2>$null) -join "`n"
    return ($body -match '#EXTM3U')
}

function Get-Len([string]$p) { if (Test-Path -LiteralPath $p) { (Get-Item -LiteralPath $p).Length } else { 0 } }

function Start-One($job, [string]$ff, [string]$dir) {
    # 输出文件名是 ASCII，工作目录用 -WorkingDirectory 传，避免中文经 ArgumentList 被吞
    $a = @('-nostdin', '-hide_banner', '-loglevel', 'error',
        '-rw_timeout', '30000000', '-reconnect', '1', '-reconnect_streamed', '1', '-reconnect_delay_max', '5')
    if ($Headers) { $a += @('-headers', ($Headers -replace "`n", "`r`n")) }
    $a += @('-i', $job.url)
    if ($MaxSeconds -gt 0) { $a += @('-t', "$MaxSeconds") }
    $a += @('-c', 'copy', '-y', $job.file)
    Start-Process -FilePath $ff -ArgumentList $a -WorkingDirectory $dir -WindowStyle Hidden -PassThru
}

# ---- 主流程 ----
$ff = Get-Ffmpeg
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
$log = Join-Path $OutDir ('下载日志_' + (Get-Date -Format 'yyyyMMdd') + '.txt')

$jobs = @()
if ($Url) {
    $jobs += [pscustomobject]@{ url = $Url; name = $Name }
} elseif ($Manifest) {
    if (-not (Test-Path -LiteralPath $Manifest)) { throw "清单不存在：$Manifest" }
    $jobs = @(Import-Csv -LiteralPath $Manifest)
} else {
    throw '请提供 -Url 或 -Manifest。'
}

# 1) 定文件名 + 切教师机位（这一步要联网，串行做，每讲 0.5 秒级）
$plan = @()
$i = 0
foreach ($j in $jobs) {
    $i++
    $info = Get-UrlInfo $j.url
    $use = $j.url
    $camNote = '原样'
    if ($Camera -eq 'Teacher') {
        if ($info.Cam -eq '%E6%95%99%E5%B8%88') { $camNote = '教师版' }
        elseif ($info.Cam) {
            $t = Switch-ToTeacher $j.url
            if (Test-Playlist $t) { $use = $t; $camNote = '已切教师版' }
            else { $camNote = '教师版缺失，用原机位' }
        }
    }
    $nm = if ($j.name) { $j.name } else { if ($info.Date) { $info.Date } else { 'video_' + (Get-Date -Format 'yyyyMMdd_HHmmss') } }
    $plan += [pscustomobject]@{
        idx  = $i
        name = $nm
        file = "$nm.ts"
        url  = $use
        st   = 'todo'
        cam  = $camNote
        mb   = 0
        sec  = 0
        t0   = $null
    }
}

Write-Host "ffmpeg : $ff"
Write-Host "输出   : $OutDir"
Write-Host ("共 {0} 讲 · 并行 {1} 路 · 机位 {2}" -f $plan.Count, $Parallel, $(if ($Camera -eq 'Teacher') { '教师版优先' } else { '原样' })) -ForegroundColor Cyan
Write-Host ''

# 清单里教师版缺失的讲，url 是空串。先摘出去，别让它进下载轮空转（ffmpeg 会立刻失败，白等 3 轮）
$nourl = @($plan | Where-Object { -not $_.url })
foreach ($p in $nourl) { $p.st = 'nourl' }
if ($nourl.Count) {
    Write-Host ("清单里有 {0} 讲没地址，跳过不下载：{1}" -f $nourl.Count, (($nourl | ForEach-Object { $_.name }) -join '、')) -ForegroundColor Yellow
    Write-Host ''
}

# 2) 跳过已完成（v2.11 口径：媒体时长 ≥ 播放列表时长 × 0.97）
#    残片既不当成品、也不当额外讲次、也不删除 —— 改名为 *_残片_时分秒 留证，再重下。
$courseKey = Split-Path $OutDir -Leaf
if ($courseKey -eq '视频' -and (Split-Path (Split-Path $OutDir -Parent) -Leaf) -eq '原始数据') {
    $courseKey = Split-Path (Split-Path $OutDir -Parent) -Parent | Split-Path -Leaf
}
$report = @(Get-LpVideoReport -Course $courseKey -Dir $OutDir)
if ($report.Count) {
    Write-Host ("完整性判据：播放列表时长 × 0.97（已识别 {0} 讲媒体，其中成片 {1} 讲）" -f $report.Count, @($report | Where-Object Complete).Count) -ForegroundColor DarkGray
}
foreach ($p in $plan) {
    if ($p.st -eq 'nourl') { continue }
    $k = Get-LpLectureKey $p.name
    $r = $report | Where-Object { $_.Key -eq $k } | Select-Object -First 1
    if (-not $r) { continue }
    if (-not $Force -and $r.Complete) {
        $p.file = $r.File
        $p.st = 'skip'
        $p.mb = [math]::Round($r.Bytes / 1MB, 0)
        Set-LpDone $OutDir $r.Name $r.Bytes $r.Sec
        continue
    }
    if (-not $Force -and $r.Bytes -gt 0) {
        $bak = Join-Path $OutDir ($r.Name + '_残片_' + (Get-Date -Format 'HHmmss') + [System.IO.Path]::GetExtension($r.File))
        try {
            Move-Item -LiteralPath $r.Path -Destination $bak -Force
            Write-Host ("  {0} 不是成片（{1}）→ 改名保留为 {2}，准备重下" -f $r.File, $r.Reason, (Split-Path $bak -Leaf)) -ForegroundColor Yellow
        } catch {
            Write-Host ("  {0} 不是成片（{1}），但改名失败，按原路径继续" -f $r.File, $r.Reason) -ForegroundColor Yellow
        }
    }
}
$skipN = @($plan | Where-Object st -eq 'skip').Count
if ($skipN) { Write-Host "已存在且时长合格，跳过 $skipN 讲" -ForegroundColor DarkGray; Write-Host '' }

# 3) 分轮并行下载，每轮只补缺
for ($round = 1; $round -le $Rounds; $round++) {
    $pending = @($plan | Where-Object { $_.st -notin 'ok', 'skip', 'nourl' })
    if (-not $pending.Count) { break }
    if ($round -gt 1) {
        Write-Host ("第 {0} 轮补下：{1} 讲，等 20 秒" -f $round, $pending.Count) -ForegroundColor Yellow
        Start-Sleep -Seconds 20
    }

    for ($s = 0; $s -lt $pending.Count; $s += $Parallel) {
        $chunk = @($pending[$s..([math]::Min($s + $Parallel - 1, $pending.Count - 1))])
        $procs = @()
        foreach ($p in $chunk) {
            Write-Host ("[{0}/{1}] {2}  ({3})" -f $p.idx, $plan.Count, $p.name, $p.cam) -ForegroundColor Cyan
            $p.t0 = Get-Date
            $procs += [pscustomobject]@{ job = $p; proc = (Start-One $p $ff $OutDir) }
        }
        try {
            foreach ($x in $procs) { $x.proc | Wait-Process }
        } finally {
            # 按 Ctrl+C 或窗口被关时，这里保证不留孤儿 ffmpeg 继续拉流、继续占着 .ts
            foreach ($x in $procs) {
                if ($x.proc -and -not $x.proc.HasExited) {
                    try { $x.proc.Kill(); $x.proc.WaitForExit(5000) | Out-Null } catch { }
                    Write-Host '   已中止一个未结束的 ffmpeg 进程' -ForegroundColor Yellow
                }
            }
        }
        $after = @(Get-LpVideoReport -Course $courseKey -Dir $OutDir)
        foreach ($x in $procs) {
            $p = $x.job
            $sec = [math]::Round(((Get-Date) - $p.t0).TotalSeconds, 1)
            $len = Get-Len (Join-Path $OutDir $p.file)
            $p.mb = [math]::Round($len / 1MB, 0)
            $p.sec = $sec
            $rr = $after | Where-Object { $_.Key -eq (Get-LpLectureKey $p.name) } | Select-Object -First 1
            if ($rr -and $rr.Complete) {
                $p.st = 'ok'
                Set-LpDone $OutDir $p.name $rr.Bytes $rr.Sec
                $spd = if ($sec -gt 0) { [math]::Round($len / 1MB / $sec, 2) } else { 0 }
                Write-Host ("   OK  {0} MB / {1}s / {2} MB/s / 时长对账 {3:P0}" -f $p.mb, $sec, $spd, $rr.Ratio) -ForegroundColor Green
                Add-Content -LiteralPath $log -Value ("[{0}] {1} | OK | {2} MB | {3}s | {4} MB/s | ratio={5} | {6}" -f (Get-Date -Format 'MM-dd HH:mm:ss'), $p.name, $p.mb, $sec, $spd, $rr.Ratio, $p.url) -Encoding UTF8
            } else {
                $why = if ($rr) { $rr.Reason } else { '没有可判定的媒体文件' }
                Write-Host ("   未通过时长对账（{0} MB / {1}s）：{2}；文件保留、改名为残片，不删" -f $p.mb, $sec, $why) -ForegroundColor Yellow
                if ($rr -and $rr.Bytes -gt 0) {
                    $bak = Join-Path $OutDir ($rr.Name + '_残片_' + (Get-Date -Format 'HHmmss') + [System.IO.Path]::GetExtension($rr.File))
                    try { Move-Item -LiteralPath $rr.Path -Destination $bak -Force } catch { }
                }
                Add-Content -LiteralPath $log -Value ("[{0}] {1} | FAIL | {2} MB | {3}s | {4} | {5}" -f (Get-Date -Format 'MM-dd HH:mm:ss'), $p.name, $p.mb, $sec, $why, $p.url) -Encoding UTF8
            }
        }
        Write-Host ''
    }
}

# 4) 收尾校验：时长 + 音轨
Write-Host '==== 汇总 ====' -ForegroundColor Cyan
$rows = @()
foreach ($p in $plan) {
    $path = Join-Path $OutDir $p.file
    $min = 0; $audio = $false
    if ($p.st -in 'ok', 'skip') {
        $priorPreference = $ErrorActionPreference
        try {
            # Windows PowerShell 5.1 promotes native stderr to NativeCommandError; ffmpeg writes normal probe metadata there.
            $ErrorActionPreference = 'Continue'
            $probe = & $ff -hide_banner -i $path 2>&1
        } catch { $probe = @($_.ToString()) }
        finally { $ErrorActionPreference = $priorPreference }
        $g = [regex]::Match(($probe | Out-String), 'Duration: (\d+):(\d+):(\d+)')
        if ($g.Success) { $min = [math]::Round([int]$g.Groups[1].Value * 60 + [int]$g.Groups[2].Value + [int]$g.Groups[3].Value / 60, 1) }
        $audio = [bool](($probe | Out-String) -match 'Stream .*Audio:')
    }
    $rows += [pscustomobject]@{
        讲次 = $p.idx; 名称 = $p.name; 状态 = $p.st; MB = $p.mb; 分钟 = $min
        音轨 = if ($audio) { '有' } else { '无' }; 用时s = $p.sec
    }
}
$rows | Format-Table -AutoSize

$ok = @($plan | Where-Object st -eq 'ok').Count
$sk = @($plan | Where-Object st -eq 'skip').Count
$bad = @($plan | Where-Object { $_.st -notin 'ok', 'skip', 'nourl' })
$miss = @($plan | Where-Object st -eq 'nourl')
Write-Host ("完成 {0}，跳过 {1}，异常 {2}，清单缺地址 {3}" -f $ok, $sk, $bad.Count, $miss.Count)
if ($miss.Count) {
    Write-Host '清单里本来就没地址的讲次（要补就去重新抓一次，仍然空说明没有教师版）：' -ForegroundColor Yellow
    $miss | ForEach-Object { Write-Host ("  - 第 {0} 讲 {1}" -f $_.idx, $_.name) -ForegroundColor Yellow }
}
if ($bad.Count) {
    Write-Host '没下下来的讲次（地址可能已过期，需要重新抓）：' -ForegroundColor Yellow
    $bad | ForEach-Object { Write-Host ("  - 第 {0} 讲 {1}" -f $_.idx, $_.name) -ForegroundColor Yellow }
}
Write-Host ("日志：{0}" -f $log)
# 有缺讲就返回非 0，让上游（一键/后台跑）能看见，而不是一路绿灯
if ($bad.Count -or $miss.Count) { exit 2 }
exit 0

