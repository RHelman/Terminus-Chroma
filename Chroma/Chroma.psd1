@{
    RootModule        = 'Chroma.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '7c4e9a2b-1d6f-4a8e-9b3c-5e2d8f0a6c41'
    Author            = 'Rael Helman'
    CompanyName       = 'Rael Helman'
    Copyright         = '(c) 2026 Rael Helman'
    Description       = 'Pick a palette for Windows Terminal and PowerShell output, and restore your previous colors reliably.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FormatsToProcess  = @('Chroma.Format.ps1xml')
    FunctionsToExport = @(
        'Get-ChromaDiagnostic',
        'Select-ChromaTheme',
        'Get-ChromaTheme',
        'Get-ChromaCurrentTheme',
        'Set-ChromaTheme',
        'Show-ChromaTheme',
        'Import-ChromaTheme',
        'Restore-ChromaTheme',
        'Test-ChromaTheme',
        'Import-ChromaSession',
        'Install-ChromaModule',
        'Uninstall-ChromaModule',
        'chroma'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('WindowsTerminal', 'Theme', 'PSReadLine', 'Color', 'Prompt', 'Windows', 'PSEdition_Desktop', 'PSEdition_Core')
            ProjectUri = 'https://github.com/RHelman/Terminus-Chroma'
            LicenseUri = 'https://github.com/RHelman/Terminus-Chroma/blob/main/LICENSE'
            ReleaseNotes = @'
Chroma 1.0.0 styles PowerShell inside Windows Terminal.
Apply, preview, list, import, undo, and validate themes from the command line.
PSReadLine colors require PSReadLine 2.0.0 or newer. Prediction colors require 2.2.0.
PowerShell 7.2 and newer also receive PSStyle formatting colors that follow the active scheme.
Palettes leave prompt functions, fonts, wallpapers, opacity, and global window styling unchanged.
'@
        }
    }
}
