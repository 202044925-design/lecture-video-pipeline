# 自检.ps1 · 只验证依赖是否就绪，不读写任何课程数据
param([switch]$NoPause)
. (Join-Path $PSScriptRoot 'paths.ps1')

function Chk($label, $path) { "{0,-10} {1}  {2}" -f $label, $path, $(if (Test-Path -LiteralPath $path) { 'OK' } else { '还没有（首次运行会自动创建）' }) }

"== 录播流水线自检 =="
"视频位置   <学习根>\<学科>\原始数据\视频"
Chk '学习根'   $LP_STUDY_ROOT
Chk '清单目录' $LP_MANIFEST_DIR
if (-not (Test-Path -LiteralPath $LP_MANIFEST_DIR)) { "           （可选：没有清单也能按视频文件名推讲次；需要时把 CSV 放这里，或设 LP_MANIFEST_DIR）" }
if (Test-Path -LiteralPath $LP_MODEL) { "模型       $LP_MODEL  OK" }
else {
    $sz = switch -Regex ("$LP_MODEL") { 'large' { '约 3 GB' } 'medium' { '约 1.5 GB' } 'small' { '约 500 MB' } default { '' } }
    "模型       $LP_MODEL（本地没有，首次转写会自动下载$(if($sz){"，$sz"}else{''})）"
}

$py = $null; $ff = $null
try { $py = Get-LpPython; "python     $py  OK" } catch { "python     缺失（设 LP_PYTHON）" }
try { $ff = Get-LpFfmpeg; "ffmpeg     $ff  OK" } catch { "ffmpeg     缺失（设 LP_FFMPEG）" }

if ($py) {
    $null = & $py -c "import faster_whisper, av, numpy" 2>&1
    "依赖库     " + $(if ($LASTEXITCODE -eq 0) { 'faster_whisper / av / numpy 就绪' } else { '缺库：python -m pip install -U faster-whisper av numpy' })
}
"== 自检结束 =="
if (-not $NoPause) { Read-Host '按回车关闭' | Out-Null }

