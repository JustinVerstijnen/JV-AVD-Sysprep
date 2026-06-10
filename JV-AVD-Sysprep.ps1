# List of Appx packages you want to check and remove
# This is the "Name" field when you look up all Appx Packages with Get-AppxPackage
$appxPackages = @(
    "NotepadPlusPlus",
    "Microsoft.LanguageExperiencePacknl-NL",
    "PDFelement.ShellExtension",
    "Microsoft.Winget.Source",
    "aimgr",	
    "3CXDMCC.3CX"
)

# ================================
# BitLocker check and disable
# ================================

function Start-BitLockerDisableIfNeeded {
    param (
        [string]$MountPoint = "C:"
    )

    Write-Host "Checking whether BitLocker is enabled on $MountPoint..."

    try {
        $bitLockerVolume = Get-BitLockerVolume -MountPoint $MountPoint -ErrorAction Stop
    }
    catch {
        Write-Host "Could not retrieve BitLocker status for $MountPoint. Check whether the BitLocker PowerShell module is available."
        Write-Host "Error message: $($_.Exception.Message)"
        exit 1
    }

    Write-Host "BitLocker ProtectionStatus: $($bitLockerVolume.ProtectionStatus)"
    Write-Host "BitLocker VolumeStatus: $($bitLockerVolume.VolumeStatus)"
    Write-Host "BitLocker Encryption percentage: $($bitLockerVolume.EncryptionPercentage)%"

    if ($bitLockerVolume.VolumeStatus -eq "FullyDecrypted") {
        Write-Host "BitLocker is already fully disabled on $MountPoint."
        return
    }

    Write-Host "BitLocker is still active or the drive is still encrypted. BitLocker will now be disabled on $MountPoint..."
    
    try {
        Disable-BitLocker -MountPoint $MountPoint -ErrorAction Stop
        Write-Host "BitLocker decryption has started on $MountPoint. AppX packages will now be removed while this continues in the background."
    }
    catch {
        Write-Host "Error while disabling BitLocker on $MountPoint."
        Write-Host "Error message: $($_.Exception.Message)"
        exit 1
    }
}

function Wait-BitLockerFullyDecrypted {
    param (
        [string]$MountPoint = "C:",
        [int]$CheckIntervalSeconds = 30
    )

    Write-Host "Checking whether BitLocker is fully disabled before Sysprep starts..."

    while ($true) {
        try {
            $bitLockerVolume = Get-BitLockerVolume -MountPoint $MountPoint -ErrorAction Stop
        }
        catch {
            Write-Host "Could not retrieve BitLocker status again for $MountPoint."
            Write-Host "Error message: $($_.Exception.Message)"
            exit 1
        }

        $volumeStatus = $bitLockerVolume.VolumeStatus
        $protectionStatus = $bitLockerVolume.ProtectionStatus
        $encryptionPercentage = $bitLockerVolume.EncryptionPercentage

        Write-Host "BitLocker status $MountPoint - VolumeStatus: $volumeStatus | ProtectionStatus: $protectionStatus | Encryption: $encryptionPercentage%"

        if ($volumeStatus -eq "FullyDecrypted") {
            Write-Host "BitLocker is fully disabled on $MountPoint. Sysprep can now safely start."
            break
        }

        if ($volumeStatus -ne "DecryptionInProgress") {
            Write-Host "BitLocker is not fully decrypted yet and does not appear to be actively decrypting. Running Disable-BitLocker again..."
            try {
                Disable-BitLocker -MountPoint $MountPoint -ErrorAction Stop
            }
            catch {
                Write-Host "Could not run Disable-BitLocker again."
                Write-Host "Error message: $($_.Exception.Message)"
                exit 1
            }
        }

        Write-Host "Waiting for BitLocker decryption..."
        Start-Sleep -Seconds $CheckIntervalSeconds
    }
}

# Start BitLocker decryption as early as possible
Start-BitLockerDisableIfNeeded -MountPoint "C:"


# ==========================================
# Function to remove AppX packages
# ==========================================

function Remove-AppxPackageIfInstalled {
    param (
        [string]$packageName
    )

    # Search for the AppX package
    $installedPackage = Get-AppxPackage -Name $packageName -ErrorAction SilentlyContinue

    if ($installedPackage) {
        Write-Host "$packageName is installed. Removing..."

        try {
            Remove-AppxPackage -Package $installedPackage.PackageFullName -ErrorAction Stop
            Write-Host "$packageName successfully removed."
        }
        catch {
            Write-Host "Error while removing $packageName."
            Write-Host "Error message: $($_.Exception.Message)"
        }
    }
    else {
        Write-Host "$packageName is not installed."
    }
}


# Check and remove each package in the list
foreach ($appx in $appxPackages) {
    Remove-AppxPackageIfInstalled -packageName $appx
}


# ==========================================
# Wait until BitLocker is fully disabled
# ==========================================

Wait-BitLockerFullyDecrypted -MountPoint "C:" -CheckIntervalSeconds 30


Write-Host "Possible error messages resolved, now proceeding to Sysprep."


# =================
# Sysprep command
# =================

C:\Windows\System32\Sysprep\sysprep.exe /generalize /shutdown /oobe
