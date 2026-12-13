param([string]$Course)

$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
. (Join-Path $bin 'paths.ps1')

function Get-CleanupTargets([string]$courseDir) {
    $targets = @()
    $workDir = Join-Path $courseDir '_中间文件'
    if (Test-Path -LiteralPath $workDir -PathType Container) {
        $targets += [pscustomobject]@{ Path = $workDir; Kind = '课程转写与考点处理中间文件' }
    }
    $pack = Join-Path $courseDir '考试包'
    foreach ($name in @('md源文件', '_内部')) {
        $path = Join-Path $pack $name
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { continue }
        if ($name -eq '_内部') {
            $children = @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -ne '旧产物' })
            if ($children.Count) {
                $targets += [pscustomobject]@{ Path = $path; Kind = '考试包生成记录与缓存（保留旧产物归档）'; PreserveOld = $true }
            }
        }
        else {
            $targets += [pscustomobject]@{ Path = $path; Kind = '考试包排版源文件' }
        }
    }
    return $targets
}

$studyRoot = [IO.Path]::GetFullPath($LP_STUDY_ROOT).TrimEnd('\')
if (-not (Test-Path -LiteralPath $studyRoot -PathType Container)) {
    throw "学习目录不存在：$studyRoot"
}

if ($Course) {
    if ($Course -match '[\\/]' -or $Course -in '.', '..') { throw '课程名只能是单个目录名。' }
    $courseDirs = @(Join-Path $studyRoot $Course)
}
else {
    $courseDirs = @(Get-ChildItem -LiteralPath $studyRoot -Directory -Force | ForEach-Object { $_.FullName })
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

Write-Host '本次只会处理以下中间文件；视频、考点稿、PDF、红蓝手册、图片、清单和旧产物归档都会保留：' -ForegroundColor Cyan
$plan | ForEach-Object { Write-Host ("  [{0}] {1}  —  {2}" -f $_.Course, $_.Path, $_.Kind) }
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
Write-Host '处理中间文件已清理；最终考点稿、PDF 和原始视频保留。' -ForegroundColor Green
