function Get-ChromaProfileListNode {
    param($Root)
    $profiles = Find-ChromaJsonProperty $Root 'profiles'
    if ($null -eq $profiles) { return $null }
    if ($profiles.Value.Kind -eq 'Array') { return $profiles.Value }
    if ($profiles.Value.Kind -eq 'Object') {
        $list = Find-ChromaJsonProperty $profiles.Value 'list'
        if ($list -and $list.Value.Kind -eq 'Array') { return $list.Value }
    }
    return $null
}

function Get-ChromaNormalizedGuid {
    param([string]$Guid)
    if (-not $Guid) { return '' }
    return ($Guid.Trim().Trim('{}').ToLowerInvariant())
}

function Get-ChromaProfileKind {
    param($Node)
    $source = Get-ChromaJsonPropertyString $Node 'source'
    $name = Get-ChromaJsonPropertyString $Node 'name'
    $guid = Get-ChromaNormalizedGuid (Get-ChromaJsonPropertyString $Node 'guid')
    if ($source -ceq 'Windows.Terminal.PowershellCore') { return 'core' }
    if ($guid -eq '574e775e-4f2a-5b96-ac1e-a2962a402336') { return 'core' }
    if ($guid -eq '61c54bbd-c2c6-5271-96e7-009a87ff44bf') { return 'desktop' }
    if ($name -ceq 'Windows PowerShell') { return 'desktop' }
    return $null
}

function ConvertTo-ChromaSettingLiteral {
    param($Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }
    if ($Value -is [string]) { return (ConvertTo-ChromaJsonString $Value) }
    return (ConvertTo-ChromaJsonNumber $Value)
}

function Get-ChromaJsonSlice {
    param([string]$Text, [int]$Start, [int]$End)
    return $Text.Substring($Start, $End - $Start)
}

function New-ChromaEntry {
    param(
        [string]$Type,
        [string]$Name,
        [string]$Property,
        [string]$Guid,
        [string]$Source,
        [string]$ProfileName,
        [string]$Kind,
        [AllowNull()]$PriorText,
        [string]$WrittenText
    )
    $entry = New-Object System.Collections.Specialized.OrderedDictionary
    $entry.Add('type', $Type)
    if ($Name) { $entry.Add('name', $Name) }
    if ($Property) { $entry.Add('property', $Property) }
    if ($Guid) { $entry.Add('guid', $Guid) }
    if ($Source) { $entry.Add('source', $Source) }
    if ($ProfileName) { $entry.Add('profileName', $ProfileName) }
    if ($Kind) { $entry.Add('kind', $Kind) }
    $entry.Add('priorText', $PriorText)
    $entry.Add('writtenText', $WrittenText)
    return ,$entry
}

function Add-ChromaValueEdits {
    param(
        [string]$Text,
        $ObjectNode,
        [object[]]$Pairs,
        [string]$IndentUnit,
        [string]$Newline,
        $Entries,
        $Identity,
        [string]$PropertyPrefix,
        [string]$EntryType = 'profileProperty'
    )
    $replace = @()
    $add = @()
    foreach ($pair in @($Pairs)) {
        $prop = Find-ChromaJsonProperty $ObjectNode $pair.Name
        $undoName = $pair.Name
        if ($PropertyPrefix) { $undoName = $PropertyPrefix + '.' + $pair.Name }
        $prior = $null
        if ($prop) {
            $prior = Get-ChromaJsonSlice $Text ([int]$prop.Value.Start) ([int]$prop.Value.End)
            $replace += [pscustomobject]@{ Start = [int]$prop.Value.Start; End = [int]$prop.Value.End; Text = $pair.Json }
        }
        else {
            $add += $pair
        }
        if ($EntryType -eq 'settingsProperty') {
            $Entries.Add((New-ChromaEntry -Type 'settingsProperty' -Property $undoName -PriorText $prior -WrittenText $pair.Json))
        }
        elseif ($prop) {
            $Entries.Add((New-ChromaEntry -Type 'profileProperty' -Property $undoName -Guid $Identity.Guid -Source $Identity.Source -ProfileName $Identity.Name -Kind $Identity.Kind -PriorText $prior -WrittenText $pair.Json))
        }
        else {
            $Entries.Add((New-ChromaEntry -Type 'profileProperty' -Property $undoName -Guid $Identity.Guid -Source $Identity.Source -ProfileName $Identity.Name -Kind $Identity.Kind -PriorText $null -WrittenText $pair.Json))
        }
    }
    $edits = @($replace)
    if ($add.Count -gt 0) {
        $edits += @(Get-ChromaPropertyInsertEdits -Text $Text -ObjectNode $ObjectNode -Pairs $add -IndentUnit $IndentUnit -Newline $Newline)
    }
    return $edits
}

function Get-ChromaSettingsProfiles {
    param($Root)
    $list = Get-ChromaProfileListNode $Root
    $found = New-Object System.Collections.Generic.List[object]
    if (-not $list) { return @() }
    foreach ($profile in @($list.Elements)) {
        if ($null -eq $profile -or $profile.Kind -ne 'Object') { continue }
        $found.Add([pscustomobject]@{
            Node   = $profile
            Name   = [string](Get-ChromaJsonPropertyString $profile 'name')
            Guid   = [string](Get-ChromaJsonPropertyString $profile 'guid')
            Source = [string](Get-ChromaJsonPropertyString $profile 'source')
            Kind   = (Get-ChromaProfileKind $profile)
        })
    }
    return @($found.ToArray())
}

function Get-ChromaProfileLabel {
    param($Record)
    if ($null -eq $Record) { return 'profile' }
    $name = ''
    $source = ''
    $guid = ''
    if ($Record.PSObject -and $Record.PSObject.Properties['Name'] -and -not ($Record -is [System.Collections.IDictionary])) {
        $name = [string]$Record.Name
        $source = [string]$Record.Source
        $guid = [string]$Record.Guid
    }
    else {
        $name = [string](Get-ChromaDictValue $Record 'name')
        $source = [string](Get-ChromaDictValue $Record 'source')
        $guid = [string](Get-ChromaDictValue $Record 'guid')
    }
    if ($name) { return $name }
    if ($source) { return $source }
    if ($guid) { return $guid }
    return 'profile'
}

function Get-ChromaProfileIdentity {
    param($Record, [string]$SettingsPath)
    $item = New-Object System.Collections.Specialized.OrderedDictionary
    $name = ''
    $guid = ''
    $source = ''
    if ($Record.PSObject -and $Record.PSObject.Properties['Name'] -and -not ($Record -is [System.Collections.IDictionary])) {
        $name = [string]$Record.Name
        $guid = [string]$Record.Guid
        $source = [string]$Record.Source
    }
    else {
        $name = [string](Get-ChromaDictValue $Record 'name')
        $guid = [string](Get-ChromaDictValue $Record 'guid')
        $source = [string](Get-ChromaDictValue $Record 'source')
    }
    $item.Add('name', $name)
    $item.Add('guid', $guid)
    $item.Add('source', $source)
    if ($SettingsPath) { $item.Add('path', $SettingsPath) }
    return ,$item
}

function Get-ChromaSettingsAppName {
    param([AllowNull()][string]$SettingsPath)
    $kind = Get-ChromaTerminalInstallKind $SettingsPath
    if ($kind -eq 'stable' -or $kind -eq 'unpackaged') { return 'Windows Terminal' }
    if ($kind -eq 'preview') { return 'Windows Terminal Preview' }
    return ''
}

