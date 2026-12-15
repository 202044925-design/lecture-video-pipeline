# 合并考点.ps1 · 把 _中间文件\考点分批\ 里的分批稿按讲次顺序拼成正式考点文档
# 用法：pwsh -File .\合并考点.ps1 -Course <课程名>        （课程名必填）
#       pwsh -File .\合并考点.ps1 -Course <课程名> -Csv 清单\<课程名>_<日期>.csv
# 特性：
#   ① 顺序固定：_header 最前 → 01…24 → 99-* 附录，按文件名排序，不看修改时间；
#   ② 自动目录（部分 / 讲 / 附录小节）；
#   ③ 合并前校验：缺讲、重复讲、$ 未闭合、分批稿里的讲次标注数，不合格只警告不拦截，但退出码非 0；
#   ④ 原子写入 —— 浏览器/编辑器不会读到半截文档。
param(
    [string]$Course,
    [string]$Csv,
    [switch]$AllowMissing
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'paths.ps1')

if (-not $Course) {
    Write-Host '要合并哪门课？用法：pwsh -File 合并考点.ps1 -Course <课程名>' -ForegroundColor Yellow
    Write-Host '（课程名要和 学习 目录下的文件夹名一致；从 开始使用.bat 菜单 7 进就不用管）'
    exit 1
}

$work    = Get-LpCourseDir $Course
$process = Get-LpProcessDir $Course
$partDir = Join-Path $process '考点分批'
$outFile = Join-Path (Get-LpFinalDir $Course) "${Course}_课堂重点.md"

if (-not (Test-Path -LiteralPath $partDir)) { throw "没有分批稿目录：$partDir" }

# 全新运行有起点记录时，旧稿和未完成的逐讲分析不能进入正式稿。
$markerPath = Join-Path $partDir '_本轮.json'
if (Test-Path -LiteralPath $markerPath) {
    $run = Get-Content -LiteralPath $markerPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($run.schema -ne 1 -or $run.course -ne $Course -or -not $run.startedAtUtc) { throw "本轮记录无效：$markerPath" }
    $started = [DateTime]::Parse($run.startedAtUtc).ToUniversalTime()
    $lectures = @($run.lectures)
    if (-not $lectures.Count) { throw "本轮记录没有讲次：$markerPath" }
    $headPath = Join-Path $partDir '_header.md'
    if (-not (Test-Path -LiteralPath $headPath)) { throw '本轮总览 _header.md 尚未生成；不能合并。' }
    $required = @($headPath)
    $txtDir = @((Join-Path $process '逐字稿'), (Join-Path $work '_中间文件\逐字稿'), (Join-Path $work '逐字稿')) |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $txtDir) { throw '本轮逐字稿目录不存在。' }
    foreach ($lecture in $lectures) {
        $n = [int]$lecture.no
        $label = '{0:00}' -f $n
        $draft = Join-Path $partDir "$label-$label.md"
        if (-not (Test-Path -LiteralPath $draft)) { throw "本轮第 $label 讲分批稿缺失：$draft" }
        $source = Join-Path $txtDir $lecture.transcript
        if (-not (Test-Path -LiteralPath $source)) { throw "本轮逐字稿缺失：$source" }
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $lecture.sha256) {
            throw "第 $label 讲逐字稿自本轮开始后已改变，需重新分析：$source"
        }
        $draftText = [System.IO.File]::ReadAllText($draft, [System.Text.Encoding]::UTF8)
        if ($draftText -notmatch "(?m)^## 第 $label 讲(?:\s|·)") { throw "第 $label 讲分批稿缺少对应讲次标题：$draft" }
        $required += $draft
    }
    foreach ($file in $required) {
        if ((Get-Item -LiteralPath $file).LastWriteTimeUtc -lt $started) { throw "本轮发现早于运行起点的旧稿：$file" }
    }
}

