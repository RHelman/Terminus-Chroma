$script:ChromaInstallNext = 'Open a new tab, then run chroma list to pick a theme.'
$script:ChromaInstallUpdate = 'To update, run git pull in your Terminus-Chroma folder, then .\install.ps1'
$script:ChromaUninstallDone = 'Chroma and its theme are gone. Your terminal is back to how it was.'
$script:ChromaUninstallMemory = 'This session still has Chroma loaded in memory.'
$script:ChromaUninstallFromFolder = 'Run .\install.ps1 -Uninstall from the Chroma folder to finish.'
$script:ChromaUninstallAgain = 'Close every PowerShell window, then run .\install.ps1 -Uninstall again to finish.'
$script:ChromaUninstallRemovedThemes = $false
$script:ChromaDeleteProbeReady = $false
# Tests set this in the module scope before a call. It is read at call time.
# The shipped module never reads CHROMA_INSTALL_FAULT, so that variable cannot
# arm a simulated failure for a normal install.
$script:ChromaInstallFault = ''

function Get-ChromaInstallFault {
    return [string]$script:ChromaInstallFault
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
        New-Item -ItemType Directory -Path $Destination -Force -ErrorAction Stop | Out-Null
    }
    foreach ($item in @(Get-ChildItem -LiteralPath $Source -Force -ErrorAction Stop)) {
        Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $Destination $item.Name) -Recurse -Force -ErrorAction Stop
    }
}

function Get-ChromaIoMessage {
    param($ErrorRecord, [string]$Path, [string]$Verb)
    if (-not $Verb) { $Verb = 'write' }
    $reason = ''
    if ($ErrorRecord -and $ErrorRecord.Exception -and $ErrorRecord.Exception.Message) {
        $reason = [string]$ErrorRecord.Exception.Message
    }
    $named = $Path
    if ($ErrorRecord -and $ErrorRecord.TargetObject) {
        $targetText = [string]$ErrorRecord.TargetObject
        if ($targetText) { $named = $targetText }
    }
    if ($named -and $reason -and ($reason.IndexOf($named) -ge 0)) { return $reason }
    if ($named -and $reason) { return ("Could not " + $Verb + " '" + $named + "'. " + $reason) }
    if ($named) { return ("Could not " + $Verb + " '" + $named + "'.") }
    if ($reason) { return $reason }
    return ("Could not " + $Verb + " the Chroma install.")
}

function Test-ChromaCanResolveLinkTarget {
    $existing = Get-Variable -Name ChromaCanResolveLink -Scope Script -ErrorAction Ignore
    if ($existing -and $null -ne $existing.Value) { return [bool]$existing.Value }
    $script:ChromaCanResolveLink = $false
    try {
        $method = [System.IO.Directory].GetMethod('ResolveLinkTarget')
        if ($method) { $script:ChromaCanResolveLink = $true }
    }
    catch { $script:ChromaCanResolveLink = $false }
    return [bool]$script:ChromaCanResolveLink
}

function Resolve-ChromaReparseLeaf {
    param([string]$Path)
    $full = $Path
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
            if ($item.FullName) { return [string]$item.FullName }
            return $full
        }
        $targetText = [string]$target
        if (-not [System.IO.Path]::IsPathRooted($targetText)) {
            $parent = Split-Path -Parent $full
            $targetText = Join-Path $parent $targetText
        }
        $resolved = [System.IO.Path]::GetFullPath($targetText)
        if ($resolved -eq $full) { return $full }
        $full = $resolved
    }
    return $full
}

function Resolve-ChromaLinkSegment {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $Path }
    if (Test-ChromaCanResolveLinkTarget) {
        $info = $null
        $isDir = $false
        try { $isDir = [System.IO.Directory]::Exists($Path) } catch { $isDir = $false }
        try {
            if ($isDir) { $info = [System.IO.Directory]::ResolveLinkTarget($Path, $true) }
            else { $info = [System.IO.File]::ResolveLinkTarget($Path, $true) }
        }
        catch { $info = $null }
        if ($info -and $info.FullName) { return [string]$info.FullName }
        return $Path
    }
    return (Resolve-ChromaReparseLeaf $Path)
}

