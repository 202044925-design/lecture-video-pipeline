param(
    [string]$Csv,
    [string]$Course,
    [string]$Out,
    [string]$AsrOut,
    [string]$Prompt,
    [int]$MaxSeconds = 0,
    [string]$Headers,
    [int[]]$Skip = @(),
    [switch]$UseLatest,
    [switch]$NoGrab,
    [switch]$DryRun,
    [switch]$NoPause,
    [int]$WaitMinutes = 10
)

$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
. (Join-Path $bin 'paths.ps1')
$root = $LP_TOOL_ROOT
$box = $LP_MANIFEST_DIR
$runPs1 = Join-Path $bin '跑.ps1'
$asrPs1 = Join-Path $bin '转写.ps1'
$grabJs = Join-Path $bin '抓地址.js'

function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Head($t) {
    Write-Host ''
    Write-Host ('=' * 58) -ForegroundColor DarkGray
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ('=' * 58) -ForegroundColor DarkGray
}
function Wait-End { if (-not $NoPause) { Read-Host '按回车关闭' | Out-Null } }

function Find-NewestCsv($since) {
    $best = $null
    foreach ($d in @((Join-Path $env:USERPROFILE 'Downloads')) + @(Get-LpManifestSearchDirs)) {
        if (-not (Test-Path -LiteralPath $d)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter '*.csv' -File -ErrorAction SilentlyContinue)) {
            # 只认抓地址脚本产出的那种：首行是 url,name
            $head = Get-Content -LiteralPath $f.FullName -TotalCount 1 -Encoding UTF8
            if ($head -notmatch 'url\s*,\s*name') { continue }
            if ($since -and $f.LastWriteTime -lt $since) { continue }
            if (-not $best -or $f.LastWriteTime -gt $best.LastWriteTime) { $best = $f }
        }
    }
    $best
}

function Get-CourseName($csvPath) {
    $rows = @(Import-Csv -LiteralPath $csvPath)
    if (-not $rows.Count) { return $null }
    $u = [System.Uri]::UnescapeDataString([string]$rows[0].url)
    $parts = @($u -split '/' | Where-Object { $_ })
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        if ($parts[$i] -like '*教学班') { return $parts[$i + 1] }
    }
    return $null
}

