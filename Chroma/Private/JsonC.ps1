function Skip-ChromaJsonCTrivia {
    param($State)
    $text = $State.Text
    $n = $State.Length
    $i = [int]$State.Index
    while ($i -lt $n) {
        $c = $text[$i]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") {
            $i++
            continue
        }
        if ($c -eq '/' -and ($i + 1) -lt $n) {
            $next = $text[$i + 1]
            if ($next -eq '/') {
                $i += 2
                while ($i -lt $n -and $text[$i] -ne "`n") { $i++ }
                continue
            }
            if ($next -eq '*') {
                $i += 2
                $closed = $false
                while (($i + 1) -lt $n) {
                    if ($text[$i] -eq '*' -and $text[$i + 1] -eq '/') {
                        $i += 2
                        $closed = $true
                        break
                    }
                    $i++
                }
                if (-not $closed) { throw 'Unterminated block comment in settings.json.' }
                continue
            }
        }
        break
    }
    $State.Index = $i
}

function Read-ChromaJsonCValue {
    param($State)
    Skip-ChromaJsonCTrivia $State
    if ($State.Index -ge $State.Length) { throw 'Unexpected end of settings.json.' }
    $c = $State.Text[$State.Index]
    if ($c -eq '"') { return (Read-ChromaJsonCStringNode $State) }
    if ($c -eq '{') { return (Read-ChromaJsonCObject $State) }
    if ($c -eq '[') { return (Read-ChromaJsonCArray $State) }
    if ($c -eq 't' -or $c -eq 'f' -or $c -eq 'n') { return (Read-ChromaJsonCLiteral $State) }
    if ($c -eq '-' -or [char]::IsDigit($c)) { return (Read-ChromaJsonCNumber $State) }
    throw 'Unexpected character in settings.json.'
}

function Read-ChromaJsonCStringNode {
    param($State)
    $start = [int]$State.Index
    $value = Read-ChromaJsonString $State
    return [pscustomobject]@{
        Kind  = 'String'
        Start = $start
        End   = [int]$State.Index
        Value = $value
    }
}

function Read-ChromaJsonCNumber {
    param($State)
    $start = [int]$State.Index
    $value = Read-ChromaJsonNumber $State
    return [pscustomobject]@{
        Kind  = 'Number'
        Start = $start
        End   = [int]$State.Index
        Value = $value
    }
}

function Read-ChromaJsonCLiteral {
    param($State)
    $start = [int]$State.Index
    $text = $State.Text
    $rest = $text.Substring($start)
    if ($rest.StartsWith('true')) {
        $State.Index = $start + 4
        return [pscustomobject]@{ Kind = 'Boolean'; Start = $start; End = ($start + 4); Value = $true }
    }
    if ($rest.StartsWith('false')) {
        $State.Index = $start + 5
        return [pscustomobject]@{ Kind = 'Boolean'; Start = $start; End = ($start + 5); Value = $false }
    }
    if ($rest.StartsWith('null')) {
        $State.Index = $start + 4
        return [pscustomobject]@{ Kind = 'Null'; Start = $start; End = ($start + 4); Value = $null }
    }
    throw 'Expected true, false, or null in settings.json.'
}

function Read-ChromaJsonCObject {
    param($State)
    $start = [int]$State.Index
    $props = New-Object System.Collections.Generic.List[psobject]
    $State.Index++
    Skip-ChromaJsonCTrivia $State
    if ($State.Index -lt $State.Length -and $State.Text[$State.Index] -eq '}') {
        $State.Index++
        return [pscustomobject]@{ Kind = 'Object'; Start = $start; End = [int]$State.Index; Properties = $props; Value = $null }
    }
    while ($true) {
        Skip-ChromaJsonCTrivia $State
        if ($State.Index -ge $State.Length -or $State.Text[$State.Index] -ne '"') {
            throw 'settings.json object key must be a string.'
        }
        $nameStart = [int]$State.Index
        $name = Read-ChromaJsonString $State
        $nameEnd = [int]$State.Index
        Skip-ChromaJsonCTrivia $State
        if ($State.Index -ge $State.Length -or $State.Text[$State.Index] -ne ':') {
            throw "Expected ':' after key '$name' in settings.json."
        }
        $State.Index++
        $value = Read-ChromaJsonCValue $State
        $props.Add([pscustomobject]@{
                Name      = $name
                NameStart = $nameStart
                NameEnd   = $nameEnd
                Value     = $value
            })
        Skip-ChromaJsonCTrivia $State
        if ($State.Index -ge $State.Length) { throw 'Unterminated object in settings.json.' }
        $c = $State.Text[$State.Index]
        if ($c -eq '}') {
            $State.Index++
            return [pscustomobject]@{ Kind = 'Object'; Start = $start; End = [int]$State.Index; Properties = $props; Value = $null }
        }
        if ($c -eq ',') {
            $State.Index++
            Skip-ChromaJsonCTrivia $State
            if ($State.Index -lt $State.Length -and $State.Text[$State.Index] -eq '}') {
                $State.Index++
                return [pscustomobject]@{ Kind = 'Object'; Start = $start; End = [int]$State.Index; Properties = $props; Value = $null }
            }
            continue
        }
        throw 'Expected comma or end of object in settings.json.'
    }
}

