@echo off
chcp 936 >nul
cd /d "%~dp0"
title 录播课流水线 - 进度
set "PS=pwsh"
where pwsh >nul 2>nul || set "PS=powershell"
%PS% -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\progress.ps1" %*
