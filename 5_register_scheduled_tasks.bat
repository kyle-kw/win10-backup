@echo off
setlocal EnableExtensions
title 5. Register / Remove Automated Backup Scheduled Tasks

set "_SELF=%~f0"
set "_SELF_DIR=%~dp0"

fltmc >nul 2>&1
if errorlevel 1 (
    if /I "%~1"=="--elevated" (
        echo [ERROR] Administrator privileges are required to manage Scheduled Tasks.
        pause
        exit /b 1
    )
    echo Requesting Administrator privileges...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:_SELF -ArgumentList '--elevated' -Verb RunAs } catch { exit 1 }"
    exit /b %errorlevel%
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:_SELF); $parts = $raw -split '(?m)^::PS_START::\r?$', 2; & ([scriptblock]::Create($parts[1]))"
echo.
echo Press any key to close...
pause >nul
exit /b %errorlevel%

::PS_START::
$ErrorActionPreference = 'Stop'
$baseDir   = $env:_SELF_DIR.TrimEnd('\')
$cloudPs1  = Join-Path $baseDir '2_run_cloud_backup.ps1'
$imgBat    = Join-Path $baseDir '4_backup_c_system_image_to_e.bat'
$taskCloud = 'Backup_Cloud_Restic_Daily'
$taskImg   = 'Backup_SystemImage_C_to_E_Monthly'
$userId    = "$env:USERDOMAIN\$env:USERNAME"

Write-Host '============================================================'
Write-Host '  Automated Backup Scheduled Tasks Setup'
Write-Host '============================================================'
Write-Host '  [1] Register / Update Daily Cloud Backup (21:00, Restic -> GDrive)'
Write-Host '  [2] Register / Update 4-Weekly C: System Image (Sun 21:30, C: -> E:)'
Write-Host '  [3] Register BOTH tasks'
Write-Host '  [4] Show current task status'
Write-Host '  [5] Remove BOTH scheduled tasks'
Write-Host '------------------------------------------------------------'
$opt = (Read-Host 'Choose [1/2/3/4/5]').Trim()

function Register-CloudTask {
    $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$cloudPs1`""
    $trg = New-ScheduledTaskTrigger -Daily -At '21:00'
    $pri = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $set = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 8) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $taskCloud -Action $act -Trigger $trg -Principal $pri -Settings $set -Description 'Daily encrypted incremental backup of C: (no games) and D: to Google Drive via Restic+Rclone' -Force | Out-Null
    Write-Host "[OK] Registered task: \$taskCloud (Daily 21:00, RunLevel=Highest, StartWhenAvailable=True)"
}

function Register-ImageTask {
    $act = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"`"$imgBat`" --auto`""
    $trg = New-ScheduledTaskTrigger -Weekly -WeeksInterval 4 -DaysOfWeek Sunday -At '21:30'
    $pri = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $set = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 6) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $taskImg -Action $act -Trigger $trg -Principal $pri -Settings $set -Description 'Every-4-weeks bare-metal Windows system image backup of C: to local E: drive via wbadmin' -Force | Out-Null
    Write-Host "[OK] Registered task: \$taskImg (Every 4 weeks Sunday 21:30, RunLevel=Highest)"
}

switch ($opt) {
    '1' { Register-CloudTask }
    '2' { Register-ImageTask }
    '3' { Register-CloudTask; Register-ImageTask }
    '4' {
        Get-ScheduledTask -TaskName $taskCloud, $taskImg -ErrorAction SilentlyContinue | ForEach-Object {
            $info = Get-ScheduledTaskInfo -TaskName $_.TaskName
            [pscustomobject]@{
                Name       = $_.TaskName
                State      = $_.State
                LastRun    = $info.LastRunTime
                LastResult = $info.LastTaskResult
                NextRun    = $info.NextRunTime
            }
        } | Format-Table -AutoSize
    }
    '5' {
        Unregister-ScheduledTask -TaskName $taskCloud -Confirm:$false -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskImg   -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host '[OK] Removed both backup scheduled tasks (if present).'
    }
    default { Write-Host 'No changes made.' }
}
