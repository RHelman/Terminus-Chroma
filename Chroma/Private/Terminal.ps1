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
        [string]$PropertyPrefix
    )
    $replace = @()
    $add = @()
    foreach ($pair in @($Pairs)) {
        $prop = Find-ChromaJsonProperty $ObjectNode $pair.Name
        $undoName = $pair.Name
        if ($PropertyPrefix) { $undoName = $PropertyPrefix + '.' + $pair.Name }
        if ($prop) {
            $prior = Get-ChromaJsonSlice $Text ([int]$prop.Value.Start) ([int]$prop.Value.End)
            $replace += [pscustomobject]@{ Start = [int]$prop.Value.Start; End = [int]$prop.Value.End; Text = $pair.Json }
            $Entries.Add((New-ChromaEntry -Type 'profileProperty' -Property $undoName -Guid $Identity.Guid -Source $Identity.Source -ProfileName $Identity.Name -Kind $Identity.Kind -PriorText $prior -WrittenText $pair.Json))
        }
        else {
            $add += $pair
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
    param($Record, [string]$SettingsPath, [string]$Text, [bool]$Bom, [bool]$CurrentOnly, $State)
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
        $edits += @(Get-ChromaPropertyInsertEdits -Text $Text -ObjectNode $doc.Root -Pairs @([pscustomobject]@{ Name = 'schemes'; Json = $arrayJson }) -IndentUnit $unit -Newline $newline)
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
        return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = 'settings.json could not be parsed'; RemovedScheme = $false }
    }
    $type = [string](Get-ChromaDictValue $Entry 'type')
    $written = Get-ChromaDictValue $Entry 'writtenText'
    $prior = Get-ChromaDictValue $Entry 'priorText'
    $priorMissing = ($null -eq $prior)
    if ($type -eq 'scheme') {
        $name = [string](Get-ChromaDictValue $Entry 'name')
        $schemesProp = Find-ChromaJsonProperty $doc.Root 'schemes'
        if (-not $schemesProp -or $schemesProp.Value.Kind -ne 'Array') {
            if ($priorMissing) { return [pscustomobject]@{ Text = $Text; Status = 'missing'; Detail = $name; RemovedScheme = $false } }
            return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = $name; RemovedScheme = $false }
        }
        $found = $null
        foreach ($element in @($schemesProp.Value.Elements)) {
            if ($element.Kind -eq 'Object' -and (Get-ChromaJsonPropertyString $element 'name') -ceq $name) { $found = $element }
        }
        if (-not $found) {
            if ($priorMissing) { return [pscustomobject]@{ Text = $Text; Status = 'missing'; Detail = $name; RemovedScheme = $false } }
            return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = $name; RemovedScheme = $false }
        }
        $raw = Get-ChromaJsonSlice $Text ([int]$found.Start) ([int]$found.End)
        if ($raw -cne [string]$written) {
            return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = $name; RemovedScheme = $false }
        }
        if ($priorMissing) {
            $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$found.Start) -MemberEnd ([int]$found.End)
            $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($span)
            return [pscustomobject]@{ Text = $updated; Status = 'reverted'; Detail = $name; RemovedScheme = $true }
        }
        $edit = [pscustomobject]@{ Start = [int]$found.Start; End = [int]$found.End; Text = [string]$prior }
        $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($edit)
        return [pscustomobject]@{ Text = $updated; Status = 'reverted'; Detail = $name; RemovedScheme = $false }
    }
    $profile = Find-ChromaProfileForEntry $doc.Root $Entry
    $property = [string](Get-ChromaDictValue $Entry 'property')
    if (-not $profile) {
        if ($priorMissing) { return [pscustomobject]@{ Text = $Text; Status = 'missing'; Detail = $property; RemovedScheme = $false } }
        return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = $property; RemovedScheme = $false }
    }
    $prop = Find-ChromaPropertyByPath $profile $property
    if (-not $prop) {
        if ($priorMissing) { return [pscustomobject]@{ Text = $Text; Status = 'missing'; Detail = $property; RemovedScheme = $false } }
        return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = $property; RemovedScheme = $false }
    }
    $raw = Get-ChromaJsonSlice $Text ([int]$prop.Value.Start) ([int]$prop.Value.End)
    if ($raw -cne [string]$written) {
        return [pscustomobject]@{ Text = $Text; Status = 'conflict'; Detail = $property; RemovedScheme = $false }
    }
    if ($priorMissing) {
        $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$prop.NameStart) -MemberEnd ([int]$prop.Value.End)
        $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($span)
        return [pscustomobject]@{ Text = $updated; Status = 'reverted'; Detail = $property; RemovedScheme = $false }
    }
    $edit = [pscustomobject]@{ Start = [int]$prop.Value.Start; End = [int]$prop.Value.End; Text = [string]$prior }
    $updated = Invoke-ChromaTextEdits -Text $Text -Edits @($edit)
    return [pscustomobject]@{ Text = $updated; Status = 'reverted'; Detail = $property; RemovedScheme = $false }
}

function Undo-ChromaRecordedSettings {
    param([string]$Text, $FileRecord)
    $removedSchemes = New-Object System.Collections.Generic.List[string]
    $conflicts = New-Object System.Collections.Generic.List[string]
    foreach ($entry in @(Get-ChromaDictValue $FileRecord 'entries')) {
        if ($null -eq $entry) { continue }
        $result = Undo-ChromaSettingsEntry -Text $Text -Entry $entry
        if ($result.Status -eq 'reverted') {
            $Text = $result.Text
            if ($result.RemovedScheme) { $removedSchemes.Add([string]$result.Detail) }
        }
        elseif ($result.Status -eq 'conflict') {
            $conflicts.Add([string]$result.Detail)
        }
    }
    $created = Get-ChromaDictValue $FileRecord 'createdSchemesProperty'
    if ($created -and $removedSchemes.Count -gt 0) {
        $stripped = Remove-ChromaEmptySchemesProperty $Text
        if ($null -ne $stripped) { $Text = $stripped }
    }
    return [pscustomobject]@{
        Text            = $Text
        RemovedSchemes  = @($removedSchemes.ToArray())
        Conflicts       = @($conflicts.ToArray())
    }
}

function Remove-ChromaEmptySchemesProperty {
    param([string]$Text)
    try {
        $doc = Read-ChromaJsonCDocument $Text
    }
    catch { return $Text }
    $schemesProp = Find-ChromaJsonProperty $doc.Root 'schemes'
    if (-not $schemesProp -or $schemesProp.Value.Kind -ne 'Array') { return $Text }
    if (@($schemesProp.Value.Elements).Count -ne 0) { return $Text }
    $raw = Get-ChromaJsonSlice $Text ([int]$schemesProp.Value.Start) ([int]$schemesProp.Value.End)
    if ($raw -notmatch '^\s*\[\s*\]\s*$') { return $Text }
    $span = Get-ChromaRemoveMemberSpan -Text $Text -MemberStart ([int]$schemesProp.NameStart) -MemberEnd ([int]$schemesProp.Value.End)
    return (Invoke-ChromaTextEdits -Text $Text -Edits @($span))
}
