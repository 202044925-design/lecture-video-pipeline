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
echo       ¼������ˮ��   v2.18.12
echo   ==========================================
echo.
if exist "%ROOT%config.json" (echo   ����Ŀ¼��������) else (echo   ����Ŀ¼��δ���ã���ѡ 2)
echo.
echo   1  �����Լ�
echo   2  �״����� / �ı���Ŀ¼
echo   3  ��װ ^& ��������
echo   4  ץ��ַ����ô����
echo   5  ���� + תд
echo   6  д���㣨���ɸ� AI ��ָ�
echo   7  �ϲ�����
echo   8  ������
echo   9  ����ѧУ/��վ�ܲ����ã�̽·��
echo   0  �˳�
echo.
set "pick="
set /p pick=  �����ź�س���?
if not defined pick exit /b 0

if "%pick%"=="1" (
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\�Լ�.ps1"
    pause
    goto menu
)
if "%pick%"=="2" (
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\д����.ps1"
    goto menu
)
if "%pick%"=="3" (
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\װ����.ps1"
    goto menu
)
if "%pick%"=="4" (
    cls
    echo.
    echo   ץ��ַ���裨�����߲��󶨾���ѧУ����
    echo     1. ���Լ����������ѧУ¼���Ż�����¼������ĳ�ſ�?
    echo     2. ��ҳ���ϵġ�¼����Ƶ����ǩ������Ƶ�б���ĳ���?
    echo     3. �� F12 �򿪿���̨ Console�����Ѹ��ƵĴ���ճ��ȥ��Ctrl+V�����س�
    echo     4. �����Զ�����һ�� CSV���ص��˵�ѡ 5���� CSV �Ͻ���
    echo.
    %PS% -NoProfile -Command "Get-Content -LiteralPath '%ROOT%scripts\ץ��ַ.js' -Raw -Encoding UTF8 | Set-Clipboard"
    echo     �����Ѹ��Ƶ������塣���������Ĳ����ز˵�ѡ 5��
    pause
    goto menu
)
if "%pick%"=="5" (
    echo.
    echo   ���嵥 CSV �Ͻ���������ٻس���ֱ�ӻس�?= �Զ������µ��嵥
    set /p csv=  CSV��
    set "csv=!csv:"=!"
    set /p course=  ���ؿγ����������
    if not defined course goto menu
    if "!csv!"=="" (
        %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\һ��.ps1" -UseLatest -Course "!course!"
    ) else (
        %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\һ��.ps1" -Csv "!csv!" -Course "!course!"
    )
    pause
    goto menu
)
if "%pick%"=="6" (
    echo.
    echo   ���ɡ�д���㡹��ָ�����ɨ���ſε����ָ壬�� 1 ��һ��ƴ�û���
    echo   �������� skill ʱ AI ���Լ����岢д�����壻�����ò˵�ʱ�ɰ�ָ��� AI��
    echo.
    set /p course=  �γ�����������ѧ��������
    if not defined course goto menu
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\���ɿ���ָ��.ps1" -Course "!course!"
    pause
    goto menu
)
if "%pick%"=="7" (
    echo.
    echo   �� �������\ �� AI д�õĸ���ƴ��һ�����������ĵ�
    echo.
    set /p course=  �γ�����������ѧ��������
    if not defined course goto menu
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\�ϲ�����.ps1" -Course "!course!"
    pause
    goto menu
)
if "%pick%"=="8" (
    echo.
    set /p course=  �γ�����������ѧ��������
    if not defined course goto menu
    %PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\progress.ps1" -Course "!course!" -Once
    pause
    goto menu
)
if "%pick%"=="9" (
    cls
    echo.
    echo   ̽·���ж����׹����ܲ����������Ǹ�¼��վ��
    echo     1. ����������¼��վ����ĳ�ſΣ�ͣ�ڡ���Ƶ�б�ҳ��������һ���Ĳ���ҳ��
    echo     2. �� F12 �� Console
    echo     3. �������Ѹ��ƵĴ���ճ��ȥ��Ctrl+V�����س�
    echo     4. �����ġ����ۡ����������Զ����Ƶ������壬��ֱ�ӷ���
    echo.
    echo   ����˵������֤�ݡ�ʱ���㿪һ������ 5 �룬��ճһ�Ρ�
    echo.
    %PS% -NoProfile -Command "Get-Content -LiteralPath '%ROOT%scripts\̽·.js' -Raw -Encoding UTF8 | Set-Clipboard"
    echo     ̽·�����Ѹ��Ƶ������塣
    pause
    goto menu
)
if "%pick%"=="0" exit /b 0
goto menu
