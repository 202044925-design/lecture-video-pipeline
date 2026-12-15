# 生成考点指令.ps1 · 把逐字稿变成一段可以直接粘给 AI 的「写考点」指令
# 用法：生成考点指令.ps1 -Course <课程名> [-PerBatch 1] [-From 1] [-To 12]
# 作用：扫这门课的逐字稿 → 默认一讲一批 → 拼出带路径、证据要求和产出位置的指令
#       整段复制到剪贴板；同时存一份到 _中间文件\给AI的指令_<日期>.txt
# 本脚本不写任何考点内容，只准备"话术"，写由 AI 完成。

param(
    [Parameter(Mandatory = $true)][string]$Course,
    [int]$PerBatch = 1,
    [int]$From = 0,
    [int]$To = 0,
    [switch]$NewRun,
    [switch]$NoClip,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
. (Join-Path $bin 'paths.ps1')

$courseDir = Get-LpCourseDir $Course
$process = Get-LpProcessDir $Course
# 逐字稿位置有两种历史形态：_中间文件\逐字稿（新）和 逐字稿（早期直接放课程根）
$txtDir = @(
    (Join-Path $process '逐字稿'),
    (Join-Path $courseDir '_中间文件\逐字稿'),
    (Join-Path $courseDir '逐字稿')
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $txtDir) { $txtDir = Join-Path $process '逐字稿' }
$batchDir = Join-Path $process '考点分批'
$finalMd = Join-Path (Get-LpFinalDir $Course) ($Course + '_课堂重点.md')

function Wait-End { if (-not $NoPause) { Read-Host '按回车关闭' | Out-Null } }
function Pad2($n) { ([string]$n).PadLeft(2, '0') }

try {
    Write-Host ''
    Write-Host ('=' * 58) -ForegroundColor DarkGray
    Write-Host "  写考点 · 生成给 AI 的指令" -ForegroundColor Cyan
    Write-Host ('=' * 58) -ForegroundColor DarkGray
    Write-Host ''

    if (-not (Test-Path -LiteralPath $txtDir)) {
        throw "没找到逐字稿目录：`n  $txtDir`n先回菜单选 5，把视频下下来并转写完。"
    }
    $all = @(Get-ChildItem -LiteralPath $txtDir -Filter '*_逐字稿.txt' -File -ErrorAction SilentlyContinue |
        Sort-Object Name)
    if (-not $all.Count) {
        throw "逐字稿目录是空的：`n  $txtDir`n先回菜单选 5。"
    }

    # 讲次号：文件名形如 07_2026-10-09_逐字稿.txt
    $items = foreach ($f in $all) {
        $m = [regex]::Match($f.Name, '^(\d+)')
        if ($m.Success) {
            [pscustomobject]@{ No = [int]$m.Groups[1].Value; Name = $f.Name; KB = [math]::Round($f.Length / 1KB) }
        }
    }
    $items = @($items | Sort-Object No)
    if ($From -gt 0) { $items = @($items | Where-Object { $_.No -ge $From }) }
    if ($To -gt 0) { $items = @($items | Where-Object { $_.No -le $To }) }
    if (-not $items.Count) { throw '按 -From/-To 过滤后没有剩余讲次。' }
    if ($PerBatch -lt 1) { throw '-PerBatch 必须大于 0。' }
    if ($NewRun -and ($From -gt 0 -or $To -gt 0 -or $PerBatch -ne 1)) {
        throw '新一轮完整分析须覆盖全部逐字稿，使用 -NewRun -PerBatch 1，不带 -From/-To。'
    }

    $total = $items.Count
    $batches = @()
    for ($i = 0; $i -lt $total; $i += $PerBatch) {
        $slice = $items[$i..([Math]::Min($i + $PerBatch - 1, $total - 1))]
        $batches += , @($slice)
    }

    Write-Host "课程    : $Course" -ForegroundColor Gray
    Write-Host "逐字稿  : $total 讲  $txtDir" -ForegroundColor Gray
    Write-Host "分批    : 每 $PerBatch 讲一批，共 $($batches.Count) 批" -ForegroundColor Gray
    Write-Host ""

    $texts = @()
    $k = 0
    foreach ($b in $batches) {
        $k++
        $first = $b[0].No; $last = $b[$b.Count - 1].No
        $range = (Pad2 $first) + '-' + (Pad2 $last)
        $label = if ($first -eq $last) { Pad2 $first } else { $range }
        $nos = ($b | ForEach-Object { Pad2($_.No) }) -join '、'
        $gap = ($last - $first + 1) - $b.Count
        $lines = @()
        $lines += "请逐讲整理老师在录播课上传达的信息。逐字稿是材料，考点文档才是成品。"
        $lines += ""
        $lines += "## 这门课"
        $lines += "课程：$Course"
        $lines += "本批范围：第 $nos 讲（共 $($b.Count) 讲$(if ($gap -gt 0) { "，中间缺 $gap 讲：原因待核" })）"
        $lines += "逐字稿目录：$txtDir"
        $lines += "本批文件："
        foreach ($it in $b) { $lines += "  - $(Join-Path $txtDir $it.Name)  （$($it.KB) KB）" }
        $lines += ""
        $lines += "## 怎么写"
        $lines += "1. 每份逐字稿完整读一遍，读完一讲就保存，不反复把全课逐字稿交给 AI。按本讲内容的小节顺序写，不凭关键词命中就断定是考点。"
        $lines += "2. 收录老师讲的知识点、例题和步骤、易错点、复习建议，以及要考、不考、题型、分值等考试信息。每条写清内容、类别、依据原话和 **【第 N 讲 · mm:ss】**；没有证据的内容不写。"
        $lines += "3. 考试判断分开标记：【老师明确说明】只用于老师明确说过的；【可能考·推测】须写明课堂依据，例如反复强调或重点讲解，不得冒充老师原话；无法确认的标【待核对】。分类标签必须且只能使用这三种，禁止裸【推断】、标签变体或自造标签；【第 NN 讲 · mm:ss】仅作来源定位。课件出现过不等于可能考。"
        $lines += "4. 依据原话从逐字稿逐字摘录，不在引号内纠错。对专有名词的理解可在原话之外说明；公式、数字、常数只取材料里确有的，听不清就待核。"
        $lines += "5. 遇到「这个要考」等指代不清，或转写术语、数字可疑时，才回看对应时间点附近的短视频片段；不能回看或仍不清楚就保留待核，不猜。"
        $lines += "6. 例题保留原题和老师讲出的完整步骤。每讲末尾用一句话概括这讲讲了什么；该讲没有明确考试口径时如实写明。"
        $lines += "7. 以 ## 第 NN 讲 · 标题 开头，小节用 ###，只写 markdown 正文。保存前核对每条引文和时间戳确实在该讲逐字稿中；逐条复核分类标签，分类只允许【老师明确说明】【可能考·推测】【待核对】，来源定位只允许【第 NN 讲 · mm:ss】。"
        $lines += ""
        $lines += "## 写到哪"
        $lines += "写到：$batchDir\$range.md"
        $lines += "这是分批稿，是真源，别删。全部写完后我会用 合并考点.ps1 拼成 $finalMd"
        $lines += ""
        $lines += "（逐字稿可能有识别错字；引文保持原样，纠正意见另写并标待核。）"
        $texts += , @{ Range = $range; Label = $label; Text = ($lines -join "`r`n") }
    }

    if ($NewRun) {
        if (Test-Path -LiteralPath $batchDir) {
            $old = @(Get-ChildItem -LiteralPath $batchDir -File -ErrorAction SilentlyContinue)
            if ($old.Count) { throw "本轮分批目录已有 $($old.Count) 个文件，不能作为全新运行：$batchDir。请指定独立 LP_STUDY_ROOT；同轮续跑不加 -NewRun。" }
        }
        if (Test-Path -LiteralPath $finalMd) { throw "正式考点稿已存在，不能作为全新运行：$finalMd。请指定独立 LP_STUDY_ROOT。" }
    }
    if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Force -Path $batchDir | Out-Null }
    if ($NewRun) {
        $marker = [ordered]@{
            schema = 1
            startedAtUtc = [DateTime]::UtcNow.ToString('o')
            course = $Course
            lectures = @($items | ForEach-Object {
                [ordered]@{ no = $_.No; transcript = $_.Name; sha256 = (Get-FileHash -LiteralPath (Join-Path $txtDir $_.Name) -Algorithm SHA256).Hash }
            })
        }
        $markerPath = Join-Path $batchDir '_本轮.json'
        [System.IO.File]::WriteAllText($markerPath, ($marker | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "全新分析起点已记录：$markerPath" -ForegroundColor Green
    }

    $stamp = Get-Date -Format 'yyyyMMdd'
    $outFile = Join-Path $process "给AI的指令_$stamp.txt"
    $allText = ''
    foreach ($t in $texts) {
        $allText += ('=' * 60) + "`r`n" + "【第 $($t.Label) 讲】" + "`r`n" + ('=' * 60) + "`r`n" + $t.Text + "`r`n`r`n"
    }
    [System.IO.File]::WriteAllText($outFile, $allText, (New-Object System.Text.UTF8Encoding($false)))

    if (-not $NoClip) {
        try { Set-Clipboard -Value $texts[0].Text; Write-Host '第 1 批指令已复制到剪贴板。' -ForegroundColor Green }
        catch { Write-Host '剪贴板不可用，请从下面的文件里复制。' -ForegroundColor Yellow }
    }
    Write-Host "全部 $($texts.Count) 批指令已存：$outFile" -ForegroundColor Green
    Write-Host ''

    if ($texts.Count -gt 1) {
        if ($NoClip) {
            Write-Host "提示：共 $($texts.Count) 批，请 AI 按讲次依次读取指令文件。" -ForegroundColor Yellow
        }
        else {
            Write-Host "提示：共 $($texts.Count) 批，剪贴板里是第 1 批（$($texts[0].Label)）。" -ForegroundColor Yellow
            Write-Host '      AI 写完一批，再从上面那个 txt 里复制下一批；别一次全喂。' -ForegroundColor Yellow
        }
    }
    Write-Host ''
    if ($NoClip) {
        Write-Host '下一步：AI 逐讲读逐字稿并写入 考点分批\，完成后运行 scripts\合并考点.ps1。' -ForegroundColor Gray
    }
    else {
        Write-Host '下一步：把剪贴板内容交给能读文件的 AI，写入 考点分批\。' -ForegroundColor Gray
        Write-Host '     全部写完后回菜单选 7（合并考点）。' -ForegroundColor Gray
    }
    Write-Host ''
    Write-Host '—— 第 1 批指令预览 ——' -ForegroundColor DarkGray
    ($texts[0].Text -split "`r`n" | Select-Object -First 12) | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
    Wait-End
}
catch {
    Write-Host ''
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''
    Wait-End
    exit 1
}