try {
    Head '录播全流程 · 一键'

    # ---------- 1. 拿清单 ----------
    if (-not $Csv) {
        if (-not $UseLatest -and -not $NoGrab) {
            if (Test-Path -LiteralPath $grabJs) {
                Set-Clipboard -Value (Get-Content -LiteralPath $grabJs -Raw -Encoding UTF8)
                Say '抓取代码已复制到剪贴板。' 'Green'
            }
            Say '请自己用浏览器打开学校录播门户并登录（本工具不绑定具体学校）。' 'Yellow'
            Say ''
            Say '现在只差一步需要你动手（登录我做不了）：' 'Yellow'
            Say '  1) 在弹出的浏览器里登录'
            Say '  2) 进到那门课的「学习资料 → 录播视频」页'
            Say '  3) 按 F12，在 Console 里 Ctrl+V，回车'
            Say ''
            Say "抓完会自动下载一个 清单_日期.csv，我在这里等（最多 $WaitMinutes 分钟）…" 'Gray'

            $t0 = (Get-Date).AddSeconds(-10)
            $deadline = (Get-Date).AddMinutes($WaitMinutes)
            $found = $null
            while ((Get-Date) -lt $deadline) {
                $found = Find-NewestCsv $t0
                if ($found) { break }
                $left = [int]($deadline - (Get-Date)).TotalSeconds
                Write-Host ("`r  等待清单… 还剩 {0,3} 秒 " -f $left) -NoNewline -ForegroundColor DarkGray
                Start-Sleep -Seconds 3
            }
            Write-Host ''
            if (-not $found) { throw "等不到清单。可以把 CSV 放进 $box 后重新双击一键。" }
            $Csv = $found.FullName
        }
        else {
            $Csv = (Find-NewestCsv $null).FullName
            if (-not $Csv) { throw "清单目录里没有 CSV：$box" }
        }
    }

    if (-not (Test-Path -LiteralPath $Csv)) { throw "找不到清单：$Csv" }
    Say "清单：$Csv" 'Gray'

    # ---------- 2. 使用本地课程名；未提供时才从清单地址识别 ----------
    $course = if ($Course) { $Course.Trim() } else { Get-CourseName $Csv }
    if ($Course -and ($course -match '[\\/]' -or $course -eq '.' -or $course -eq '..')) { throw '-Course 只接受课程名，不接受路径或路径跳转。' }
    if (-not $course) {
        $course = [System.IO.Path]::GetFileNameWithoutExtension($Csv) -replace '^清单_', ''
        Say "没能从地址里识别课程名，退回用文件名：$course" 'Yellow'
    }
    $rows = @(Import-Csv -LiteralPath $Csv)
    Say "课程：$course（$($rows.Count) 讲）" 'Cyan'

    if (-not $Out) {
        $Out = Get-LpVideoDir $course
        $legacy = Get-LpLegacyVideoDir $course
        if (-not (Test-Path -LiteralPath $Out) -and (Test-Path -LiteralPath $legacy)) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $Out) -Force | Out-Null
            Move-Item -LiteralPath $legacy -Destination $Out
            Say "旧视频已归入：$Out" 'Yellow'
        }
    }
    $asrOut = if ($AsrOut) { $AsrOut } else { Join-Path (Get-LpProcessDir $course) '字幕' }
    Say "视频：$Out"
    Say "逐字稿：$asrOut"

    if ($DryRun) {
        Say ''
        Say '试运行：只做识别，不下载不转写。' 'Yellow'
        Say '去掉 -DryRun 就是真跑。'
        Wait-End; return
    }

    $null = Initialize-LpCourseStructure $course

    # 浏览器下载目录和旧清单目录只是入口；正式清单随课程保存。
    $courseManifest = Get-LpManifestDir $course
    if ((Split-Path -Parent $Csv) -ne $courseManifest) {
        New-Item -ItemType Directory -Path $courseManifest -Force | Out-Null
        $targetCsv = Join-Path $courseManifest (Split-Path -Leaf $Csv)
        if (-not (Test-Path -LiteralPath $targetCsv)) { Copy-Item -LiteralPath $Csv -Destination $targetCsv }
        elseif ((Get-FileHash -LiteralPath $Csv).Hash -ne (Get-FileHash -LiteralPath $targetCsv).Hash) {
            throw "课程清单已有同名不同内容文件，请先核对：$targetCsv"
        }
        $Csv = $targetCsv
        Say "课程清单：$Csv" 'Gray'
    }

    # ---------- 3. 下载 ----------
    Head '第 2 步：下载（自动，会显示进度，不必管）'
    # 先看盘：一讲按 1.6GB 估，写满会让 ffmpeg 一路报错、白转 3 轮
    $need = [math]::Round($rows.Count * 1.6, 0)
    $qual = Split-Path -Qualifier $Out
    $free = -1
    if ($qual) { try { $free = [math]::Round((Get-PSDrive $qual.TrimEnd(':')).Free / 1GB, 0) } catch { $free = -1 } }
    if ($free -ge 0) {
        Say ("磁盘可用 $free GB（$qual），预计需要 $need GB") 'Gray'
        if ($free -lt $need) { throw "磁盘不够：$Out 所在盘只剩 $free GB，下完这门课要 $need GB。换个盘或先清空间。" }
    }
    & $runPs1 -Step Down -Csv $Csv -Out $Out -Yes -NoPause -MaxSeconds $MaxSeconds -Headers $Headers
    if ($LASTEXITCODE -ne 0) { Say "下载返回码 $LASTEXITCODE，继续尝试转写已下好的部分。" 'Yellow' }

    $vids = @(Get-ChildItem -LiteralPath $Out -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.mp4', '.ts' })
    if ($vids.Count -eq 0) { throw "下载没产出视频：$Out" }
    $lessonKeys = @($vids | ForEach-Object { Get-LpLectureKey $_.BaseName } | Where-Object { $_ } | Sort-Object -Unique)
    Say "已下好 $($lessonKeys.Count) 讲（$($vids.Count) 个媒体文件）" 'Green'

    # ---------- 4. 转写 ----------
    Head '第 3 步：转写（medium 约 9 倍速，一讲 98 分钟约 11 分钟；large-v3 慢得多）'
    $asrArgs = @{ InDir = $Out; OutDir = $asrOut; Course = $course; NoPause = $true; Yes = $true }
    if ($Prompt) { $asrArgs.Prompt = $Prompt }
    if ($Skip.Count) { $asrArgs.Skip = $Skip }
    & $asrPs1 @asrArgs
    $asrRc = $LASTEXITCODE

    # ---------- 5. 汇总 ----------
    Head '完成'
    $js = @(Get-ChildItem -LiteralPath $asrOut -Filter '*.json' -File -ErrorAction SilentlyContinue)
    $cnt = @($js).Count
    Say "视频：$Out"
    Say "逐字稿：$cnt 份 -> $asrOut"

    if ($asrRc -ne 0) {
        Say "转写这一步报错了（退出码 $asrRc），上面红字是原因；已经转好的部分不会丢。" 'Red'
        Say '修掉报错再跑一次，转过的会自动跳过。' 'Yellow'
        throw "转写失败：退出码 $asrRc"
    }
    if ($cnt -eq 0) { throw "转写没有产出任何逐字稿：$asrOut。看上面的红字，或单独跑一次 转写.ps1。" }

    # 判定口径与 转写.ps1 / progress.ps1 同一套（Get-LpAsrStat）：
    # ≥0.9 合格；0.9–0.95 只算偏短，不报；no-audio 单独说，不算坏。
    $bad = @()
    $noaudio = @()
    foreach ($j in $js) {
        $o = Get-Content $j.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        $s = Get-LpAsrStat $o
        if ($s.NoAudio) { $noaudio += $j.BaseName; continue }
        if ($s.Segs -eq 0 -or $s.Cov -lt 0.9) { $bad += $j.BaseName }
    }
    if ($MaxSeconds -gt 0) {
        Say '试跑模式（只下了片段），完整性和空讲判断不作数。' 'Yellow'
    }
    elseif ($bad.Count -or $noaudio.Count) {
        if ($noaudio.Count) {
            Say "这几讲转出来 0 段，已标 no-audio。多半是没录到声音；也可能是 VAD 没抓到，先按已知坑 15 测一次音量再决定要不要重转：" 'DarkYellow'
            $noaudio | ForEach-Object { Say "  - $_" 'DarkYellow' }
        }
        if ($bad.Count) {
            Say "这几讲转出来几乎是空的，可能是空教室或少讲了内容：" 'Yellow'
            $bad | ForEach-Object { Say "  - $_" 'Yellow' }
        }
        Say '告诉 AI 这几讲可以跳过。'
    }
    else { Say '全部正常。' 'Green' }
    Say ''
    Say "下一步：把逐字稿和我说的课程名「$course」一起给我，我来写考点。" 'Cyan'
}
catch {
    Write-Host ''
    Say ('出错：' + $_.Exception.Message) 'Red'
    $script:OneClickFailed = $true
}
finally {
    Wait-End
}
if ($script:OneClickFailed) { exit 1 }
exit 0
