$script:ChromaInstallNext = 'Open a new tab, then run chroma list to pick a theme.'
$script:ChromaInstallUpdate = 'To update, run git pull in your Terminus-Chroma folder, then .\install.ps1'
if (-not (Get-Variable -Name ChromaInstallFault -Scope Script -ErrorAction Ignore)) {
    $script:ChromaInstallFault = ''
}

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

function Get-ChromaInstallVersionFromManifest {
    param([string]$ManifestPath)
    if (-not $ManifestPath) { $ManifestPath = Get-ChromaModuleManifestPath }
    $data = Import-PowerShellDataFile -LiteralPath $ManifestPath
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

function Resolve-ChromaInstallPath {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return '' }
    $full = [System.IO.Path]::GetFullPath($Path)
    $pending = New-Object System.Collections.Generic.List[string]
    $walk = 0
    while ($walk -lt 32 -and $full -and -not (Test-Path -LiteralPath $full)) {
        $walk++
        $name = Split-Path -Leaf $full
        $parent = Split-Path -Parent $full
        if (-not $name -or -not $parent -or $parent -eq $full) { break }
        $pending.Insert(0, $name)
        $full = $parent
    }
    $guard = 0
    while ($guard -lt 8 -and $full -and (Test-Path -LiteralPath $full)) {
        $guard++
        $item = $null
        try { $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop } catch { break }
        $reparse = $false
        try { $reparse = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint) } catch { $reparse = $false }
        $linkType = ''
        $linkProp = $item.PSObject.Properties['LinkType']
        if ($linkProp -and $linkProp.Value) { $linkType = [string]$linkProp.Value }
        $target = $null
        $targetProp = $item.PSObject.Properties['Target']
        if ($targetProp) { $target = $targetProp.Value }
        if ($target -is [System.Array]) {
            $first = $null
            foreach ($entry in @($target)) {
                if ($entry) { $first = $entry; break }
            }
            $target = $first
        }
        if ((-not $reparse -and -not $linkType) -or -not $target) {
            if ($item.FullName) { $full = [string]$item.FullName }
            break
        }
        $targetText = [string]$target
        if (-not [System.IO.Path]::IsPathRooted($targetText)) {
            $parent = Split-Path -Parent $full
            $targetText = Join-Path $parent $targetText
        }
        $resolved = [System.IO.Path]::GetFullPath($targetText)
        if ($resolved -eq $full) { break }
        $full = $resolved
    }
    foreach ($part in @($pending)) {
        $full = Join-Path $full $part
    }
    if ($full) { $full = [System.IO.Path]::GetFullPath($full) }
    return $full
}