function Join-ChromaResolvedChild {
    param([string]$Parent, [string]$Child)
    if ($Parent -eq '/') { return ('/' + $Child) }
    if ($Parent -eq '\') { return ('\' + $Child) }
    return (Join-Path $Parent $Child)
}

function Resolve-ChromaPathSegments {
    param([string]$Path)
    if (-not $Path) { return $Path }
    $root = [System.IO.Path]::GetPathRoot($Path)
    $rest = $Path
    if ($root -and $Path.StartsWith($root)) { $rest = $Path.Substring($root.Length) }
    # An untyped separator array binds to Split(char[], int). RemoveEmptyEntries
    # is 1, so that overload returns the path as a single piece. The char[]
    # cast plus an explicit count selects Split(char[], int, StringSplitOptions).
    $parts = @($rest.Split([char[]]@('\', '/'), [int]::MaxValue, [System.StringSplitOptions]::RemoveEmptyEntries))
    $current = $root
    if (-not $current) { $current = '' }
    foreach ($part in $parts) {
        if (-not $part) { continue }
        $next = Join-ChromaResolvedChild -Parent $current -Child $part
        if (Test-Path -LiteralPath $next) { $next = Resolve-ChromaLinkSegment $next }
        $current = $next
    }
    if (-not $current) { return $Path }
    return $current
}

function Get-ChromaFinalPathName {
    param([string]$Path)
    if (-not (Test-ChromaWindows)) { return '' }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    # Get-ChromaWindowsFinalPath passes GENERIC_READ from C#. Casting 0x80000000
    # to uint32 in PowerShell throws on 5.1, because that literal is a negative int.
    $text = $null
    try { $text = Get-ChromaWindowsFinalPath $Path }
    catch { return '' }
    if (-not $text) { return '' }
    return [string]$text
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
    if ($full -and (Test-Path -LiteralPath $full)) {
        if (Test-ChromaCanResolveLinkTarget) {
            $full = Resolve-ChromaPathSegments $full
        }
        else {
            $final = Get-ChromaFinalPathName $full
            if ($final) { $full = $final }
            else { $full = Resolve-ChromaPathSegments $full }
        }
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

function Get-ChromaInstallEditionName {
    param([string]$Target)
    # Use the path we were asked to write. Resolving a symlinked Modules folder
    # would drop WindowsPowerShell or PowerShell from the path, and the summary
    # would skip an edition that was actually installed.
    if (-not $Target) { return '' }
    $compare = $Target.Replace('\', '/').TrimEnd('/').ToLowerInvariant()
    if ($compare.Contains('/windowspowershell/')) { return 'Windows PowerShell 5.1' }
    if ($compare.Contains('/powershell/')) { return 'PowerShell 7' }
    return ''
}

function Format-ChromaInstalledEditionList {
    param([string[]]$Names)
    $items = @($Names | Where-Object { $_ })
    if ($items.Count -eq 0) { return '' }
    if ($items.Count -eq 1) { return [string]$items[0] }
    if ($items.Count -eq 2) { return ([string]$items[0] + ' and ' + [string]$items[1]) }
    $last = [string]$items[$items.Count - 1]
    $head = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt ($items.Count - 1); $i++) { $head.Add([string]$items[$i]) }
    return (([string]::Join(', ', $head.ToArray())) + ' and ' + $last)
}

function Get-ChromaUninstallFinishLine {
    param([bool]$FromInstallScript)
    if ($FromInstallScript) { return $script:ChromaUninstallAgain }
    return $script:ChromaUninstallFromFolder
}

function Get-ChromaRemovedVersionLabel {
    param([string]$VersionPath)
    if (-not $VersionPath) { return '' }
    $leaf = Split-Path -Leaf ([string]$VersionPath)
    if (-not $leaf) { return '' }
    # The two module roots share a version folder name. The edition keeps a
    # single uninstall from printing the same "removed Chroma 1.0.0" line twice.
    $compare = ([string]$VersionPath).Replace('\', '/').ToLowerInvariant()
    $edition = ''
    if ($compare.Contains('/windowspowershell/')) { $edition = 'Windows PowerShell' }
    elseif ($compare.Contains('/powershell/')) { $edition = 'PowerShell 7' }
    $label = 'removed Chroma ' + $leaf
    if ($edition) { $label = $label + ' (' + $edition + ')' }
    return $label
}

function Get-ChromaUninstallDoneLines {
    param($Stamps, $ProfilePaths, [bool]$RemovedState, [bool]$RemovedThemes, [string[]]$RemovedVersions)
    $done = New-Object System.Collections.Generic.List[string]
    $sawProfile = $false
    $sawSettings = $false
    if ($Stamps) {
        foreach ($stampPath in @($Stamps.Keys)) {
            if (-not $stampPath) { continue }
            $after = Get-ChromaContentStamp $stampPath
            if ([string]$after -ceq [string]$Stamps[$stampPath]) { continue }
            $isProfile = $false
            foreach ($profilePath in @($ProfilePaths)) {
                if ($profilePath -and ([string]$profilePath -eq [string]$stampPath)) { $isProfile = $true }
            }
            if ($isProfile) {
                $sawProfile = $true
            }
            else {
                $sawSettings = $true
            }
        }
    }
    if ($sawSettings) { $done.Add('restored settings.json') }
    if ($sawProfile) { $done.Add('removed the profile line') }
    if ($RemovedThemes) { $done.Add('removed imported themes') }
    if ($RemovedState) { $done.Add('removed saved state') }
    foreach ($versionPath in @($RemovedVersions)) {
        if (-not $versionPath) { continue }
        $label = Get-ChromaRemovedVersionLabel $versionPath
        if (-not $label) { continue }
        $known = $false
        foreach ($existing in @($done)) {
            if ([string]$existing -eq $label) { $known = $true }
        }
        if (-not $known) { $done.Add($label) }
    }
    return @($done.ToArray())
}

function Clear-ChromaRemovingCopies {
    param(
        [string]$Parent,
        [switch]$DuringUninstall,
        [switch]$FromInstallScript,
        [string[]]$Done
    )
    if (-not $Parent -or -not (Test-Path -LiteralPath $Parent)) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $Parent -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name -notlike '.*.removing-*') { continue }
        # A complete copy never receives this file, so a failed rename-back
        # survives the next install and uninstall. Only a folder whose delete
        # already started is removed.
        $marker = Join-Path $dir.FullName '.chroma-partial'
        if (-not (Test-Path -LiteralPath $marker)) { continue }
        try {
            if ((Get-ChromaInstallFault) -eq 'cleanup') {
                $script:ChromaInstallFault = ''
                throw 'Simulated cleanup failure.'
            }
            Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop
        }
        catch {
            $text = "A partly removed copy is left at " + $dir.FullName + ". It's safe to delete."
            if ($DuringUninstall) {
                $steps = @($Done | Where-Object { $_ })
                if ($steps.Count -gt 0) {
                    $lines = New-Object System.Collections.Generic.List[string]
                    $lines.Add($text)
                    $lines.Add('Already done:')
                    foreach ($step in $steps) { $lines.Add([string]$step) }
                    $lines.Add((Get-ChromaUninstallFinishLine -FromInstallScript ([bool]$FromInstallScript)))
                    $text = $lines.ToArray() -join "`n"
                }
                else {
                    $text = $text + ' ' + (Get-ChromaUninstallFinishLine -FromInstallScript ([bool]$FromInstallScript))
                }
            }
            Stop-Chroma 3 $text
        }
    }
}

function Clear-ChromaInstallTemps {
    param([string]$Parent, [string]$Version)
    Clear-ChromaRemovingCopies -Parent $Parent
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
    if ((Get-ChromaInstallFault) -eq 'copy') {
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
        New-Item -ItemType Directory -Path $parent -Force -ErrorAction Stop | Out-Null
    }
    Clear-ChromaInstallTemps -Parent $parent -Version $leaf
    $tempName = '.' + $leaf + '.tmp-' + [guid]::NewGuid().ToString('n')
    $backupName = '.' + $leaf + '.bak-' + [guid]::NewGuid().ToString('n')
    $temp = Join-Path $parent $tempName
    $backup = Join-Path $parent $backupName
    $renamedOld = $false
    $published = $false
    try {
        New-Item -ItemType Directory -Path $temp -Force -ErrorAction Stop | Out-Null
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
        $approvedModules = New-Object System.Collections.Generic.List[string]
        foreach ($target in $targets) {
            $moduleDir = Split-Path -Parent $target
            if (-not $moduleDir -or -not (Test-Path -LiteralPath $moduleDir)) { continue }
            if (Test-ChromaPathIsCheckout $moduleDir) { continue }
            $known = $false
            foreach ($existing in @($approvedModules)) {
                if ((ConvertTo-ChromaInstallComparePath $existing) -eq (ConvertTo-ChromaInstallComparePath $moduleDir)) {
                    $known = $true
                }
            }
            if ($known) { continue }
            if ($PSCmdlet.ShouldProcess($moduleDir, 'Uninstall Chroma')) {
                $approvedModules.Add($moduleDir)
            }
        }
        $versionDirs = New-Object System.Collections.Generic.List[string]
        foreach ($moduleDir in @($approvedModules)) {
            $blockedTree = Get-ChromaTreeRemovalBlock $moduleDir
            if ($blockedTree) {
                Stop-Chroma 3 ("Could not uninstall because '" + $blockedTree + "' cannot be written. Chroma was left in place.")
            }
            foreach ($versionDir in @(Get-ChromaInstalledVersionDirectories $moduleDir)) {
                $versionDirs.Add($versionDir)
            }
        }
        $removedVersions = New-Object System.Collections.Generic.List[string]
        if ($versionDirs.Count -gt 0) {
            $named = [string]$approvedModules[0]
            try {
                $stagedResult = Remove-ChromaStagedVersionDirs -VersionDirs $versionDirs.ToArray()
            }
            catch {
                Stop-Chroma 3 (Get-ChromaIoMessage -ErrorRecord $_ -Path $named -Verb 'remove')
            }
            $partial = @($stagedResult.Partial | Where-Object { $_ })
            $complete = @()
            if ($stagedResult.Complete) { $complete = @($stagedResult.Complete | Where-Object { $_ }) }
            if ($partial.Count -gt 0 -or $complete.Count -gt 0) {
                $already = @(Get-ChromaUninstallDoneLines -RemovedVersions @($stagedResult.Removed))
                $leftModules = New-Object System.Collections.Generic.List[string]
                foreach ($moduleDir in @($approvedModules)) {
                    if (Test-ChromaModuleDirLoadable $moduleDir) { $leftModules.Add([string]$moduleDir) }
                }
                Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $already -Left @($leftModules.ToArray()) -Partial $partial -Complete $complete)
            }
            foreach ($path in @($stagedResult.Removed)) {
                if ($path) {
                    $changed.Add([string]$path)
                    $removedVersions.Add([string]$path)
                }
            }
            foreach ($moduleDir in @($approvedModules)) { Remove-ChromaEmptyModuleDir $moduleDir }
        }
        $done = @(Get-ChromaUninstallDoneLines -RemovedVersions $removedVersions.ToArray())
        foreach ($moduleDir in @($approvedModules)) {
            Clear-ChromaRemovingCopies -Parent $moduleDir -DuringUninstall -Done $done
        }
        foreach ($moduleDir in @($approvedModules)) { Remove-ChromaEmptyModuleDir $moduleDir }
        $notices = New-Object System.Collections.Generic.List[string]
        if ($changed.Count -gt 0) { $notices.Add('Chroma was removed from the user module folders.') }
        foreach ($earlier in @(Get-ChromaEarlierCompleteCopies -ModuleDirs @($approvedModules.ToArray()))) {
            if ($earlier) { $notices.Add((Format-ChromaEarlierCompleteCopy -Path $earlier)) }
        }
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', ([bool]$WhatIfPreference))
            $payload.Add('uninstalled', @($changed.ToArray()))
            $payload.Add('messages', @($notices.ToArray()))
            Write-Output (ConvertTo-ChromaResultJson $payload)
            return
        }
        foreach ($notice in @($notices)) {
            if ($notice) { Write-ChromaHostMessage -Message $notice }
        }
        return
    }
    $skipped = New-Object System.Collections.Generic.List[string]
    $skippedRunning = New-Object System.Collections.Generic.List[string]
    $runningFromInstall = $false
    foreach ($target in $targets) {
        $moduleInside = Test-ChromaPathIsInside -Inner $script:ChromaModuleRoot -Outer $target
        $sourceInside = Test-ChromaPathIsInside -Inner $SourceRoot -Outer $target
        if ($moduleInside) { $runningFromInstall = $true }
        if ($moduleInside -or $sourceInside) {
            $skipped.Add($target)
            if ($moduleInside) { $skippedRunning.Add($target) }
            continue
        }
        if (-not $PSCmdlet.ShouldProcess($target, 'Install Chroma')) { continue }
        try {
            Publish-ChromaInstallFolder -SourceRoot $SourceRoot -ContentRoot $ContentRoot -Target $target
            $changed.Add($target)
        }
        catch {
            Stop-Chroma 3 (Get-ChromaIoMessage -ErrorRecord $_ -Path $target -Verb 'write')
        }
    }
    $lines = New-Object System.Collections.Generic.List[string]
    $writtenNames = New-Object System.Collections.Generic.List[string]
    foreach ($writtenTarget in @($changed)) {
        $writtenName = Get-ChromaInstallEditionName $writtenTarget
        if ($writtenName) { $writtenNames.Add($writtenName) }
    }
    $runningNotes = New-Object System.Collections.Generic.List[string]
    foreach ($runningTarget in @($skippedRunning)) {
        $runningName = Get-ChromaInstallEditionName $runningTarget
        if (-not $runningName) { continue }
        $runningNotes.Add($runningName + ' already has version ' + $version + ' (running copy).')
    }
    $summary = ''
    if ($writtenNames.Count -gt 0) {
        $summary = 'Installed for ' + (Format-ChromaInstalledEditionList -Names $writtenNames.ToArray()) + '.'
    }
    if ($summary -and $runningNotes.Count -gt 0) {
        $lines.Add($summary + ' ' + ([string]::Join(' ', $runningNotes.ToArray())))
    }
    elseif ($summary) {
        $lines.Add($summary)
    }
    else {
        foreach ($runningNote in @($runningNotes)) {
            if ($runningNote) { $lines.Add($runningNote) }
        }
    }
    if ($changed.Count -gt 0) {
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
        if ($line) { Write-ChromaHostMessage -Message $line }
    }
}

function Get-ChromaCheckoutRoot {
    $dir = $script:ChromaModuleRoot
    $guard = 0
    while ($dir -and $guard -lt 12) {
        $guard++
        if (Test-Path -LiteralPath (Join-Path $dir '.git')) { return $dir }
        $parent = Split-Path -Parent $dir
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return ''
}

function Test-ChromaPathIsCheckout {
    param([AllowNull()][string]$Path)
    $checkout = Get-ChromaCheckoutRoot
    if (-not $checkout -or -not $Path) { return $false }
    if (Test-ChromaPathIsInside -Inner $Path -Outer $checkout) { return $true }
    if (Test-ChromaPathIsInside -Inner $checkout -Outer $Path) { return $true }
    return $false
}

function Test-ChromaStateHasApply {
    param($State)
    if (-not $State) { return $false }
    foreach ($file in @(Get-ChromaDictValue $State 'files')) {
        if ($null -ne $file) { return $true }
    }
    return $false
}

function Get-ChromaAppliedProfilePaths {
    param($State)
    $paths = New-Object System.Collections.Generic.List[string]
    if (-not $State) { return @() }
    foreach ($file in @(Get-ChromaDictValue $State 'files')) {
        if ($null -eq $file) { continue }
        $kind = [string](Get-ChromaDictValue $file 'kind')
        if ($kind -ne 'profile') { continue }
        $path = [string](Get-ChromaDictValue $file 'path')
        if ($path) { $paths.Add($path) }
    }
    return @($paths.ToArray())
}

function Get-ChromaInstalledVersionDirectories {
    param([string]$ModuleDir)
    $found = New-Object System.Collections.Generic.List[string]
    if (-not $ModuleDir -or -not (Test-Path -LiteralPath $ModuleDir)) { return @() }
    foreach ($dir in @(Get-ChildItem -LiteralPath $ModuleDir -Force -Directory -ErrorAction SilentlyContinue)) {
        if (Test-ChromaModuleVersionName $dir.Name) { $found.Add($dir.FullName) }
    }
    return @($found.ToArray())
}

function Restore-ChromaStagedVersionDirs {
    param($Staged)
    # Staged records are pscustomobjects. A hashtable would enumerate as entries
    # and the rollback would not see the backup path. A rename-back failure is
    # returned. It is not swallowed, and the backup is not treated as restored.
    $failed = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Staged)) {
        if (-not $item) { continue }
        $backup = [string]$item.backup
        $leaf = [string]$item.leaf
        $parent = [string]$item.parent
        if (-not $backup -or -not $leaf -or -not $parent) { continue }
        $original = Join-Path $parent $leaf
        if ((Test-Path -LiteralPath $backup) -and -not (Test-Path -LiteralPath $original)) {
            try {
                # Test-only. A failed rename-back is added to $failed below and
                # the caller names the .removing- path. The catch is not empty.
                if ((Get-ChromaInstallFault) -eq 'rename-back') {
                    $script:ChromaInstallFault = ''
                    throw 'Could not rename the backup back.'
                }
                Rename-Item -LiteralPath $backup -NewName $leaf -ErrorAction Stop
            }
            catch {
                $failed.Add($backup)
            }
        }
    }
    return @($failed.ToArray())
}

function Set-ChromaPartialMarker {
    param([string]$Directory)
    # The marker is the only signal cleanup uses. Write it before the first
    # delete, never as part of the rename aside, so an untouched backup stays
    # unmarked.
    if (-not $Directory) { return }
    $marker = Join-Path $Directory '.chroma-partial'
    [System.IO.File]::WriteAllText($marker, '')
}

function Remove-ChromaStagedVersionDirs {
    param([string[]]$VersionDirs)
    # Rename every version folder aside before deleting any of them. A rename on
    # the same volume is atomic. Intact backups are renamed back if a later
    # step fails. A backup that delete already started is left under
    # .removing- and reported. It is not renamed back onto the module path.
    $staged = New-Object System.Collections.Generic.List[object]
    $removed = New-Object System.Collections.Generic.List[string]
    $partial = New-Object System.Collections.Generic.List[string]
    foreach ($versionDir in @($VersionDirs)) {
        if (-not $versionDir -or -not (Test-Path -LiteralPath $versionDir)) { continue }
        $parent = Split-Path -Parent $versionDir
        $leaf = Split-Path -Leaf $versionDir
        $backupName = '.' + $leaf + '.removing-' + [guid]::NewGuid().ToString('n')
        try {
            Rename-Item -LiteralPath $versionDir -NewName $backupName -ErrorAction Stop
        }
        catch {
            $complete = New-Object System.Collections.Generic.List[string]
            foreach ($path in @(Restore-ChromaStagedVersionDirs -Staged @($staged.ToArray()))) {
                if ($path) { $complete.Add([string]$path) }
            }
            if ($complete.Count -gt 0) {
                return [pscustomobject]@{
                    Removed  = @($removed.ToArray())
                    Partial  = @($partial.ToArray())
                    Complete = @($complete.ToArray())
                }
            }
            throw
        }
        $staged.Add([pscustomobject]@{
            parent = $parent
            leaf = $leaf
            backup = (Join-Path $parent $backupName)
            original = $versionDir
        })
    }
    $records = @($staged.ToArray())
    for ($index = 0; $index -lt $records.Count; $index++) {
        $record = $records[$index]
        $backup = [string]$record.backup
        $deleteFailed = $false
        $marked = $false
        $installFault = Get-ChromaInstallFault
        try {
            if ($installFault -eq 'partial-delete' -or $installFault -eq 'partial-then-rename-back') {
                if ($installFault -eq 'partial-then-rename-back') {
                    $script:ChromaInstallFault = 'rename-back'
                }
                else {
                    $script:ChromaInstallFault = ''
                }
                Set-ChromaPartialMarker -Directory $backup
                $marked = $true
                $manifest = Join-Path $backup 'Chroma.psd1'
                if (Test-Path -LiteralPath $manifest) {
                    Remove-Item -LiteralPath $manifest -Force -ErrorAction SilentlyContinue
                }
                $deleteFailed = $true
            }
            else {
                Set-ChromaPartialMarker -Directory $backup
                $marked = $true
                Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop
            }
        }
        catch {
            if (Test-Path -LiteralPath $backup) {
                $deleteFailed = $true
                $markerPath = Join-Path $backup '.chroma-partial'
                # A recursive delete can remove the marker and then fail. Put it
                # back so the next cleanup still recognizes a partial folder.
                if ($marked -and -not (Test-Path -LiteralPath $markerPath)) {
                    try { Set-ChromaPartialMarker -Directory $backup }
                    catch { $deleteFailed = $true }
                }
            }
        }
        if (-not (Test-Path -LiteralPath $backup)) {
            $removed.Add([string]$record.original)
            continue
        }
        if ($deleteFailed -or $marked) {
            $rest = New-Object System.Collections.Generic.List[object]
            $complete = New-Object System.Collections.Generic.List[string]
            for ($later = $index + 1; $later -lt $records.Count; $later++) {
                $rest.Add($records[$later])
            }
            foreach ($path in @(Restore-ChromaStagedVersionDirs -Staged @($rest.ToArray()))) {
                if ($path) { $complete.Add([string]$path) }
            }
            # No marker means delete never started. That folder is a complete
            # copy, and cleanup will not remove it.
            $markerPath = Join-Path $backup '.chroma-partial'
            if ($marked -or (Test-Path -LiteralPath $markerPath)) {
                $partial.Add($backup)
            }
            else {
                $complete.Add($backup)
            }
            return [pscustomobject]@{
                Removed  = @($removed.ToArray())
                Partial  = @($partial.ToArray())
                Complete = @($complete.ToArray())
            }
        }
    }
    return [pscustomobject]@{
        Removed  = @($removed.ToArray())
        Partial  = @($partial.ToArray())
        Complete = @()
    }
}

function Remove-ChromaEmptyModuleDir {
    param([string]$ModuleDir)
    if (-not $ModuleDir -or -not (Test-Path -LiteralPath $ModuleDir)) { return }
    if (Test-ChromaPathIsCheckout $ModuleDir) { return }
    $left = @(Get-ChildItem -LiteralPath $ModuleDir -Force -ErrorAction SilentlyContinue)
    if ($left.Count -eq 0) {
        Remove-Item -LiteralPath $ModuleDir -Force -ErrorAction SilentlyContinue
    }
}

function Get-ChromaImportedThemeCount {
    $library = Get-ChromaLibraryPath
    if (-not $library) { return 0 }
    $files = @(Get-ChromaThemeFilesIn -Root $library -Source 'installed' -Nested $true)
    return @($files).Count
}

function Format-ChromaKeptThemesMessage {
    param([int]$Count, [string]$Path)
    $noun = 'themes'
    $verb = 'are'
    $word = 'them'
    if ($Count -eq 1) {
        $noun = 'theme'
        $verb = 'is'
        $word = 'it'
    }
    return ('Your ' + $Count + ' imported ' + $noun + ' ' + $verb + ' still in ' + $Path + '. Reinstall anytime to use ' + $word + ', or run chroma uninstall -RemoveThemes to delete ' + $word + ' too.')
}

function Get-ChromaDirectoryProbeFailure {
    param([string]$Directory)
    if (-not $Directory -or -not (Test-Path -LiteralPath $Directory)) { return '' }
    $item = Get-Item -LiteralPath $Directory -Force -ErrorAction SilentlyContinue
    if (-not $item -or -not $item.PSIsContainer) { return '' }
    # Create a file and delete it. A directory can be read-only while the files
    # already in it are still writable, so opening those files is not enough.
    # A leftover probe is returned by its full path. The failure is not swallowed.
    $probe = Join-Path $item.FullName ('.chroma-probe-' + [guid]::NewGuid().ToString('n'))
    try {
        [System.IO.File]::WriteAllText($probe, 'ok')
    }
    catch {
        return $item.FullName
    }
    if ((Get-ChromaInstallFault) -eq 'probe-delete') {
        $script:ChromaInstallFault = ''
        return $probe
    }
    try {
        [System.IO.File]::Delete($probe)
    }
    catch {
        if (Test-Path -LiteralPath $probe) { return $probe }
    }
    if (Test-Path -LiteralPath $probe) { return $probe }
    return ''
}

function Test-ChromaDirectoryAcceptsChild {
    param([string]$Directory)
    return -not (Get-ChromaDirectoryProbeFailure $Directory)
}

function Initialize-ChromaDeleteProbe {
    if ($script:ChromaDeleteProbeReady) { return }
    $script:ChromaDeleteProbeReady = $true
    if ($env:OS -ne 'Windows_NT') { return }
    if ('ChromaDeleteProbe' -as [type]) { return }
    # Open the path for delete and write. The constants stay in C# so
    # PowerShell never casts a high bit value to uint32.
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ChromaDeleteProbe {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "CreateFileW")]
    static extern IntPtr CreateFile(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);
    public static bool CanOpenForDelete(string path, bool directory) {
        uint access = 0x40000000u | 0x00010000u;
        uint share = 0x00000001u | 0x00000002u | 0x00000004u;
        uint flags = 0u;
        if (directory) { flags = 0x02000000u; }
        IntPtr handle = CreateFile(path, access, share, IntPtr.Zero, 3u, flags, IntPtr.Zero);
        if (handle == IntPtr.Zero || handle == new IntPtr(-1)) { return false; }
        CloseHandle(handle);
        return true;
    }
}
'@
}

