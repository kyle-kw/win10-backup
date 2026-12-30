@echo off
setlocal EnableExtensions
title 3. Restic Cloud Backup Manager & Restore Tool

set "_SELF=%~f0"
set "_SELF_DIR=%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:_SELF); $parts = $raw -split '(?m)^::PS_START::\r?$', 2; & ([scriptblock]::Create($parts[1]))"
exit /b %errorlevel%

::PS_START::
$baseDir = $env:_SELF_DIR.TrimEnd('\')
. (Join-Path $baseDir 'backup_config.ps1')

try {
    Initialize-BackupEnv
} catch {
    Write-Host "[ERROR] $($_.Exception.Message)"
    Read-Host 'Press ENTER to exit'
    exit 1
}

$common = Get-ResticCommonArgs

while ($true) {
    Write-Host ''
    Write-Host '============================================================'
    Write-Host '  Restic + Google Drive Backup Manager'
    Write-Host "  Repo: $($Script:ResticRepo)"
    Write-Host '============================================================'
    Write-Host '  [1] List all snapshots'
    Write-Host '  [2] Search files in backups (restic find)'
    Write-Host '  [3] Restore a file/folder safely to D:\Restores'
    Write-Host '  [4] Show repo stats & Google Drive 5TB quota'
    Write-Host '  [5] Integrity check (read 5% random data blocks)'
    Write-Host '  [6] Run forget + prune now'
    Write-Host '  [7] Unlock stale locks (if a backup was interrupted)'
    Write-Host '  [0] Exit'
    Write-Host '------------------------------------------------------------'
    $choice = Read-Host 'Select option'

    switch ($choice.Trim()) {
        '1' {
            & $Script:ResticExe @common snapshots
        }
        '2' {
            $kw = Read-Host 'Enter filename or wildcard (e.g. *notes* or *.pdf)'
            if (-not [string]::IsNullOrWhiteSpace($kw)) {
                & $Script:ResticExe @common find -i $kw
            }
        }
        '3' {
            & $Script:ResticExe @common snapshots --latest 10
            $snap = Read-Host 'Snapshot ID (press ENTER for latest)'
            if ([string]::IsNullOrWhiteSpace($snap)) { $snap = 'latest' }
            $inc = Read-Host 'Path/pattern to restore (e.g. /D/notes or /C/Users/kw/Desktop, ENTER = ALL)'
            $dest = "D:\Restores\restore_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            Write-Host "Restoring to: $dest ..."
            if ([string]::IsNullOrWhiteSpace($inc)) {
                & $Script:ResticExe @common restore $snap --target $dest
            } else {
                & $Script:ResticExe @common restore $snap --target $dest --include $inc
            }
            Write-Host "Restore finished -> $dest"
        }
        '4' {
            Write-Host '--- Google Drive Quota ---'
            & $Script:RcloneExe about ($Script:RcloneRemoteName + ':') --config $Script:RcloneConfig
            Write-Host '--- Restic Repo Stats (raw-data) ---'
            & $Script:ResticExe @common stats --mode raw-data
        }
        '5' {
            & $Script:ResticExe @common check --read-data-subset=5%
        }
        '6' {
            & $Script:ResticExe @common forget --tag win10-core --group-by host,tags --keep-daily $Script:KeepDaily --keep-weekly $Script:KeepWeekly --keep-monthly $Script:KeepMonthly --prune
        }
        '7' {
            & $Script:ResticExe @common unlock
        }
        '0' {
            exit 0
        }
        default {
            Write-Host 'Invalid choice.'
        }
    }
}
