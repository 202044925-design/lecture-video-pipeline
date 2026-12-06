param(
    [string]$InDir,
    [string]$OutDir,
    [string]$TxtDir,
    [string]$Course,
    [int[]]$Skip = @(),
    [int[]]$Targets = @(),
    [string]$Model,
    [string]$Prompt,
    [double]$MaxSeconds = 0,
    [switch]$Force,
    [switch]$Yes,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'paths.ps1')
if (-not $Model) { $Model = $LP_MODEL }
# 人话档位：低/中/高 对应 small / medium / large-v3（-Model large-v3 也可以直接写）
switch -Regex ($Model.Trim()) {
    '^(低|小|small)$'        { $Model = 'small';     break }
    '^(中|medium)$'          { $Model = 'medium';    break }
    '^(高|large|large-v3)$'  { $Model = 'large-v3';  break }
}

function Wait-End { if (-not $NoPause) { Read-Host '按回车关闭' | Out-Null } }

try {
    if (-not $InDir) { $InDir = Read-Host '把成片文件夹拖进来，然后回车' }
    $InDir = $InDir.Trim('"').TrimEnd('\')

    if (-not (Test-Path -LiteralPath $InDir -PathType Container)) { throw "目录不存在：$InDir" }
    $vids = @(Get-ChildItem -LiteralPath $InDir -File | Where-Object { $_.Extension -in '.mp4', '.ts' })
    if ($vids.Count -eq 0) { throw "这个目录里没有 mp4 / ts 文件：$InDir" }

    $course = if ($Course) { $Course } else { Split-Path -Leaf $InDir }
    if (-not $OutDir) { $OutDir = Join-Path $LP_STUDY_ROOT (Join-Path $course '_中间文件\字幕') }
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

    $py = Get-LpPython
    $script = Join-Path $PSScriptRoot 'transcribe.py'
    if (-not (Test-Path -LiteralPath $script)) { throw "找不到转写脚本：$script（应与 转写.ps1 同目录）" }
    if (-not (Test-Path -LiteralPath $Model)) { Write-Host "模型 $Model 不在本地，首次运行会自动下载（约 500 MB，用 hf-mirror 镜像）" -ForegroundColor Yellow }
    $chk = & $py -c "import faster_whisper" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Python 里没有 faster_whisper，先装：$py -m pip install faster-whisper`n$chk" }

    Write-Host ''
    Write-Host "课程    : $course" -ForegroundColor Cyan
    Write-Host "成片    : $($vids.Count) 个"
    Write-Host "逐字稿  : $OutDir"
    if ($Skip.Count) { Write-Host "跳过    : 第 $($Skip -join '、') 讲" }
    Write-Host ''

    $ans = if ($Yes) { '' } else { Read-Host '回车开始（约 11 分钟/讲，已转好的会跳过），输 n 取消' }
    if ($ans -eq 'n') { Write-Host '已取消'; Wait-End; return }

    $argList = @($script, '--src', $InDir, '--out', $OutDir, '--model', $Model)
    if ($Skip.Count) { $argList += '--skip'; $argList += $Skip }
    if ($Targets.Count) { $argList += '--targets'; $argList += $Targets }
    if ($MaxSeconds -gt 0) { $argList += '--max-secs'; $argList += $MaxSeconds }
    if ($Prompt) { $argList += '--prompt'; $argList += $Prompt }
    if ($Force) { $argList += '--force' }

    $t0 = Get-Date
    & $py @argList
    if ($LASTEXITCODE -ne 0) { throw "转写进程返回码 $LASTEXITCODE" }
    $mins = [math]::Round(((Get-Date) - $t0).TotalMinutes, 1)

    Write-Host ''
    Write-Host '=== 产出校验 ===' -ForegroundColor Cyan
    $rows = @(Get-ChildItem -LiteralPath $OutDir -Filter '*.json' -File | ForEach-Object {
            $o = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $s = Get-LpAsrStat $o   # 空字幕 / no-audio 都安全，口径同 一键.ps1 / progress.ps1
            [pscustomobject]@{
                文件   = $_.Name
                段数   = $s.Segs
                时长分 = [math]::Round($s.Dur / 60, 1)
                覆盖率 = [math]::Round($s.Cov, 3)
                合格   = ($s.NoAudio -or ($s.Segs -gt 0 -and $s.Cov -ge 0.9))
                偏短   = ($s.Segs -gt 0 -and $s.Cov -ge 0.9 -and $s.Cov -lt 0.95)
            }
        })
    $rows | Format-Table -AutoSize

    # 导出可读逐字稿：JSON 是给程序看的，txt 才是喂给 AI 看的
    # 逐字稿放在「字幕」同级：不要用课程名拼路径，中文经 Start-Process 传参时可能被转成乱码
    if (-not $TxtDir -or -not [System.IO.Path]::IsPathRooted($TxtDir)) {
        # 兜底：`-Targets 5 6` 这种写法会把 6 顶到 TxtDir 上（PowerShell 数组要写成 5,6），
        # 结果逐字稿往一个叫 "6" 的相对目录里写。这里一律纠回「字幕的同级 逐字稿」。
        $TxtDir = Join-Path (Split-Path -Parent $OutDir) '逐字稿'
    }
    $txtDir = $TxtDir
    New-Item -ItemType Directory -Path $txtDir -Force | Out-Null
    $idx = @()
    foreach ($f in (Get-ChildItem -LiteralPath $OutDir -Filter '*.json' -File | Sort-Object Name)) {
        $o = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $o.subtitles -or $o.subtitles.Count -eq 0) { continue }
        $name = [System.IO.Path]::GetFileNameWithoutExtension($f.Name) -replace '_字幕备份$', ''
        $sb = New-Object System.Text.StringBuilder
        foreach ($s in $o.subtitles) {
            $t = [int][math]::Floor($s.start_time)
            [void]$sb.AppendLine(('[{0:00}:{1:00}] {2}' -f [math]::Floor($t / 60), ($t % 60), $s.subtitle_text))
        }
        [System.IO.File]::WriteAllText((Join-Path $txtDir ($name + '_逐字稿.txt')), $sb.ToString(), (New-Object System.Text.UTF8Encoding $true))
        $idx += [pscustomobject]@{
            讲次   = $name.Substring(0, 2)
            文件   = $name + '_逐字稿.txt'
            段数   = $o.subtitles.Count
            时长分 = [math]::Round($o.duration / 60, 1)
            开场   = $o.subtitles[0].subtitle_text
        }
    }
    if ($idx.Count) {
        $md = @('# 逐字稿索引', '', '| 讲次 | 文件 | 段数 | 时长(分) | 开场 |', '| --- | --- | --- | --- | --- |')
        foreach ($r in ($idx | Sort-Object 讲次)) {
            $md += ('| {0} | {1} | {2} | {3} | {4} |' -f $r.讲次, $r.文件, $r.段数, $r.时长分, ($r.开场 -replace '\|', '/'))
        }
        [System.IO.File]::WriteAllText((Join-Path $txtDir '_索引.md'), ($md -join "`r`n"), (New-Object System.Text.UTF8Encoding $true))
        Write-Host ("已导出 {0} 份可读逐字稿 -> {1}" -f $idx.Count, $txtDir) -ForegroundColor Green
    }

    $bad = @($rows | Where-Object { -not $_.合格 })
    $short = @($rows | Where-Object { $_.偏短 })
    $silent = @($rows | Where-Object { $_.段数 -eq 0 })
    $shortBad = @($bad | Where-Object { $_.段数 -gt 0 })
    $vidMin = [math]::Round((($rows | Measure-Object 时长分 -Sum).Sum), 0)
    if ($mins -gt 0 -and $vidMin -gt 0) {
        Write-Host ("速度：{0:N1} 分钟音视频 / {1} 分钟实际耗时 = {2:N1} 倍速" -f $vidMin, $mins, ($vidMin / $mins)) -ForegroundColor Gray
    }
    if ($MaxSeconds -gt 0) {
        Write-Host "试跑模式（只转了前 $MaxSeconds 秒），覆盖率必然偏低，不作数。" -ForegroundColor Yellow
    }
    if ($silent.Count) {
        Write-Host "有 $($silent.Count) 个整讲没有人声（0 段），多半是那天录制没录上声音，重转没有意义：" -ForegroundColor Yellow
        $silent | ForEach-Object { Write-Host ("  - " + $_.文件) -ForegroundColor Yellow }
        Write-Host '  想确认是不是机位问题：把地址里 _教师_ 换成 _学生_ / _课件_ 再测音量，三路都低于 -70dB 就是录制丢了。' -ForegroundColor Yellow
    }
    if ($shortBad.Count) {
        Write-Host "有 $($shortBad.Count) 个覆盖率 < 0.9，重转那一讲即可：" -ForegroundColor Yellow
        $shortBad | ForEach-Object { Write-Host ("  - " + $_.文件) -ForegroundColor Yellow }
    }
    if (-not $bad.Count -and $MaxSeconds -le 0) {
        Write-Host "有音轨的讲次全部合格，用时 $mins 分钟。" -ForegroundColor Green
    }
    if ($short.Count) {
        Write-Host ("有 {0} 讲覆盖率在 0.9–0.95 之间（中间停顿长，不算坏，只是偏短）：{1}" -f $short.Count, (($short | ForEach-Object { $_.文件 }) -join '、')) -ForegroundColor DarkYellow
    }
    Write-Host ''
    $promptDoc = Join-Path (Split-Path $PSScriptRoot -Parent) 'references\提示词_录播.md'
    if (Test-Path -LiteralPath $promptDoc) { Write-Host "下一步：把 $promptDoc 发给 AI，它会读逐字稿写考点。" }
    else { Write-Host '下一步：让 AI 读逐字稿写考点（说明课程名、考试重点）。' }
}
catch {
    Write-Host ''
    Write-Host ("出错：" + $_.Exception.Message) -ForegroundColor Red
    # 必须留退出码：否则上游（一键/后台跑）看到的是 0，会把一场失败报成「全部正常」
    $script:AsrFailed = $true
}
finally {
    Wait-End
}
if ($script:AsrFailed) { exit 1 }
exit 0