function Test-ChromaPathAcceptsRemoval {
    param([string]$Path, [bool]$Directory)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $true }
    if (-not $Directory) {
        try {
            $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
            $readOnlyProp = $item.PSObject.Properties['IsReadOnly']
            if ($readOnlyProp -and $item.IsReadOnly) { return $false }
        }
        catch { return $false }
    }
    if ($env:OS -eq 'Windows_NT') {
        Initialize-ChromaDeleteProbe
        try { return [ChromaDeleteProbe]::CanOpenForDelete($Path, $Directory) }
        catch { return $false }
    }
    if ($Directory) {
        # This runtime cannot open a directory for delete. Creating and deleting
        # a child is the stand-in, and the probe file is removed before return.
        return (Test-ChromaDirectoryAcceptsChild $Path)
    }
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, $share)
        $stream.Dispose()
        return $true
    }
    catch { return $false }
}

function Get-ChromaTreeRemovalBlock {
    param([string]$Root)
    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) { return '' }
    # Every file and directory is opened for delete and write. A locked child
    # such as themes/ember stops uninstall before any folder is renamed.
    # On this runtime a directory probe is a file that is created and deleted.
    # If that file remains, its path is the failure, not the directory.
    if ($env:OS -eq 'Windows_NT') {
        if (-not (Test-ChromaPathAcceptsRemoval -Path $Root -Directory $true)) { return $Root }
    }
    else {
        $probeFailure = Get-ChromaDirectoryProbeFailure $Root
        if ($probeFailure) { return $probeFailure }
    }
    foreach ($child in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue)) {
        if ($child.PSIsContainer) {
            $nested = Get-ChromaTreeRemovalBlock $child.FullName
            if ($nested) { return $nested }
        }
        elseif (-not (Test-ChromaPathAcceptsRemoval -Path $child.FullName -Directory $false)) {
            return $child.FullName
        }
    }
    return ''
}

