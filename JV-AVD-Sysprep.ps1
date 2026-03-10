# Lijst van Appx-pakketten die je wilt controleren en verwijderen
# Dit is het "Name" veld als je alle Appx Packages opzoekt via Get-AppxPackage
$appxPackages = @(
    "NotepadPlusPlus",
    "Microsoft.LanguageExperiencePacknl-NL",
    "PDFelement.ShellExtension",
    "Microsoft.Winget.Source",
    "3CXDMCC.3CX"	
)

# Functie om een Appx-pakket te verwijderen als deze is geïnstalleerd
function Remove-AppxPackageIfInstalled {
    param (
        [string]$packageName
    )

    # Zoek naar het Appx-pakket
    $installedPackage = Get-AppxPackage -Name $packageName -ErrorAction SilentlyContinue

    if ($installedPackage) {
        Write-Host "$packageName is geïnstalleerd. Verwijderen..."
        Remove-AppxPackage -Package $installedPackage.PackageFullName
        if ($?) {
            Write-Host "$packageName succesvol verwijderd."
        } else {
            Write-Host "Fout bij het verwijderen van $packageName."
        }
    } else {
        Write-Host "$packageName is niet geïnstalleerd."
    }
}

# Controleer en verwijder elk pakket in de lijst
foreach ($appx in $appxPackages) {
    Remove-AppxPackageIfInstalled -packageName $appx
}

Write-Host "Mogelijke foutmeldingen opgelost, nu door naar de Sysprep."

# Sysprep-commando

C:\Windows\system32\sysprep\sysprep.exe /generalize /shutdown /oobe
