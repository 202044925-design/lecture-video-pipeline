# 写配置.ps1 · 交互式生成 config.json（首次配置.bat 调用）
$root = Split-Path $PSScriptRoot -Parent
""
"== 首次配置 =="
"直接回车就用默认值，默认值在你自己用户目录下。"
""
$v = Read-Host "视频存到哪个文件夹（默认 $env:USERPROFILE\录播课程）"
if (-not $v) { $v = Join-Path $env:USERPROFILE '录播课程' }
$v = $v.Trim('"').TrimEnd('\')

$s = Read-Host "逐字稿 / 考点存到哪个文件夹（默认 $env:USERPROFILE\学习）"
if (-not $s) { $s = Join-Path $env:USERPROFILE '学习' }
$s = $s.Trim('"').TrimEnd('\')

$m = Read-Host "清单 CSV 放哪（默认就用本工具里的 清单 文件夹，直接回车）"
if (-not $m) { $m = Join-Path $root '清单' }
$m = $m.Trim('"').TrimEnd('\')

""
"转写精度（影响准确率和耗时）："
"  1  中（默认，推荐）  medium 模型，首次自动下载约 1.5 GB"
"  2  高              large-v3 模型，慢 5-10 倍（medium 约 9 倍速，large-v3 约 1-2 倍速），专有名词更准，首次约 3 GB"
$prec = Read-Host "选 1 或 2（直接回车 = 1）"
$model = if ($prec -eq '2') { 'large-v3' } else { 'medium' }

foreach ($p in @($v, $s, $m)) { if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null } }

$cfg = [ordered]@{
    videoRoot   = $v
    studyRoot   = $s
    manifestDir = $m
    model       = $model
}
$cfg | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'config.json') -Encoding UTF8

""
"已保存：$root\config.json"
"  视频    $v"
"  学习    $s"
"  清单    $m"
"  精度    $model"
""
"以后想改，再双击一次 首次配置.bat，或直接编辑 config.json。"
Read-Host '按回车关闭' | Out-Null