function Read-ChromaJsonCArray {
    param($State)
    $start = [int]$State.Index
    $items = New-Object System.Collections.Generic.List[psobject]
    $State.Index++
    Skip-ChromaJsonCTrivia $State
    if ($State.Index -lt $State.Length -and $State.Text[$State.Index] -eq ']') {
        $State.Index++
        return [pscustomobject]@{ Kind = 'Array'; Start = $start; End = [int]$State.Index; Elements = $items; Value = $null }
    }
    while ($true) {
        $value = Read-ChromaJsonCValue $State
        $items.Add($value)
        Skip-ChromaJsonCTrivia $State
        if ($State.Index -ge $State.Length) { throw 'Unterminated array in settings.json.' }
        $c = $State.Text[$State.Index]
        if ($c -eq ']') {
            $State.Index++
            return [pscustomobject]@{ Kind = 'Array'; Start = $start; End = [int]$State.Index; Elements = $items; Value = $null }
        }
        if ($c -eq ',') {
            $State.Index++
            Skip-ChromaJsonCTrivia $State
            if ($State.Index -lt $State.Length -and $State.Text[$State.Index] -eq ']') {
                $State.Index++
                return [pscustomobject]@{ Kind = 'Array'; Start = $start; End = [int]$State.Index; Elements = $items; Value = $null }
            }
            continue
        }
        throw 'Expected comma or end of array in settings.json.'
    }
}

function Read-ChromaJsonCDocument {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) {
        throw 'settings.json is empty.'
    }
    $state = @{ Text = $Text; Index = 0; Length = $Text.Length }
    $root = Read-ChromaJsonCValue $state
    Skip-ChromaJsonCTrivia $state
    if ($state.Index -lt $state.Length) {
        throw 'settings.json has trailing content after the JSON value.'
    }
    return [pscustomobject]@{ Text = $Text; Root = $root }
}

function Find-ChromaJsonProperty {
    param($ObjectNode, [string]$Name)
    if ($null -eq $ObjectNode) { return $null }
    if ($ObjectNode.Kind -ne 'Object') { return $null }
    $found = $null
    foreach ($prop in @($ObjectNode.Properties)) {
        if ($prop.Name -ceq $Name) { $found = $prop }
    }
    return $found
}

function Get-ChromaJsonPropertyString {
    param($ObjectNode, [string]$Name)
    $prop = Find-ChromaJsonProperty $ObjectNode $Name
    if ($null -eq $prop) { return $null }
    if ($prop.Value.Kind -ne 'String') { return $null }
    return [string]$prop.Value.Value
}

function Get-ChromaNextSignificantIndex {
    param([string]$Text, [int]$Index)
    $state = @{ Text = $Text; Index = $Index; Length = $Text.Length }
    Skip-ChromaJsonCTrivia $state
    return [int]$state.Index
}