function Get-ChromaDeletedProfileMessage {
    param([string]$Label, [AllowNull()][string]$SettingsPath)
    $place = 'settings.json'
    # One settings file keeps the short line. Two files name the app when the
    # path is Stable or Preview. An unknown path, including CHROMA_SETTINGS_PATH,
    # keeps the short line.
    if (@(Get-ChromaSettingsPaths).Count -gt 1 -and $SettingsPath) {
        $app = Get-ChromaSettingsAppName $SettingsPath
        if ($app) { $place = $app + "'s settings.json" }
    }
    return "Profile '$Label' is no longer in $place, so this apply left it out."
}

function Get-ChromaHandEditedTabMessage {
    param([string]$Label, [AllowNull()][string]$SettingsPath)
    # One settings file keeps the short line. Two files name the app when the
    # path is Stable or Preview. An unknown path, including CHROMA_SETTINGS_PATH,
    # keeps the short line. The re-theme hint stays the same.
    if (@(Get-ChromaSettingsPaths).Count -gt 1 -and $SettingsPath) {
        $app = Get-ChromaSettingsAppName $SettingsPath
        if ($app) {
            return "Left the '$Label' tab in $app as it is, because its colors were changed after Chroma set them."
        }
    }
    return "Left the '$Label' tab's colors as they are, because they were changed after Chroma set them."
}

function Get-ChromaGoneSettingsFileMessage {
    param([string]$Label, [string]$Action, [AllowNull()][string]$SettingsPath)
    $tail = 'so uninstall left it out.'
    if ($Action -eq 'apply') { $tail = 'so this apply left it out.' }
    elseif ($Action -eq 'undo') { $tail = 'so undo left it out.' }
    # Name the app whenever the path is Stable, Preview, or unpackaged.
    # One recorded file still names the app. A path that cannot be tied to
    # either app, including CHROMA_SETTINGS_PATH, keeps the short line.
    $app = Get-ChromaSettingsAppName $SettingsPath
    if ($app) {
        return "Profile '$Label' was in $app's settings.json, which is no longer there, $tail"
    }
    return "Profile '$Label' was in a settings.json that's no longer there, $tail"
}

function Get-ChromaPreservedSettingsFiles {
    param($State, [AllowNull()][string[]]$DiscoveredPaths)
    $kept = New-Object System.Collections.Generic.List[object]
    if ($State) {
        foreach ($oldFile in @(Get-ChromaDictValue $State 'files')) {
            if ($null -eq $oldFile) { continue }
            if ([string](Get-ChromaDictValue $oldFile 'kind') -ne 'settings') { continue }
            $oldPath = [string](Get-ChromaDictValue $oldFile 'path')
            if (-not $oldPath) { continue }
            # Still on disk, including when the path is now a folder. This
            # session's discovery not returning it is not "no longer there".
            # Drop the record only when the path does not exist at all.
            if (-not (Test-ChromaRecordedPathExists $oldPath)) { continue }
            $seen = $false
            foreach ($discovered in @($DiscoveredPaths)) {
                if (Test-ChromaSameSettingsPath $oldPath $discovered) { $seen = $true }
            }
            if ($seen) { continue }
            $kept.Add($oldFile)
        }
    }
    return ,$kept.ToArray()
}

function Test-ChromaRecordedPathExists {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return $false }
    # No -PathType: a folder still exists, so the saved record stays.
    return [bool](Test-Path -LiteralPath $Path)
}

function Get-ChromaGoneSettingsTabs {
    param($State, [string]$Action)
    $warnings = New-Object System.Collections.Generic.List[string]
    $paths = New-Object System.Collections.Generic.List[string]
    if ($State) {
        foreach ($identity in @(Get-ChromaDictValue $State 'extraProfiles')) {
            if ($null -eq $identity) { continue }
            if (Test-ChromaPowerShellProfileRecord $identity) { continue }
            $savedPath = Get-ChromaIdentityPath $identity
            if (-not $savedPath) { continue }
            # Gone means the path is not on disk at all. A folder still exists,
            # and a different discovery result still restores a file that exists.
            if (Test-ChromaRecordedPathExists $savedPath) { continue }
            $line = Get-ChromaGoneSettingsFileMessage -Label (Get-ChromaProfileLabel $identity) -Action $Action -SettingsPath $savedPath
            $known = $false
            foreach ($existing in $warnings) {
                if ([string]$existing -eq $line) { $known = $true }
            }
            if (-not $known) { $warnings.Add($line) }
            $knownPath = $false
            foreach ($existingPath in $paths) {
                if (Test-ChromaSameSettingsPath $existingPath $savedPath) { $knownPath = $true }
            }
            if (-not $knownPath) { $paths.Add($savedPath) }
        }
    }
    return [pscustomobject]@{
        Warnings = @($warnings.ToArray())
        Paths    = @($paths.ToArray())
    }
}

function Get-ChromaIdentityPath {
    param($Identity)
    if ($null -eq $Identity) { return '' }
    $path = [string](Get-ChromaDictValue $Identity 'path')
    if ($path) { return $path }
    if ($Identity.PSObject -and $Identity.PSObject.Properties['path'] -and -not ($Identity -is [System.Collections.IDictionary])) {
        return [string]$Identity.path
    }
    return ''
}

function Test-ChromaSameSettingsPath {
    param([AllowNull()][string]$Left, [AllowNull()][string]$Right)
    if (-not $Left -or -not $Right) { return $false }
    if ($env:OS -eq 'Windows_NT') {
        return $Left.Equals($Right, [System.StringComparison]::OrdinalIgnoreCase)
    }
    return $Left.Equals($Right, [System.StringComparison]::Ordinal)
}