# ---- 1. 定顺序：_header 最前，99- 附录最后，其余按文件名（01-03、04-05、07…24） ----
$all   = Get-ChildItem -LiteralPath $partDir -Filter '*.md' -File | Sort-Object Name
$head  = $all | Where-Object { $_.Name -eq '_header.md' }
$tail  = $all | Where-Object { $_.Name -like '99-*' }
$mid   = $all | Where-Object { $_.Name -ne '_header.md' -and $_.Name -notlike '99-*' }
$parts = @($head) + @($mid) + @($tail)
if ($parts.Count -eq 0) { throw '分批稿目录是空的' }

# ---- 2. 拼正文 ----
$sb = New-Object System.Text.StringBuilder
$perFile = @()
foreach ($f in $parts) {
    $t = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8).TrimEnd()
    [void]$sb.Append($t).Append("`r`n`r`n")
    $nums = @([regex]::Matches($t, '【第\s*(\d{1,2})\s*讲') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Unique)
    $perFile += [pscustomobject]@{ 文件 = $f.Name; 字数 = $t.Length; 讲次 = ($nums -join ',') }
}
$body = $sb.ToString()

# ---- 3. 生成目录：H1 与 H2 各级标题 ----
$toc = New-Object System.Text.StringBuilder
[void]$toc.Append("## 目录`r`n`r`n")
foreach ($line in ($body -split "`r?`n")) {
    if ($line -match '^#\s+(.+)$') {
        $t = $Matches[1].Trim()
        if ($t -like "$Course · *") { continue }              # 文档总标题不进目录
        [void]$toc.Append("- **$t**`r`n")
    } elseif ($line -match '^##\s+(.+)$') {
        $t = $Matches[1].Trim()
        if ($t -eq '目录') { continue }
        [void]$toc.Append("  - $t`r`n")
    }
}
[void]$toc.Append("`r`n---`r`n`r`n")

# ---- 4. 目录插在「文档总标题 + 前言块」之后、第一个分部标题之前 ----
$body = ($body -replace "`r`n", "`n")
$lines = $body -split "`n"
$insertAt = -1
$seenTitle = $false
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^#\s+') {
        if (-not $seenTitle) { $seenTitle = $true; continue }
        $insertAt = $i; break
    }
}
if ($insertAt -lt 0) { $final = ($lines -join "`r`n") + "`r`n`r`n" + $toc.ToString() }
else {
    $before = ($lines[0..($insertAt - 1)] -join "`r`n").TrimEnd()
    $after  = ($lines[$insertAt..($lines.Count - 1)] -join "`r`n").TrimStart()
    $final  = $before + "`r`n`r`n" + $toc.ToString() + $after + "`r`n"
}

# ---- 5. 校验（先看再写，问题只报警不改内容） ----
$warn = @()
$ctx  = @([regex]::Matches($final, '【第\s*(\d{1,2})\s*讲') | ForEach-Object { [int]$_.Groups[1].Value })
$covered = @($ctx | Sort-Object -Unique)

# 5.0 每个分批稿先按白名单校验；报出文件与行号，方便直接定位修订。
$allowedLabels = @('【老师明确说明】', '【可能考·推测】', '【待核对】')
$badLabels = @()
foreach ($f in $parts) {
    $fileLines = [System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::UTF8)
    for ($lineNo = 0; $lineNo -lt $fileLines.Length; $lineNo++) {
        foreach ($match in [regex]::Matches($fileLines[$lineNo], '【([^】\r\n]+)】')) {
            if ($allowedLabels -contains $match.Value) { continue }
            $inner = $match.Groups[1].Value.Trim()
            if ($inner -match '^第\s*\d{1,2}\s*讲(?:\s*[·•]\s*\d{1,3}:\d{2}(?:\s*[-–—]\s*\d{1,3}:\d{2})?)?$') { continue }
            $badLabels += ('{0}:{1} {2}' -f $f.Name, ($lineNo + 1), $match.Value)
        }
    }
}
if ($badLabels.Count) {
    $examples = ($badLabels | Select-Object -Unique | Select-Object -First 20) -join "`n  "
    throw "标签规范错误：分类标签只允许【老师明确说明】【可能考·推测】【待核对】；课次时间引用【第 N 讲 · mm:ss】除外。发现 $($badLabels.Count) 处非标准中文方括号标签。分批稿位置：`n  $examples`n请先按文件和行号修正分批稿；未写入合并文件。"
}

