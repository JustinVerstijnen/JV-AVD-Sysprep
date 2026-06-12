# Sysprep preparation script
# Run this script as Administrator

$ErrorActionPreference = "Stop"

# ================================
# Administrator check
# ================================

function Test-IsAdministrator {
    $CurrentIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($CurrentIdentity)
    return $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdministrator)) {
    Write-Host "This script must be run as Administrator." -ForegroundColor Red
    Write-Host "Please open PowerShell as Administrator and run the script again." -ForegroundColor Yellow
    exit 1
}


# ================================
# BitLocker check and disable
# ================================

function Start-BitLockerDisableIfNeeded {
    param (
        [string]$MountPoint = "C:"
    )

    Write-Host ""
    Write-Host "Checking whether BitLocker is enabled on $MountPoint..." -ForegroundColor Cyan

    try {
        $bitLockerVolume = Get-BitLockerVolume -MountPoint $MountPoint -ErrorAction Stop
    }
    catch {
        Write-Host "Could not retrieve BitLocker status for $MountPoint." -ForegroundColor Red
        Write-Host "Check whether the BitLocker PowerShell module is available." -ForegroundColor Yellow
        Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }

    Write-Host "BitLocker ProtectionStatus: $($bitLockerVolume.ProtectionStatus)"
    Write-Host "BitLocker VolumeStatus: $($bitLockerVolume.VolumeStatus)"
    Write-Host "BitLocker Encryption percentage: $($bitLockerVolume.EncryptionPercentage)%"

    if ($bitLockerVolume.VolumeStatus -eq "FullyDecrypted") {
        Write-Host "BitLocker is already fully disabled on $MountPoint." -ForegroundColor Green
        return
    }

    Write-Host "BitLocker is still active or the drive is still encrypted." -ForegroundColor Yellow
    Write-Host "BitLocker will now be disabled on $MountPoint..." -ForegroundColor Yellow

    try {
        Disable-BitLocker -MountPoint $MountPoint -ErrorAction Stop
        Write-Host "BitLocker decryption has started on $MountPoint." -ForegroundColor Green
        Write-Host "Appx package cleanup will continue while decryption runs in the background." -ForegroundColor Green
    }
    catch {
        Write-Host "Error while disabling BitLocker on $MountPoint." -ForegroundColor Red
        Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

function Wait-BitLockerFullyDecrypted {
    param (
        [string]$MountPoint = "C:",
        [int]$CheckIntervalSeconds = 30
    )

    Write-Host ""
    Write-Host "Checking whether BitLocker is fully disabled before Sysprep starts..." -ForegroundColor Cyan

    while ($true) {
        try {
            $bitLockerVolume = Get-BitLockerVolume -MountPoint $MountPoint -ErrorAction Stop
        }
        catch {
            Write-Host "Could not retrieve BitLocker status again for $MountPoint." -ForegroundColor Red
            Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
            exit 1
        }

        $volumeStatus = $bitLockerVolume.VolumeStatus
        $protectionStatus = $bitLockerVolume.ProtectionStatus
        $encryptionPercentage = $bitLockerVolume.EncryptionPercentage

        Write-Host "BitLocker status $MountPoint - VolumeStatus: $volumeStatus | ProtectionStatus: $protectionStatus | Encryption: $encryptionPercentage%"

        if ($volumeStatus -eq "FullyDecrypted") {
            Write-Host "BitLocker is fully disabled on $MountPoint. Sysprep can now safely start." -ForegroundColor Green
            break
        }

        if ($volumeStatus -ne "DecryptionInProgress") {
            Write-Host "BitLocker is not fully decrypted yet and does not appear to be actively decrypting." -ForegroundColor Yellow
            Write-Host "Running Disable-BitLocker again..." -ForegroundColor Yellow

            try {
                Disable-BitLocker -MountPoint $MountPoint -ErrorAction Stop
            }
            catch {
                Write-Host "Could not run Disable-BitLocker again." -ForegroundColor Red
                Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
                exit 1
            }
        }

        Write-Host "Waiting for BitLocker decryption..."
        Start-Sleep -Seconds $CheckIntervalSeconds
    }
}


# ==========================================
# Read Sysprep logs and detect Appx packages
# ==========================================

function Get-SysprepBlockingAppxPackages {
    $LogFiles = @(
        [Environment]::ExpandEnvironmentVariables('%WINDIR%\System32\Sysprep\Panther\setupact.log'),
        [Environment]::ExpandEnvironmentVariables('%WINDIR%\System32\Sysprep\Panther\setuperr.log')
    )

    $ExistingLogFiles = $LogFiles | Where-Object { Test-Path $_ }

    if (-not $ExistingLogFiles) {
        Write-Host ""
        Write-Host "No Sysprep log files were found." -ForegroundColor Yellow
        Write-Host "No Appx package cleanup can be performed from the logs." -ForegroundColor Yellow
        return @()
    }

    $Pattern = 'Package\s+(.+?)\s+was installed for a user, but not provisioned for all users'

    $Findings = foreach ($LogFile in $ExistingLogFiles) {
        Select-String -Path $LogFile -Pattern $Pattern | ForEach-Object {
            if ($_.Line -match $Pattern) {
                [PSCustomObject]@{
                    PackageFullName = $Matches[1]
                    LogFile         = $_.Path
                    LineNumber      = $_.LineNumber
                }
            }
        }
    }

    if (-not $Findings) {
        return @()
    }

    $UniqueFindings = $Findings |
        Sort-Object PackageFullName, LogFile, LineNumber |
        Group-Object PackageFullName |
        ForEach-Object { $_.Group[0] }

    return $UniqueFindings
}


# ==========================================
# Remove Appx package by PackageFullName
# ==========================================

function Remove-AppxPackageByFullName {
    param (
        [Parameter(Mandatory = $true)]
        [string]$PackageFullName
    )

    Write-Host ""
    Write-Host "Searching for package: $PackageFullName" -ForegroundColor Cyan

    try {
        $InstalledPackages = Get-AppxPackage -AllUsers |
            Where-Object { $_.PackageFullName -eq $PackageFullName }
    }
    catch {
        Write-Host "Could not query installed Appx packages." -ForegroundColor Red
        Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
        return
    }

    if ($InstalledPackages) {
        foreach ($InstalledPackage in $InstalledPackages) {
            try {
                Write-Host "Removing package: $($InstalledPackage.PackageFullName)" -ForegroundColor Yellow
                Remove-AppxPackage -Package $InstalledPackage.PackageFullName -AllUsers -ErrorAction Stop
                Write-Host "Successfully removed: $($InstalledPackage.PackageFullName)" -ForegroundColor Green
            }
            catch {
                Write-Host "Failed to remove package: $($InstalledPackage.PackageFullName)" -ForegroundColor Red
                Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
    }
    else {
        Write-Host "Package was not found through Get-AppxPackage -AllUsers." -ForegroundColor Yellow
        Write-Host "Trying direct removal by PackageFullName..." -ForegroundColor Yellow

        try {
            Remove-AppxPackage -Package $PackageFullName -AllUsers -ErrorAction Stop
            Write-Host "Successfully removed: $PackageFullName" -ForegroundColor Green
        }
        catch {
            Write-Host "Failed to remove package directly: $PackageFullName" -ForegroundColor Red
            Write-Host "Error message: $($_.Exception.Message)" -ForegroundColor Red
        }
    }
}


# ==========================================
# Ask user before removing each package
# ==========================================

function Invoke-SysprepAppxCleanup {
    $Packages = Get-SysprepBlockingAppxPackages

    if (-not $Packages -or $Packages.Count -eq 0) {
        Write-Host ""
        Write-Host "No Appx packages were found in the Sysprep logs that match the known Sysprep blocking pattern." -ForegroundColor Green
        return
    }

    Write-Host ""
    Write-Host "The following Sysprep-blocking Appx packages were found:" -ForegroundColor Cyan
    Write-Host ""

    $Packages | Format-Table PackageFullName, LogFile, LineNumber -AutoSize

    Write-Host ""
    Write-Host "You will now be asked for each package whether it should be removed." -ForegroundColor Yellow
    Write-Host "Type Y to remove the package or n to skip it." -ForegroundColor Yellow
    Write-Host ""

    foreach ($Package in $Packages) {
        $PackageFullName = $Package.PackageFullName

        do {
            $Answer = Read-Host "Do you want to remove package '$PackageFullName'? [Y/n]"
        } until ($Answer -match '^[YyNn]$')

        if ($Answer -match '^[Yy]$') {
            Remove-AppxPackageByFullName -PackageFullName $PackageFullName
        }
        else {
            Write-Host "Skipped: $PackageFullName" -ForegroundColor Yellow
        }
    }
}


# ================================
# Main script flow
# ================================

Write-Host ""
Write-Host "Starting Sysprep preparation..." -ForegroundColor Cyan

# Start BitLocker decryption as early as possible
Start-BitLockerDisableIfNeeded -MountPoint "C:"

# Detect and optionally remove Sysprep-blocking Appx packages from Sysprep logs
Invoke-SysprepAppxCleanup

# Wait until BitLocker is fully disabled
Wait-BitLockerFullyDecrypted -MountPoint "C:" -CheckIntervalSeconds 30

Write-Host ""
Write-Host "Possible error messages resolved. Proceeding to Sysprep." -ForegroundColor Green


# =================
# Sysprep command
# =================

$SysprepPath = Join-Path $env:WINDIR "System32\Sysprep\sysprep.exe"

if (-not (Test-Path $SysprepPath)) {
    Write-Host "Sysprep executable was not found at: $SysprepPath" -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "Starting Sysprep..." -ForegroundColor Cyan

& $SysprepPath /generalize /shutdown /oobe