function Test-ChromaSameProfileName {
    param([AllowNull()][string]$Left, [AllowNull()][string]$Right)
    if (-not $Left -or -not $Right) { return $false }
    return $Left.Equals($Right, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-ChromaIdentityGuid {
    param($Identity)
    if ($null -eq $Identity) { return '' }
    $guid = ''
    if ($Identity.PSObject -and $Identity.PSObject.Properties['Guid'] -and -not ($Identity -is [System.Collections.IDictionary])) {
        $guid = [string]$Identity.Guid
    }
    else {
        $guid = [string](Get-ChromaDictValue $Identity 'guid')
    }
    return (Get-ChromaNormalizedGuid $guid)
}

function Get-ChromaIdentityName {
    param($Identity)
    if ($null -eq $Identity) { return '' }
    if ($Identity.PSObject -and $Identity.PSObject.Properties['Name'] -and -not ($Identity -is [System.Collections.IDictionary])) {
        return [string]$Identity.Name
    }
    return [string](Get-ChromaDictValue $Identity 'name')
}

function Test-ChromaSameFileProfile {
    param($Left, $Right)
    $leftGuid = Get-ChromaIdentityGuid $Left
    $rightGuid = Get-ChromaIdentityGuid $Right
    if ($leftGuid -and $rightGuid) { return ($leftGuid -eq $rightGuid) }
    return (Test-ChromaSameProfileName (Get-ChromaIdentityName $Left) (Get-ChromaIdentityName $Right))
}

function Test-ChromaIdentitySame {
    param($Left, $Right)
    if ($null -eq $Left -or $null -eq $Right) { return $false }
    $leftId = $Left
    $rightId = $Right
    if (-not ($Left -is [System.Collections.IDictionary])) { $leftId = Get-ChromaProfileIdentity $Left }
    if (-not ($Right -is [System.Collections.IDictionary])) { $rightId = Get-ChromaProfileIdentity $Right }
    $leftPath = Get-ChromaIdentityPath $leftId
    $rightPath = Get-ChromaIdentityPath $rightId
    $leftGuid = Get-ChromaIdentityGuid $leftId
    $rightGuid = Get-ChromaIdentityGuid $rightId
    # Guid equality counts only when both identities name the same file.
    # A missing path must not let one file's guid select a tab in another.
    if ($leftPath -and $rightPath) {
        if (-not (Test-ChromaSameSettingsPath $leftPath $rightPath)) { return $false }
        if ($leftGuid -and $rightGuid) { return ($leftGuid -eq $rightGuid) }
        return (Test-ChromaSameProfileName (Get-ChromaIdentityName $leftId) (Get-ChromaIdentityName $rightId))
    }
    if ($leftGuid -or $rightGuid) { return $false }
    return (Test-ChromaSameProfileName (Get-ChromaIdentityName $leftId) (Get-ChromaIdentityName $rightId))
}

function Get-ChromaAvailableProfileNames {
    param($Profiles)
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($profile in @($Profiles)) {
        if ($null -eq $profile -or -not $profile.Name) { continue }
        $known = $false
        foreach ($existing in @($names)) {
            if (Test-ChromaSameProfileName $existing $profile.Name) { $known = $true }
        }
        if (-not $known) { $names.Add([string]$profile.Name) }
    }
    return @($names.ToArray())
}

function Format-ChromaEnglishList {
    param([string[]]$Items)
    $clean = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Items)) {
        if ($item) { $clean.Add([string]$item) }
    }
    if ($clean.Count -eq 0) { return '' }
    if ($clean.Count -eq 1) { return [string]$clean[0] }
    if ($clean.Count -eq 2) { return ([string]$clean[0] + ' and ' + [string]$clean[1]) }
    $last = [string]$clean[$clean.Count - 1]
    $head = New-Object System.Collections.Generic.List[string]
    for ($index = 0; $index -lt ($clean.Count - 1); $index++) { $head.Add([string]$clean[$index]) }
    return (([string]::Join(', ', $head.ToArray())) + ', and ' + $last)
}

function Get-ChromaUnknownProfileMessage {
    param([string[]]$Missing, [string[]]$Available)
    $quoted = New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Missing)) {
        if ($null -ne $name -and [string]$name -ne '') { $quoted.Add("'" + [string]$name + "'") }
    }
    $noun = 'profile'
    if ($quoted.Count -gt 1) { $noun = 'profiles' }
    $shown = ''
    if ($quoted.Count -le 1) { $shown = [string]$quoted[0] }
    elseif ($quoted.Count -eq 2) { $shown = ([string]$quoted[0] + ' and ' + [string]$quoted[1]) }
    else {
        $last = [string]$quoted[$quoted.Count - 1]
        $head = New-Object System.Collections.Generic.List[string]
        for ($index = 0; $index -lt ($quoted.Count - 1); $index++) { $head.Add([string]$quoted[$index]) }
        $shown = ([string]::Join(', ', $head.ToArray())) + ', and ' + $last
    }
    $availableNames = New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Available)) {
        if ($name) { $availableNames.Add([string]$name) }
    }
    $availableText = 'none'
    if ($availableNames.Count -gt 0) { $availableText = [string]::Join(', ', $availableNames.ToArray()) }
    $line = "Unknown $noun $shown. Available profiles: $availableText."
    $suggestion = ''
    $bestDistance = [int]::MaxValue
    foreach ($name in @($Missing)) {
        foreach ($candidate in @($availableNames)) {
            $distance = Get-ChromaEditDistance -Left ([string]$name) -Right ([string]$candidate)
            if ($distance -lt $bestDistance) {
                $bestDistance = $distance
                $suggestion = [string]$candidate
            }
        }
    }
    # One or two edits is a close match, the same bar as an unknown command.
    if ($suggestion -and $bestDistance -gt 0 -and $bestDistance -le 2) {
        $line = $line + " Did you mean '$suggestion'?"
    }
    return ('chroma: ' + $line)
}

function Find-ChromaProfilesForIdentity {
    param($Profiles, $Identity)
    $matches = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Identity) { return @() }
    # Guid wins inside the profiles the caller passed, so a renamed tab in
    # that settings file still matches. Callers pass one file.
    $guid = Get-ChromaNormalizedGuid ([string](Get-ChromaDictValue $Identity 'guid'))
    if (-not $guid -and $Identity.PSObject -and $Identity.PSObject.Properties['Guid'] -and -not ($Identity -is [System.Collections.IDictionary])) {
        $guid = Get-ChromaNormalizedGuid ([string]$Identity.Guid)
    }
    if ($guid) {
        foreach ($profile in @($Profiles)) {
            if ($null -eq $profile) { continue }
            if ((Get-ChromaNormalizedGuid $profile.Guid) -eq $guid) { $matches.Add($profile) }
        }
    }
    if ($matches.Count -gt 0) { return @($matches.ToArray()) }
    $name = [string](Get-ChromaDictValue $Identity 'name')
    if (-not $name -and $Identity.PSObject -and $Identity.PSObject.Properties['Name'] -and -not ($Identity -is [System.Collections.IDictionary])) {
        $name = [string]$Identity.Name
    }
    if ($name) {
        foreach ($profile in @($Profiles)) {
            if ($null -eq $profile) { continue }
            if (Test-ChromaSameProfileName $profile.Name $name) { $matches.Add($profile) }
        }
    }
    return @($matches.ToArray())
}

function Test-ChromaPowerShellProfileRecord {
    param($Record)
    if ($null -eq $Record) { return $false }
    $kind = ''
    $name = ''
    $source = ''
    $guid = ''
    if ($Record.PSObject -and -not ($Record -is [System.Collections.IDictionary])) {
        if ($Record.PSObject.Properties['Kind']) { $kind = [string]$Record.Kind }
        if ($Record.PSObject.Properties['Name']) { $name = [string]$Record.Name }
        if ($Record.PSObject.Properties['Source']) { $source = [string]$Record.Source }
        if ($Record.PSObject.Properties['Guid']) { $guid = [string]$Record.Guid }
    }
    else {
        $kind = [string](Get-ChromaDictValue $Record 'kind')
        $name = [string](Get-ChromaDictValue $Record 'name')
        $source = [string](Get-ChromaDictValue $Record 'source')
        $guid = [string](Get-ChromaDictValue $Record 'guid')
    }
    if ($kind -eq 'desktop' -or $kind -eq 'core') { return $true }
    if ($source -ceq 'Windows.Terminal.PowershellCore') { return $true }
    $normalized = Get-ChromaNormalizedGuid $guid
    if ($normalized -eq '574e775e-4f2a-5b96-ac1e-a2962a402336') { return $true }
    if ($normalized -eq '61c54bbd-c2c6-5271-96e7-009a87ff44bf') { return $true }
    if ($name -ceq 'Windows PowerShell') { return $true }
    return $false
}

