# Copies this checkout into the current user's module folders.
# Windows PowerShell 5.1: <Documents>\WindowsPowerShell\Modules\Chroma\<version>
# PowerShell 7:          <Documents>\PowerShell\Modules\Chroma\<version>
# Documents comes from [Environment]::GetFolderPath('MyDocuments'). No administrator is required.
# Re-run after git pull to update the installed copy. -Uninstall removes it. -WhatIf writes nothing.
#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [switch]$Uninstall,
    [switch]$RemoveThemes
)

$ErrorActionPreference = 'Stop'
$manifest = Join-Path $PSScriptRoot (Join-Path 'Chroma' 'Chroma.psd1')
if (-not (Test-Path -LiteralPath $manifest)) {
    throw "Could not find $manifest. Run install.ps1 from the Chroma repository."
}
Import-Module -Name $manifest -Force
# This script is the repo checkout. Always copy from these files, even if a
# session had previously loaded the copy under Documents.
$moduleRoot = Join-Path $PSScriptRoot 'Chroma'
try {
    if ($Uninstall) {
        Uninstall-ChromaModule -RemoveThemes:$RemoveThemes -FromInstallScript
    }
    else {
        Install-ChromaModule -SourceRoot $moduleRoot -ContentRoot $PSScriptRoot
    }
}
catch {
    $code = 1
    $loaded = Get-Module Chroma
    if ($loaded) {
        $code = & $loaded { param($Record) Get-ChromaErrorCode $Record } $_
    }
    if ($code -le 0) { $code = 3 }
    $message = $_.Exception.Message
    if (-not $message) { $message = [string]$_ }
    if ($loaded) {
        & $loaded { param($Text) Write-ChromaCliError -Message $Text } $message
    }
    elseif ($PSVersionTable.PSVersion.Major -ge 6) {
        Write-Error -Message ('chroma: ' + $message) -ErrorAction Continue
    }
    elseif ($Host -and $Host.UI) {
        $Host.UI.WriteErrorLine('chroma: ' + $message)
    }
    else {
        [Console]::Error.WriteLine('chroma: ' + $message)
    }
    exit $code
}
