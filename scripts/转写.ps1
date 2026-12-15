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

# 一个目录里的合格字幕：讲次 → 文件信息（no-audio 也算合格，不许当成缺）
function Read-SubMap([string]$Dir) {
    $m = @{}
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return $m }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
        try {
            $o = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $s = Get-LpAsrStat $o
            $ok = ($s.NoAudio -or ($s.Segs -gt 0 -and $s.Cov -ge 0.9))
            $k = if ($f.Name.Length -ge 2) { $f.Name.Substring(0, 2) } else { '' }
            if ($ok -and $k -and -not $m.ContainsKey($k)) {
                $m[$k] = [pscustomobject]@{ Path = $f.FullName; Name = $f.BaseName; NoAudio = $s.NoAudio; Segs = $s.Segs; Cov = $s.Cov }
            }
        } catch { }
    }
    return $m
}

function Merge-SubMaps([hashtable]$Base, [hashtable]$Over) {
    $m = @{}
    foreach ($k in $Base.Keys) { $m[$k] = $Base[$k] }
    foreach ($k in $Over.Keys) { $m[$k] = $Over[$k] }
    return $m
}

# 把字幕 JSON 导出成可读逐字稿（AI 看的是 txt，不是 JSON）
function Export-Txt([hashtable]$Map, [string]$Dir) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $idx = @()
    foreach ($k in ($Map.Keys | Sort-Object)) {
        try { $o = Get-Content $Map[$k].Path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        $subs = @($o.subtitles)
        if (-not $subs.Count) { continue }
        $name = $Map[$k].Name -replace '_字幕备份$', ''
        $sb = New-Object System.Text.StringBuilder
        foreach ($s in $subs) {
            $t = [int][math]::Floor($s.start_time)
            [void]$sb.AppendLine(('[{0:00}:{1:00}] {2}' -f [math]::Floor($t / 60), ($t % 60), $s.subtitle_text))
        }
        [System.IO.File]::WriteAllText((Join-Path $Dir ($name + '_逐字稿.txt')), $sb.ToString(), (New-Object System.Text.UTF8Encoding $true))
        $idx += [pscustomobject]@{
            讲次   = $k
            文件   = $name + '_逐字稿.txt'
            段数   = $subs.Count
            时长分 = [math]::Round($o.duration / 60, 1)
            开场   = $subs[0].subtitle_text
        }
    }
    if ($idx.Count) {
        $md = @('# 逐字稿索引', '', '| 讲次 | 文件 | 段数 | 时长(分) | 开场 |', '| --- | --- | --- | --- | --- |')
        foreach ($r in ($idx | Sort-Object 讲次)) {
            $md += ('| {0} | {1} | {2} | {3} | {4} |' -f $r.讲次, $r.文件, $r.段数, $r.时长分, ($r.开场 -replace '\|', '/'))
        }
        [System.IO.File]::WriteAllText((Join-Path $Dir '_索引.md'), ($md -join "`r`n"), (New-Object System.Text.UTF8Encoding $true))
    }
    return $idx
}