function Add-ChromaExtraProfileChoice {
    param($Write, $Remember, $HandledStarts, $Record, [string]$SettingsPath)
    if ($null -eq $Record) { return }
    # PowerShell profiles are themed by the edition loop. They are never extras,
    # so -CurrentOnly cannot leak the other edition through the remembered set.
    if (Test-ChromaPowerShellProfileRecord $Record) { return }
    $known = $false
    # Do not wrap List[object] in @(). That operator throws "Argument types do not match".
    # The live record has no path. Compare it inside this file, and never by guid
    # against a tab that was saved from a different file.
    foreach ($existing in $Remember) {
        if ($null -eq $existing) { continue }
        $existingPath = Get-ChromaIdentityPath $existing
        if ($existingPath -and $SettingsPath) {
            if (-not (Test-ChromaSameSettingsPath $existingPath $SettingsPath)) { continue }
            if (Test-ChromaSameFileProfile $existing $Record) { $known = $true }
            continue
        }
        if ($existingPath) { continue }
        $existingGuid = Get-ChromaIdentityGuid $existing
        $recordGuid = Get-ChromaIdentityGuid $Record
        if ($existingGuid -and $recordGuid -and ($existingGuid -ne $recordGuid)) { continue }
        if (Test-ChromaSameProfileName (Get-ChromaIdentityName $existing) (Get-ChromaIdentityName $Record)) {
            $known = $true
        }
    }
    if (-not $known) { [void]$Remember.Add((Get-ChromaProfileIdentity $Record -SettingsPath $SettingsPath)) }
    $start = [string][int]$Record.Node.Start
    if ($HandledStarts.ContainsKey($start)) { return }
    foreach ($item in $Write) {
        if ($null -eq $item) { continue }
        if (([string][int]$item.Node.Start) -eq $start) { return }
    }
    [void]$Write.Add($Record)
}

function Resolve-ChromaExtraProfileSelection {
    param(
        $Profiles,
        $HandledStarts,
        [AllowNull()][string[]]$ProfileNames,
        [bool]$SelectAllProfiles,
        [bool]$UseRememberedProfiles,
        $RememberedProfiles,
        [AllowNull()][string[]]$SkipExtraNames,
        [AllowNull()]$KnownProfiles,
        [string]$SettingsPath
    )
    $write = New-Object System.Collections.Generic.List[object]
    $remember = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]
    if ($SelectAllProfiles) {
        foreach ($profile in @($Profiles)) {
            if ($null -eq $profile) { continue }
            Add-ChromaExtraProfileChoice -Write $write -Remember $remember -HandledStarts $HandledStarts -Record $profile -SettingsPath $SettingsPath
        }
    }
    elseif ($null -ne $ProfileNames) {
        $requested = @($ProfileNames)
        if ($requested.Count -gt 0) {
            foreach ($requestedName in $requested) {
                $wanted = [string]$requestedName
                if (-not $wanted -or -not $wanted.Trim()) {
                    Stop-Chroma 2 '-Profiles needs a profile name.'
                }
                # A name missing from this file can still exist in another
                # settings.json. The caller rejects a name that matches nowhere.
                $matches = New-Object System.Collections.Generic.List[object]
                foreach ($profile in @($Profiles)) {
                    if ($null -eq $profile) { continue }
                    if (Test-ChromaSameProfileName $profile.Name $wanted) { $matches.Add($profile) }
                }
                foreach ($match in @($matches.ToArray())) {
                    Add-ChromaExtraProfileChoice -Write $write -Remember $remember -HandledStarts $HandledStarts -Record $match -SettingsPath $SettingsPath
                }
            }
        }
    }
    elseif ($UseRememberedProfiles) {
        foreach ($identity in @($RememberedProfiles)) {
            if ($null -eq $identity) { continue }
            if (Test-ChromaPowerShellProfileRecord $identity) { continue }
            $label = Get-ChromaProfileLabel $identity
            $savedPath = Get-ChromaIdentityPath $identity
            # A saved path limits the guid match to that settings file. The
            # same guid in the other file is a different tab and is not named.
            if ($savedPath -and -not (Test-ChromaSameSettingsPath $savedPath $SettingsPath)) { continue }
            $skipped = $false
            foreach ($skippedName in @($SkipExtraNames)) {
                if (Test-ChromaSameProfileName $skippedName $label) { $skipped = $true }
            }
            if ($skipped) { continue }
            if (-not $savedPath) {
                # Older state has no file. The saved name has to match in this
                # file before that file's path is stored. The guid stays with
                # the profile that has the name, and is never matched across files.
                $nameMatches = New-Object System.Collections.Generic.List[object]
                foreach ($profile in @($Profiles)) {
                    if ($null -eq $profile) { continue }
                    if (Test-ChromaSameProfileName $profile.Name $label) { $nameMatches.Add($profile) }
                }
                if ($nameMatches.Count -eq 0) {
                    $elsewhere = $false
                    foreach ($known in @($KnownProfiles)) {
                        if ($null -eq $known) { continue }
                        if (Test-ChromaSameProfileName $known.Name $label) { $elsewhere = $true }
                    }
                    if ($elsewhere) { continue }
                    $warnings.Add((Get-ChromaDeletedProfileMessage -Label $label))
                    continue
                }
                foreach ($match in @($nameMatches.ToArray())) {
                    Add-ChromaExtraProfileChoice -Write $write -Remember $remember -HandledStarts $HandledStarts -Record $match -SettingsPath $SettingsPath
                }
                continue
            }
            $matches = @(Find-ChromaProfilesForIdentity -Profiles $Profiles -Identity $identity)
            if ($matches.Count -eq 0 -or $null -eq $matches[0]) {
                $warnings.Add((Get-ChromaDeletedProfileMessage -Label $label -SettingsPath $SettingsPath))
                continue
            }
            foreach ($match in $matches) {
                if ($null -eq $match) { continue }
                Add-ChromaExtraProfileChoice -Write $write -Remember $remember -HandledStarts $HandledStarts -Record $match -SettingsPath $SettingsPath
            }
        }
    }
    return [pscustomobject]@{
        Write    = $write.ToArray()
        Remember = $remember.ToArray()
        Warnings = $warnings.ToArray()
    }
}

