@echo off
setlocal EnableExtensions
title 4. Backup C: Bare-Metal System Image to Local E: Drive (wbadmin)

set "_SELF=%~f0"
set "_SELF_DIR=%~dp0"
set "_AUTO=0"
if /I "%~1"=="--auto" set "_AUTO=1"
if /I "%~2"=="--auto" set "_AUTO=1"

fltmc >nul 2>&1
if errorlevel 1 (
    if /I "%~1"=="--elevated" (
        echo [ERROR] Administrator privileges are required for wbadmin system image backup.
        pause
        exit /b 1
    )
    echo Requesting Administrator privileges...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:_SELF -ArgumentList '--elevated %*' -Verb RunAs } catch { exit 1 }"
    exit /b %errorlevel%
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:_SELF); $parts = $raw -split '(?m)^::PS_START::\r?$', 2; & ([scriptblock]::Create($parts[1]))"
set "_RC=%errorlevel%"
if "%_AUTO%"=="0" (
    echo.
    echo Press any key to close...
    pause >nul
)
exit /b %_RC%

::PS_START::
$ErrorActionPreference = 'Continue'
$baseDir = $env:_SELF_DIR.TrimEnd('\')
$logDir  = Join-Path $baseDir 'logs'
$isAuto  = ($env:_AUTO -eq '1')

if (-not (Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
}
$stamp   = Get-Date -Format 'yyyyMMdd_HHmmss'
$logFile = Join-Path $logDir "system_image_c_to_e_$stamp.log"

function Write-Log([string]$m) {
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $m"
    Write-Host $line
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
}

$volC = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
$volE = Get-Volume -DriveLetter E -ErrorAction SilentlyContinue
if (-not $volE) {
    Write-Log '[ERROR] Target drive E: is not mounted or available.'
    exit 1
}

$cUsedGB = [math]::Round(($volC.Size - $volC.SizeRemaining) / 1GB, 1)
$eFreeGB = [math]::Round($volE.SizeRemaining / 1GB, 1)
$hasExisting = Test-Path -LiteralPath 'E:\WindowsImageBackup'

Write-Log '============================================================'
Write-Log '  Windows Native Bare-Metal System Image (C: -> E:)'
Write-Log "  C: Used Space : $cUsedGB GB"
Write-Log "  E: Free Space : $eFreeGB GB"
Write-Log "  Target Folder : E:\WindowsImageBackup (Incremental after 1st run)"
Write-Log '============================================================'

if (-not $hasExisting -and $eFreeGB -lt ($cUsedGB + 30)) {
    Write-Log "[ERROR] Not enough free space on E: ($eFreeGB GB free, need ~$([math]::Round($cUsedGB + 30, 0)) GB for first image)."
    exit 1
}

if (-not $isAuto) {
    Write-Host ''
    if ($hasExisting) {
        Write-Host 'An existing image was found on E:. Windows will perform a block-level INCREMENTAL update.'
    } else {
        Write-Host "First full image will use approx. $cUsedGB GB on E: (E: has $eFreeGB GB free)."
        Write-Host 'This uses native Windows wbadmin (zero background services, restorable directly from WinRE).'
    }
    $ans = Read-Host 'Start C: bare-metal system image backup to E: now? [Y/n]'
    if ($ans -match '^(n|no)$') {
        Write-Log '[CANCEL] Cancelled by user.'
        exit 0
    }
}

Write-Log 'Starting wbadmin backup (this may take 15-40 minutes on first run; subsequent runs are much faster)...'
& wbadmin.exe start backup -backupTarget:E: -include:C: -allCritical -vssFull -quiet 2>&1 | Tee-Object -FilePath $logFile -Append
$rc = $LASTEXITCODE

if ($rc -eq 0) {
    Write-Log '[OK] System image backup to E: completed successfully!'
    Write-Log '--- Available Recovery Versions on E: ---'
    & wbadmin.exe get versions -backupTarget:E: 2>&1 | Tee-Object -FilePath $logFile -Append
} else {
    Write-Log "[ERROR] wbadmin failed with exit code $rc. Review log: $logFile"
    exit $rc
}

# Rotate old image logs (keep latest 12)
$oldLogs = @(Get-ChildItem -LiteralPath $logDir -Filter 'system_image_c_to_e_*.log' -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip 12)
foreach ($ol in $oldLogs) { Remove-Item -LiteralPath $ol.FullName -Force -ErrorAction SilentlyContinue }
exit 0
