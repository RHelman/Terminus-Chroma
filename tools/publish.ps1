#Requires -Version 7.2
# Run from PowerShell 7. The key is entered privately, never as a command argument.
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
Import-Module Microsoft.PowerShell.PSResourceGet -ErrorAction Stop
$repo = Split-Path -Parent $PSScriptRoot
$stage = Join-Path $repo 'out/Chroma'
if (Test-Path -LiteralPath $stage) {
    if ((Get-Item -LiteralPath $stage).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'The staging directory must not be a link or junction.'
    }
}
& {
    $WhatIfPreference = $false
    & (Join-Path $PSScriptRoot 'build.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Package staging failed.' }
}
$manifest = Test-ModuleManifest (Join-Path $stage 'Chroma.psd1')
$gallery = Get-PSResourceRepository -Name PSGallery -ErrorAction SilentlyContinue
if ($gallery -and $gallery.Uri.ToString().TrimEnd('/') -ne 'https://www.powershellgallery.com/api/v2') {
    throw 'PSGallery does not point to the official PowerShell Gallery.'
}
if (-not $PSCmdlet.ShouldProcess("PowerShell Gallery: Chroma $($manifest.Version)", 'Publish package')) {
    return
}
if (-not $gallery) { Register-PSResourceRepository -PSGallery }

$secret = Read-Host 'Paste your PowerShell Gallery API key (input is hidden)' -AsSecureString
if ($secret.Length -eq 0) { throw 'No API key entered. Nothing was published.' }
$pointer = [IntPtr]::Zero
try {
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    $apiKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    Publish-PSResource -Path $stage -Repository PSGallery -ApiKey $apiKey
}
finally {
    $apiKey = $null
    if ($pointer -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
    $secret.Dispose()
}
Write-Output "Published Chroma $($manifest.Version). Gallery indexing may take a little time."
Write-Output 'Verify with: Find-PSResource Chroma -Repository PSGallery'
