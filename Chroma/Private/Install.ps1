$script:ChromaInstallNext = 'Open a new tab, then run chroma list to pick a theme.'
$script:ChromaInstallUpdate = 'To update, run git pull in your Terminus-Chroma folder, then .\install.ps1'
$script:ChromaUninstallDone = 'Chroma and its theme are gone. Your terminal is back to how it was.'
$script:ChromaUninstallMemory = 'This session still has Chroma loaded in memory.'
$script:ChromaUninstallFromFolder = 'Run .\install.ps1 -Uninstall from the Chroma folder to finish.'
$script:ChromaUninstallAgain = 'Close every PowerShell window, then run .\install.ps1 -Uninstall again to finish.'
$script:ChromaUninstallRemovedThemes = $false
$script:ChromaDeleteProbeReady = $false
# ChromaInstallFault is test-only. Production leaves it empty.
# install.ps1 reloads the module, so a child test sets CHROMA_INSTALL_FAULT
# and that value is copied in once at load.
if ($env:CHROMA_INSTALL_FAULT) {
    $script:ChromaInstallFault = [string]$env:CHROMA_INSTALL_FAULT
}
elseif (-not (Get-Variable -Name ChromaInstallFault -Scope Script -ErrorAction Ignore)) {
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

function Clear-ChromaRemovingCopies {
    param(
        [string]$Parent,
        [switch]$DuringUninstall,
        [switch]$FromInstallScript
    )
    if (-not $Parent -or -not (Test-Path -LiteralPath $Parent)) { return }
    foreach ($dir in @(Get-ChildItem -LiteralPath $Parent -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name -notlike '.*.removing-*') { continue }
        try {
            Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop
        }
        catch {
            $text = "A partly removed copy is left at " + $dir.FullName + ". It's safe to delete."
            if ($DuringUninstall) {
                $text = $text + ' ' + (Get-ChromaUninstallFinishLine -FromInstallScript ([bool]$FromInstallScript))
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
        if ($versionDirs.Count -gt 0) {
            $named = [string]$approvedModules[0]
            try {
                $stagedResult = Remove-ChromaStagedVersionDirs -VersionDirs $versionDirs.ToArray()
            }
            catch {
                Stop-Chroma 3 (Get-ChromaIoMessage -ErrorRecord $_ -Path $named -Verb 'remove')
            }
            $partial = @($stagedResult.Partial | Where-Object { $_ })
            if ($partial.Count -gt 0) {
                $already = New-Object System.Collections.Generic.List[string]
                foreach ($path in @($stagedResult.Removed)) {
                    if ($path) { $already.Add('removed module ' + [string]$path) }
                }
                Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $already.ToArray() -Left @($approvedModules.ToArray()) -Partial $partial)
            }
            foreach ($path in @($stagedResult.Removed)) {
                if ($path) { $changed.Add([string]$path) }
            }
            foreach ($moduleDir in @($approvedModules)) { Remove-ChromaEmptyModuleDir $moduleDir }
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
        if ($changed.Count -gt 0) { Write-ChromaHostMessage -Message 'Chroma was removed from the user module folders.' }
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
                if ($script:ChromaInstallFault -eq 'rename-back') {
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
            foreach ($path in @(Restore-ChromaStagedVersionDirs -Staged @($staged.ToArray()))) {
                if ($path) { $partial.Add([string]$path) }
            }
            if ($partial.Count -gt 0) {
                return [pscustomobject]@{ Removed = @($removed.ToArray()); Partial = @($partial.ToArray()) }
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
        if ($script:ChromaInstallFault -eq 'partial-delete' -or $script:ChromaInstallFault -eq 'partial-then-rename-back') {
            if ($script:ChromaInstallFault -eq 'partial-then-rename-back') {
                $script:ChromaInstallFault = 'rename-back'
            }
            else {
                $script:ChromaInstallFault = ''
            }
            $manifest = Join-Path $backup 'Chroma.psd1'
            if (Test-Path -LiteralPath $manifest) {
                Remove-Item -LiteralPath $manifest -Force -ErrorAction SilentlyContinue
            }
            $deleteFailed = $true
        }
        else {
            try {
                Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop
            }
            catch {
                if (Test-Path -LiteralPath $backup) { $deleteFailed = $true }
            }
        }
        if (-not (Test-Path -LiteralPath $backup)) {
            $removed.Add([string]$record.original)
            continue
        }
        if ($deleteFailed) {
            $partial.Add($backup)
            $rest = New-Object System.Collections.Generic.List[object]
            for ($later = $index + 1; $later -lt $records.Count; $later++) {
                $rest.Add($records[$later])
            }
            foreach ($path in @(Restore-ChromaStagedVersionDirs -Staged @($rest.ToArray()))) {
                if ($path) { $partial.Add([string]$path) }
            }
            return [pscustomobject]@{ Removed = @($removed.ToArray()); Partial = @($partial.ToArray()) }
        }
    }
    return [pscustomobject]@{ Removed = @($removed.ToArray()); Partial = @($partial.ToArray()) }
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

function Test-ChromaDirectoryAcceptsChild {
    param([string]$Directory)
    if (-not $Directory -or -not (Test-Path -LiteralPath $Directory)) { return $false }
    $probe = Join-Path $Directory ('.chroma-probe-' + [guid]::NewGuid().ToString('n'))
    $created = $false
    try {
        [System.IO.File]::WriteAllText($probe, 'ok')
        $created = $true
        [System.IO.File]::Delete($probe)
        $created = $false
        return $true
    }
    catch {
        return $false
    }
    finally {
        if ($created -and (Test-Path -LiteralPath $probe)) {
            try { [System.IO.File]::Delete($probe) } catch { }
        }
    }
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
    if (-not (Test-ChromaPathAcceptsRemoval -Path $Root -Directory $true)) { return $Root }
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

function Get-ChromaUninstallWritableFailure {
    param($State, $ModuleDirs, [string]$StatePath, [string]$LibraryPath, [bool]$RemoveThemes)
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

function Format-ChromaUninstallStopped {
    param(
        [string[]]$Changed,
        [string[]]$Left,
        [string[]]$Partial,
        [bool]$FromInstallScript
    )
    $changedText = 'nothing'
    $changedItems = @($Changed | Where-Object { $_ })
    if ($changedItems.Count -gt 0) { $changedText = [string]::Join(', ', $changedItems) }
    $leftText = 'nothing'
    $leftItems = @($Left | Where-Object { $_ })
    if ($leftItems.Count -gt 0) { $leftText = [string]::Join(', ', $leftItems) }
    $text = 'Uninstall stopped. Already changed: ' + $changedText + '. Still in place: ' + $leftText + '.'
    $partialItems = @($Partial | Where-Object { $_ })
    foreach ($path in $partialItems) {
        $text = $text + " A partly removed copy is left at " + $path + ". It's safe to delete."
    }
    # A preflight stop never reaches here. Omit the closing line when nothing
    # changed and no .removing- copy was left behind.
    if ($changedItems.Count -gt 0 -or $partialItems.Count -gt 0) {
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
    if ($script:ChromaInstallFault -eq 'state') {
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
        try {
            Restore-ChromaTheme -Confirm:$false -SuppressModuleWarning | Out-Null
        }
        catch {
            $changed = New-Object System.Collections.Generic.List[string]
            foreach ($stampPath in @($stamps.Keys)) {
                $after = Get-ChromaContentStamp $stampPath
                if ([string]$after -cne [string]$stamps[$stampPath]) { $changed.Add([string]$stampPath) }
            }
            if ($changed.Count -eq 0) { throw }
            $unchanged = New-Object System.Collections.Generic.List[string]
            foreach ($stampPath in @($stamps.Keys)) {
                $listed = $false
                foreach ($done in @($changed)) {
                    if ([string]$done -ceq [string]$stampPath) { $listed = $true }
                }
                if (-not $listed -and (Test-Path -LiteralPath $stampPath)) { $unchanged.Add([string]$stampPath) }
            }
            $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs -Extra $unchanged.ToArray())
            Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed.ToArray() -Left $left -FromInstallScript ([bool]$FromInstallScript))
        }
        if ([int]$global:LASTEXITCODE -ne 0) {
            $code = [int]$global:LASTEXITCODE
            if ($code -le 0) { $code = 3 }
            Stop-Chroma $code ('Could not undo the theme, so the installed module was left in place. ' + (Get-ChromaUninstallFinishLine -FromInstallScript ([bool]$FromInstallScript)))
        }
        foreach ($profilePath in @($profilePaths)) {
            if (-not $profilePath -or -not (Test-Path -LiteralPath $profilePath)) { continue }
            $profileText = [System.IO.File]::ReadAllText($profilePath)
            if ($profileText.Contains('# chroma:active')) {
                $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs -Extra @($profilePath))
                Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed @('restored the theme') -Left $left -FromInstallScript ([bool]$FromInstallScript))
            }
        }
    }
    $removedState = $false
    try {
        $removedState = [bool](Remove-ChromaStateFolder -RemoveThemes:$RemoveThemes)
    }
    catch {
        # $HOME is automatic and variable names are case-insensitive, so $home
        # would name the user profile. Report Chroma's state file, or its home.
        $stateTarget = $statePath
        if (-not $stateTarget) { $stateTarget = Get-ChromaHome }
        $changed = New-Object System.Collections.Generic.List[string]
        if ($hasApply) { $changed.Add('restored the theme') }
        if ($script:ChromaUninstallRemovedThemes) { $changed.Add('removed imported themes') }
        $left = @(Get-ChromaUninstallRemainder -StatePath $stateTarget -ModuleDirs $moduleDirs)
        Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed.ToArray() -Left $left -FromInstallScript ([bool]$FromInstallScript))
    }
    $removed = New-Object System.Collections.Generic.List[string]
    $removedRunning = $false
    foreach ($moduleDir in @($moduleDirs)) {
        if (-not $moduleDir -or -not (Test-Path -LiteralPath $moduleDir)) { continue }
        if (Test-ChromaPathIsCheckout $moduleDir) { continue }
        Clear-ChromaRemovingCopies -Parent $moduleDir -DuringUninstall -FromInstallScript:$FromInstallScript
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
        $changed = New-Object System.Collections.Generic.List[string]
        if ($hasApply) { $changed.Add('restored the theme') }
        if ($removedState) { $changed.Add('removed Chroma state') }
        if ($script:ChromaUninstallRemovedThemes) { $changed.Add('removed imported themes') }
        $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs)
        Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed.ToArray() -Left $left -FromInstallScript ([bool]$FromInstallScript))
    }
    $partial = @($stagedResult.Partial | Where-Object { $_ })
    if ($partial.Count -gt 0) {
        $changed = New-Object System.Collections.Generic.List[string]
        if ($hasApply) { $changed.Add('restored the theme') }
        if ($removedState) { $changed.Add('removed Chroma state') }
        if ($script:ChromaUninstallRemovedThemes) { $changed.Add('removed imported themes') }
        foreach ($path in @($stagedResult.Removed)) {
            if ($path) { $changed.Add('removed module ' + [string]$path) }
        }
        $left = @(Get-ChromaUninstallRemainder -StatePath $statePath -ModuleDirs $moduleDirs)
        Stop-Chroma 3 (Format-ChromaUninstallStopped -Changed $changed.ToArray() -Left $left -Partial $partial -FromInstallScript ([bool]$FromInstallScript))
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