function Add-ChromaUninstallProbeDirectory {
    param($Directories, [AllowNull()][string]$Directory)
    if (-not $Directory -or -not (Test-Path -LiteralPath $Directory)) { return }
    $item = Get-Item -LiteralPath $Directory -Force -ErrorAction SilentlyContinue
    if (-not $item -or -not $item.PSIsContainer) { return }
    if (Test-ChromaPathIsCheckout $item.FullName) { return }
    foreach ($existing in @($Directories)) {
        if ((ConvertTo-ChromaInstallComparePath $existing) -eq (ConvertTo-ChromaInstallComparePath $item.FullName)) { return }
    }
    $Directories.Add($item.FullName)
}

function Get-ChromaUninstallParentProbeFailure {
    param($State, $ModuleDirs, [string]$StatePath)
    # The profile folder, the state folder, settings.json's folder, and each
    # module root. A writable file in a read-only folder still cannot be
    # replaced, because the write uses a temporary file beside it.
    $parents = New-Object System.Collections.Generic.List[string]
    if ($State) {
        foreach ($file in @(Get-ChromaDictValue $State 'files')) {
            if ($null -eq $file) { continue }
            $kind = [string](Get-ChromaDictValue $file 'kind')
            if ($kind -ne 'profile' -and $kind -ne 'settings') { continue }
            $path = [string](Get-ChromaDictValue $file 'path')
            if ($path) { Add-ChromaUninstallProbeDirectory $parents (Split-Path -Parent $path) }
        }
    }
    if ($StatePath -and (Test-Path -LiteralPath $StatePath)) {
        Add-ChromaUninstallProbeDirectory $parents (Split-Path -Parent $StatePath)
    }
    foreach ($moduleDir in @($ModuleDirs)) {
        if (-not $moduleDir -or (Test-ChromaPathIsCheckout $moduleDir)) { continue }
        Add-ChromaUninstallProbeDirectory $parents $moduleDir
    }
    foreach ($parent in @($parents)) {
        $probeFailure = Get-ChromaDirectoryProbeFailure $parent
        if ($probeFailure) { return $probeFailure }
    }
    return ''
}

