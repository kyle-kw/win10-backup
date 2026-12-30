@echo off
setlocal EnableExtensions
title 2. Run Restic + Rclone Google Drive Backup (VSS)

set "_SELF=%~f0"
set "_SELF_DIR=%~dp0"
set "_PS_ARGS="

if /I "%~1"=="--dry-run" set "_PS_ARGS=-DryRun"
if /I "%~1"=="--prune" set "_PS_ARGS=-ForcePrune"

fltmc >nul 2>&1
if errorlevel 1 (
    if /I "%~1"=="--elevated" (
        echo [ERROR] Administrator privileges are required for Windows VSS hot snapshots.
        pause
        exit /b 1
    )
    echo Requesting Administrator privileges for Windows VSS live snapshot...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:_SELF -ArgumentList '--elevated %*' -Verb RunAs } catch { exit 1 }"
    exit /b %errorlevel%
)

if /I "%~2"=="--dry-run" set "_PS_ARGS=-DryRun"
if /I "%~2"=="--prune" set "_PS_ARGS=-ForcePrune"

powershell -NoProfile -ExecutionPolicy Bypass -File "%_SELF_DIR%2_run_cloud_backup.ps1" %_PS_ARGS%
set "_RC=%errorlevel%"
echo.
echo Press any key to close...
pause >nul
exit /b %_RC%
