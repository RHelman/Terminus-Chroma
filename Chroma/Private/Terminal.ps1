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
        $VersionCache
    )
    $newline = Get-ChromaNewline $Text
    $unit = Get-ChromaIndentUnit $Text
    try {
        $doc = Read-ChromaJsonCDocument $Text
    }
    catch {
        Stop-Chroma 3 ("Could not parse settings.json: " + $_.Exception.Message)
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
    if ($list) {
        foreach ($profile in @($list.Elements)) {
            if ($profile.Kind -ne 'Object') { continue }
            $kind = Get-ChromaProfileKind $profile
            if ($kind -eq 'desktop' -and -not $wantDesktop) { continue }
            if ($kind -eq 'core' -and -not $wantCore) { continue }
            if (-not $kind) { continue }
            $matched++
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
    if ($matched -eq 0) {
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
    param([string]$Text, $Entry)
    try {
        $doc = Read-ChromaJsonCDocument $Text
    }
    catch {
        return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail 'settings.json could not be parsed')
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
            $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($span)
            if ($type -eq 'windowTheme') {
                return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $name -RemovedWindowTheme)
            }
            return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $name -RemovedScheme)
        }
        $edit = [pscustomobject]@{ Start = [int]$found.Start; End = [int]$found.End; Text = [string]$prior }
        $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($edit)
        return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $name)
    }
    $property = [string](Get-ChromaDictValue $Entry 'property')
    if ($type -eq 'settingsProperty') {
        $prop = Find-ChromaJsonProperty $doc.Root $property
    }
    else {
        $profile = Find-ChromaProfileForEntry $doc.Root $Entry
        if (-not $profile) {
            if ($priorMissing) { return (New-ChromaUndoResult -Text $Text -Status 'missing' -Detail $property) }
            return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $property)
        }
        $prop = Find-ChromaPropertyByPath $profile $property
    }
    if (-not $prop) {
        if ($priorMissing) { return (New-ChromaUndoResult -Text $Text -Status 'missing' -Detail $property) }
        return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $property)
    }
    $raw = Get-ChromaJsonSlice $Text ([int]$prop.Value.Start) ([int]$prop.Value.End)
    if ($raw -cne [string]$written) {
        return (New-ChromaUndoResult -Text $Text -Status 'conflict' -Detail $property)
    }
    if ($priorMissing) {
        $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$prop.NameStart) -MemberEnd ([int]$prop.Value.End)
        $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($span)
        return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $property)
    }
    $edit = [pscustomobject]@{ Start = [int]$prop.Value.Start; End = [int]$prop.Value.End; Text = [string]$prior }
    $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($edit)
    return (New-ChromaUndoResult -Text $updated -Status 'reverted' -Detail $property)
}

function New-ChromaUndoResult {
    param(
        [string]$Text,
        [string]$Status,
        [string]$Detail,
        [switch]$RemovedScheme,
        [switch]$RemovedWindowTheme
    )
    return [pscustomobject]@{
        Text                = $Text
        Status              = $Status
        Detail              = $Detail
        RemovedScheme       = [bool]$RemovedScheme
        RemovedWindowTheme  = [bool]$RemovedWindowTheme
    }
}

function Undo-ChromaRecordedSettings {
    param([string]$Text, $FileRecord)
    $removedSchemes = New-Object System.Collections.Generic.List[string]
    $removedWindowThemes = New-Object System.Collections.Generic.List[string]
    $conflicts = New-Object System.Collections.Generic.List[string]
    foreach ($entry in @(Get-ChromaDictValue $FileRecord 'entries')) {
        if ($null -eq $entry) { continue }
        $result = Undo-ChromaSettingsEntry -Text $Text -Entry $entry
        if ($result.Status -eq 'reverted') {
            $Text = $result.Text
            if ($result.RemovedScheme) { $removedSchemes.Add([string]$result.Detail) }
            if ($result.RemovedWindowTheme) { $removedWindowThemes.Add([string]$result.Detail) }
        }
        elseif ($result.Status -eq 'conflict') {
            $conflicts.Add([string]$result.Detail)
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