function Get-ChromaRecordedFolderPath {
    param($State, [string]$StatePath)
    if ($State) {
        foreach ($recordedFile in @(Get-ChromaDictValue $State 'files')) {
            if ($null -eq $recordedFile) { continue }
            $recordedPath = [string](Get-ChromaDictValue $recordedFile 'path')
            if ($recordedPath -and (Test-Path -LiteralPath $recordedPath -PathType Container)) {
                return $recordedPath
            }
        }
    }
    if ($StatePath -and (Test-Path -LiteralPath $StatePath -PathType Container)) {
        return $StatePath
    }
    return ''
}

function Get-ChromaUninstallWritableFailure {
    param($State, $ModuleDirs, [string]$StatePath, [string]$LibraryPath, [bool]$RemoveThemes)
    $parentFailure = Get-ChromaUninstallParentProbeFailure -State $State -ModuleDirs $ModuleDirs -StatePath $StatePath
    if ($parentFailure) { return $parentFailure }
    if ($State) {
        foreach ($file in @(Get-ChromaDictValue $State 'files')) {
            if ($null -eq $file) { continue }
            $path = [string](Get-ChromaDictValue $file 'path')
            if (-not $path) { continue }
            if (-not (Test-ChromaPathAcceptsRemoval -Path $path -Directory $false)) { return $path }
        }
    }
    # Probe the state file itself. A writable folder still cannot record the
    # restored hash when state.json is read-only, and the retry then warns
    # that settings.json was edited after apply.
    if ($StatePath -and (Test-Path -LiteralPath $StatePath) -and -not (Test-ChromaPathIsCheckout $StatePath)) {
        if (-not (Test-ChromaPathAcceptsRemoval -Path $StatePath -Directory $false)) { return $StatePath }
    }
    if ($RemoveThemes -and $LibraryPath -and (Test-Path -LiteralPath $LibraryPath) -and -not (Test-ChromaPathIsCheckout $LibraryPath)) {
        $parent = Split-Path -Parent $LibraryPath
        if (-not (Test-ChromaPathAcceptsRemoval -Path $LibraryPath -Directory $true)) { return $LibraryPath }
        if (-not (Test-ChromaPathAcceptsRemoval -Path $parent -Directory $true)) { return $LibraryPath }
    }
    foreach ($moduleDir in @($ModuleDirs)) {
        if (-not $moduleDir -or -not (Test-Path -LiteralPath $moduleDir)) { continue }
        if (Test-ChromaPathIsCheckout $moduleDir) { continue }
        $parent = Split-Path -Parent $moduleDir
        if (-not (Test-ChromaPathAcceptsRemoval -Path $parent -Directory $true)) { return $moduleDir }
        $blockedTree = Get-ChromaTreeRemovalBlock $moduleDir
        if ($blockedTree) { return $blockedTree }
    }
    return ''
}