function New-ChromaSettingsPlan {
    param(
        $Record,
        [string]$SettingsPath,
        [string]$Text,
        [bool]$Bom,
        [bool]$CurrentOnly,
        $State,
        [bool]$NoWindowTheme,
        [string[]]$OwnedWindowThemes,
        $VersionCache,
        [AllowNull()][string[]]$ProfileNames,
        [bool]$SelectAllProfiles,
        [bool]$UseRememberedProfiles,
        $RememberedProfiles,
        [AllowNull()][string[]]$SkipExtraNames,
        [AllowNull()]$KnownProfiles,
        [AllowNull()]$Document
    )
    $newline = Get-ChromaNewline $Text
    $unit = Get-ChromaIndentUnit $Text
    # The caller parses each settings file once and passes that document.
    $doc = $Document
    if ($null -eq $doc) {
        try {
            $doc = Read-ChromaJsonCDocument $Text
        }
        catch {
            Stop-Chroma 3 ("Could not parse settings.json: " + $_.Exception.Message)
        }
    }
    if ($doc.Root.Kind -ne 'Object') {
        Stop-Chroma 3 'settings.json must contain a JSON object.'
    }
    $schemeName = $Record.Scheme
    if (Test-ChromaBuiltInScheme $schemeName) {
        Stop-Chroma 1 "Refusing to write built-in scheme '$schemeName'. No changes were written."
    }
    $owned = @(Get-ChromaOwnedSchemeNames $State $SettingsPath)
    $schemesProp = Find-ChromaJsonProperty $doc.Root 'schemes'
    $existing = $null
    $createdSchemesProperty = $false
    if ($schemesProp) {
        if ($schemesProp.Value.Kind -ne 'Array') {
            Stop-Chroma 3 'settings.json property schemes must be an array.'
        }
        foreach ($element in @($schemesProp.Value.Elements)) {
            if ($element.Kind -ne 'Object') { continue }
            $name = Get-ChromaJsonPropertyString $element 'name'
            if ($name -ceq $schemeName) { $existing = $element }
        }
    }
    if ($existing) {
        $isOwned = $false
        foreach ($name in $owned) {
            if ($name -ceq $schemeName) { $isOwned = $true }
        }
        if (-not $isOwned) {
            Stop-Chroma 1 "Scheme '$schemeName' already exists and was not created by Chroma. No changes were written."
        }
    }
    $colors = Get-ChromaDictValue $Record.Document 'colors'
    $edits = @()
    $entries = New-Object System.Collections.Generic.List[psobject]
    # New root keys share one insert. Two inserts at the same closing brace overlap.
    $rootPairs = @()
    $images = @()
    $backgroundValue = $null
    $appearance = Get-ChromaDictValue $Record.Document 'appearance'
    $imageRel = Get-ChromaDictValue $appearance 'backgroundImage'
    if ($imageRel) {
        $imagePlan = Get-ChromaBackgroundPlan -SettingsPath $SettingsPath -Slug $Record.Slug -Relative ([string]$imageRel) -ThemeDirectory $Record.Directory
        $images += $imagePlan
        $backgroundValue = $imagePlan.Reference
        if ($backgroundValue -match '^(?i:https?://|ms-appx:)') {
            Stop-Chroma 3 'Refusing to write a remote background image.'
        }
    }
    if (-not $schemesProp) {
        $createdSchemesProperty = $true
        $rootIndent = Get-ChromaLineIndent $Text ([int]$doc.Root.Start)
        $propIndent = $rootIndent + $unit
        if (@($doc.Root.Properties).Count -gt 0) {
            $propIndent = Get-ChromaLineIndent $Text ([int]@($doc.Root.Properties)[0].NameStart)
            if (-not $propIndent) { $propIndent = $unit }
        }
        $schemeIndent = $propIndent + $unit
        $schemeText = Format-ChromaSchemeText -Colors $colors -SchemeName $schemeName -Indent $schemeIndent -Unit $unit -Newline $newline
        $arrayJson = '[' + $newline + $schemeIndent + $schemeText + $newline + $propIndent + ']'
        $rootPairs += [pscustomobject]@{ Name = 'schemes'; Json = $arrayJson }
        $entries.Add((New-ChromaEntry -Type 'scheme' -Name $schemeName -PriorText $null -WrittenText $schemeText))
    }
    elseif (-not $existing) {
        $indent = Get-ChromaArrayElementIndent -Text $Text -ArrayNode $schemesProp.Value -IndentUnit $unit
        $schemeText = Format-ChromaSchemeText -Colors $colors -SchemeName $schemeName -Indent $indent -Unit $unit -Newline $newline
        $edits += @(Get-ChromaArrayInsertEdits -Text $Text -ArrayNode $schemesProp.Value -ElementJson $schemeText -IndentUnit $unit -Newline $newline)
        $entries.Add((New-ChromaEntry -Type 'scheme' -Name $schemeName -PriorText $null -WrittenText $schemeText))
    }
    else {
        $indent = Get-ChromaLineIndent $Text ([int]$existing.Start)
        if (-not $indent) { $indent = $unit }
        $schemeText = Format-ChromaSchemeText -Colors $colors -SchemeName $schemeName -Indent $indent -Unit $unit -Newline $newline
        $prior = Get-ChromaJsonSlice $Text ([int]$existing.Start) ([int]$existing.End)
        $edits += [pscustomobject]@{ Start = [int]$existing.Start; End = [int]$existing.End; Text = $schemeText }
        $entries.Add((New-ChromaEntry -Type 'scheme' -Name $schemeName -PriorText $prior -WrittenText $schemeText))
    }

    $windowThemeWritten = $false
    $windowThemeReason = $null
    $windowThemeWarn = $false
    $windowThemeVersion = $null
    $windowThemeSource = $null
    $createdThemesProperty = $false
    $versionCache = Get-ChromaCacheEntries $VersionCache
    if ($NoWindowTheme) {
        $windowThemeReason = 'Skipped the window theme because -NoWindowTheme was specified.'
    }
    else {
        $detected = $null
        try {
            $resolved = Resolve-ChromaWindowsTerminalVersion -Cache $versionCache -SettingsPath $SettingsPath
            $detected = $resolved.Result
            $versionCache = Get-ChromaCacheEntries $resolved.Cache
        }
        catch {
            $detected = $null
        }
        if ($detected -and $detected.Version) { $windowThemeVersion = $detected.Version.ToString() }
        if ($detected -and $detected.Source) { $windowThemeSource = [string]$detected.Source }
        if ($null -eq $detected -or $detected.Status -ne 'supported') {
            $windowThemeWarn = $true
            if ($detected -and $detected.Detail) { $windowThemeReason = [string]$detected.Detail }
            else { $windowThemeReason = $script:ChromaWindowThemeUnknown }
        }
        else {
            $metadata = Get-ChromaDictValue $Record.Document 'metadata'
            $tone = [string](Get-ChromaDictValue $metadata 'tone')
            if ($tone -ne 'light' -and $tone -ne 'dark') {
                $windowThemeWarn = $true
                $windowThemeReason = "Skipped the window theme because metadata.tone '$tone' is not light or dark."
            }
            else {
                $blocker = Get-ChromaWindowThemeBlocker -Root $doc.Root -ThemeName $schemeName -OwnedNames $OwnedWindowThemes
                if ($blocker) {
                    $windowThemeWarn = $true
                    $windowThemeReason = $blocker
                }
                else {
                    $background = [string](Get-ChromaDictValue $colors 'background')
                    $foreground = [string](Get-ChromaDictValue $colors 'foreground')
                    $tabRowBackground = Get-ChromaMixedHex -Background $background -Foreground $foreground -Percent 8
                    # Inactive tabs use the same 8% mix as the tab row. The dimmer 3% mix is only
                    # the tab row while the window itself is unfocused.
                    $tabUnfocusedBackground = $tabRowBackground
                    $tabRowUnfocusedBackground = Get-ChromaMixedHex -Background $background -Foreground $foreground -Percent 3
                    $themesProp = Find-ChromaJsonProperty $doc.Root 'themes'
                    $existingTheme = $null
                    if ($themesProp) {
                        foreach ($element in @($themesProp.Value.Elements)) {
                            if ($element.Kind -ne 'Object') { continue }
                            if ((Get-ChromaJsonPropertyString $element 'name') -ceq $schemeName) { $existingTheme = $element }
                        }
                    }
                    $themeJson = ConvertTo-ChromaJsonString $schemeName
                    $themeKey = Find-ChromaJsonProperty $doc.Root 'theme'
                    # Record the global theme key before the themes-array element so undo
                    # removes that last root property first, then the themes element.
                    $themePair = $null
                    if (-not $themeKey) {
                        $themePair = [pscustomobject]@{ Name = 'theme'; Json = $themeJson }
                        $entries.Add((New-ChromaEntry -Type 'settingsProperty' -Property 'theme' -PriorText $null -WrittenText $themeJson))
                    }
                    else {
                        $priorKey = Get-ChromaJsonSlice $Text ([int]$themeKey.Value.Start) ([int]$themeKey.Value.End)
                        $edits += [pscustomobject]@{ Start = [int]$themeKey.Value.Start; End = [int]$themeKey.Value.End; Text = $themeJson }
                        $entries.Add((New-ChromaEntry -Type 'settingsProperty' -Property 'theme' -PriorText $priorKey -WrittenText $themeJson))
                    }
                    $themeIndent = $unit
                    if (-not $themesProp) {
                        $createdThemesProperty = $true
                        $rootIndent = Get-ChromaLineIndent $Text ([int]$doc.Root.Start)
                        $propIndent = $rootIndent + $unit
                        if (@($doc.Root.Properties).Count -gt 0) {
                            $propIndent = Get-ChromaLineIndent $Text ([int]@($doc.Root.Properties)[0].NameStart)
                            if (-not $propIndent) { $propIndent = $unit }
                        }
                        $themeIndent = $propIndent + $unit
                        $themeText = Format-ChromaWindowThemeText -ThemeName $schemeName -TabRowBackground $tabRowBackground -TabUnfocusedBackground $tabUnfocusedBackground -TabRowUnfocusedBackground $tabRowUnfocusedBackground -ApplicationTheme $tone -Indent $themeIndent -Unit $unit -Newline $newline
                        $arrayJson = '[' + $newline + $themeIndent + $themeText + $newline + $propIndent + ']'
                        $rootPairs += [pscustomobject]@{ Name = 'themes'; Json = $arrayJson }
                        $entries.Add((New-ChromaEntry -Type 'windowTheme' -Name $schemeName -PriorText $null -WrittenText $themeText))
                    }
                    elseif (-not $existingTheme) {
                        $themeIndent = Get-ChromaArrayElementIndent -Text $Text -ArrayNode $themesProp.Value -IndentUnit $unit
                        $themeText = Format-ChromaWindowThemeText -ThemeName $schemeName -TabRowBackground $tabRowBackground -TabUnfocusedBackground $tabUnfocusedBackground -TabRowUnfocusedBackground $tabRowUnfocusedBackground -ApplicationTheme $tone -Indent $themeIndent -Unit $unit -Newline $newline
                        $edits += @(Get-ChromaArrayInsertEdits -Text $Text -ArrayNode $themesProp.Value -ElementJson $themeText -IndentUnit $unit -Newline $newline)
                        $entries.Add((New-ChromaEntry -Type 'windowTheme' -Name $schemeName -PriorText $null -WrittenText $themeText))
                    }
                    else {
                        $themeIndent = Get-ChromaLineIndent $Text ([int]$existingTheme.Start)
                        if (-not $themeIndent) { $themeIndent = $unit }
                        $themeText = Format-ChromaWindowThemeText -ThemeName $schemeName -TabRowBackground $tabRowBackground -TabUnfocusedBackground $tabUnfocusedBackground -TabRowUnfocusedBackground $tabRowUnfocusedBackground -ApplicationTheme $tone -Indent $themeIndent -Unit $unit -Newline $newline
                        $priorTheme = Get-ChromaJsonSlice $Text ([int]$existingTheme.Start) ([int]$existingTheme.End)
                        $edits += [pscustomobject]@{ Start = [int]$existingTheme.Start; End = [int]$existingTheme.End; Text = $themeText }
                        $entries.Add((New-ChromaEntry -Type 'windowTheme' -Name $schemeName -PriorText $priorTheme -WrittenText $themeText))
                    }
                    if ($themePair) { $rootPairs += $themePair }
                    $windowThemeWritten = $true
                }
            }
        }
    }
    if ($rootPairs.Count -gt 0) {
        $edits += @(Get-ChromaPropertyInsertEdits -Text $Text -ObjectNode $doc.Root -Pairs $rootPairs -IndentUnit $unit -Newline $newline)
    }

    $edition = Get-ChromaEdition
    $wantDesktop = (-not $CurrentOnly) -or ($edition -eq 'Desktop')
    $wantCore = (-not $CurrentOnly) -or ($edition -eq 'Core')
    $list = Get-ChromaProfileListNode $doc.Root
    $matched = 0
    # PowerShell profiles get the full theme. Other profiles, when opted in,
    # get colorScheme only. profiles.defaults is never a list entry.
    $handledStarts = @{}
    if ($list) {
        foreach ($profile in @($list.Elements)) {
            if ($profile.Kind -ne 'Object') { continue }
            $kind = Get-ChromaProfileKind $profile
            if ($kind -eq 'desktop' -and -not $wantDesktop) { continue }
            if ($kind -eq 'core' -and -not $wantCore) { continue }
            if (-not $kind) { continue }
            $matched++
            $handledStarts[[string][int]$profile.Start] = $true
            $identity = [pscustomobject]@{
                Guid   = (Get-ChromaJsonPropertyString $profile 'guid')
                Source = (Get-ChromaJsonPropertyString $profile 'source')
                Name   = (Get-ChromaJsonPropertyString $profile 'name')
                Kind   = $kind
            }
            $pairs = New-Object System.Collections.Generic.List[psobject]
            $pairs.Add([pscustomobject]@{ Name = 'colorScheme'; Json = (ConvertTo-ChromaJsonString $schemeName) })
            $font = Get-ChromaDictValue $appearance 'font'
            $fontPairs = @()
            if ($font) {
                foreach ($sub in @('face', 'size', 'weight')) {
                    if ($font.Contains($sub)) {
                        $fontPairs += [pscustomobject]@{ Name = $sub; Json = (ConvertTo-ChromaSettingLiteral $font[$sub]) }
                    }
                }
            }
            foreach ($key in @('opacity', 'useAcrylic', 'backgroundImageStretchMode', 'backgroundImageOpacity', 'backgroundImageAlignment', 'cursorShape', 'cursorHeight', 'padding', 'intenseTextStyle')) {
                if ($appearance -and $appearance.Contains($key)) {
                    $pairs.Add([pscustomobject]@{ Name = $key; Json = (ConvertTo-ChromaSettingLiteral $appearance[$key]) })
                }
            }
            if ($backgroundValue) {
                $pairs.Add([pscustomobject]@{ Name = 'backgroundImage'; Json = (ConvertTo-ChromaJsonString $backgroundValue) })
            }
            $fontProp = Find-ChromaJsonProperty $profile 'font'
            if ($fontPairs.Count -gt 0 -and $fontProp -and $fontProp.Value.Kind -eq 'Object') {
                $edits += @(Add-ChromaValueEdits -Text $Text -ObjectNode $fontProp.Value -Pairs $fontPairs -IndentUnit $unit -Newline $newline -Entries $entries -Identity $identity -PropertyPrefix 'font')
            }
            elseif ($fontPairs.Count -gt 0) {
                $bits = @()
                foreach ($pair in $fontPairs) { $bits += ((ConvertTo-ChromaJsonString $pair.Name) + ': ' + $pair.Json) }
                $fontJson = '{' + ($bits -join ', ') + '}'
                $pairs.Add([pscustomobject]@{ Name = 'font'; Json = $fontJson })
            }
            $edits += @(Add-ChromaValueEdits -Text $Text -ObjectNode $profile -Pairs @($pairs) -IndentUnit $unit -Newline $newline -Entries $entries -Identity $identity -PropertyPrefix '')
        }
    }
    $settingsProfiles = @(Get-ChromaSettingsProfiles $doc.Root)
    $selection = Resolve-ChromaExtraProfileSelection -Profiles $settingsProfiles -HandledStarts $handledStarts -ProfileNames $ProfileNames -SelectAllProfiles $SelectAllProfiles -UseRememberedProfiles $UseRememberedProfiles -RememberedProfiles $RememberedProfiles -SkipExtraNames $SkipExtraNames -KnownProfiles $KnownProfiles -SettingsPath $SettingsPath
    $extraWarnings = New-Object System.Collections.Generic.List[string]
    foreach ($extraWarning in @($selection.Warnings)) {
        if ($extraWarning) { $extraWarnings.Add([string]$extraWarning) }
    }
    $extraWritten = New-Object System.Collections.Generic.List[string]
    foreach ($extra in @($selection.Write)) {
        if ($null -eq $extra) { continue }
        # colorScheme only. Font, acrylic, background image, and cursor shape
        # stay on the PowerShell profiles. The scheme itself carries the 16
        # colors, background, foreground, and cursor color.
        $extraIdentity = [pscustomobject]@{
            Guid   = $extra.Guid
            Source = $extra.Source
            Name   = $extra.Name
            Kind   = 'extra'
        }
        $extraPairs = New-Object System.Collections.Generic.List[psobject]
        $extraPairs.Add([pscustomobject]@{ Name = 'colorScheme'; Json = (ConvertTo-ChromaJsonString $schemeName) })
        $edits += @(Add-ChromaValueEdits -Text $Text -ObjectNode $extra.Node -Pairs @($extraPairs.ToArray()) -IndentUnit $unit -Newline $newline -Entries $entries -Identity $extraIdentity -PropertyPrefix '')
        $extraWritten.Add((Get-ChromaProfileLabel $extra))
    }
    $newText = Invoke-ChromaTextEdits -Text $Text -Edits $edits
    $lines = @(
        ("Update " + $SettingsPath),
        ("Scheme " + $schemeName)
    )
    if ($windowThemeWritten) {
        $lines += ("Window theme " + $schemeName)
        $lines += $script:ChromaWindowThemeScope
    }
    elseif ($windowThemeReason) {
        $lines += $windowThemeReason
    }
    foreach ($extraLabel in @($extraWritten.ToArray())) {
        if ($extraLabel) { $lines += ('Color scheme on ' + $extraLabel) }
    }
    if ($matched -eq 0 -and $extraWritten.Count -eq 0) {
        $lines += 'No Windows PowerShell or PowerShell profile entry was found. The scheme will still be written.'
    }
    return [pscustomobject]@{
        Path                   = $SettingsPath
        Bom                    = $Bom
        OriginalText           = $Text
        NewText                = $newText
        Entries                = @($entries.ToArray())
        CreatedSchemesProperty = $createdSchemesProperty
        CreatedThemesProperty  = $createdThemesProperty
        WindowThemeWritten     = $windowThemeWritten
        WindowThemeReason      = $windowThemeReason
        WindowThemeWarn        = $windowThemeWarn
        WindowThemeVersion     = $windowThemeVersion
        WindowThemeSource      = $windowThemeSource
        VersionCache           = $versionCache
        Images                 = @($images)
        Lines                  = $lines
        SchemeName             = $schemeName
        MatchedProfiles        = $matched
        ExtraProfiles          = @($selection.Remember)
        ExtraWarnings          = @($extraWarnings.ToArray())
        ExtraWritten           = @($extraWritten.ToArray())
    }
}