function ConvertTo-ChromaInstallComparePath {
    param([AllowNull()][string]$Path)
    $full = Resolve-ChromaInstallPath $Path
    if (-not $full) { return '' }
    $trimmed = $full.TrimEnd('\', '/')
    $slashed = $trimmed.Replace('\', '/')
    return $slashed.ToLowerInvariant()
}

function Test-ChromaPathIsInside {
    param([AllowNull()][string]$Inner, [AllowNull()][string]$Outer)
    $innerPath = ConvertTo-ChromaInstallComparePath $Inner
    $outerPath = ConvertTo-ChromaInstallComparePath $Outer
    if (-not $innerPath -or -not $outerPath) { return $false }
    if ($innerPath -eq $outerPath) { return $true }
    return $innerPath.StartsWith($outerPath + '/', [System.StringComparison]::Ordinal)
}

function Get-ChromaInstallTargets {
    param([string]$Documents, [string]$Version)
    $targets = @()
    foreach ($root in @(Get-ChromaUserModuleRoots -Documents $Documents)) {
        $targets += (Join-Path $root (Join-Path 'Chroma' $Version))
    }
    return $targets
}

function Clear-ChromaInstallTemps {
    param([string]$Parent, [string]$Version)
    if (-not (Test-Path -LiteralPath $Parent)) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $Parent -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name -like '.*.tmp-*') {
            Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    $live = Join-Path $Parent $Version
    $liveManifest = Join-Path $live 'Chroma.psd1'
    $liveOk = Test-Path -LiteralPath $liveManifest
    $bakPattern = '.' + $Version + '.bak-*'
    $baks = @(Get-ChildItem -LiteralPath $Parent -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $bakPattern })
    if (-not $liveOk -and $baks.Count -gt 0) {
        $newest = $baks | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ((Test-Path -LiteralPath $live) -and -not $liveOk) {
            Remove-Item -LiteralPath $live -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (-not (Test-Path -LiteralPath $live)) {
            Rename-Item -LiteralPath $newest.FullName -NewName $Version -ErrorAction SilentlyContinue
            $liveOk = Test-Path -LiteralPath $liveManifest
        }
    }
    if ($liveOk) {
        foreach ($bak in @(Get-ChildItem -LiteralPath $Parent -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $bakPattern })) {
            Remove-Item -LiteralPath $bak.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Copy-ChromaInstallTree {
    param([string]$SourceRoot, [string]$ContentRoot, [string]$Destination)
    Copy-ChromaDirectory -Source $SourceRoot -Destination $Destination
    $destThemes = Join-Path $Destination 'themes'
    if (-not (Test-Path -LiteralPath $destThemes)) {
        Copy-ChromaDirectory -Source (Join-Path $ContentRoot 'themes') -Destination $destThemes
        Copy-ChromaDirectory -Source (Join-Path $ContentRoot 'examples') -Destination (Join-Path $Destination 'examples')
    }
    if ($script:ChromaInstallFault -eq 'copy') {
        throw 'Simulated install failure during copy.'
    }
    $manifest = Join-Path $Destination 'Chroma.psd1'
    $themes = Join-Path $Destination 'themes'
    if (-not (Test-Path -LiteralPath $manifest) -or -not (Test-Path -LiteralPath $themes)) {
        throw 'The install copy is missing Chroma.psd1 or themes.'
    }
    $themeFiles = @(Get-ChildItem -LiteralPath $themes -Recurse -Filter '*.tctheme.json' -File -ErrorAction SilentlyContinue)
    if ($themeFiles.Count -eq 0) {
        throw 'The install copy does not contain any themes.'
    }
}

function Publish-ChromaInstallFolder {
    param([string]$SourceRoot, [string]$ContentRoot, [string]$Target)
    $parent = Split-Path -Parent $Target
    $leaf = Split-Path -Leaf $Target
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Clear-ChromaInstallTemps -Parent $parent -Version $leaf
    $tempName = '.' + $leaf + '.tmp-' + [guid]::NewGuid().ToString('n')
    $backupName = '.' + $leaf + '.bak-' + [guid]::NewGuid().ToString('n')
    $temp = Join-Path $parent $tempName
    $backup = Join-Path $parent $backupName
    $renamedOld = $false
    $published = $false
    try {
        New-Item -ItemType Directory -Path $temp -Force | Out-Null
        Copy-ChromaInstallTree -SourceRoot $SourceRoot -ContentRoot $ContentRoot -Destination $temp
        if (Test-Path -LiteralPath $Target) {
            Rename-Item -LiteralPath $Target -NewName $backupName -ErrorAction Stop
            $renamedOld = $true
        }
        Rename-Item -LiteralPath $temp -NewName $leaf -ErrorAction Stop
        $published = $true
        if ($renamedOld -and (Test-Path -LiteralPath $backup)) {
            Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop
        }
    }
    catch {
        if (-not $published) {
            if ($renamedOld -and -not (Test-Path -LiteralPath $Target) -and (Test-Path -LiteralPath $backup)) {
                Rename-Item -LiteralPath $backup -NewName $leaf -ErrorAction SilentlyContinue
            }
            if (Test-Path -LiteralPath $temp) {
                Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        throw
    }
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
        [string]$Documents,
        [string]$SourceRoot,
        [string]$ContentRoot
    )
    $docs = Get-ChromaDocumentsPath -Documents $Documents
    if (-not $SourceRoot) { $SourceRoot = $script:ChromaModuleRoot }
    if (-not $ContentRoot) { $ContentRoot = Get-ChromaRepoRoot }
    $manifest = Join-Path $SourceRoot 'Chroma.psd1'
    $version = Get-ChromaInstallVersionFromManifest -ManifestPath $manifest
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
    $skipped = New-Object System.Collections.Generic.List[string]
    $runningFromInstall = $false
    foreach ($target in $targets) {
        $moduleInside = Test-ChromaPathIsInside -Inner $script:ChromaModuleRoot -Outer $target
        $sourceInside = Test-ChromaPathIsInside -Inner $SourceRoot -Outer $target
        if ($moduleInside) { $runningFromInstall = $true }
        if ($moduleInside -or $sourceInside) {
            $skipped.Add($target)
            continue
        }
        if (-not $PSCmdlet.ShouldProcess($target, 'Install Chroma')) { continue }
        try {
            Publish-ChromaInstallFolder -SourceRoot $SourceRoot -ContentRoot $ContentRoot -Target $target
            $changed.Add($target)
        }
        catch {
            Stop-Chroma 3 $_.Exception.Message
        }
    }
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($skippedTarget in @($skipped)) {
        if ($skippedTarget) { $lines.Add('already installed (version ' + $version + ')') }
    }
    if ($changed.Count -gt 0) {
        $lines.Add('Chroma is installed for Windows PowerShell 5.1 and PowerShell 7.')
        $lines.Add($script:ChromaInstallNext)
    }
    if ($runningFromInstall) { $lines.Add($script:ChromaInstallUpdate) }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', ([bool]$WhatIfPreference))
        $payload.Add('version', $version)
        $payload.Add('installed', @($changed.ToArray()))
        $payload.Add('skipped', @($skipped.ToArray()))
        $payload.Add('messages', @($lines.ToArray()))
        if ($changed.Count -gt 0) { $payload.Add('next', $script:ChromaInstallNext) }
        if ($runningFromInstall) { $payload.Add('update', $script:ChromaInstallUpdate) }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    foreach ($line in @($lines)) {
        if ($line) { Write-Output $line }
    }
}
