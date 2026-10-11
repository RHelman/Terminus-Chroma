function Get-ChromaDocumentsPath {
    param([AllowNull()][string]$Documents)
    if ($Documents) { return $Documents }
    if ($env:CHROMA_DOCUMENTS) { return [string]$env:CHROMA_DOCUMENTS }
    $folder = [Environment]::GetFolderPath('MyDocuments')
    if (-not $folder) {
        Stop-Chroma 3 'Could not resolve the Documents folder.'
    }
    return [string]$folder
}

function Get-ChromaUserModuleRoots {
    param([string]$Documents)
    return @(
        (Join-Path $Documents (Join-Path 'WindowsPowerShell' 'Modules')),
        (Join-Path $Documents (Join-Path 'PowerShell' 'Modules'))
    )
}

function Get-ChromaInstallVersion {
    $manifest = Get-ChromaModuleManifestPath
    $data = Import-PowerShellDataFile -LiteralPath $manifest
    $version = ''
    if ($data -and $data.ModuleVersion) { $version = [string]$data.ModuleVersion }
    if (-not $version) { Stop-Chroma 3 'Chroma.psd1 has no ModuleVersion.' }
    return $version
}

function Copy-ChromaDirectory {
    param([string]$Source, [string]$Destination)
    if (-not (Test-Path -LiteralPath $Source)) { return }
    if (-not (Test-Path -LiteralPath $Destination)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }
    foreach ($item in @(Get-ChildItem -LiteralPath $Source -Force)) {
        Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $Destination $item.Name) -Recurse -Force
    }
}

function Get-ChromaInstallTargets {
    param([string]$Documents, [string]$Version)
    $targets = @()
    foreach ($root in @(Get-ChromaUserModuleRoots -Documents $Documents)) {
        $targets += (Join-Path $root (Join-Path 'Chroma' $Version))
    }
    return $targets
}

function Install-ChromaModule {
    <#
    .SYNOPSIS
        Copies Chroma into the user module folders for Windows PowerShell 5.1 and PowerShell 7.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [switch]$Uninstall,
        [switch]$Json,
        [string]$Documents
    )
    $docs = Get-ChromaDocumentsPath -Documents $Documents
    $version = Get-ChromaInstallVersion
    $targets = @(Get-ChromaInstallTargets -Documents $docs -Version $version)
    $changed = New-Object System.Collections.Generic.List[string]
    if ($Uninstall) {
        foreach ($target in $targets) {
            $moduleDir = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $moduleDir)) { continue }
            if ($PSCmdlet.ShouldProcess($moduleDir, 'Uninstall Chroma')) {
                Remove-Item -LiteralPath $moduleDir -Recurse -Force
                $changed.Add($moduleDir)
            }
        }
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', ([bool]$WhatIfPreference))
            $payload.Add('uninstalled', @($changed.ToArray()))
            Write-Output (ConvertTo-ChromaResultJson $payload)
            return
        }
        if ($changed.Count -gt 0) { Write-Output 'Chroma was removed from the user module folders.' }
        return
    }
    foreach ($target in $targets) {
        if (-not $PSCmdlet.ShouldProcess($target, 'Install Chroma')) { continue }
        if (Test-Path -LiteralPath $target) {
            Remove-Item -LiteralPath $target -Recurse -Force
        }
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        Copy-ChromaDirectory -Source $script:ChromaModuleRoot -Destination $target
        $destThemes = Join-Path $target 'themes'
        if (-not (Test-Path -LiteralPath $destThemes)) {
            $contentRoot = Get-ChromaRepoRoot
            Copy-ChromaDirectory -Source (Join-Path $contentRoot 'themes') -Destination $destThemes
            Copy-ChromaDirectory -Source (Join-Path $contentRoot 'examples') -Destination (Join-Path $target 'examples')
        }
        $changed.Add($target)
    }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', ([bool]$WhatIfPreference))
        $payload.Add('version', $version)
        $payload.Add('installed', @($changed.ToArray()))
        $payload.Add('next', 'chroma list')
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    if ($changed.Count -eq 0) { return }
    Write-Output 'Chroma is installed for Windows PowerShell 5.1 and PowerShell 7.'
    Write-Output 'Next: chroma list'
}
