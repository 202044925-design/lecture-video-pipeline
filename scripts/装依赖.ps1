# 装依赖.ps1 · 安装/更新 Python 依赖，并检查 ffmpeg 与模型（安装依赖.bat 调用）
. (Join-Path $PSScriptRoot 'paths.ps1')

""
"== 安装依赖 =="
""
try { $py = Get-LpPython } catch { "没找到 Python，请先装 Python 3.10+ 并勾选 Add to PATH"; Read-Host '按回车关闭' | Out-Null; exit 1 }
"Python : $py"
& $py -c "import sys; print('版本   ', sys.version.split()[0])"

""
# 优先按仓库根的 requirements.txt 装，版本由那里统一管；找不到才回退到内置清单
$reqFile = Join-Path (Split-Path -Parent $PSScriptRoot) 'requirements.txt'
if (Test-Path -LiteralPath $reqFile) {
    "开始安装（读 requirements.txt，第一次约 2–5 分钟）"
    & $py -m pip install -U -r $reqFile --disable-pip-version-check
} else {
    "开始安装：faster-whisper / av / numpy / imageio-ffmpeg（第一次约 2–5 分钟）"
    & $py -m pip install -U faster-whisper av numpy imageio-ffmpeg --disable-pip-version-check
}
if ($LASTEXITCODE -ne 0) { ""; "pip 安装失败，把上面的报错发给我。常见原因：网络不通，或 Python 版本太低（要 3.10+）"; Read-Host '按回车关闭' | Out-Null; exit 1 }

""
"检查 ffmpeg ..."
try { "ffmpeg : $(Get-LpFfmpeg)" } catch { "!! 没找到 ffmpeg，转写和下载都会失败：$($_.Exception.Message)" }

""
"检查模型 ..."
if (Test-Path -LiteralPath $LP_MODEL) { "模型   : $LP_MODEL（本地已有）" }
else { "模型   : $LP_MODEL（本地没有，第一次转写会自动下载约 1.5 GB，注意留磁盘空间）" }

""
"依赖就绪。下一步双击「首次配置.bat」，再「开始使用.bat」。"
Read-Host '按回车关闭' | Out-Null