function Find-ChromaProfileForEntry {
    param($Root, $Entry)
    $list = Get-ChromaProfileListNode $Root
    if (-not $list) { return $null }
    $guid = Get-ChromaNormalizedGuid ([string](Get-ChromaDictValue $Entry 'guid'))
    $source = [string](Get-ChromaDictValue $Entry 'source')
    $name = [string](Get-ChromaDictValue $Entry 'profileName')
    foreach ($profile in @($list.Elements)) {
        if ($profile.Kind -ne 'Object') { continue }
        if ($guid) {
            $pg = Get-ChromaNormalizedGuid (Get-ChromaJsonPropertyString $profile 'guid')
            if ($pg -eq $guid) { return $profile }
            continue
        }
        if ($source -and (Get-ChromaJsonPropertyString $profile 'source') -ceq $source) { return $profile }
        if ($name -and (Get-ChromaJsonPropertyString $profile 'name') -ceq $name) { return $profile }
    }
    return $null
}

function Find-ChromaPropertyByPath {
    param($ObjectNode, [string]$PropertyPath)
    $current = $ObjectNode
    $prop = $null
    foreach ($part in $PropertyPath.Split('.')) {
        if ($null -eq $current -or $current.Kind -ne 'Object') { return $null }
        $prop = Find-ChromaJsonProperty $current $part
        if (-not $prop) { return $null }
        $current = $prop.Value
    }
    return $prop
}