function Get-ChromaContentStamp {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '<missing>' }
    try { return [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path)) }
    catch { return '<unreadable>' }
}

function Get-ChromaRemovingVersionLabel {
    param([string]$Path)
    $leaf = Split-Path -Leaf ([string]$Path)
    $marker = '.removing-'
    $at = $leaf.LastIndexOf($marker)
    if ($leaf.StartsWith('.') -and $at -gt 1) {
        return $leaf.Substring(1, $at - 1)
    }
    return $leaf
}

function Get-ChromaEarlierCompleteCopies {
    param([string[]]$ModuleDirs)
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($moduleDir in @($ModuleDirs)) {
        if (-not $moduleDir -or -not (Test-Path -LiteralPath $moduleDir)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $moduleDir -Force -Directory -ErrorAction SilentlyContinue)) {
            if ($dir.Name -notlike '.*.removing-*') { continue }
            $marker = Join-Path $dir.FullName '.chroma-partial'
            if (Test-Path -LiteralPath $marker) { continue }
            $found.Add($dir.FullName)
        }
    }
    return @($found.ToArray())
}

function Format-ChromaEarlierCompleteCopy {
    param([string]$Path)
    $version = Get-ChromaRemovingVersionLabel $Path
    return ('A complete copy from an earlier uninstall is still at ' + $Path + '. Delete it, or rename it to ' + $version + ' to use it again.')
}

function Test-ChromaModuleDirLoadable {
    param([string]$ModuleDir)
    if (-not $ModuleDir -or -not (Test-Path -LiteralPath $ModuleDir)) { return $false }
    if (Test-ChromaManifestFile (Join-Path $ModuleDir 'Chroma.psd1')) { return $true }
    foreach ($versionDir in @(Get-ChromaInstalledVersionDirectories $ModuleDir)) {
        if (Test-ChromaManifestFile (Join-Path $versionDir 'Chroma.psd1')) { return $true }
    }
    return $false
}

function Test-ChromaLeftNamesCopy {
    param([string]$Item, [string]$CopyPath)
    if (-not $Item -or -not $CopyPath) { return $false }
    if ($Item -eq $CopyPath) { return $true }
    # Match the version folder this copy was renamed from. The module root can
    # still hold another intact version, so it is not this copy.
    $version = Get-ChromaRemovingVersionLabel $CopyPath
    $parent = Split-Path -Parent $CopyPath
    if (-not $parent -or -not $version) { return $false }
    $versionDir = Join-Path $parent $version
    if ($Item -eq $versionDir) { return $true }
    if ($Item -eq ('module ' + $versionDir)) { return $true }
    return $false
}

function Format-ChromaUninstallStopped {
    param(
        [string[]]$Changed,
        [string[]]$Left,
        [string[]]$Partial,
        [string[]]$Complete,
        [bool]$FromInstallScript
    )
    $changedItems = @($Changed | Where-Object { $_ })
    $partialItems = @($Partial | Where-Object { $_ })
    $completeItems = @($Complete | Where-Object { $_ })
    $copies = New-Object System.Collections.Generic.List[string]
    foreach ($path in $partialItems) { if ($path) { $copies.Add([string]$path) } }
    foreach ($path in $completeItems) { if ($path) { $copies.Add([string]$path) } }
    $leftKept = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Left | Where-Object { $_ })) {
        $named = $false
        foreach ($path in $copies) {
            if (Test-ChromaLeftNamesCopy -Item ([string]$item) -CopyPath ([string]$path)) { $named = $true }
        }
        if (-not $named) { $leftKept.Add([string]$item) }
    }
    $sentences = New-Object System.Collections.Generic.List[string]
    $sentences.Add('Uninstall stopped.')
    # Nothing changed: leave this sentence out. Do not print "Already changed: nothing".
    if ($changedItems.Count -gt 0) {
        $sentences.Add('Already changed: ' + ([string]::Join(', ', $changedItems)) + '.')
    }
    # Nothing left: leave this sentence out, the same way an empty change list
    # leaves out "Already changed". A complete copy is not listed here. Its
    # path is printed once, in the "A complete copy is at" sentence. A partly
    # removed copy is not listed here either.
    if ($leftKept.Count -gt 0) {
        $sentences.Add('Still in place: ' + ([string]::Join(', ', $leftKept.ToArray())) + '.')
    }
    foreach ($path in $partialItems) {
        $sentences.Add("A partly removed copy is left at " + $path + ". It's safe to delete.")
    }
    foreach ($path in $completeItems) {
        $version = Get-ChromaRemovingVersionLabel $path
        $sentences.Add('A complete copy is at ' + $path + '. Rename it to ' + $version + ' to use it again.')
    }
    $text = [string]::Join(' ', $sentences.ToArray())
    # A preflight stop never reaches here. Omit the closing line when nothing
    # changed and no .removing- copy was left behind.
    if ($changedItems.Count -gt 0 -or $copies.Count -gt 0) {
        $text = $text + ' ' + (Get-ChromaUninstallFinishLine -FromInstallScript $FromInstallScript)
    }
    return $text
}

function Get-ChromaUninstallRemainder {
    param([string]$StatePath, $ModuleDirs, $Extra)
    $left = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Extra)) {
        if ($item) { $left.Add([string]$item) }
    }
    if ($StatePath -and (Test-Path -LiteralPath $StatePath)) {
        $left.Add('Chroma state ' + $StatePath)
    }
    foreach ($moduleDir in @($ModuleDirs)) {
        if (-not $moduleDir -or -not (Test-Path -LiteralPath $moduleDir)) { continue }
        if (Test-ChromaPathIsCheckout $moduleDir) { continue }
        # A .removing- folder is not a loadable install. Name the module only
        # when a version folder can still be imported.
        if (-not (Test-ChromaModuleDirLoadable $moduleDir)) { continue }
        $left.Add('module ' + $moduleDir)
    }
    return @($left.ToArray())
}