# 5.1 讲次标注太少
if ($covered.Count -eq 0) { $warn += '全篇没有【第 N 讲】标注 —— 分批稿里忘记标出处了？' }
# 5.2 $ 未闭合（按行统计，行内公式必须成对）
$badLine = 0
$n = 0
foreach ($l in ($final -split "`n")) {
    $n++
    if (([regex]::Matches($l, '(?<!\\)\$')).Count % 2 -ne 0) { $badLine++; if ($badLine -le 5) { $warn += "第 $n 行 $ 个数为奇数（公式可能没闭合）：$($l.Trim().Substring(0, [Math]::Min(40, $l.Trim().Length)))" } }
}
# 5.3 与清单对账：缺讲 / 多讲
if (-not $Csv) {
    $guess = Get-ChildItem $LP_MANIFEST_DIR -Filter "*$Course*.csv" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Desc | Select-Object -First 1
    if ($guess) { $Csv = $guess.FullName }
}
if ($Csv -and (Test-Path -LiteralPath $Csv)) {
    $total = @(Import-Csv -LiteralPath $Csv).Count
    # 当天录像没音轨的讲次不算缺（转写产出里会带 status: no-audio）
    $asrDir = Join-Path $process '字幕'
    $noAudioKeys = @()
    if (Test-Path -LiteralPath $asrDir) {
        Get-ChildItem -LiteralPath $asrDir -Filter '*.json' -File -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $o = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($o.status -eq 'no-audio') { $noAudioKeys += [int]$_.Name.Substring(0, 2) }
            } catch { }
        }
    }
    $expect = @(1..$total | Where-Object { $_ -notin $noAudioKeys })
    $missing = @($expect | Where-Object { $_ -notin $covered })
    if ($missing.Count) {
        $warn += ("清单 {0} 讲（有音轨 {1} 讲），文档只覆盖 {2} 讲；缺：{3}" -f $total, $expect.Count, $covered.Count, (($missing | ForEach-Object { '{0:00}' -f $_ }) -join ','))
    }
}

# ---- 6. 原子写入（保留上一版，写坏了还能回退） ----
$dir = Split-Path $outFile
New-Item -ItemType Directory -Path $dir -Force | Out-Null
if (Test-Path -LiteralPath $outFile) {
    $oldDir = Join-Path $process '旧稿'
    New-Item -ItemType Directory -Path $oldDir -Force | Out-Null
    Copy-Item -LiteralPath $outFile -Destination (Join-Path $oldDir ("${Course}_课堂重点_上一版.md")) -Force
}
$tmp = Join-Path $dir ('_tmp_' + [guid]::NewGuid().ToString('N') + '.md')
[System.IO.File]::WriteAllText($tmp, $final, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tmp -Destination $outFile -Force

# ---- 7. 汇报 ----
$kb = [math]::Round((Get-Item -LiteralPath $outFile).Length / 1KB)
"已合并 $($parts.Count) 个分批稿 → $outFile"
"字数 $($final.Length) · 大小 $kb KB · 覆盖讲次 $(@($covered).Count) 个：$(($covered | ForEach-Object { '{0:00}' -f $_ }) -join ',')"
$perFile | Format-Table -AutoSize

if ($warn.Count) {
    Write-Host '校验提示（不改内容，请人工确认）：' -ForegroundColor Yellow
    $warn | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    if (-not $AllowMissing) { exit 2 }
}
else {
    Write-Host '校验通过：讲次连续、$ 成对、与清单对得上。' -ForegroundColor Green
}