function Undo-ChromaSettingsEntry {
    param([string]$Text, $Entry, $Document)
    $doc = $Document
    if (-not $doc) {
        try {
            $doc = Read-ChromaJsonCDocument $Text
        }
        catch {
            return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail 'settings.json could not be parsed')
        }
    }
    $type = [string](Get-ChromaDictValue $Entry 'type')
    $written = Get-ChromaDictValue $Entry 'writtenText'
    $prior = Get-ChromaDictValue $Entry 'priorText'
    $priorMissing = ($null -eq $prior)
    if ($type -eq 'scheme' -or $type -eq 'windowTheme') {
        $name = [string](Get-ChromaDictValue $Entry 'name')
        $arrayName = 'schemes'
        if ($type -eq 'windowTheme') { $arrayName = 'themes' }
        $arrayProp = Find-ChromaJsonProperty $doc.Root $arrayName
        if (-not $arrayProp -or $arrayProp.Value.Kind -ne 'Array') {
            if ($priorMissing) { return (New-ChromaUndoResult -Text $Text -Status 'missing' -Detail $name) }
            return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $name)
        }
        $found = $null
        foreach ($element in @($arrayProp.Value.Elements)) {
            if ($element.Kind -eq 'Object' -and (Get-ChromaJsonPropertyString $element 'name') -ceq $name) { $found = $element }
        }
        if (-not $found) {
            if ($priorMissing) { return (New-ChromaUndoResult -Text $Text -Status 'missing' -Detail $name) }
            return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $name)
        }
        $raw = Get-ChromaJsonSlice $Text ([int]$found.Start) ([int]$found.End)
        if ($raw -cne [string]$written) {
            return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $name)
        }
        if ($priorMissing) {
            $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$found.Start) -MemberEnd ([int]$found.End)
            if ($Document) {
                if ($type -eq 'windowTheme') {
                    return (New-ChromaUndoResult -Text $Text -Status 'reverted' -Detail $name -RemovedWindowTheme -Edit $span)
                }
                return (New-ChromaUndoResult -Text $Text -Status 'reverted' -Detail $name -RemovedScheme -Edit $span)
            }
            $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($span)
            if ($type -eq 'windowTheme') {
                return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $name -RemovedWindowTheme)
            }
            return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $name -RemovedScheme)
        }
        $edit = [pscustomobject]@{ Start = [int]$found.Start; End = [int]$found.End; Text = [string]$prior }
        if ($Document) {
            return (New-ChromaUndoResult -Text $Text -Status 'reverted' -Detail $name -Edit $edit)
        }
        $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($edit)
        return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $name)
    }
    $property = [string](Get-ChromaDictValue $Entry 'property')
    $profileName = ''
    $entryKind = ''
    if ($type -eq 'settingsProperty') {
        $prop = Find-ChromaJsonProperty $doc.Root $property
    }
    else {
        $profileName = [string](Get-ChromaDictValue $Entry 'profileName')
        $entryKind = [string](Get-ChromaDictValue $Entry 'kind')
        $profile = Find-ChromaProfileForEntry $doc.Root $Entry
        if (-not $profile) {
            # The tab was removed. That is not a hand edit of its colorScheme,
            # even when Chroma had saved the previous value.
            return (New-ChromaUndoResult -Text $Text -Status 'missing' -Detail $property)
        }
        $prop = Find-ChromaPropertyByPath $profile $property
    }
    if (-not $prop) {
        if ($priorMissing) { return (New-ChromaUndoResult -Text $Text -Status 'missing' -Detail $property) }
        return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $property -ProfileName $profileName -EntryKind $entryKind)
    }
    $raw = Get-ChromaJsonSlice $Text ([int]$prop.Value.Start) ([int]$prop.Value.End)
    if ($raw -cne [string]$written) {
        return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $property -ProfileName $profileName -EntryKind $entryKind)
    }
    if ($priorMissing) {
        $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$prop.NameStart) -MemberEnd ([int]$prop.Value.End)
        if ($Document) {
            return (New-ChromaUndoResult -Text $Text -Status 'reverted' -Detail $property -Edit $span)
        }
        $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($span)
        return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $property)
    }
    $edit = [pscustomobject]@{ Start = [int]$prop.Value.Start; End = [int]$prop.Value.End; Text = [string]$prior }
    if ($Document) {
        return (New-ChromaUndoResult -Text $Text -Status 'reverted' -Detail $property -Edit $edit)
    }
    $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($edit)
    return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $property)
}

