function Throw-ChromaStrictJson {
    param([Parameter(Mandatory = $true)][string]$Message)
    $ex = New-Object System.Exception $Message
    $null = $ex.Data.Add('ChromaKind', 'StrictJson')
    throw $ex
}

function Skip-ChromaStrictSpace {
    param($State)
    $text = $State.Text
    $n = $State.Length
    $i = $State.Index
    while ($i -lt $n) {
        $c = $text[$i]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") {
            $i++
            continue
        }
        if ($c -eq '/') {
            Throw-ChromaStrictJson ('Theme files are strict JSON and cannot contain comments.')
        }
        break
    }
    $State.Index = $i
}

function Read-ChromaJsonString {
    param($State)
    $text = $State.Text
    $n = $State.Length
    $i = $State.Index + 1
    $sb = New-Object System.Text.StringBuilder
    while ($i -lt $n) {
        $c = $text[$i]
        if ($c -eq '"') {
            $State.Index = $i + 1
            return $sb.ToString()
        }
        if ($c -eq '\') {
            $i++
            if ($i -ge $n) { Throw-ChromaStrictJson ('Unterminated escape in JSON string.') }
            $e = $text[$i]
            $handled = $true
            if ($e -eq '"') { $null = $sb.Append('"'); $i++ }
            elseif ($e -eq '\') { $null = $sb.Append('\'); $i++ }
            elseif ($e -eq '/') { $null = $sb.Append('/'); $i++ }
            elseif ($e -eq 'b') { $null = $sb.Append([char]8); $i++ }
            elseif ($e -eq 'f') { $null = $sb.Append([char]12); $i++ }
            elseif ($e -eq 'n') { $null = $sb.Append([char]10); $i++ }
            elseif ($e -eq 'r') { $null = $sb.Append([char]13); $i++ }
            elseif ($e -eq 't') { $null = $sb.Append([char]9); $i++ }
            elseif ($e -eq 'u') {
                if ($i + 4 -ge $n) { Throw-ChromaStrictJson ('Bad unicode escape in JSON string.') }
                $hex = $text.Substring($i + 1, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { Throw-ChromaStrictJson ('Bad unicode escape in JSON string.') }
                $code = [Convert]::ToInt32($hex, 16)
                $i += 5
                $paired = $false
                if ($code -ge 0xD800 -and $code -le 0xDBFF -and ($i + 5) -lt $n -and $text[$i] -eq '\' -and $text[$i + 1] -eq 'u') {
                    $hex2 = $text.Substring($i + 2, 4)
                    if ($hex2 -match '^[0-9A-Fa-f]{4}$') {
                        $low = [Convert]::ToInt32($hex2, 16)
                        if ($low -ge 0xDC00 -and $low -le 0xDFFF) {
                            $cp = 0x10000 + (($code - 0xD800) * 0x400) + ($low - 0xDC00)
                            $null = $sb.Append([char]::ConvertFromUtf32($cp))
                            $i += 6
                            $paired = $true
                        }
                    }
                }
                if (-not $paired) {
                    $null = $sb.Append([char]$code)
                }
            }
            else { Throw-ChromaStrictJson ('Invalid escape in JSON string.') }
            continue
        }
        if ([int]$c -lt 0x20) { Throw-ChromaStrictJson ('Unescaped control character in JSON string.') }
        $null = $sb.Append($c)
        $i++
    }
    Throw-ChromaStrictJson ('Unterminated JSON string.')
}

function Read-ChromaJsonNumber {
    param($State)
    $text = $State.Text
    $n = $State.Length
    $i = $State.Index
    $start = $i
    if ($i -lt $n -and $text[$i] -eq '-') { $i++ }
    if ($i -ge $n -or -not [char]::IsDigit($text[$i])) { Throw-ChromaStrictJson ('Invalid JSON number.') }
    if ($text[$i] -eq '0') {
        $i++
    }
    else {
        while ($i -lt $n -and [char]::IsDigit($text[$i])) { $i++ }
    }
    $isFloat = $false
    if ($i -lt $n -and $text[$i] -eq '.') {
        $isFloat = $true
        $i++
        if ($i -ge $n -or -not [char]::IsDigit($text[$i])) { Throw-ChromaStrictJson ('Invalid JSON number.') }
        while ($i -lt $n -and [char]::IsDigit($text[$i])) { $i++ }
    }
    if ($i -lt $n -and ($text[$i] -eq 'e' -or $text[$i] -eq 'E')) {
        $isFloat = $true
        $i++
        if ($i -lt $n -and ($text[$i] -eq '+' -or $text[$i] -eq '-')) { $i++ }
        if ($i -ge $n -or -not [char]::IsDigit($text[$i])) { Throw-ChromaStrictJson ('Invalid JSON number.') }
        while ($i -lt $n -and [char]::IsDigit($text[$i])) { $i++ }
    }
    $token = $text.Substring($start, $i - $start)
    $State.Index = $i
    if (-not $isFloat) {
        return [int64]::Parse($token, [Globalization.CultureInfo]::InvariantCulture)
    }
    return [double]::Parse($token, [Globalization.CultureInfo]::InvariantCulture)
}

function Read-ChromaStrictValue {
    param($State)
    if (-not $State.ContainsKey('Depth')) { $State.Depth = 0 }
    if ($State.Depth -ge 64) { Throw-ChromaStrictJson 'JSON nesting exceeds the supported limit of 64 levels.' }
    $State.Depth++
    try {
    Skip-ChromaStrictSpace $State
    if ($State.Index -ge $State.Length) { Throw-ChromaStrictJson ('Unexpected end of JSON.') }
    $c = $State.Text[$State.Index]
    if ($c -eq '"') { return (Read-ChromaJsonString $State) }
    if ($c -eq '{') {
        $obj = Read-ChromaStrictObject $State
        return ,$obj
    }
    if ($c -eq '[') {
        $arr = Read-ChromaStrictArray $State
        return ,$arr
    }
    if ($c -eq 't') { return (Read-ChromaLiteral $State 'true' $true) }
    if ($c -eq 'f') { return (Read-ChromaLiteral $State 'false' $false) }
    if ($c -eq 'n') {
        $null = Read-ChromaLiteral $State 'null' $null
        return ,$null
    }
    if ($c -eq '-' -or [char]::IsDigit($c)) { return (Read-ChromaJsonNumber $State) }
    Throw-ChromaStrictJson ('Unexpected character in JSON.')
    } finally { $State.Depth-- }
}

function Read-ChromaLiteral {
    param($State, [string]$Word, $Value)
    $len = $Word.Length
    if ($State.Index + $len -gt $State.Length) { Throw-ChromaStrictJson ("Expected $Word.") }
    $slice = $State.Text.Substring($State.Index, $len)
    if ($slice -cne $Word) { Throw-ChromaStrictJson ("Expected $Word.") }
    $State.Index += $len
    return ,$Value
}

function Read-ChromaStrictObject {
    param($State)
    $obj = New-Object System.Collections.Specialized.OrderedDictionary
    $State.Index++
    Skip-ChromaStrictSpace $State
    if ($State.Index -ge $State.Length) { Throw-ChromaStrictJson ('Unterminated JSON object.') }
    if ($State.Text[$State.Index] -eq '}') {
        $State.Index++
        return ,$obj
    }
    while ($true) {
        Skip-ChromaStrictSpace $State
        if ($State.Index -ge $State.Length -or $State.Text[$State.Index] -ne '"') {
            Throw-ChromaStrictJson ('JSON object key must be a string.')
        }
        $key = Read-ChromaJsonString $State
        if ($obj.Contains($key)) {
            Throw-ChromaStrictJson ("Duplicate key '$key'.")
        }
        Skip-ChromaStrictSpace $State
        if ($State.Index -ge $State.Length -or $State.Text[$State.Index] -ne ':') {
            Throw-ChromaStrictJson ("Expected ':' after JSON key '$key'.")
        }
        $State.Index++
        $value = Read-ChromaStrictValue $State
        $obj.Add($key, $value)
        Skip-ChromaStrictSpace $State
        if ($State.Index -ge $State.Length) { Throw-ChromaStrictJson ('Unterminated JSON object.') }
        $c = $State.Text[$State.Index]
        if ($c -eq '}') {
            $State.Index++
            return ,$obj
        }
        if ($c -eq ',') {
            $State.Index++
            Skip-ChromaStrictSpace $State
            if ($State.Index -lt $State.Length -and $State.Text[$State.Index] -eq '}') {
                Throw-ChromaStrictJson ('Theme files are strict JSON and cannot contain trailing commas.')
            }
            continue
        }
        Throw-ChromaStrictJson ('Expected comma or end of JSON object.')
    }
}

function Read-ChromaStrictArray {
    param($State)
    $items = New-Object System.Collections.Generic.List[psobject]
    $State.Index++
    Skip-ChromaStrictSpace $State
    if ($State.Index -ge $State.Length) { Throw-ChromaStrictJson ('Unterminated JSON array.') }
    if ($State.Text[$State.Index] -eq ']') {
        $State.Index++
        return ,$items.ToArray()
    }
    while ($true) {
        $value = Read-ChromaStrictValue $State
        $items.Add($value)
        Skip-ChromaStrictSpace $State
        if ($State.Index -ge $State.Length) { Throw-ChromaStrictJson ('Unterminated JSON array.') }
        $c = $State.Text[$State.Index]
        if ($c -eq ']') {
            $State.Index++
            return ,$items.ToArray()
        }
        if ($c -eq ',') {
            $State.Index++
            Skip-ChromaStrictSpace $State
            if ($State.Index -lt $State.Length -and $State.Text[$State.Index] -eq ']') {
                Throw-ChromaStrictJson ('Theme files are strict JSON and cannot contain trailing commas.')
            }
            continue
        }
        Throw-ChromaStrictJson ('Expected comma or end of JSON array.')
    }
}

function Read-ChromaStrictJson {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    if ($Text.Length -gt 0 -and [int]$Text[0] -eq 0xFEFF) {
        Throw-ChromaStrictJson ('Theme file starts with a UTF-8 BOM.')
    }
    $state = @{ Text = $Text; Index = 0; Length = $Text.Length }
    Skip-ChromaStrictSpace $state
    if ($state.Index -ge $state.Length) { Throw-ChromaStrictJson ('Theme file is empty.') }
    $value = Read-ChromaStrictValue $state
    Skip-ChromaStrictSpace $state
    if ($state.Index -lt $state.Length) {
        Throw-ChromaStrictJson ('Theme file has trailing content after the JSON value.')
    }
    return ,$value
}

function ConvertTo-ChromaJsonText {
    param(
        $Value,
        [int]$Depth = 0,
        [string]$IndentUnit = '  ',
        [string]$Newline = "`n",
        [switch]$Pretty
    )
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }
    if ($Value -is [string]) { return (ConvertTo-ChromaJsonString $Value) }
    if ((Test-ChromaWholeNumber $Value) -or $Value -is [double] -or $Value -is [float] -or $Value -is [decimal]) {
        return (ConvertTo-ChromaJsonNumber $Value)
    }
    if ($Value -is [System.Array] -or ($Value -is [System.Collections.IList] -and -not ($Value -is [string]))) {
        $items = @()
        foreach ($item in @($Value)) {
            $items += (ConvertTo-ChromaJsonText -Value $item -Depth ($Depth + 1) -IndentUnit $IndentUnit -Newline $Newline -Pretty:$Pretty)
        }
        if (-not $Pretty -or $items.Count -eq 0) {
            return '[' + ($items -join ',') + ']'
        }
        $pad = $IndentUnit * ($Depth + 1)
        $close = $IndentUnit * $Depth
        $body = @()
        foreach ($item in $items) { $body += ($pad + $item) }
        return '[' + $Newline + ($body -join (',' + $Newline)) + $Newline + $close + ']'
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = @(Get-ChromaDictKeys $Value)
        $parts = @()
        foreach ($key in $keys) {
            $child = ConvertTo-ChromaJsonText -Value $Value[$key] -Depth ($Depth + 1) -IndentUnit $IndentUnit -Newline $Newline -Pretty:$Pretty
            $parts += ((ConvertTo-ChromaJsonString ([string]$key)) + ': ' + $child)
        }
        if (-not $Pretty -or $parts.Count -eq 0) {
            return '{' + ($parts -join ',') + '}'
        }
        $pad = $IndentUnit * ($Depth + 1)
        $close = $IndentUnit * $Depth
        $body = @()
        foreach ($part in $parts) { $body += ($pad + $part) }
        return '{' + $Newline + ($body -join (',' + $Newline)) + $Newline + $close + '}'
    }
    if ($Value -is [pscustomobject]) {
        $dict = New-Object System.Collections.Specialized.OrderedDictionary
        foreach ($prop in $Value.PSObject.Properties) {
            $dict.Add($prop.Name, $prop.Value)
        }
        return (ConvertTo-ChromaJsonText -Value $dict -Depth $Depth -IndentUnit $IndentUnit -Newline $Newline -Pretty:$Pretty)
    }
    return (ConvertTo-ChromaJsonString ([string]$Value))
}