function Remove-ChromaStateFolder {
    param([switch]$RemoveThemes)
    $script:ChromaUninstallRemovedThemes = $false
    $removed = $false
    $library = Get-ChromaLibraryPath
    if ($RemoveThemes -and $library -and (Test-Path -LiteralPath $library) -and -not (Test-ChromaPathIsCheckout $library)) {
        Remove-Item -LiteralPath $library -Recurse -Force -ErrorAction Stop
        $script:ChromaUninstallRemovedThemes = $true
        $removed = $true
    }
    if ((Get-ChromaInstallFault) -eq 'state') {
        throw 'Simulated state removal failure.'
    }
    $state = Get-ChromaStatePath
    if ($state -and (Test-Path -LiteralPath $state) -and -not (Test-ChromaPathIsCheckout $state)) {
        Remove-Item -LiteralPath $state -Force -ErrorAction Stop
        $removed = $true
    }
    return $removed
}

function Uninstall-ChromaModule {
    <#
    .SYNOPSIS
        Undoes the applied theme, then removes the installed Chroma module and its state.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [switch]$Json,
        [switch]$RemoveThemes,
        [switch]$FromInstallScript,
        [string]$Documents
    )
    Enter-ChromaErrorCall -Cmdlet $PSCmdlet
    Enter-ChromaDirectCall
    try {
    Reset-ChromaUndoAttempt
    $docs = Get-ChromaDocumentsPath -Documents $Documents
    $version = Get-ChromaInstallVersionFromManifest -ManifestPath (Get-ChromaModuleManifestPath)
    $targets = @(Get-ChromaInstallTargets -Documents $docs -Version $version)
    $moduleDirs = New-Object System.Collections.Generic.List[string]
    foreach ($target in $targets) {
        $moduleDir = Split-Path -Parent $target
        if (-not $moduleDir) { continue }
        $known = $false
        foreach ($existing in @($moduleDirs)) {
            if ((ConvertTo-ChromaInstallComparePath $existing) -eq (ConvertTo-ChromaInstallComparePath $moduleDir)) {
                $known = $true
            }
        }
        if (-not $known) { $moduleDirs.Add($moduleDir) }
    }
    $state = $null
    $statePath = Get-ChromaStatePath
    if ($statePath -and (Test-Path -LiteralPath $statePath)) {
        try { $state = Read-ChromaState }
        catch {
            Stop-Chroma 3 (Get-ChromaIoMessage -ErrorRecord $_ -Path $statePath -Verb 'read')
        }
    }
    $hasApply = Test-ChromaStateHasApply $state
    $profilePaths = @(Get-ChromaAppliedProfilePaths $state)
    $libraryPath = Get-ChromaLibraryPath
    $importedCount = Get-ChromaImportedThemeCount
    $plan = New-Object System.Collections.Generic.List[string]
    if ($hasApply) { $plan.Add('Undo the theme, window theme, session colors, and profile line') }
    if ($RemoveThemes -and $importedCount -gt 0) {
        $plan.Add('Remove imported themes from ' + $libraryPath)
    }
    elseif ($importedCount -gt 0) {
        $plan.Add('Keep imported themes in ' + $libraryPath)
    }
    if ($statePath -and (Test-Path -LiteralPath $statePath)) {
        $plan.Add('Remove Chroma state')
    }
    foreach ($moduleDir in @($moduleDirs)) {
        if (-not (Test-Path -LiteralPath $moduleDir)) { continue }
        if (Test-ChromaPathIsCheckout $moduleDir) {
            $plan.Add('Leave the repository checkout in place')
            continue
        }
        $plan.Add('Remove ' + $moduleDir)
    }
    # A recorded settings file that is a folder fails before -WhatIf prints a plan.
    $recordedFolder = Get-ChromaRecordedFolderPath -State $state -StatePath $statePath
    if ($recordedFolder) {
        Stop-Chroma 3 ("Can't read '" + $recordedFolder + "' because it's a folder, not a file.")
    }
    if (-not $PSCmdlet.ShouldProcess('Chroma', 'Uninstall')) {
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', $true)
            $payload.Add('plan', @($plan.ToArray()))
            $payload.Add('undone', $false)
            $payload.Add('uninstalled', @())
            Write-Output (ConvertTo-ChromaResultJson $payload)
            return
        }
        foreach ($planLine in @($plan)) {
            if ($planLine) { Write-ChromaHostMessage -Message ('What if: ' + $planLine) }
        }
        return
    }
    $blocked = Get-ChromaUninstallWritableFailure -State $state -ModuleDirs $moduleDirs -StatePath $statePath -LibraryPath $libraryPath -RemoveThemes ([bool]$RemoveThemes)
    if ($blocked) {
        $blockedFolder = Get-ChromaRecordedFolderPath -State $state -StatePath $statePath
        if ($blockedFolder -and (Test-ChromaSameSettingsPath $blockedFolder $blocked)) {
            Stop-Chroma 3 ("Can't read '" + $blocked + "' because it's a folder, not a file.")
        }
        Stop-Chroma 3 ("Could not uninstall because '" + $blocked + "' cannot be written. Chroma was left in place.")
    }
    $stamps = @{}
    if ($state) {
        foreach ($file in @(Get-ChromaDictValue $state 'files')) {
            if ($null -eq $file) { continue }
            $stampPath = [string](Get-ChromaDictValue $file 'path')
            if ($stampPath) { $stamps[$stampPath] = (Get-ChromaContentStamp $stampPath) }
        }
    }
    if ($hasApply) {
        $undoOutput = @()
        try {
            $undoOutput = @(Restore-ChromaTheme -Json:$Json -Confirm:$false -SuppressModuleWarning -GoneSettingsAction uninstall -ErrorAction Continue)
        }
        catch {
            $changed = @(Get-ChromaUninstallDoneLines -Stamps $stamps -ProfilePaths $profilePaths)
            if (@($changed | Where-Object { $_ }).Count -eq 0) { throw }
            $unchanged = New-Object System.Collections.Generic.List[string]
            foreach ($stampPath in @($stamps.Keys)) {
                $after = Get-ChromaContentStamp $stampPath
                if ([string]$after -cne [string]$stamps[$stampPath]) { continue }
                if (Test-Path -LiteralPath $stampPath) { $unchanged.Add([string]$stampPath) }
            }
            $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs -Extra $unchanged.ToArray())
            Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed -Left $left -FromInstallScript ([bool]$FromInstallScript))
        }
        $undoExit = 0
        if (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore) {
            $undoExit = [int]$global:LASTEXITCODE
        }
        if ($script:ChromaUndoEntryFailed -or $undoExit -ne 0) {
            # Per-entry errors and other undo failures already say what happened.
            # Keep that text, including -Json, and do not add the success line.
            # A later uninstall finds the same saved tab and prints it again.
            if ($undoExit -le 0) { $global:LASTEXITCODE = 3 }
            if (-not $script:ChromaInsideCli -and $script:ChromaDirectErrorLine) {
                Write-ChromaOrdinaryError -Message ([string]$script:ChromaDirectErrorLine) -RecommendedAction ([string]$script:ChromaDirectErrorAction) -Cmdlet $PSCmdlet -ErrorId ([string]$script:ChromaDirectErrorId) -Category $script:ChromaDirectErrorCategory -TargetObject $script:ChromaDirectErrorTarget
                return
            }
            $emittedUndo = $false
            foreach ($undoItem in @($undoOutput)) {
                if ($null -ne $undoItem -and "$undoItem" -ne '') {
                    Write-Output $undoItem
                    $emittedUndo = $true
                }
            }
            if ($script:ChromaUndoEntryFailed -or $emittedUndo) { return }
        }
        if ([int]$global:LASTEXITCODE -ne 0) {
            $code = [int]$global:LASTEXITCODE
            if ($code -le 0) { $code = 3 }
            $undoChanged = New-Object System.Collections.Generic.List[string]
            foreach ($stampPath in @($stamps.Keys)) {
                $after = Get-ChromaContentStamp $stampPath
                if ([string]$after -cne [string]$stamps[$stampPath]) { $undoChanged.Add([string]$stampPath) }
            }
            $message = 'Could not undo the theme, so the installed module was left in place.'
            if ($undoChanged.Count -gt 0) {
                $message = $message + ' ' + (Get-ChromaUninstallFinishLine -FromInstallScript ([bool]$FromInstallScript))
            }
            Stop-Chroma $code $message
        }
        foreach ($profilePath in @($profilePaths)) {
            if (-not $profilePath -or -not (Test-Path -LiteralPath $profilePath)) { continue }
            $profileText = [System.IO.File]::ReadAllText($profilePath)
            if ($profileText.Contains('# chroma:active')) {
                $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs -Extra @($profilePath))
                $changed = @(Get-ChromaUninstallDoneLines -Stamps $stamps -ProfilePaths $profilePaths)
                Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed -Left $left -FromInstallScript ([bool]$FromInstallScript))
            }
        }
    }
    $removedState = $false
    $hadStateFile = $false
    if ($statePath -and (Test-Path -LiteralPath $statePath)) { $hadStateFile = $true }
    try {
        $removedState = [bool](Remove-ChromaStateFolder -RemoveThemes:$RemoveThemes)
    }
    catch {
        # $HOME is automatic and variable names are case-insensitive, so $home
        # would name the user profile. Report Chroma's state file, or its home.
        $stateTarget = $statePath
        if (-not $stateTarget) { $stateTarget = Get-ChromaHome }
        $changed = @(Get-ChromaUninstallDoneLines -Stamps $stamps -ProfilePaths $profilePaths -RemovedThemes ([bool]$script:ChromaUninstallRemovedThemes))
        $left = @(Get-ChromaUninstallRemainder -StatePath $stateTarget -ModuleDirs $moduleDirs)
        Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed -Left $left -FromInstallScript ([bool]$FromInstallScript))
    }
    $stateFileRemoved = $false
    if ($hadStateFile -and $statePath -and -not (Test-Path -LiteralPath $statePath)) { $stateFileRemoved = $true }
    $done = @(Get-ChromaUninstallDoneLines -Stamps $stamps -ProfilePaths $profilePaths -RemovedState $stateFileRemoved -RemovedThemes ([bool]$script:ChromaUninstallRemovedThemes))
    $removed = New-Object System.Collections.Generic.List[string]
    $removedRunning = $false
    foreach ($moduleDir in @($moduleDirs)) {
        if (-not $moduleDir -or -not (Test-Path -LiteralPath $moduleDir)) { continue }
        if (Test-ChromaPathIsCheckout $moduleDir) { continue }
        Clear-ChromaRemovingCopies -Parent $moduleDir -DuringUninstall -FromInstallScript:$FromInstallScript -Done $done
    }
    $versionDirs = New-Object System.Collections.Generic.List[string]
    foreach ($moduleDir in @($moduleDirs)) {
        if (-not (Test-Path -LiteralPath $moduleDir)) { continue }
        if (Test-ChromaPathIsCheckout $moduleDir) { continue }
        if (Test-ChromaPathIsInside -Inner $script:ChromaModuleRoot -Outer $moduleDir) { $removedRunning = $true }
        foreach ($versionDir in @(Get-ChromaInstalledVersionDirectories $moduleDir)) {
            $versionDirs.Add($versionDir)
        }
    }
    try {
        $stagedResult = Remove-ChromaStagedVersionDirs -VersionDirs $versionDirs.ToArray()
    }
    catch {
        $changed = @(Get-ChromaUninstallDoneLines -Stamps $stamps -ProfilePaths $profilePaths -RemovedState $stateFileRemoved -RemovedThemes ([bool]$script:ChromaUninstallRemovedThemes))
        $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs)
        Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed -Left $left -FromInstallScript ([bool]$FromInstallScript))
    }
    $partial = @($stagedResult.Partial | Where-Object { $_ })
    $complete = @()
    if ($stagedResult.Complete) { $complete = @($stagedResult.Complete | Where-Object { $_ }) }
    if ($partial.Count -gt 0 -or $complete.Count -gt 0) {
        $changed = @(Get-ChromaUninstallDoneLines -Stamps $stamps -ProfilePaths $profilePaths -RemovedState $stateFileRemoved -RemovedThemes ([bool]$script:ChromaUninstallRemovedThemes) -RemovedVersions @($stagedResult.Removed))
        $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs)
        Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed -Left $left -Partial $partial -Complete $complete -FromInstallScript ([bool]$FromInstallScript))
    }
    foreach ($path in @($stagedResult.Removed)) {
        if ($path) { $removed.Add([string]$path) }
    }
    foreach ($moduleDir in @($moduleDirs)) { Remove-ChromaEmptyModuleDir $moduleDir }
    $keptThemes = 0
    if (-not $RemoveThemes) { $keptThemes = Get-ChromaImportedThemeCount }
    $lines = New-Object System.Collections.Generic.List[string]
    if ($removedRunning) { $lines.Add($script:ChromaUninstallMemory) }
    $lines.Add($script:ChromaUninstallDone)
    foreach ($earlier in @(Get-ChromaEarlierCompleteCopies -ModuleDirs @($moduleDirs.ToArray()))) {
        if ($earlier) { $lines.Add((Format-ChromaEarlierCompleteCopy -Path $earlier)) }
    }
    if ($keptThemes -gt 0) {
        $lines.Add((Format-ChromaKeptThemesMessage -Count $keptThemes -Path $libraryPath))
    }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', $false)
        $payload.Add('undone', [bool]$hasApply)
        $payload.Add('uninstalled', @($removed.ToArray()))
        $payload.Add('removedState', [bool]$removedState)
        $payload.Add('removedThemes', [bool]($RemoveThemes -and $importedCount -gt 0))
        $payload.Add('keptThemes', [int]$keptThemes)
        if ($keptThemes -gt 0) { $payload.Add('themesPath', [string]$libraryPath) }
        $payload.Add('messages', @($lines.ToArray()))
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    foreach ($line in @($lines)) {
        if ($line) { Write-ChromaHostMessage -Message $line }
    }
    }
    finally {
        Exit-ChromaDirectCall
        Exit-ChromaErrorCall
    }
}
