param([string]$Course)

$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
. (Join-Path $bin 'paths.ps1')

function Get-CleanupTargets([string]$courseDir) {
    $targets = @()
    $workDir = Join-Path $courseDir '过程文件'
    if (Test-Path -LiteralPath $workDir -PathType Container) {
        $targets += [pscustomobject]@{ Path = $workDir; Kind = '本学科的过程文件' }
    }
    return $targets
}

$studyRoot = [IO.Path]::GetFullPath($LP_STUDY_ROOT).TrimEnd('\')
if (-not (Test-Path -LiteralPath $studyRoot -PathType Container)) {
    throw "学习目录不存在：$studyRoot"
}

if ($Course) {
    if ($Course -match '[\\/]' -or $Course -in '.', '..') { throw '课程名只能是单个目录名。' }
    $courseDirs = @(Get-LpCourseDir $Course)
}
else {
    $courseDirs = @(Get-ChildItem -LiteralPath $studyRoot -Directory -Force | Where-Object { $_.Name -notin @('_模型','考完学科') } | ForEach-Object { $_.FullName })
    $finished = Join-Path $studyRoot '考完学科'
    if (Test-Path -LiteralPath $finished) { $courseDirs += @(Get-ChildItem -LiteralPath $finished -Directory -Force | ForEach-Object { $_.FullName }) }
}

$plan = @()
foreach ($dir in $courseDirs) {
    $full = [IO.Path]::GetFullPath($dir)
    if (-not $full.StartsWith($studyRoot + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "路径越界，已停止：$full" }
    if (Test-Path -LiteralPath $full -PathType Container) {
        foreach ($item in (Get-CleanupTargets $full)) {
            $plan += [pscustomobject]@{ Course = (Split-Path $full -Leaf); Path = $item.Path; Kind = $item.Kind; PreserveOld = $item.PreserveOld }
        }
    }
}

if (-not $plan.Count) {
    Write-Host "没有找到可清理的中间文件。学习目录：$studyRoot" -ForegroundColor Yellow
    exit 0
}

Write-Host '本次清理以下过程文件；初始资料、PPT、题目和 AI 生成的正式资料保留：' -ForegroundColor Cyan
$plan | ForEach-Object { Write-Host ("  [{0}] {1}  —  {2}" -f $_.Course, $_.Path, $_.Kind) }
Write-Host '清理后，逐字稿、分讲稿、PDF 排版源和旧版 PDF 无法从正式 PDF 原样恢复；需要重做时请先备份过程文件。' -ForegroundColor Yellow
$answer = Read-Host '确认清理请输入 Y；其他输入均取消'
if ($answer -notin @('Y', 'y')) {
    Write-Host '已取消，未删除任何文件。' -ForegroundColor Yellow
    exit 0
}

foreach ($item in $plan) {
    if ($item.PreserveOld) {
        Get-ChildItem -LiteralPath $item.Path -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne '旧产物' } |
            Remove-Item -Recurse -Force
    }
    else {
        Remove-Item -LiteralPath $item.Path -Recurse -Force
    }
}
Write-Host '过程文件已清理；正式资料和原始视频保留。' -ForegroundColor Green
