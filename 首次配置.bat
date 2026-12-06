@echo off
chcp 936 >nul
setlocal
set "ROOT=%~dp0"
set "PS=pwsh"
where pwsh >nul 2>nul || set "PS=powershell"
%PS% -NoProfile -ExecutionPolicy Bypass -File "%ROOT%scripts\–¥≈‰÷√.ps1"
