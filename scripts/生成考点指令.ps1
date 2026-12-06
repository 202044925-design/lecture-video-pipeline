# 生成考点指令.ps1 · 把逐字稿变成一段可以直接粘给 AI 的「写考点」指令
# 用法：生成考点指令.ps1 -Course <课程名> [-PerBatch 6] [-From 1] [-To 12]
# 作用：扫这门课的逐字稿 → 按 6 讲一批切好 → 拼出带路径、带要求、带产出位置的指令
#       整段复制到剪贴板；同时存一份到 _中间文件\给AI的指令_<日期>.txt
# 本脚本不写任何考点内容，只准备"话术"，写由 AI 完成。

param(
    [Parameter(Mandatory = $true)][string]$Course,
    [int]$PerBatch = 6,
    [int]$From = 0,
    [int]$To = 0,
    [switch]$NoClip,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
. (Join-Path $bin 'paths.ps1')

$courseDir = Join-Path $LP_STUDY_ROOT $Course
# 逐字稿位置有两种历史形态：_中间文件\逐字稿（新）和 逐字稿（早期直接放课程根）
$txtDir = @(
    (Join-Path $courseDir '_中间文件\逐字稿'),
    (Join-Path $courseDir '逐字稿')
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $txtDir) { $txtDir = Join-Path $courseDir '_中间文件\逐字稿' }
$batchDir = Join-Path $courseDir '_中间文件\考点分批'
$finalMd = Join-Path $courseDir ('考点\' + $Course + '_考点.md')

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
        $range = Pad2($first) + '-' + Pad2($last)
        $nos = ($b | ForEach-Object { Pad2($_.No) }) -join '、'
        $gap = ($last - $first + 1) - $b.Count
        $lines = @()
        $lines += "我要整理一门课的考点，素材是课堂录播的逐字稿，不是 PPT。"
        $lines += ""
        $lines += "## 这门课"
        $lines += "课程：$Course"
        $lines += "本批范围：第 $nos 讲（共 $($b.Count) 讲$(if ($gap -gt 0) { "，中间缺 $gap 讲：没录上或没有音轨" }))"
        $lines += "逐字稿目录：$txtDir"
        $lines += "本批文件："
        foreach ($it in $b) { $lines += "  - $($it.Name)  （$($it.KB) KB）" }
        $lines += ""
        $lines += "## 怎么写"
        $lines += "1. 按这门课本身的章节顺序整理，不要按讲次平铺；讲次只是位置坐标。"
        $lines += "2. 每一条后面标位置，形如 **【第 7 讲 · 52:31】**，我要能回去翻。"
        $lines += "3. 老师说「这个是重点 / 这个要考 / 注意这里 / 再讲一遍」的，单独用 ==高亮== 标出来。"
        $lines += "4. 例题留原题和完整步骤，不要只留答案。"
        $lines += "5. 公式、数字、常数只写逐字稿里真出现的；听不清的写「待核对：原话……」，不要自己补。"
        $lines += "6. 每讲最后加一句：这讲讲的是什么。"
        $lines += "7. 只输出 markdown 正文，不要客套话，不要总结自己做了什么。"
        $lines += ""
        $lines += "## 写到哪"
        $lines += "写到：$batchDir\$range.md"
        $lines += "这是分批稿，是真源，别删。全部写完后我会用 合并考点.ps1 拼成 $finalMd"
        $lines += ""
        $lines += "（逐字稿里可能有识别错字，专业名词按上下文纠正，但不要改写老师的话的意思。）"
        $texts += , @{ Range = $range; Text = ($lines -join "`r`n") }
    }

    if (-not (Test-Path -LiteralPath $batchDir)) { New-Item -ItemType Directory -Force -Path $batchDir | Out-Null }

    $stamp = Get-Date -Format 'yyyyMMdd'
    $outFile = Join-Path $courseDir "_中间文件\给AI的指令_$stamp.txt"
    $allText = ''
    foreach ($t in $texts) {
        $allText += ('=' * 60) + "`r`n" + "【第 $($t.Range) 讲】" + "`r`n" + ('=' * 60) + "`r`n" + $t.Text + "`r`n`r`n"
    }
    [System.IO.File]::WriteAllText($outFile, $allText, (New-Object System.Text.UTF8Encoding($false)))

    if (-not $NoClip) {
        try { Set-Clipboard -Value $texts[0].Text; Write-Host '第 1 批指令已复制到剪贴板。' -ForegroundColor Green }
        catch { Write-Host '剪贴板不可用，请从下面的文件里复制。' -ForegroundColor Yellow }
    }
    Write-Host "全部 $($texts.Count) 批指令已存：$outFile" -ForegroundColor Green
    Write-Host ''

    if ($texts.Count -gt 1) {
        Write-Host "提示：共 $($texts.Count) 批，剪贴板里是第 1 批（$($texts[0].Range)）。" -ForegroundColor Yellow
        Write-Host '      AI 写完一批，再从上面那个 txt 里复制下一批；别一次全喂。' -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host '下一步：把剪贴板内容粘给能读文件的 AI，让它按指令写到 考点分批\' -ForegroundColor Gray
    Write-Host '     全部写完后回菜单选 7（合并考点）。' -ForegroundColor Gray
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
