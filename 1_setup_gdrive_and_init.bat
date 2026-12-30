@echo off
setlocal EnableExtensions
title 1. Setup Google Drive OAuth and Initialize Restic Repo

set "_SELF=%~f0"
set "_SELF_DIR=%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw = [System.IO.File]::ReadAllText($env:_SELF); $parts = $raw -split '(?m)^::PS_START::\r?$', 2; & ([scriptblock]::Create($parts[1]))"
set "_RC=%errorlevel%"
echo.
echo Press any key to close...
pause >nul
exit /b %_RC%

::PS_START::
$ErrorActionPreference = 'Stop'
$baseDir = $env:_SELF_DIR.TrimEnd('\')
. (Join-Path $baseDir 'backup_config.ps1')

Write-Host '============================================================'
Write-Host '  Step 1/4: Connect Google Drive via Rclone OAuth'
Write-Host '============================================================'
Initialize-BackupEnv -AllowMissingPassword

$remotes = @(& $Script:RcloneExe listremotes --config $Script:RcloneConfig 2>$null)
$hasGdrive = ($remotes -contains ($Script:RcloneRemoteName + ':'))

if ($hasGdrive) {
    Write-Host "[OK] Rclone remote '$($Script:RcloneRemoteName):' already exists in $($Script:RcloneConfig)"
    $reauth = Read-Host 'Re-authorize / recreate gdrive remote? [y/N]'
    if ($reauth -match '^(y|yes)$') {
        $hasGdrive = $false
    }
}

if (-not $hasGdrive) {
    Write-Host ''
    Write-Host 'TIP: Rclone public OAuth often hits Google 403 rate_limit_exceeded.'
    Write-Host 'You can either:'
    Write-Host '  (A) Paste your own Google Cloud OAuth Client ID & Secret below (Recommended), OR'
    Write-Host '  (B) Reuse an existing [gdrive] section from another device in rclone.conf, OR'
    Write-Host '  (C) Press ENTER to try Rclone default OAuth.'
    Write-Host ''
    $cid = (Read-Host 'Custom Google Client ID (press ENTER to skip)').Trim()
    $csec = ''
    if ($cid) {
        $csec = (Read-Host 'Custom Google Client Secret').Trim()
    }
    Write-Host ''
    Write-Host 'Your browser will open for Google Drive login and OAuth authorization.'
    Write-Host 'Please sign in to your 5TB Google account and click Allow.'
    Write-Host '(Tip: If you use a Shared/Team Drive, run "rclone config" manually instead.)'
    Write-Host ''
    $rcArgs = @('config', 'create', $Script:RcloneRemoteName, 'drive', 'scope=drive', '--config', $Script:RcloneConfig)
    if ($cid -and $csec) {
        $rcArgs += @("client_id=$cid", "client_secret=$csec")
    }
    & $Script:RcloneExe @rcArgs
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[ERROR] rclone Google Drive authorization failed.'
        exit 1
    }
}

Write-Host ''
Write-Host '============================================================'
Write-Host '  Step 2/4: Verify Google Drive Connection & Quota'
Write-Host '============================================================'
& $Script:RcloneExe about ($Script:RcloneRemoteName + ':') --config $Script:RcloneConfig
if ($LASTEXITCODE -ne 0) {
    Write-Host '[ERROR] Failed to reach Google Drive. Check proxy/network and retry.'
    exit 1
}

Write-Host ''
Write-Host '============================================================'
Write-Host '  Step 3/4: Prepare Restic Encryption Password (AES-256)'
Write-Host '============================================================'
if (-not (Test-Path -LiteralPath $Script:SecretDir)) {
    New-Item -ItemType Directory -Path $Script:SecretDir -Force | Out-Null
}

if (Test-Path -LiteralPath $Script:ResticPasswordFile) {
    Write-Host "[OK] Existing password file found: $($Script:ResticPasswordFile)"
} else {
    Write-Host 'Enter a strong password to encrypt your cloud backup,'
    Write-Host 'or simply press ENTER to auto-generate a random 32-char password:'
    $inputPwd = Read-Host 'Password (ENTER = auto-generate)'
    if ([string]::IsNullOrWhiteSpace($inputPwd)) {
        $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%^&*-_'
        $bytes = New-Object byte[] 32
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($bytes)
        $sb = New-Object System.Text.StringBuilder
        foreach ($b in $bytes) { [void]$sb.Append($chars[$b % $chars.Length]) }
        $finalPwd = $sb.ToString()
    } else {
        $finalPwd = $inputPwd.Trim()
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Script:ResticPasswordFile, $finalPwd, $utf8NoBom)

    # Restrict ACL to current user, SYSTEM and Administrators only
    $me = "$env:USERDOMAIN\$env:USERNAME"
    & icacls $Script:ResticPasswordFile /inheritance:r /grant:r "${me}:(F)" "SYSTEM:(F)" "Administrators:(F)" | Out-Null

    Write-Host ''
    Write-Host '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'
    Write-Host '  CRITICAL: SAVE THIS PASSWORD IN 1PASSWORD RIGHT NOW!'
    Write-Host '  Without it, your Google Drive backup CANNOT be decrypted.'
    Write-Host ''
    Write-Host "  Password : $finalPwd"
    Write-Host "  File     : $($Script:ResticPasswordFile)"
    Write-Host "  Rclone   : $($Script:RcloneConfig)"
    Write-Host '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!'
    Write-Host ''
    Read-Host 'Press ENTER after saving the password to 1Password'
}

Initialize-BackupEnv

Write-Host ''
Write-Host '============================================================'
Write-Host '  Step 4/4: Initialize Encrypted Restic Repository on GDrive'
Write-Host '============================================================'
$common = Get-ResticCommonArgs
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $Script:ResticExe @common cat config 2>&1 | Out-Null
$catRc = $LASTEXITCODE
if ($catRc -eq 0) {
    Write-Host "[OK] Repository already initialized: $($Script:ResticRepo)"
} else {
    Write-Host "Initializing new repository at: $($Script:ResticRepo) ..."
    & $Script:ResticExe @common init
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[ERROR] restic init failed.'
        exit 1
    }
    Write-Host '[OK] Repository initialized successfully!'
}
$ErrorActionPreference = $prevEap

Write-Host ''
Write-Host '============================================================'
Write-Host '  Setup Complete!'
Write-Host '  Next: Double-click 2_run_cloud_backup.bat to start backup.'
Write-Host '============================================================'
exit 0
