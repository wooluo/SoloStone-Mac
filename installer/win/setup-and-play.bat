@echo off
chcp 65001 >nul
setlocal
set "SCRIPT_DIR=%~dp0"
if exist "%SCRIPT_DIR%setup-and-play.ps1" (
    set "PS_SCRIPT=%SCRIPT_DIR%setup-and-play.ps1"
) else (
    set "PS_SCRIPT=%SCRIPT_DIR%installer\win\setup-and-play.ps1"
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %*
if errorlevel 1 (
    echo.
    echo 构建过程中出现错误，请查看上方提示。
)
pause
