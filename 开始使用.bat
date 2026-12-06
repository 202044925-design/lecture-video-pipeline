@echo off
chcp 936 >nul
setlocal EnableExtensions EnableDelayedExpansion
set "ROOT=%~dp0"
set "PS=pwsh"
where pwsh >nul 2>nul || set "PS=powershell"

:menu
cls
echo.
echo   ==========================================
echo       录播课流水线   v2.6
echo   ==========================================
echo.
if exist "%ROOT%config.json" (echo   保存目录：已配置) else (echo   保存目录：未配置，先选 2)
echo.
echo   1  环境自检
echo   2  首次配置 / 改保存目录
echo   3  安装 ^& 更新依赖
echo   4  抓地址（怎么做）
echo   5  下载 + 转写
echo   6  写考点（生成给 AI 的指令）
echo   7  合并考点
echo   8  看进度
echo   9  换个学校/网站能不能用（探路）
echo   0  退出
echo.
set "pick="
set /p pick=  输入编号后回车：
if not defined pick exit /b 0

if "%pick%"=="1" (
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\自检.ps1"
    pause
    goto menu
)
if "%pick%"=="2" (
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\写配置.ps1"
    goto menu
)
if "%pick%"=="3" (
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\装依赖.ps1"
    goto menu
)
if "%pick%"=="4" (
    cls
    echo.
    echo   抓地址步骤（本工具不绑定具体学校）：
    echo     1. 你自己用浏览器打开学校录播门户，登录，进到某门课
    echo     2. 点页面上的「录播视频」标签，等视频列表真的出来
    echo     3. 按 F12 打开控制台 Console，把已复制的代码粘进去（Ctrl+V），回车
    echo     4. 它会自动下载一个 CSV；回到菜单选 5，把 CSV 拖进来
    echo.
    %PS% -NoProfile -Command "Get-Content -LiteralPath '%ROOT%scripts\抓地址.js' -Raw -Encoding UTF8 | Set-Clipboard"
    echo     代码已复制到剪贴板。做完上面四步，回菜单选 5。
    pause
    goto menu
)
if "%pick%"=="5" (
    echo.
    echo   把清单 CSV 拖进这个窗口再回车；直接回车 = 自动找最新的清单
    set /p csv=  CSV：
    set "csv=!csv:"=!"
    if "!csv!"=="" (
        %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\一键.ps1" -UseLatest
    ) else (
        %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\一键.ps1" -Csv "!csv!"
    )
    pause
    goto menu
)
if "%pick%"=="6" (
    echo.
    echo   生成「写考点」的指令：它会扫这门课的逐字稿，按 6 讲一批拼好话术
    echo   指令会复制到剪贴板，粘给能读文件的 AI 即可；AI 不替你写，只是省你打字。
    echo.
    set /p course=  课程名（例：大学物理）：
    if not defined course goto menu
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\生成考点指令.ps1" -Course "!course!"
    pause
    goto menu
)
if "%pick%"=="7" (
    echo.
    echo   把 考点分批\ 里 AI 写好的稿子拼成一份完整考点文档
    echo.
    set /p course=  课程名（例：大学物理）：
    if not defined course goto menu
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\合并考点.ps1" -Course "!course!"
    pause
    goto menu
)
if "%pick%"=="8" (
    echo.
    set /p course=  课程名（例：大学物理）：
    if not defined course goto menu
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\progress.ps1" -Course "!course!" -Once
    pause
    goto menu
)
if "%pick%"=="9" (
    cls
    echo.
    echo   探路：判断这套工具能不能用在你那个录播站。
    echo     1. 浏览器打开你的录播站，进某门课，停在「视频列表页」或「任意一讲的播放页」
    echo     2. 按 F12 打开 Console
    echo     3. 把下面已复制的代码粘进去（Ctrl+V），回车
    echo     4. 看最后的「结论」；报告已自动复制到剪贴板，可直接发人
    echo.
    echo   报告说「尚无证据」时：点开一讲播放 5 秒，再粘一次。
    echo.
    %PS% -NoProfile -Command "Get-Content -LiteralPath '%ROOT%scripts\探路.js' -Raw -Encoding UTF8 | Set-Clipboard"
    echo     探路代码已复制到剪贴板。
    pause
    goto menu
)
if "%pick%"=="0" exit /b 0
goto menu
