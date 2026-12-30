param(
    [switch]$DryRun,
    [switch]$NoVss,
    [switch]$ForcePrune,
    [switch]$SkipForget,
    [switch]$ShutdownWsl,
    [int]$LimitUploadKiB = -1
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'backup_config.ps1')

if (-not (Test-Path -LiteralPath $Script:LogDir)) {
    New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null
}
$stamp   = Get-Date -Format 'yyyyMMdd_HHmmss'
$logFile = Join-Path $Script:LogDir "cloud_backup_$stamp.log"

function Write-Log {
    param([string]$Msg)
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Msg"
    Write-Host $line
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
}

try {
    Initialize-BackupEnv
} catch {
    Write-Log "[ERROR] $($_.Exception.Message)"
    exit 1
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Log '============================================================'
Write-Log "Restic + Rclone Cloud Backup Started (DryRun=$DryRun, Admin=$isAdmin)"
Write-Log "Repository : $($Script:ResticRepo)"
Write-Log "Include    : $($Script:IncludeFile)"
Write-Log "Exclude    : $($Script:ExcludeFile)"
Write-Log '============================================================'

if ($ShutdownWsl -or $Script:ShutdownWslFirst) {
    if (-not $DryRun) {
        Write-Log '[WSL] Shutting down WSL2 cleanly before snapshot...'
        & wsl.exe --shutdown 2>&1 | Out-Null
        Start-Sleep -Seconds 2
    }
}

$common = Get-ResticCommonArgs
$backupArgs = @()
$backupArgs += $common
$backupArgs += @(
    'backup',
    '--files-from', $Script:IncludeFile,
    '--iexclude-file', $Script:ExcludeFile,
    '--exclude-caches',
    '--compression', 'auto',
    '--pack-size', [string]$Script:PackSizeMiB,
    '--tag', 'win10-core'
)

if ($isAdmin -and -not $NoVss) {
    $backupArgs += '--use-fs-snapshot'
    Write-Log '[VSS] Windows Volume Shadow Copy snapshot enabled (live hot backup).'
} else {
    Write-Log '[VSS] Running without VSS snapshot (not Admin or -NoVss specified).'
}

$effectiveLimit = if ($LimitUploadKiB -ge 0) { $LimitUploadKiB } else { $Script:UploadLimitKiBs }
if ($effectiveLimit -gt 0) {
    $backupArgs += @('--limit-upload', [string]$effectiveLimit)
    Write-Log "[Net] Upload bandwidth capped at $effectiveLimit KiB/s."
}

if ($DryRun) {
    $backupArgs += @('--dry-run', '--verbose')
    Write-Log '[Mode] DRY-RUN ONLY (no data will be uploaded).'
}

Write-Log '[Step 1/2] Running restic backup...'
& $Script:ResticExe @backupArgs 2>&1 | Tee-Object -FilePath $logFile -Append
$backupRc = $LASTEXITCODE

if ($backupRc -eq 0) {
    Write-Log '[OK] Backup completed with 0 errors.'
} elseif ($backupRc -eq 3) {
    Write-Log '[WARN] Backup snapshot saved with minor skipped/locked files (exit code 3 - normal on live Windows).'
} else {
    Write-Log "[ERROR] Backup failed with exit code $backupRc. Skipping retention/prune."
    exit $backupRc
}

if (-not $DryRun -and -not $SkipForget) {
    $isSunday = ((Get-Date).DayOfWeek -eq [System.DayOfWeek]::Sunday)
    $doPrune = ($ForcePrune -or $isSunday)

    Write-Log "[Step 2/2] Applying retention policy (Daily=$($Script:KeepDaily), Weekly=$($Script:KeepWeekly), Monthly=$($Script:KeepMonthly), Prune=$doPrune)..."
    $forgetArgs = @()
    $forgetArgs += $common
    $forgetArgs += @(
        'forget',
        '--tag', 'win10-core',
        '--group-by', 'host,tags',
        '--keep-daily', [string]$Script:KeepDaily,
        '--keep-weekly', [string]$Script:KeepWeekly,
        '--keep-monthly', [string]$Script:KeepMonthly
    )
    if ($doPrune) {
        $forgetArgs += '--prune'
    }
    & $Script:ResticExe @forgetArgs 2>&1 | Tee-Object -FilePath $logFile -Append
    if ($LASTEXITCODE -eq 0) {
        Write-Log '[OK] Retention policy applied cleanly.'
    } else {
        Write-Log "[WARN] Retention/prune exited with code $LASTEXITCODE."
    }
}

# Rotate old log files
$oldLogs = @(Get-ChildItem -LiteralPath $Script:LogDir -Filter 'cloud_backup_*.log' -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip $Script:MaxLogFiles)
foreach ($ol in $oldLogs) {
    Remove-Item -LiteralPath $ol.FullName -Force -ErrorAction SilentlyContinue
}

Write-Log "Finished! Full log saved to: $logFile"
exit 0