function New-ChromaUndoResult {
    param(
        [string]$Text,
        [string]$Status,
        [string]$Detail,
        [string]$ProfileName = '',
        [string]$EntryKind = '',
        [switch]$RemovedScheme,
        [switch]$RemovedWindowTheme,
        $Edit = $null
    )
    return [pscustomobject]@{
        Text                = $Text
        Status              = $Status
        Detail              = $Detail
        ProfileName         = $ProfileName
        EntryKind           = $EntryKind
        RemovedScheme       = [bool]$RemovedScheme
        RemovedWindowTheme  = [bool]$RemovedWindowTheme
        Edit                = $Edit
    }
}

function Test-ChromaTextEditsOverlap {
    param($Edits)
    $sorted = @($Edits | Sort-Object @{ Expression = { [int]$_.Start } }, @{ Expression = { [int]$_.End } })
    for ($i = 1; $i -lt $sorted.Count; $i++) {
        if ([int]$sorted[$i].Start -lt [int]$sorted[$i - 1].End) { return $true }
    }
    return $false
}

function Invoke-ChromaSettingsEntryUndo {
    param([string]$Text, $Entries)
    $pending = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @($Entries)) {
        if ($null -ne $entry) { $pending.Add($entry) }
    }
    $results = New-Object System.Collections.Generic.List[object]
    if ($pending.Count -eq 0) {
        return [pscustomobject]@{ Text = $Text; Results = @() }
    }
    $doc = $null
    try { $doc = Read-ChromaJsonCDocument $Text }
    catch { $doc = $null }
    if (-not $doc) {
        foreach ($entry in $pending) {
            $results.Add((New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail 'settings.json could not be parsed'))
        }
        return [pscustomobject]@{ Text = $Text; Results = @($results.ToArray()) }
    }
    # One parse for the file. Each entry contributes a span in that document.
    # Applying those spans from the end keeps the offsets valid.
    $edits = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $pending) {
        $result = Undo-ChromaSettingsEntry -Text $Text -Entry $entry -Document $doc
        if ($result.Edit) { $edits.Add($result.Edit) }
        $results.Add($result)
    }
    if ($edits.Count -gt 0 -and (Test-ChromaTextEditsOverlap -Edits @($edits.ToArray()))) {
        # A removal that takes the following comma can share that comma with
        # the next member. Re-parse between those edits so the bytes stay exact.
        $results = New-Object System.Collections.Generic.List[object]
        foreach ($entry in $pending) {
            $result = Undo-ChromaSettingsEntry -Text $Text -Entry $entry
            if ($result.Status -eq 'reverted') { $Text = [string]$result.Text }
            $results.Add($result)
        }
        return [pscustomobject]@{ Text = $Text; Results = @($results.ToArray()) }
    }
    if ($edits.Count -gt 0) {
        $Text = Invoke-ChromaTextEdits -Text $Text -Edits @($edits.ToArray())
    }
    return [pscustomobject]@{ Text = $Text; Results = @($results.ToArray()) }
}

function Undo-ChromaRecordedSettings {
    param([string]$Text, $FileRecord)
    $removedSchemes = New-Object System.Collections.Generic.List[string]
    $removedWindowThemes = New-Object System.Collections.Generic.List[string]
    $conflicts = New-Object System.Collections.Generic.List[string]
    $colorSchemeConflicts = New-Object System.Collections.Generic.List[object]
    $undo = Invoke-ChromaSettingsEntryUndo -Text $Text -Entries @(Get-ChromaDictValue $FileRecord 'entries')
    $Text = [string]$undo.Text
    foreach ($result in @($undo.Results)) {
        if ($null -eq $result) { continue }
        if ($result.Status -eq 'reverted') {
            if ($result.RemovedScheme) { $removedSchemes.Add([string]$result.Detail) }
            if ($result.RemovedWindowTheme) { $removedWindowThemes.Add([string]$result.Detail) }
        }
        elseif ($result.Status -eq 'conflict') {
            $conflicts.Add([string]$result.Detail)
            if ([string]$result.Detail -eq 'colorScheme' -and [string]$result.ProfileName) {
                $colorSchemeConflicts.Add([pscustomobject]@{
                    Name = [string]$result.ProfileName
                    Kind = [string]$result.EntryKind
                })
            }
        }
    }
    $created = Get-ChromaDictValue $FileRecord 'createdSchemesProperty'
    if ($created -and $removedSchemes.Count -gt 0) {
        $stripped = Remove-ChromaEmptyJsonArrayProperty -Text $Text -Name 'schemes'
        if ($null -ne $stripped) { $Text = $stripped }
    }
    $createdThemes = Get-ChromaDictValue $FileRecord 'createdThemesProperty'
    if ($createdThemes -and $removedWindowThemes.Count -gt 0) {
        $strippedThemes = Remove-ChromaEmptyJsonArrayProperty -Text $Text -Name 'themes'
        if ($null -ne $strippedThemes) { $Text = $strippedThemes }
    }
    return [pscustomobject]@{
        Text                 = $Text
        RemovedSchemes       = @($removedSchemes.ToArray())
        RemovedWindowThemes  = @($removedWindowThemes.ToArray())
        Conflicts            = @($conflicts.ToArray())
        ColorSchemeConflicts = @($colorSchemeConflicts.ToArray())
    }
}

function Remove-ChromaEmptySchemesProperty {
    param([string]$Text)
    return (Remove-ChromaEmptyJsonArrayProperty -Text $Text -Name 'schemes')
}

function Remove-ChromaEmptyJsonArrayProperty {
    param([string]$Text, [string]$Name)
    try {
        $doc = Read-ChromaJsonCDocument $Text
    }
    catch { return $Text }
    $prop = Find-ChromaJsonProperty $doc.Root $Name
    if (-not $prop -or $prop.Value.Kind -ne 'Array') { return $Text }
    if (@($prop.Value.Elements).Count -ne 0) { return $Text }
    $raw = Get-ChromaJsonSlice $Text ([int]$prop.Value.Start) ([int]$prop.Value.End)
    if ($raw -notmatch '^\s*\[\s*\]\s*$') { return $Text }
    $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$prop.NameStart) -MemberEnd ([int]$prop.Value.End)
    return (Invoke-ChromaTextEdits -Text $Text -Edits @($span))
}