try {
    if (-not $InDir) {
        if ($NoPause) { throw '非交互运行缺少 -InDir；请传入课程视频目录的绝对路径。' }
        $InDir = Read-Host '把成片文件夹拖进来，然后回车'
    }
    $InDir = $InDir.Trim('"').TrimEnd('\')

    if (-not (Test-Path -LiteralPath $InDir -PathType Container)) { throw "目录不存在：$InDir" }
    $allVids = @(Get-ChildItem -LiteralPath $InDir -File | Where-Object { $_.Extension -in '.mp4', '.ts' })
    if ($allVids.Count -eq 0) { throw "这个目录里没有 mp4 / ts 文件：$InDir" }

    $course = if ($Course) { $Course } else { Split-Path -Leaf $InDir }
    if ($course -eq '视频' -and (Split-Path (Split-Path $InDir -Parent) -Leaf) -eq '初始资料') {
        $course = Split-Path (Split-Path $InDir -Parent) -Parent | Split-Path -Leaf
    }
    $work = Get-LpCourseDir $course
    $process = Get-LpProcessDir $course
    $stdSub = Join-Path $process '字幕'
    $oldMiddleSub = Join-Path $work '_中间文件\字幕'
    $legacySub = if (Test-Path -LiteralPath $oldMiddleSub -PathType Container) { $oldMiddleSub } else { Join-Path $work '字幕' }
    $stdTxt = Join-Path $process '逐字稿'
    if (-not $OutDir) { $OutDir = $stdSub }
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
    if (-not $TxtDir -or -not [System.IO.Path]::IsPathRooted($TxtDir)) { $TxtDir = $stdTxt }

    # ---- A. 字幕来源兼容：标准目录优先，没数据再读历史 <课程>\字幕 ----
    $stdMap = Read-SubMap $stdSub
    $legMap = Read-SubMap $legacySub
    $existing = @{}
    foreach ($k in $legMap.Keys) { $existing[$k] = $legMap[$k] }
    foreach ($k in $stdMap.Keys) { $existing[$k] = $stdMap[$k] }   # 标准目录覆盖同名讲次
    $fromLegacy = ($stdMap.Count -eq 0 -and $legMap.Count -gt 0)

    # 历史目录里的字幕复制进标准目录（只增不删），让下游只认一个位置
    $imported = 0
    if ($legMap.Count -gt 0 -and $stdSub -ne $legacySub) {
        New-Item -ItemType Directory -Path $stdSub -Force | Out-Null
        foreach ($k in $legMap.Keys) {
            if ($stdMap.ContainsKey($k)) { continue }
            $to = Join-Path $stdSub ([System.IO.Path]::GetFileName($legMap[$k].Path))
            if (-not (Test-Path -LiteralPath $to)) {
                Copy-Item -LiteralPath $legMap[$k].Path -Destination $to -Force
                $imported++
            }
        }
    }

    # ---- B. 只把时长合格的成片当输入；残片不转、不额外算讲 ----
    $rep = @(Get-LpVideoReport -Course $course -Dir $InDir)
    $vids = @($rep | Where-Object Complete)
    $frag = @($rep | Where-Object { -not $_.Complete })
    if ($vids.Count -eq 0) {
        Write-Host '判片不可用（缺清单或播放列表时长读不到），退回按文件计，残片风险自负' -ForegroundColor Yellow
        $vids = $allVids
        $frag = @()
    }

    Write-Host ''
    Write-Host "课程    : $course" -ForegroundColor Cyan
    Write-Host ("成片    : {0} 个（时长合格的讲次）" -f $vids.Count)
    if ($frag.Count) {
        Write-Host ("残片    : {0} 个，不参与转写、不删文件" -f $frag.Count) -ForegroundColor Yellow
        $frag | ForEach-Object { Write-Host ("  - {0}：{1}" -f $_.File, $_.Reason) -ForegroundColor Yellow }
    }
    Write-Host "字幕源  : $(if ($fromLegacy) { $legacySub + '（历史目录）' } else { $stdSub })"
    if ($imported) { Write-Host ("          已从历史目录补入标准目录 {0} 份 JSON（只增不删）" -f $imported) -ForegroundColor DarkGray }
    Write-Host "逐字稿  : $TxtDir"
    if ($Skip.Count) { Write-Host "跳过    : 第 $($Skip -join '、') 讲" }
    Write-Host ''

    # ---- 缓存命中判定：先看字幕，再决定要不要碰模型 ----
    $pending = @()
    foreach ($v in $vids) {
        $k = Get-LpLectureKey $v.BaseName
        if (-not $k) { continue }
        if ($Targets.Count -and ([int]$k -notin $Targets)) { continue }
        if ($Skip.Count -and ([int]$k -in $Skip)) { continue }
        if ($existing.ContainsKey($k) -and -not $Force) { continue }
        $pending += $v
    }

    if (-not $pending.Count -and -not $Force) {
        Write-Host 'no pending transcripts; model not loaded.' -ForegroundColor Green
        $idx = Export-Txt $existing $TxtDir
        $noAudio = @($existing.Values | Where-Object NoAudio).Count
        Write-Host ("字幕 {0} 份（其中 no-audio {1} 份）；已导出逐字稿 {2} 份 -> {3}" -f $existing.Count, $noAudio, $idx.Count, $TxtDir) -ForegroundColor Green
        if ($idx.Count) { Write-Host ("有音轨的讲次全部合格：{0} 份" -f $idx.Count) -ForegroundColor Green }
        $script:AsrSkipped = $true
    }
    else {
        $py = Get-LpPython
        $scriptPath = Join-Path $PSScriptRoot 'transcribe.py'
        if (-not (Test-Path -LiteralPath $scriptPath)) { throw "找不到转写脚本：$scriptPath（应与 转写.ps1 同目录）" }
        if (-not (Test-Path -LiteralPath $Model)) { Write-Host "模型 $Model 不在本地，首次运行会自动下载（约 500 MB，用 hf-mirror 镜像）" -ForegroundColor Yellow }
        $chk = & $py -c "import faster_whisper" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Python 里没有 faster_whisper，先装：$py -m pip install faster-whisper`n$chk" }

        Write-Host ("待转写  : {0} 讲（其余命中已有字幕）" -f $pending.Count) -ForegroundColor Cyan
        $ans = if ($Yes) { '' } else { Read-Host '回车开始（约 11 分钟/讲，已转好的会跳过），输 n 取消' }
        if ($ans -eq 'n') { Write-Host '已取消'; Wait-End; return }

        $argList = @($scriptPath, '--src', $InDir, '--out', $OutDir, '--model', $Model)
        if ($Skip.Count) { $argList += '--skip'; $argList += $Skip }
        if ($Targets.Count) { $argList += '--targets'; $argList += $Targets }
        if ($MaxSeconds -gt 0) { $argList += '--max-secs'; $argList += $MaxSeconds }
        if ($Prompt) { $argList += '--prompt'; $argList += $Prompt }
        if ($Force) { $argList += '--force' }
        # 排除一切「不是该讲代表文件」的视频：残片、同讲旧文件都不许进转写。
        # 只排除某一组里没被选中的文件，不能只排除 incomplete 组——否则同讲既有 .mp4 又有 .ts 残片时，
        # transcribe.py 的 list_files 会按文件名覆盖，把残片当成输入。
        $keep = @($vids | ForEach-Object { $_.File })
        $exclFiles = @($allVids | Where-Object { $_.Name -notin $keep } | ForEach-Object { $_.Name })
        if ($exclFiles.Count) { $argList += '--exclude-files'; $argList += $exclFiles }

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

        $mapNow = Merge-SubMaps (Read-SubMap $OutDir) (Read-SubMap $legacySub)
        $idx = Export-Txt $mapNow $TxtDir
        if ($idx.Count) { Write-Host ("已导出 {0} 份可读逐字稿 -> {1}" -f $idx.Count, $TxtDir) -ForegroundColor Green }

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
