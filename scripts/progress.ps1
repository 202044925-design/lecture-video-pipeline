# progress.ps1 · 生成进度页（双击 进度.bat 打开，黑窗口开着就自动刷新）
# 只读文件系统，不改任何东西。考点进度按「考点.md 里出现了哪些【第 N 讲】」算，不是按文件在不在算。
param([string]$Course, [switch]$Once, [int]$Every = 15)

$ErrorActionPreference = 'Stop'
$pathsPs1 = Join-Path $PSScriptRoot 'paths.ps1'
if (-not (Test-Path -LiteralPath $pathsPs1)) { throw "paths.ps1 不在同目录：$PSScriptRoot" }
. $pathsPs1

$csvDirs = @(Get-LpManifestSearchDirs | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
$allCsv = @(foreach ($csvDir in $csvDirs) { Get-ChildItem -LiteralPath $csvDir -Filter '*.csv' -File -ErrorAction SilentlyContinue })
if (-not $Course) {
    $csv = $allCsv | Sort-Object LastWriteTime -Desc | Select-Object -First 1
    if (-not $csv) { throw '清单目录里没有 CSV，也没指定 -Course' }
    $Course = ($csv.BaseName -replace '_\d{4}-\d{2}-\d{2}$', '')
} else {
    $courseCsvDir = Get-LpManifestDir $Course
    $csv = if (Test-Path -LiteralPath $courseCsvDir -PathType Container) {
        Get-ChildItem -LiteralPath $courseCsvDir -Filter '*.csv' -File | Sort-Object LastWriteTime -Desc | Select-Object -First 1
    } else { $null }
    if (-not $csv) { $csv = $allCsv | Where-Object { $_.BaseName -like "*$Course*" } | Sort-Object LastWriteTime -Desc | Select-Object -First 1 }
}

# 视频目录：名字可能带教师名（如「某课程（某老师）」），先精确再前缀匹配
$vidDir = Get-LpVideoDir $Course
if (-not (Test-Path -LiteralPath $vidDir)) {
    $legacy = Get-LpLegacyVideoDir $Course
    if (Test-Path -LiteralPath $legacy) { $vidDir = $legacy }
}
# 没有清单也能看：早年手工批量下的课程只有 01_2026-09-08.mp4 这种文件名，按文件名前两位反推讲次
if (-not $csv -and -not (Test-Path -LiteralPath $vidDir)) {
    throw "既没有清单 CSV，也没有视频目录：$vidDir"
}
$rowsFromName = $false
$work = Get-LpCourseDir $Course
$process = Get-LpProcessDir $Course
$asrDir = Join-Path $process '字幕'
if (-not (Test-Path -LiteralPath $asrDir)) {
    $oldAsrDir = Join-Path $work '_中间文件\字幕'
    if (Test-Path -LiteralPath $oldAsrDir) { $asrDir = $oldAsrDir }
}
$txtDir = @(
    (Join-Path $process '逐字稿'),
    (Join-Path $work '_中间文件\逐字稿'),
    (Join-Path $work '逐字稿')
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $txtDir) { $txtDir = Join-Path $process '逐字稿' }
$kpFile = Join-Path (Get-LpFinalDir $Course) "${Course}_课堂重点.md"
$outFile = Join-Path $process '进度.html'

function Build {
    if ($csv) {
        $rows = @(Import-Csv -LiteralPath $csv.FullName)
        $srcName = $csv.Name
    } else {
        $rows = @(Get-ChildItem -LiteralPath $vidDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^(\d{2})_(\d{4}-\d{2}-\d{2})' } |
            Sort-Object Name |
            ForEach-Object { [pscustomobject]@{ url = ''; name = ($_.BaseName) } })
        if ($rows.Count -eq 0) { throw "没有清单，视频文件名也不符合 01_2026-09-08 这种格式：$vidDir" }
        $rowsFromName = $true
        $srcName = '（无清单，按视频文件名）'
    }
    $n = $rows.Count

    # 视频：v2.11 统一判据 —— 媒体时长 ≥ 播放列表时长 × 0.97 才算成片。
    # 与下载器、转写共用 Get-LpVideoReport，进度页不再自己发明阈值；残片保留、不删。
    $vid = @{}
    $vidBytes = 0
    $vidFrag = @()
    $vRep = @(Get-LpVideoReport -Course $Course -Dir $vidDir)
    foreach ($r in $vRep) {
        if ($r.Complete) { $vid[$r.Key] = 'ok'; $vidBytes += $r.Bytes }
        else { $vid[$r.Key] = 'part'; $vidFrag += ('{0}：{1}' -f $r.File, $r.Reason) }
    }
    $vidGB = [math]::Round($vidBytes / 1GB, 1)

    # 字幕：覆盖率≥0.9 合格；no-audio 单独记
    $asr = @{}
    Get-ChildItem $asrDir -Filter '*.json' -File -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $o = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $s = Get-LpAsrStat $o
            $st = 'part'
            if ($s.NoAudio) { $st = 'noaudio' }
            elseif ($s.Cov -ge 0.9) { $st = 'ok' }
            $asr[$_.Name.Substring(0, 2)] = [pscustomobject]@{ St = $st; Cov = [math]::Round($s.Cov, 2); Segs = $s.Segs }
        } catch { }
    }

    $txt = @{}
    Get-ChildItem $txtDir -Filter '*_逐字稿.txt' -File -ErrorAction SilentlyContinue | ForEach-Object {
        $txt[$_.Name.Substring(0, 2)] = [math]::Round($_.Length / 1KB)
    }

    # 考点：从正文里抠【第 NN 讲】
    $kp = @{}
    $kpKB = 0
    if (Test-Path -LiteralPath $kpFile) {
        $kpKB = [math]::Round((Get-Item -LiteralPath $kpFile).Length / 1KB)
        $t = Get-Content -LiteralPath $kpFile -Raw -Encoding UTF8
        foreach ($m in [regex]::Matches($t, '【第\s*(\d{1,2})\s*讲')) {
            $kp['{0:00}' -f [int]$m.Groups[1].Value] = $true
        }
    }

    $hasAudio = @($rows | ForEach-Object -Begin { $i = 0 } -Process { $i++; if ($asr['{0:00}' -f $i].St -ne 'noaudio') { 1 } }).Count
    $downOk = @($vid.Values | Where-Object { $_ -eq 'ok' }).Count
    $asrOk = @($asr.Values | Where-Object { $_.St -in 'ok', 'noaudio' }).Count
    $txtOk = $txt.Count
    $kpOk = $kp.Count
    $noAudio = @($asr.Values | Where-Object { $_.St -eq 'noaudio' }).Count

    $color = @{ kp = '#1b5e20'; txt = '#2e7d32'; asr = '#1565c0'; vid = '#64b5f6'; noaudio = '#c62828'; none = '#e0e0e0' }
    $cells = ''
    $i = 0
    foreach ($r in $rows) {
        $i++
        $k = '{0:00}' -f $i
        $st = 'none'; $stage = '未开始'
        if ($asr[$k].St -eq 'noaudio') { $st = 'noaudio'; $stage = '无音轨' }
        elseif ($kp[$k]) { $st = 'kp'; $stage = '考点已写' }
        elseif ($txt[$k]) { $st = 'txt'; $stage = '有逐字稿' }
        elseif ($asr[$k]) { $st = 'asr'; $stage = '已转写' }
        elseif ($vid[$k]) { $st = 'vid'; $stage = '已下载' }

        $tip = "$k $($r.name)`n$stage"
        if ($vid[$k]) { $tip += "`n视频: $($vid[$k])" }
        if ($asr[$k]) { $tip += "`n覆盖率: $($asr[$k].Cov)  段数: $($asr[$k].Segs)" }
        if ($txt[$k]) { $tip += "`n逐字稿: $($txt[$k]) KB" }
        if ($asr[$k].St -eq 'noaudio') { $tip += "`n当天录像没有音轨，跳过" }
        $cells += "<div class='cell' style='background:$($color[$st])' title=`"$tip`">$k</div>"
    }

    function BarRow($label, $done, $total, $unit) {
        $pct = if ($total -gt 0) { [math]::Round($done * 100 / $total) } else { 0 }
        "<div class='row'><div class='lb'>$label</div><div class='bar'><i style='width:$pct%'></i></div><div class='num'>$done / $total $unit</div></div>"
    }

    # 视频源料删掉后不要显示成 0/N 的“没干活”，改成灰条“已清理”
    $barDown = if ($vid.Count -gt 0) { BarRow '下载' $downOk $n '讲' }
    else { "<div class='row'><div class='lb'>视频</div><div class='bar'><i style='width:100%;background:#cfcfcf'></i></div><div class='num'>已清理</div></div>" }
    $bars = $barDown + (BarRow '转写' $asrOk $n '讲') +
            (BarRow '逐字稿' $txtOk $hasAudio '讲') + (BarRow '考点成稿' $kpOk $hasAudio '讲')

    $next = (1..$n | ForEach-Object { '{0:00}' -f $_ } | Where-Object { -not $kp[$_] -and $asr[$_].St -ne 'noaudio' } | Select-Object -First 1)
    $head = if ($next) { "下一讲该写：第 $next 讲" } else { '全部讲次已写进考点文档' }
    if ($kpOk -ge $hasAudio) { $head = '考点文档已覆盖全部有音轨的讲次' }

    $now = Get-Date -Format 'MM-dd HH:mm:ss'
    $html = @"
<!doctype html><html><head><meta charset="utf-8">
<title>$Course 进度</title>
<style>
body{font:14px/1.7 "Microsoft YaHei",sans-serif;background:#fbfbfb;color:#222;margin:32px auto;max-width:760px;padding:0 20px}
h1{font-size:20px;margin:0 0 2px;font-weight:600}
.meta{color:#8a8a8a;font-size:12px;margin-bottom:18px}
.now{background:#eef4ea;border-left:3px solid #2e7d32;padding:8px 12px;margin:0 0 18px;font-size:13px;color:#33502f}
.row{display:flex;align-items:center;gap:12px;margin:9px 0}
.lb{width:76px;color:#555;font-size:13px;text-align:right}
.bar{flex:1;height:12px;background:#ececec;border-radius:6px;overflow:hidden}
.bar i{display:block;height:100%;background:#2e7d32;border-radius:6px}
.num{width:104px;text-align:right;font-variant-numeric:tabular-nums;color:#333;font-size:13px;white-space:nowrap}
.cells{display:flex;flex-wrap:wrap;gap:6px;margin:20px 0 14px}
.cell{width:36px;height:36px;border-radius:6px;color:#fff;font-size:12px;display:flex;align-items:center;justify-content:center;cursor:default}
.legend{color:#888;font-size:12px;line-height:2}
.legend b{display:inline-block;width:10px;height:10px;border-radius:3px;margin:0 4px 0 12px;vertical-align:middle}
.foot{color:#aaa;font-size:11px;margin-top:22px;border-top:1px solid #eee;padding-top:10px}
</style></head><body>
<h1>$Course</h1>
<div class="meta">清单 $srcName · 共 $n 讲 · 其中 $noAudio 讲当天录像无音轨（有音轨 $hasAudio 讲，后两条进度条按 $hasAudio 计）</div>
<div class="now">$head　·　考点文档 $kpKB KB</div>
$bars
<div class="cells">$cells</div>
<div class="legend"><b style="background:#1b5e20"></b>考点已写<b style="background:#2e7d32"></b>有逐字稿<b style="background:#1565c0"></b>已转写<b style="background:#64b5f6"></b>已下载<b style="background:#c62828"></b>无音轨<b style="background:#e0e0e0"></b>未开始</div>
<div class="foot">更新于 __NOW__　·　鼠标停在方块上看每讲明细</div>
<script>setTimeout(function(){location.reload()},15000)</script>
</body></html>
"@

    # 原子写入 + 内容指纹：算出来的页面和上一版一模一样就不落盘。
    # file:// 页面不能监听文件系统，只能自己轮询；而每 15 秒无条件重写会让浏览器反复读到"新"文件白闪，
    # 用哈希判等是这类本地看板的通行做法。$script:lastHash 存在进程里，重开窗口时为空 → 首轮必写。
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = [Convert]::ToBase64String($sha.ComputeHash($bytes))
    $sha.Dispose()
    # 时间戳不参与指纹（否则每轮都算"变了"），只在真正落盘时替换进去
    if ($hash -ne $script:lastHash -or -not (Test-Path -LiteralPath $outFile)) {
        $outHtml = $html.Replace('__NOW__', $now)
        New-Item -ItemType Directory -Path (Split-Path $outFile) -Force | Out-Null
        $tmp = Join-Path (Split-Path $outFile) ('_tmp_' + [guid]::NewGuid().ToString('N') + '.html')
        [System.IO.File]::WriteAllText($tmp, $outHtml, (New-Object System.Text.UTF8Encoding $true))
        Move-Item -LiteralPath $tmp -Destination $outFile -Force
        $script:lastHash = $hash
        $written = $true
    } else { $written = $false }
    $vTxt = if ($vid.Count -gt 0) { "下载 $downOk/$n（$vidGB GB）" } else { '视频 已清理' }
    # 早期课程没有 asr 状态文件，此时逐字稿存在但 asr 记 0，别显示成 0/N 唬人
    $asrTxt = if ($asrOk -eq 0 -and $txtOk -gt 0) { '—（早期课程无状态文件，见逐字稿）' } else { "$asrOk/$n" }
    Write-Host "[$(Get-Date -Format 'HH:mm:ss')] $vTxt · 转写 $asrTxt · 逐字稿 $txtOk/$hasAudio · 考点 $kpOk/$hasAudio$(if (-not $written) { ' · 页面无变化' })"
    if ($vidFrag.Count) {
        Write-Host ("残片 {0} 个（不算成片、不进转写、文件保留）：{1}" -f $vidFrag.Count, ($vidFrag -join '；')) -ForegroundColor DarkYellow
    }
}

Build

# ---- 下一步：别让人对着一排数字自己猜 ----
$studyDir = Get-LpCourseDir $Course
$tDir2 = $txtDir
$bDir2 = Join-Path $process '考点分批'
$kDir2 = Join-Path $studyDir '考点'
$nTxt2 = @(Get-ChildItem -LiteralPath $tDir2 -Filter '*_逐字稿.txt' -File -ErrorAction SilentlyContinue).Count
$nBatch2 = @(Get-ChildItem -LiteralPath $bDir2 -Filter '*.md' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 200 }).Count
$finals2 = @(Get-ChildItem -LiteralPath $kDir2 -Filter '*_考点.md' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 2000 } | Sort-Object LastWriteTime -Descending)
$nFinal2 = $finals2.Count
$nextStep =
    if ($nTxt2 -eq 0) { '这课还没有逐字稿 → 回菜单选 5（下载 + 转写）' }
    elseif ($nFinal2 -gt 0) { "这门课有正式考点了（$($finals2[0].Name)）：" + $finals2[0].FullName }
    elseif ($nBatch2 -gt 0) { "考点分批已有 $nBatch2 份，正式文档还没生成 → 回菜单选 7（合并考点）" }
    else { '有逐字稿、还没有考点 → 回菜单选 6（生成给 AI 的指令），写完分批稿再选 7' }
Write-Host ''
Write-Host "下一步：$nextStep" -ForegroundColor Cyan
Write-Host "页面：$outFile"
if (-not $Once) {
    Start-Process $outFile
    Write-Host "每 $Every 秒自动重算一次，关掉这个窗口就停。"
    while ($true) { Start-Sleep -Seconds $Every; try { Build } catch { Write-Host "重算失败：$($_.Exception.Message)" } }
}
