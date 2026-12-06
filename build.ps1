# build.ps1 · 打发布包（开发用，不随包分发）
#
# 用法：
#   pwsh -File build.ps1              # 扫描 + 打包到 dist\
#   pwsh -File build.ps1 -SkipScan    # 只打包不扫描（不推荐）
#   pwsh -File build.ps1 -DenyWords 你的课程名,某个老师名   # 追加自定义敏感词
#
# 行为：
#   1) 按白名单从仓库根挑文件（不依赖任何本机绝对路径，全部基于 $PSScriptRoot）
#   2) 对每个待打包的文本文件做敏感信息扫描，命中即失败并打印「文件:行号」
#   3) 通过后打成 dist\录播课流水线-v<版本>.zip，zip 内根目录名固定为「录播课流水线」

[CmdletBinding()]
param(
    [string]$OutDir = '',
    [string[]]$DenyWords = @(),
    [switch]$SkipScan
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$name = '录播课流水线'

function Write-Step($t) { Write-Host ''; Write-Host "== $t ==" -ForegroundColor Cyan }

# ---------- 白名单 ----------
$rootFiles = @(
    '开始使用.bat'
    '一键.bat'
    '进度.bat'
    '首次配置.bat'
    '安装依赖.bat'
    '说明.txt'
    'README.md'
    'LICENSE'
    'SKILL.md'
    'VERSION'
    'requirements.txt'
)

$dirs = @('scripts', 'references')

$version = '0.0.0'
$verPath = Join-Path $repo 'VERSION'
if (Test-Path -LiteralPath $verPath) { $version = (Get-Content -LiteralPath $verPath -Raw).Trim() }

# ---------- 版本一致性（只警告，不阻断） ----------
$short = ($version -split '\.')[0..1] -join '.'
$batPath = Join-Path $repo '开始使用.bat'
if ((Test-Path -LiteralPath $batPath) -and $short) {
    $batText = [Text.Encoding]::GetEncoding(936).GetString([IO.File]::ReadAllBytes($batPath))
    if ($batText -notmatch [regex]::Escape("v$short")) {
        Write-Host ''
        Write-Host ("  [提醒] VERSION 是 {0}，但「开始使用.bat」标题里找不到 v{1}，两处版本号对不上。" -f $version, $short) -ForegroundColor Yellow
        Write-Host '         改完再发包，否则拿到包的人看菜单会以为是旧版。' -ForegroundColor Yellow
    }
}

if (-not $OutDir) { $OutDir = Join-Path $repo 'dist' }

# ---------- 收集文件 ----------
Write-Step '收集待打包文件'
$items = @()
foreach ($f in $rootFiles) {
    $p = Join-Path $repo $f
    if (-not (Test-Path -LiteralPath $p)) { throw "白名单里的文件不存在：$f" }
    $items += [pscustomobject]@{ Abs = $p; Rel = $f }
}
foreach ($d in $dirs) {
    $dp = Join-Path $repo $d
    if (-not (Test-Path -LiteralPath $dp)) { throw "目录不存在：$d" }
    Get-ChildItem -LiteralPath $dp -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($repo.Length).TrimStart('\', '/')
        if ($rel -match '__pycache__|\.pyc$') { return }
        $items += [pscustomobject]@{ Abs = $_.FullName; Rel = $rel }
    }
}
$items = @($items | Sort-Object Rel)
Write-Host ("  {0} 个文件" -f $items.Count)

# ---------- 敏感扫描 ----------
function Read-TextSmart([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    try {
        $u = New-Object System.Text.UTF8Encoding($false, $true)
        return $u.GetString($bytes)
    } catch {
        return [Text.Encoding]::GetEncoding(936).GetString($bytes)
    }
}

if (-not $SkipScan) {
    Write-Step '敏感信息扫描'

    # 每条规则：名字 + 正则。正则刻意区分「目录路径」与「正则字面量里的 \s」，
    # 所以要求盘符后面至少出现两段（两个反斜杠），避免把 '#EXTINF:\s*' 当成路径。
    $rules = @(
        @{ N = '个人用户目录';        R = 'C:\\Users\\(?!Public)' },
        @{ N = '绝对目录路径';        R = '\b[A-Za-z]:\\[^\s"''`<>|]*\\' },
        @{ N = '绝对文件路径';        R = '\b[A-Za-z]:\\[A-Za-z0-9_\-]+\.(exe|dll|txt|csv|mp4|mkv|json|ps1|py|bat)\b' },
        @{ N = 'macOS 用户目录';      R = '/Users/' },
        @{ N = '学校/教育域名';       R = 'https?://[^\s"''`)]*\.(edu\.cn|edu\.com|ac\.cn)' },
        @{ N = '疑似真实 courseId';   R = 'courseId["'']?\s*[=:]\s*["'']?[A-Za-z0-9]{8,}' },
        @{ N = '疑似真实 Cookie';     R = 'Cookie:\s*[^"''\s]{20,}' },
        @{ N = '疑似真实 token';      R = '(token|secret|password|sign)\s*[=:]\s*[A-Za-z0-9]{16,}' }
        @{ N = '疑似学校实名';        R = '[\u4e00-\u9fa5]{3,}(大学|学院)' }
    )

    $hits = @()
    foreach ($it in $items) {
        # 只扫文本类文件
        if ($it.Abs -notmatch '\.(ps1|py|js|bat|cmd|txt|md|json|ya?ml|ini|cfg|txt)$') { continue }
        $text = Read-TextSmart $it.Abs
        $lines = $text -split "`r?`n"
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]
            if (-not $line) { continue }
            foreach ($r in $rules) {
                if ($line -match $r.R) {
                    # 允许「示例占位」：Cookie 后面是中文/省略号/尖括号的情况
                    if ($r.N -eq '疑似真实 Cookie' -and $line -match '你的cookie|…|<[^>]*>|xxx|\*\*\*') { continue }
                    if ($r.N -eq '疑似学校实名' -and $line -match '某|XX|xx|示例|<[^>]*>') { continue }
                    $hits += [pscustomobject]@{ File = $it.Rel; Line = $i + 1; Rule = $r.N; Text = $line.Trim() }
                }
            }
            foreach ($w in $DenyWords) {
                if ($w -and $line.Contains($w)) {
                    $hits += [pscustomobject]@{ File = $it.Rel; Line = $i + 1; Rule = "自定义敏感词「$w」"; Text = $line.Trim() }
                }
            }
        }
    }

    if ($hits.Count) {
        Write-Host ''
        Write-Host ("  命中 {0} 处，已中止打包：" -f $hits.Count) -ForegroundColor Red
        foreach ($h in $hits) {
            Write-Host ("    {0}:{1}  [{2}]" -f $h.File, $h.Line, $h.Rule) -ForegroundColor Red
            $t = $h.Text
            if ($t.Length -gt 100) { $t = $t.Substring(0, 100) + '…' }
            Write-Host ("      {0}" -f $t) -ForegroundColor DarkGray
        }
        Write-Host ''
        Write-Host '  处理完再打一次。如果是文档里的正常示例，请改写措辞（用 <占位> 而不是真实值）。' -ForegroundColor Yellow
        exit 1
    }
    Write-Host '  未命中，可以打包。' -ForegroundColor Green
}

# ---------- 组装 ----------
Write-Step '组装'
$stamp = Join-Path $env:TEMP ('lp_build_' + (Get-Date -Format 'HHmmss') + '_' + (Get-Random -Maximum 9999))
$stage = Join-Path $stamp $name
New-Item -ItemType Directory -Path $stage -Force | Out-Null
try {
    foreach ($it in $items) {
        $dest = Join-Path $stage $it.Rel
        $destDir = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        Copy-Item -LiteralPath $it.Abs -Destination $dest -Force
    }

    if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $zip = Join-Path $OutDir ("{0}-v{1}.zip" -f $name, $version)
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }

    Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal

    $sizeKB = [math]::Round((Get-Item -LiteralPath $zip).Length / 1KB, 1)
    Write-Host ("  {0}" -f $zip) -ForegroundColor Green
    Write-Host ("  {0:N1} KB / {1} 个文件" -f $sizeKB, $items.Count)
}
finally {
    if (Test-Path -LiteralPath $stamp) { Remove-Item -LiteralPath $stamp -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host ''
Write-Host '打包完成。解压后双击「开始使用.bat」即可。' -ForegroundColor Cyan