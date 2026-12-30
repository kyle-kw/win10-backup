# Shared Configuration for Restic + Rclone Google Drive Backup (Windows PowerShell 5.1+ / 7+)
# Keep this file pure ASCII for maximum compatibility.

$Script:BackupRoot         = $PSScriptRoot
$Script:ResticExe          = 'C:\Users\kw\scoop\apps\restic\current\restic.exe'
$Script:RcloneExe          = 'C:\Users\kw\scoop\apps\rclone\current\rclone.exe'
$Script:RcloneConfig       = 'C:\Users\kw\scoop\persist\rclone\rclone.conf'

# Rclone remote & Restic repository path on Google Drive
$Script:RcloneRemoteName   = 'gdrive'
$Script:ResticRepo         = 'rclone:gdrive:Backups/DESKTOP-OL8INEO-restic'

# Secret repository password stored OUTSIDE git workspace
$Script:SecretDir          = 'C:\Users\kw\.config\restic-backup'
$Script:ResticPasswordFile = Join-Path $Script:SecretDir 'restic_password.txt'
$Script:ResticCacheDir     = 'C:\Users\kw\AppData\Local\restic'

# Include / Exclude / Logs
$Script:IncludeFile        = Join-Path $Script:BackupRoot 'include_paths.txt'
$Script:ExcludeFile        = Join-Path $Script:BackupRoot 'exclude_patterns.txt'
$Script:LogDir             = Join-Path $Script:BackupRoot 'logs'

# Google Drive Tuning (5 TB repo)
$Script:PackSizeMiB        = 64
$Script:RcloneConnections  = 5
$Script:UploadLimitKiBs    = 0      # 0 = unlimited; e.g. 10240 = 10 MiB/s
$Script:ShutdownWslFirst   = $false # $false uses VSS live snapshot; set $true to cleanly stop WSL before backup

# Retention Policy (point-in-time recovery)
$Script:KeepDaily          = 7
$Script:KeepWeekly         = 4
$Script:KeepMonthly        = 6
$Script:MaxLogFiles        = 30

# Optimized rclone serve restic arguments for Google Drive
$Script:RcloneServeArgs    = 'serve restic --stdio --drive-chunk-size 64M --drive-use-trash=false --tpslimit 8 --tpslimit-burst 16 --low-level-retries 10 --retries 5 --fast-list'

function Initialize-BackupEnv {
    param([switch]$AllowMissingPassword)

    if (-not (Test-Path -LiteralPath $Script:ResticExe)) {
        throw "restic.exe not found at: $($Script:ResticExe)"
    }
    if (-not (Test-Path -LiteralPath $Script:RcloneExe)) {
        throw "rclone.exe not found at: $($Script:RcloneExe)"
    }

    $env:RESTIC_REPOSITORY  = $Script:ResticRepo
    $env:RESTIC_CACHE_DIR   = $Script:ResticCacheDir
    $env:RESTIC_COMPRESSION = 'auto'
    $env:RESTIC_PACK_SIZE   = [string]$Script:PackSizeMiB
    $env:RCLONE_CONFIG      = $Script:RcloneConfig
    if (-not $env:RESTIC_PROGRESS_FPS) {
        $env:RESTIC_PROGRESS_FPS = '0.0166'
    }

    # Ensure scoop restic/rclone directories are in PATH even under Task Scheduler or UAC
    $rcloneDir = Split-Path -Parent $Script:RcloneExe
    $resticDir = Split-Path -Parent $Script:ResticExe
    if ($env:PATH -notlike "*$rcloneDir*") { $env:PATH = "$rcloneDir;$env:PATH" }
    if ($env:PATH -notlike "*$resticDir*") { $env:PATH = "$resticDir;$env:PATH" }

    if (-not $AllowMissingPassword) {
        if (-not (Test-Path -LiteralPath $Script:ResticPasswordFile)) {
            throw "Restic password file not found: $($Script:ResticPasswordFile). Run 1_setup_gdrive_and_init.bat first."
        }
        $env:RESTIC_PASSWORD_FILE = $Script:ResticPasswordFile
    } elseif (Test-Path -LiteralPath $Script:ResticPasswordFile) {
        $env:RESTIC_PASSWORD_FILE = $Script:ResticPasswordFile
    }

    # Auto-detect active Windows System Proxy (e.g. Clash Verge when enabled)
    if (-not $env:HTTPS_PROXY -and -not $env:HTTP_PROXY) {
        $inet = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($inet -and $inet.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace($inet.ProxyServer)) {
            $proxy = $inet.ProxyServer.Trim()
            if ($proxy -notmatch '^[a-zA-Z]+://') {
                $proxy = 'http://' + $proxy
            }
            $env:HTTP_PROXY  = $proxy
            $env:HTTPS_PROXY = $proxy
            Write-Host "[Proxy] Detected active Windows proxy: $proxy"
        }
    }
}

function Get-ResticCommonArgs {
    # Restic splits rclone.program with POSIX-style escaping, so use forward slashes on Windows
    $rcloneFwd = $Script:RcloneExe -replace '\\', '/'
    return @(
        '-o', "rclone.program=$rcloneFwd",
        '-o', "rclone.args=$($Script:RcloneServeArgs)",
        '-o', "rclone.connections=$($Script:RcloneConnections)"
    )
}