function Get-ChromaPreviousSignificantIndex {
    param([string]$Text, [int]$Index)
    $i = $Index - 1
    while ($i -ge 0) {
        $c = $Text[$i]
        if ([char]::IsWhiteSpace($c)) { $i--; continue }
        if ($i -gt 0 -and $c -eq '/' -and $Text[$i - 1] -eq '*') {
            $i -= 2
            while ($i -gt 0) {
                if ($Text[$i] -eq '/' -and ($i + 1) -lt $Text.Length -and $Text[$i + 1] -eq '*') {
                    $i--
                    break
                }
                $i--
            }
            continue
        }
        $lineStart = 0
        $nl = -1
        if ($i -gt 0) { $nl = $Text.LastIndexOf("`n", $i) }
        if ($nl -ge 0) { $lineStart = $nl + 1 }
        $commentAt = -1
        $inString = $false
        $escape = $false
        for ($j = $lineStart; $j -lt $i; $j++) {
            $cj = $Text[$j]
            if ($inString) {
                if ($escape) { $escape = $false; continue }
                if ($cj -eq '\') { $escape = $true; continue }
                if ($cj -eq '"') { $inString = $false }
                continue
            }
            if ($cj -eq '"') { $inString = $true; continue }
            if ($cj -eq '/' -and ($j + 1) -le $i -and $Text[$j + 1] -eq '/') {
                $commentAt = $j
                break
            }
        }
        if ($commentAt -ge 0) {
            $i = $commentAt - 1
            continue
        }
        return $i
    }
    return -1
}

function Get-ChromaRemoveMemberSpan {
    param([string]$Text, [int]$MemberStart, [int]$MemberEnd)
    $prev = Get-ChromaPreviousSignificantIndex $Text $MemberStart
    if ($prev -ge 0 -and $Text[$prev] -eq ',') {
        return [pscustomobject]@{ Start = $prev; End = $MemberEnd; Text = '' }
    }
    $next = Get-ChromaNextSignificantIndex $Text $MemberEnd
    if ($next -lt $Text.Length -and $Text[$next] -eq ',') {
        return [pscustomobject]@{ Start = $MemberStart; End = ($next + 1); Text = '' }
    }
    return [pscustomobject]@{ Start = $MemberStart; End = $MemberEnd; Text = '' }
}

function Get-ChromaPropertyInsertEdits {
    param(
        [string]$Text,
        $ObjectNode,
        [object[]]$Pairs,
        [string]$IndentUnit,
        [string]$Newline
    )
    $pairs = @($Pairs)
    if ($pairs.Count -eq 0) { return @() }
    $close = [int]$ObjectNode.End - 1
    $chunks = @()
    foreach ($pair in $pairs) {
        $chunks += ((ConvertTo-ChromaJsonString ([string]$pair.Name)) + ': ' + [string]$pair.Json)
    }
    $propCount = @($ObjectNode.Properties).Count
    if ($propCount -eq 0) {
        $indent = Get-ChromaLineIndent $Text $ObjectNode.Start
        $child = $indent + $IndentUnit
        $between = ''
        if ($close -gt ($ObjectNode.Start + 1)) {
            $between = $Text.Substring([int]$ObjectNode.Start + 1, $close - ([int]$ObjectNode.Start + 1))
        }
        if ($between -notmatch "`n") {
            return @([pscustomobject]@{ Start = $close; End = $close; Text = ($chunks -join ', ') })
        }
        $insertion = $Newline + $child + ($chunks -join (',' + $Newline + $child)) + $Newline + $indent
        return @([pscustomobject]@{ Start = $close; End = $close; Text = $insertion })
    }
    $last = @($ObjectNode.Properties)[$propCount - 1]
    $after = [int]$last.Value.End
    $next = Get-ChromaNextSignificantIndex $Text $after
    $needsComma = -not ($next -lt $Text.Length -and $Text[$next] -eq ',')
    $propIndent = Get-ChromaLineIndent $Text ([int]$last.NameStart)
    if (-not $propIndent) { $propIndent = $IndentUnit }
    $gap = $Text.Substring($after, $close - $after)
    if ($gap -notmatch "`n") {
        $prefix = ', '
        if (-not $needsComma) { $prefix = ' ' }
        return @([pscustomobject]@{ Start = $close; End = $close; Text = ($prefix + ($chunks -join ', ')) })
    }
    $edits = @()
    if ($needsComma) {
        $edits += [pscustomobject]@{ Start = $after; End = $after; Text = ',' }
    }
    $lineStart = $close
    $p = $close - 1
    while ($p -ge 0 -and $Text[$p] -ne "`n") { $p-- }
    if ($p -ge 0) { $lineStart = $p + 1 }
    $block = ''
    for ($i = 0; $i -lt $chunks.Count; $i++) {
        $comma = ''
        if ($i -lt ($chunks.Count - 1)) { $comma = ',' }
        $block += $propIndent + $chunks[$i] + $comma + $Newline
    }
    $edits += [pscustomobject]@{ Start = $lineStart; End = $lineStart; Text = $block }
    return $edits
}

function Get-ChromaArrayInsertEdits {
    param(
        [string]$Text,
        $ArrayNode,
        [string]$ElementJson,
        [string]$IndentUnit,
        [string]$Newline,
        [switch]$PreIndented
    )
    $close = [int]$ArrayNode.End - 1
    $count = @($ArrayNode.Elements).Count
    if ($count -eq 0) {
        $indent = Get-ChromaLineIndent $Text $ArrayNode.Start
        $child = $indent + $IndentUnit
        $between = ''
        if ($close -gt ($ArrayNode.Start + 1)) {
            $between = $Text.Substring([int]$ArrayNode.Start + 1, $close - ([int]$ArrayNode.Start + 1))
        }
        if ($between -notmatch "`n") {
            return @([pscustomobject]@{ Start = $close; End = $close; Text = $ElementJson })
        }
        $body = $ElementJson
        if (-not $PreIndented) { $body = $child + $ElementJson }
        $insertion = $Newline + $body + $Newline + $indent
        return @([pscustomobject]@{ Start = $close; End = $close; Text = $insertion })
    }
    $last = @($ArrayNode.Elements)[$count - 1]
    $after = [int]$last.End
    $next = Get-ChromaNextSignificantIndex $Text $after
    $needsComma = -not ($next -lt $Text.Length -and $Text[$next] -eq ',')
    $gap = $Text.Substring($after, $close - $after)
    if ($gap -notmatch "`n") {
        $prefix = ', '
        if (-not $needsComma) { $prefix = ' ' }
        return @([pscustomobject]@{ Start = $close; End = $close; Text = ($prefix + $ElementJson) })
    }
    $edits = @()
    if ($needsComma) { $edits += [pscustomobject]@{ Start = $after; End = $after; Text = ',' } }
    $lineStart = $close
    $p = $close - 1
    while ($p -ge 0 -and $Text[$p] -ne "`n") { $p-- }
    if ($p -ge 0) { $lineStart = $p + 1 }
    $body = $ElementJson
    if (-not $PreIndented) {
        $elemIndent = Get-ChromaLineIndent $Text ([int]$last.Start)
        if (-not $elemIndent) { $elemIndent = $IndentUnit }
        $body = $elemIndent + $ElementJson
    }
    $edits += [pscustomobject]@{ Start = $lineStart; End = $lineStart; Text = ($body + $Newline) }
    return $edits
}

function Get-ChromaArrayElementIndent {
    param([string]$Text, $ArrayNode, [string]$IndentUnit)
    $count = @($ArrayNode.Elements).Count
    if ($count -eq 0) {
        $indent = Get-ChromaLineIndent $Text ([int]$ArrayNode.Start)
        return ($indent + $IndentUnit)
    }
    $last = @($ArrayNode.Elements)[$count - 1]
    $elemIndent = Get-ChromaLineIndent $Text ([int]$last.Start)
    if (-not $elemIndent) { return $IndentUnit }
    return $elemIndent
}

function Format-ChromaSchemeText {
    param(
        $Colors,
        [string]$SchemeName,
        [string]$Indent,
        [string]$Unit,
        [string]$Newline
    )
    $child = $Indent + $Unit
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((ConvertTo-ChromaJsonString 'name') + ': ' + (ConvertTo-ChromaJsonString $SchemeName))
    foreach ($key in $script:ChromaSchemeColorKeys) {
        if ($Colors -is [System.Collections.Specialized.OrderedDictionary] -and $Colors.Contains($key)) {
            $lines.Add((ConvertTo-ChromaJsonString $key) + ': ' + (ConvertTo-ChromaJsonString ([string]$Colors[$key])))
        }
    }
    $sb = New-Object System.Text.StringBuilder
    $null = $sb.Append('{')
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $suffix = ''
        if ($i -lt ($lines.Count - 1)) { $suffix = ',' }
        $null = $sb.Append($Newline + $child + $lines[$i] + $suffix)
    }
    $null = $sb.Append($Newline + $Indent + '}')
    return $sb.ToString()
}
