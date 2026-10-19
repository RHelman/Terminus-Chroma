$script:ChromaUnsafeRegex = [regex]'[\u0000-\u001F\u007F-\u009F\u00AD\u180E\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060\u2066-\u2069\u3164\uFEFF]'
$script:ChromaReservedNameRegex = [regex]'^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$'
$script:ChromaReservedAssetRegex = [regex]'^assets/(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\.'
$script:ChromaColorRegex = [regex]'^#[A-Fa-f0-9]{3}(?:[A-Fa-f0-9]{3})?$'
$script:ChromaPsColorRegex = [regex]'^#[A-Fa-f0-9]{6}$'
$script:ChromaSlugRegex = [regex]'^[a-z0-9]+(?:-[a-z0-9]+)*$'
$script:ChromaSemverRegex = [regex]'^(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})(?:-[0-9A-Za-z.-]{1,20})?(?:\+[0-9A-Za-z.-]{1,20})?$'
$script:ChromaFontFaceRegex = [regex]'^[A-Za-z0-9](?:[A-Za-z0-9 ._-]*[A-Za-z0-9])?$'
$script:ChromaImageRegex = [regex]'^assets/[A-Za-z0-9][A-Za-z0-9_-]{0,48}\.(?:[Pp][Nn][Gg]|[Jj][Pp][Ee][Gg]|[Jj][Pp][Gg]|[Gg][Ii][Ff])$'
$script:ChromaSchemaUrlRegex = [regex]'^https://[A-Za-z0-9.-]+(?:/[A-Za-z0-9._~-]+)*/schema-v[0-9]+\.[0-9]+/schema/theme\.schema\.json$'
$script:ChromaPaddingRegex = [regex]'^(?:0|[1-9][0-9]?|1[0-9]{2}|200)(?:(?:, ?(?:0|[1-9][0-9]?|1[0-9]{2}|200)){1}|(?:, ?(?:0|[1-9][0-9]?|1[0-9]{2}|200)){3})?$'
$script:ChromaTrimRegex = [regex]'^[\s\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\u00AD\u180E\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\u3164\uFEFF]+|[\s\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\u00AD\u180E\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\u3164\uFEFF]+$'
$script:ChromaWeightNames = @('thin', 'extra-light', 'light', 'semi-light', 'normal', 'medium', 'semi-bold', 'bold', 'extra-bold', 'black', 'extra-black')
$script:ChromaPsColorKeys = @(
    'ContinuationPrompt', 'Emphasis', 'Error', 'Selection', 'Default', 'Comment', 'Keyword',
    'String', 'Operator', 'Variable', 'Command', 'Parameter', 'Type', 'Number', 'Member',
    'InlinePrediction', 'ListPrediction', 'ListPredictionSelected'
)
$script:ChromaRequiredColorKeys = @(
    'background', 'foreground', 'black', 'red', 'green', 'yellow', 'blue', 'purple', 'cyan', 'white',
    'brightBlack', 'brightRed', 'brightGreen', 'brightYellow', 'brightBlue', 'brightPurple', 'brightCyan', 'brightWhite'
)

function New-ChromaValidationError {
    param([string]$Path, [string]$Keyword, [string]$Message)
    return [pscustomobject]@{
        Path    = $Path
        Keyword = $Keyword
        Message = $Message
    }
}

function Add-ChromaError {
    param($Errors, [string]$Path, [string]$Keyword, [string]$Message)
    $Errors.Add((New-ChromaValidationError -Path $Path -Keyword $Keyword -Message $Message))
}

function Test-ChromaJsonObject {
    param($Value)
    return $Value -is [System.Collections.Specialized.OrderedDictionary]
}

function Test-ChromaJsonArray {
    param($Value)
    return $Value -is [System.Array]
}

function Add-ChromaStringChecks {
    param(
        $Errors,
        [string]$Path,
        $Value,
        [int]$MinLength = -1,
        [int]$MaxLength = -1,
        [regex]$Pattern,
        [switch]$Unsafe,
        [switch]$Reserved,
        [switch]$ReservedAsset
    )
    if ($Value -isnot [string]) {
        Add-ChromaError $Errors $Path 'type' 'Expected a string.'
        return
    }
    if ($MinLength -ge 0 -and $Value.Length -lt $MinLength) {
        Add-ChromaError $Errors $Path 'minLength' "Shorter than $MinLength characters."
    }
    if ($MaxLength -ge 0 -and $Value.Length -gt $MaxLength) {
        Add-ChromaError $Errors $Path 'maxLength' "Longer than $MaxLength characters."
    }
    if ($Pattern -and -not $Pattern.IsMatch($Value)) {
        Add-ChromaError $Errors $Path 'pattern' 'Value does not match the required pattern.'
    }
    if ($Unsafe -and $script:ChromaUnsafeRegex.IsMatch($Value)) {
        Add-ChromaError $Errors $Path 'not' 'Value contains a forbidden control, bidi, or invisible character.'
    }
    if ($Reserved -and $script:ChromaReservedNameRegex.IsMatch($Value)) {
        Add-ChromaError $Errors $Path 'not' 'Value is a Windows reserved device name.'
    }
    if ($ReservedAsset -and $script:ChromaReservedAssetRegex.IsMatch($Value)) {
        Add-ChromaError $Errors $Path 'not' 'Asset base name is a Windows reserved device name.'
    }
}

function Test-ChromaAllowedKeys {
    param($Errors, [string]$Path, $Object, [string[]]$Allowed)
    $ok = $true
    foreach ($key in @(Get-ChromaDictKeys $Object)) {
        $found = $false
        foreach ($name in $Allowed) {
            if ($name -ceq $key) { $found = $true; break }
        }
        if (-not $found) {
            Add-ChromaError $Errors $Path 'additionalProperties' "Unknown property '$key'."
            $ok = $false
        }
    }
    return $ok
}

function Test-ChromaRequiredKeys {
    param($Errors, [string]$Path, $Object, [string[]]$Required)
    foreach ($name in $Required) {
        if (-not $Object.Contains($name)) {
            Add-ChromaError $Errors $Path 'required' "Missing required property '$name'."
        }
    }
}

function Trim-ChromaDisplayText {
    param([string]$Text)
    if ($null -eq $Text) { return $null }
    return $script:ChromaTrimRegex.Replace($Text, '')
}

function Test-ChromaColorValue {
    param($Errors, [string]$Path, $Value, [switch]$SixDigit)
    if ($SixDigit) {
        Add-ChromaStringChecks $Errors $Path $Value -Pattern $script:ChromaPsColorRegex -Unsafe
    }
    else {
        Add-ChromaStringChecks $Errors $Path $Value -Pattern $script:ChromaColorRegex -Unsafe
    }
}

function Test-ChromaMetadata {
    param($Errors, $Metadata, [string]$Path)
    if (-not (Test-ChromaJsonObject $Metadata)) {
        Add-ChromaError $Errors $Path 'type' 'Expected an object.'
        return
    }
    $allowed = @('name', 'slug', 'author', 'version', 'description', 'tone', 'accentColor', 'tags')
    Test-ChromaAllowedKeys $Errors $Path $Metadata $allowed | Out-Null
    Test-ChromaRequiredKeys $Errors $Path $Metadata @('name', 'slug', 'author', 'version', 'description', 'tone')
    if ($Metadata.Contains('name')) {
        Add-ChromaStringChecks $Errors "$Path.name" $Metadata['name'] -MinLength 1 -MaxLength 64 -Unsafe
    }
    if ($Metadata.Contains('slug')) {
        Add-ChromaStringChecks $Errors "$Path.slug" $Metadata['slug'] -MinLength 2 -MaxLength 32 -Pattern $script:ChromaSlugRegex -Unsafe -Reserved
    }
    if ($Metadata.Contains('author')) {
        Add-ChromaStringChecks $Errors "$Path.author" $Metadata['author'] -MinLength 1 -MaxLength 80 -Unsafe
    }
    if ($Metadata.Contains('version')) {
        Add-ChromaStringChecks $Errors "$Path.version" $Metadata['version'] -Pattern $script:ChromaSemverRegex -Unsafe
    }
    if ($Metadata.Contains('description')) {
        Add-ChromaStringChecks $Errors "$Path.description" $Metadata['description'] -MinLength 1 -MaxLength 280 -Unsafe
    }
    if ($Metadata.Contains('tone')) {
        $tone = $Metadata['tone']
        if ($tone -isnot [string]) {
            Add-ChromaError $Errors "$Path.tone" 'type' 'Expected a string.'
        }
        elseif ($tone -cne 'light' -and $tone -cne 'dark') {
            Add-ChromaError $Errors "$Path.tone" 'enum' "tone must be 'light' or 'dark'."
        }
    }
    if ($Metadata.Contains('accentColor')) {
        Test-ChromaColorValue $Errors "$Path.accentColor" $Metadata['accentColor']
    }
    if ($Metadata.Contains('tags')) {
        $tags = $Metadata['tags']
        if (-not (Test-ChromaJsonArray $tags)) {
            Add-ChromaError $Errors "$Path.tags" 'type' 'Expected an array.'
        }
        else {
            if ($tags.Length -lt 1) { Add-ChromaError $Errors "$Path.tags" 'minItems' 'tags must contain at least one item.' }
            if ($tags.Length -gt 8) { Add-ChromaError $Errors "$Path.tags" 'maxItems' 'tags must contain at most eight items.' }
            $seen = @{}
            for ($i = 0; $i -lt $tags.Length; $i++) {
                $tag = $tags[$i]
                Add-ChromaStringChecks $Errors "$Path.tags[$i]" $tag -MinLength 1 -MaxLength 24 -Pattern $script:ChromaSlugRegex -Unsafe
                if ($tag -is [string]) {
                    if ($seen.ContainsKey($tag)) {
                        Add-ChromaError $Errors "$Path.tags" 'uniqueItems' 'tags must be unique.'
                    }
                    else { $seen[$tag] = $true }
                }
            }
        }
    }
}

function Test-ChromaColors {
    param($Errors, $Colors, [string]$Path)
    if (-not (Test-ChromaJsonObject $Colors)) {
        Add-ChromaError $Errors $Path 'type' 'Expected an object.'
        return
    }
    $allowed = @('background', 'foreground', 'cursorColor', 'selectionBackground') + $script:ChromaRequiredColorKeys
    # required list already includes background and foreground; allowed is the same set plus optionals
    $allowed = @('background', 'foreground', 'cursorColor', 'selectionBackground', 'black', 'red', 'green', 'yellow', 'blue', 'purple', 'cyan', 'white', 'brightBlack', 'brightRed', 'brightGreen', 'brightYellow', 'brightBlue', 'brightPurple', 'brightCyan', 'brightWhite')
    Test-ChromaAllowedKeys $Errors $Path $Colors $allowed | Out-Null
    Test-ChromaRequiredKeys $Errors $Path $Colors $script:ChromaRequiredColorKeys
    foreach ($key in @(Get-ChromaDictKeys $Colors)) {
        $known = $false
        foreach ($name in $allowed) {
            if ($name -ceq $key) { $known = $true; break }
        }
        if ($known) {
            Test-ChromaColorValue $Errors "$Path.$key" $Colors[$key]
        }
    }
}

function Test-ChromaNumberRange {
    param($Errors, [string]$Path, $Value, [double]$Minimum, [double]$Maximum, [switch]$Integer)
    if ($Integer) {
        if (-not (Test-ChromaWholeNumber $Value)) {
            Add-ChromaError $Errors $Path 'type' 'Expected an integer.'
            return
        }
    }
    elseif (-not (Test-ChromaWholeNumber $Value) -and $Value -isnot [double] -and $Value -isnot [float] -and $Value -isnot [decimal]) {
        Add-ChromaError $Errors $Path 'type' 'Expected a number.'
        return
    }
    $n = [double]$Value
    if ($n -lt $Minimum) { Add-ChromaError $Errors $Path 'minimum' "Value is below $Minimum." }
    if ($n -gt $Maximum) { Add-ChromaError $Errors $Path 'maximum' "Value is above $Maximum." }
}

function Test-ChromaFont {
    param($Errors, $Font, [string]$Path)
    if (-not (Test-ChromaJsonObject $Font)) {
        Add-ChromaError $Errors $Path 'type' 'Expected an object.'
        return
    }
    $allowed = @('face', 'size', 'weight')
    Test-ChromaAllowedKeys $Errors $Path $Font $allowed | Out-Null
    if ($Font.Count -lt 1) { Add-ChromaError $Errors $Path 'minProperties' 'font must contain at least one property.' }
    if ($Font.Contains('face')) {
        Add-ChromaStringChecks $Errors "$Path.face" $Font['face'] -MinLength 1 -MaxLength 64 -Pattern $script:ChromaFontFaceRegex -Unsafe
    }
    if ($Font.Contains('size')) {
        Test-ChromaNumberRange $Errors "$Path.size" $Font['size'] 1 128
    }
    if ($Font.Contains('weight')) {
        $weight = $Font['weight']
        if ($weight -is [string]) {
            $ok = $false
            foreach ($name in $script:ChromaWeightNames) {
                if ($name -ceq $weight) { $ok = $true; break }
            }
            if (-not $ok) { Add-ChromaError $Errors "$Path.weight" 'enum' 'Unknown font weight name.' }
        }
        elseif (Test-ChromaWholeNumber $weight) {
            Test-ChromaNumberRange $Errors "$Path.weight" $weight 100 990 -Integer
        }
        else {
            Add-ChromaError $Errors "$Path.weight" 'type' 'font.weight must be a named weight or an integer.'
        }
    }
}

function Test-ChromaEnum {
    param($Errors, [string]$Path, $Value, [string[]]$Names)
    if ($Value -isnot [string]) {
        Add-ChromaError $Errors $Path 'type' 'Expected a string.'
        return
    }
    foreach ($name in $Names) {
        if ($name -ceq $Value) { return }
    }
    Add-ChromaError $Errors $Path 'enum' 'Value is not one of the allowed names.'
}

function Test-ChromaAppearance {
    param($Errors, $Appearance, [string]$Path)
    if (-not (Test-ChromaJsonObject $Appearance)) {
        Add-ChromaError $Errors $Path 'type' 'Expected an object.'
        return
    }
    $allowed = @(
        'font', 'opacity', 'useAcrylic', 'backgroundImage', 'backgroundImageStretchMode',
        'backgroundImageOpacity', 'backgroundImageAlignment', 'cursorShape', 'cursorHeight',
        'padding', 'intenseTextStyle'
    )
    Test-ChromaAllowedKeys $Errors $Path $Appearance $allowed | Out-Null
    if ($Appearance.Count -lt 1) { Add-ChromaError $Errors $Path 'minProperties' 'appearance must contain at least one property.' }
    foreach ($dep in @('backgroundImageStretchMode', 'backgroundImageOpacity', 'backgroundImageAlignment')) {
        if ($Appearance.Contains($dep) -and -not $Appearance.Contains('backgroundImage')) {
            Add-ChromaError $Errors $Path 'dependentRequired' "$dep requires backgroundImage."
        }
    }
    if ($Appearance.Contains('cursorHeight')) {
        if (-not $Appearance.Contains('cursorShape')) {
            Add-ChromaError $Errors $Path 'required' "cursorHeight requires property 'cursorShape'."
        }
        elseif ($Appearance['cursorShape'] -cne 'vintage') {
            Add-ChromaError $Errors "$Path.cursorShape" 'const' 'cursorHeight is valid only when cursorShape is vintage.'
        }
    }
    if ($Appearance.Contains('font')) { Test-ChromaFont $Errors $Appearance['font'] "$Path.font" }
    if ($Appearance.Contains('opacity')) { Test-ChromaNumberRange $Errors "$Path.opacity" $Appearance['opacity'] 0 100 -Integer }
    if ($Appearance.Contains('useAcrylic') -and $Appearance['useAcrylic'] -isnot [bool]) {
        Add-ChromaError $Errors "$Path.useAcrylic" 'type' 'Expected a boolean.'
    }
    if ($Appearance.Contains('backgroundImage')) {
        Add-ChromaStringChecks $Errors "$Path.backgroundImage" $Appearance['backgroundImage'] -Pattern $script:ChromaImageRegex -Unsafe -ReservedAsset
    }
    if ($Appearance.Contains('backgroundImageStretchMode')) {
        Test-ChromaEnum $Errors "$Path.backgroundImageStretchMode" $Appearance['backgroundImageStretchMode'] @('none', 'fill', 'uniform', 'uniformToFill')
    }
    if ($Appearance.Contains('backgroundImageOpacity')) {
        Test-ChromaNumberRange $Errors "$Path.backgroundImageOpacity" $Appearance['backgroundImageOpacity'] 0 1
    }
    if ($Appearance.Contains('backgroundImageAlignment')) {
        Test-ChromaEnum $Errors "$Path.backgroundImageAlignment" $Appearance['backgroundImageAlignment'] @(
            'center', 'left', 'top', 'right', 'bottom', 'topLeft', 'topRight', 'bottomLeft', 'bottomRight'
        )
    }
    if ($Appearance.Contains('cursorShape')) {
        Test-ChromaEnum $Errors "$Path.cursorShape" $Appearance['cursorShape'] @('bar', 'vintage', 'underscore', 'filledBox', 'emptyBox', 'doubleUnderscore')
    }
    if ($Appearance.Contains('cursorHeight')) {
        Test-ChromaNumberRange $Errors "$Path.cursorHeight" $Appearance['cursorHeight'] 1 100 -Integer
    }
    if ($Appearance.Contains('padding')) {
        $padding = $Appearance['padding']
        if ($padding -is [string]) {
            Add-ChromaStringChecks $Errors "$Path.padding" $padding -Pattern $script:ChromaPaddingRegex -Unsafe
        }
        elseif (Test-ChromaWholeNumber $padding) {
            Test-ChromaNumberRange $Errors "$Path.padding" $padding 0 200 -Integer
        }
        else {
            Add-ChromaError $Errors "$Path.padding" 'type' 'padding must be an integer or a padding string.'
        }
    }
    if ($Appearance.Contains('intenseTextStyle')) {
        Test-ChromaEnum $Errors "$Path.intenseTextStyle" $Appearance['intenseTextStyle'] @('none', 'bold', 'bright', 'all')
    }
}

function Test-ChromaPrompt {
    param($Errors, $Prompt, [string]$Path)
    if (-not (Test-ChromaJsonObject $Prompt)) {
        Add-ChromaError $Errors $Path 'type' 'Expected an object.'
        return
    }
    Test-ChromaAllowedKeys $Errors $Path $Prompt @('psReadLine', 'layout') | Out-Null
    if ($Prompt.Count -lt 1) { Add-ChromaError $Errors $Path 'minProperties' 'prompt must contain at least one property.' }
    if ($Prompt.Contains('psReadLine')) {
        $ps = $Prompt['psReadLine']
        $psPath = "$Path.psReadLine"
        if (-not (Test-ChromaJsonObject $ps)) {
            Add-ChromaError $Errors $psPath 'type' 'Expected an object.'
        }
        else {
            Test-ChromaAllowedKeys $Errors $psPath $ps @('colors') | Out-Null
            Test-ChromaRequiredKeys $Errors $psPath $ps @('colors')
            if ($ps.Contains('colors')) {
                $colors = $ps['colors']
                $cPath = "$psPath.colors"
                if (-not (Test-ChromaJsonObject $colors)) {
                    Add-ChromaError $Errors $cPath 'type' 'Expected an object.'
                }
                else {
                    Test-ChromaAllowedKeys $Errors $cPath $colors $script:ChromaPsColorKeys | Out-Null
                    if ($colors.Count -lt 1) { Add-ChromaError $Errors $cPath 'minProperties' 'colors must contain at least one property.' }
                    foreach ($key in @(Get-ChromaDictKeys $colors)) {
                        $known = $false
                        foreach ($name in $script:ChromaPsColorKeys) {
                            if ($name -ceq $key) { $known = $true; break }
                        }
                        if ($known) { Test-ChromaColorValue $Errors "$cPath.$key" $colors[$key] -SixDigit }
                    }
                }
            }
        }
    }
    if ($Prompt.Contains('layout')) {
        $layout = $Prompt['layout']
        $lPath = "$Path.layout"
        if (-not (Test-ChromaJsonObject $layout)) {
            Add-ChromaError $Errors $lPath 'type' 'Expected an object.'
        }
        else {
            Test-ChromaAllowedKeys $Errors $lPath $layout @('preset') | Out-Null
            Test-ChromaRequiredKeys $Errors $lPath $layout @('preset')
            if ($layout.Contains('preset')) {
                Test-ChromaEnum $Errors "$lPath.preset" $layout['preset'] @('classic', 'twoLine', 'pathAndBranch')
            }
        }
    }
}

function Test-ChromaDisplayTrim {
    param($Errors, $Metadata)
    foreach ($field in @('name', 'author', 'description')) {
        if (-not $Metadata.Contains($field)) { continue }
        $value = $Metadata[$field]
        if ($value -isnot [string]) { continue }
        $path = '$.metadata.' + $field
        $already = $false
        foreach ($err in @($Errors)) {
            if ($err.Path -ceq $path) { $already = $true; break }
        }
        if ($already) { continue }
        $trimmed = Trim-ChromaDisplayText $value
        if ([string]::IsNullOrEmpty($trimmed)) {
            Add-ChromaError $Errors $path 'minLength' 'Value is empty after trimming whitespace and invisible characters.'
        }
        else {
            $Metadata[$field] = $trimmed
        }
    }
}

function Test-ChromaThemeDocument {
    param($Document)
    $errors = New-Object System.Collections.Generic.List[psobject]
    if (-not (Test-ChromaJsonObject $Document)) {
        Add-ChromaError $errors '$' 'type' 'Theme document must be a JSON object.'
        return [pscustomobject]@{ Ok = $false; Errors = @($errors.ToArray()); Document = $Document }
    }
    $allowed = @('$schema', 'schemaVersion', 'metadata', 'colors', 'appearance', 'prompt')
    Test-ChromaAllowedKeys $errors '$' $Document $allowed | Out-Null
    Test-ChromaRequiredKeys $errors '$' $Document @('schemaVersion', 'metadata', 'colors')
    if ($Document.Contains('$schema')) {
        Add-ChromaStringChecks $errors '$.$schema' $Document['$schema'] -Pattern $script:ChromaSchemaUrlRegex -Unsafe
    }
    if ($Document.Contains('schemaVersion')) {
        $version = $Document['schemaVersion']
        if ($version -isnot [string]) { Add-ChromaError $errors '$.schemaVersion' 'type' 'Expected a string.' }
        elseif ($version -cne '1.0') { Add-ChromaError $errors '$.schemaVersion' 'const' "schemaVersion must be '1.0'." }
    }
    if ($Document.Contains('metadata')) { Test-ChromaMetadata $errors $Document['metadata'] '$.metadata' }
    if ($Document.Contains('colors')) { Test-ChromaColors $errors $Document['colors'] '$.colors' }
    if ($Document.Contains('appearance')) { Test-ChromaAppearance $errors $Document['appearance'] '$.appearance' }
    if ($Document.Contains('prompt')) { Test-ChromaPrompt $errors $Document['prompt'] '$.prompt' }
    if ($Document.Contains('metadata') -and (Test-ChromaJsonObject $Document['metadata'])) {
        Test-ChromaDisplayTrim $errors $Document['metadata']
    }
    $ok = ($errors.Count -eq 0)
    return [pscustomobject]@{ Ok = $ok; Errors = @($errors.ToArray()); Document = $Document }
}

function Format-ChromaValidationMessage {
    param($Errors)
    $lines = @('Theme is not valid.')
    foreach ($err in @($Errors)) {
        $lines += ($err.Path + ' ' + $err.Keyword + ': ' + $err.Message)
    }
    return ($lines -join [Environment]::NewLine)
}

function Resolve-ChromaAssetFile {
    param(
        [Parameter(Mandatory = $true)][string]$ThemeDirectory,
        [Parameter(Mandatory = $true)][string]$Relative
    )
    $rel = $Relative.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
    $full = Resolve-ChromaJoinedFullPath -Parent $ThemeDirectory -Child $rel
    $assets = Resolve-ChromaJoinedFullPath -Parent $ThemeDirectory -Child 'assets'
    $prefix = $assets.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $cmp = [System.StringComparison]::OrdinalIgnoreCase
    if (-not $full.StartsWith($prefix, $cmp)) {
        Stop-Chroma 2 "backgroundImage resolves outside assets/: $Relative"
    }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        Stop-Chroma 2 "backgroundImage file was not found: $Relative"
    }
    try {
        $null = [System.IO.File]::ReadAllBytes($full)
    }
    catch {
        Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
        Stop-Chroma 3 ("Can't read '" + $full + "'.") -VerboseDetail ([string]$_.Exception.Message) -Exception $_.Exception
    }
    return $full
}

function Test-ChromaUtf16WithoutBom {
    param([AllowNull()][byte[]]$Bytes)
    # UTF-16 LE text has NUL in the odd bytes. UTF-16 BE has NUL in the even bytes.
    # A BOM is classified earlier. This catches the same encoding with no BOM.
    if ($null -eq $Bytes) { return $false }
    if ($Bytes.Length -lt 4) { return $false }
    $sample = $Bytes.Length
    if ($sample -gt 256) { $sample = 256 }
    if (($sample % 2) -eq 1) { $sample = $sample - 1 }
    $pairs = [int]($sample / 2)
    if ($pairs -lt 2) { return $false }
    $evenNul = 0
    $oddNul = 0
    for ($i = 0; $i -lt $sample; $i += 2) {
        if ($Bytes[$i] -eq 0) { $evenNul++ }
        if ($Bytes[$i + 1] -eq 0) { $oddNul++ }
    }
    $high = [int]($pairs * 0.8)
    if ($high -lt 1) { $high = 1 }
    $low = [int]($pairs * 0.2)
    if ($oddNul -ge $high -and $evenNul -le $low) { return $true }
    if ($evenNul -ge $high -and $oddNul -le $low) { return $true }
    return $false
}

function Read-ChromaThemeDocument {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [AllowEmptyCollection()][byte[]]$Content,
        [switch]$RequireAsset,
        [switch]$AuditAssets
    )
    $bytes = $Content
    if ($null -eq $bytes) {
        if (-not (Test-Path -LiteralPath $Path)) {
            $missing = New-Object System.IO.FileNotFoundException ("Theme file not found: " + $Path), $Path
            Set-ChromaExceptionOp -Exception $missing -Op 'read'
            Stop-Chroma 3 "Theme file not found: $Path" -Exception $missing
        }
        if (Test-Path -LiteralPath $Path -PathType Container) {
            $folder = New-Object System.IO.IOException ("Can't read '" + $Path + "' because it's a folder, not a file.")
            Set-ChromaExceptionOp -Exception $folder -Op 'read'
            Stop-Chroma 3 ("Can't read '" + $Path + "' because it's a folder, not a file.") -Exception $folder
        }
        try {
            $bytes = [System.IO.File]::ReadAllBytes($Path)
        }
        catch {
            Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
            Stop-Chroma 3 ("Can't read '" + $Path + "'.") -VerboseDetail ([string]$_.Exception.Message) -Exception $_.Exception
        }
    }
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        Stop-Chroma 2 "Theme file starts with a UTF-8 BOM: $Path"
    }
    if ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))) {
        Stop-Chroma 2 "Theme file must be UTF-8 without a BOM: $Path"
    }
    if (Test-ChromaUtf16WithoutBom $bytes) {
        Stop-Chroma 2 "Theme file must be UTF-8 without a BOM: $Path"
    }
    $enc = New-Object System.Text.UTF8Encoding $false, $true
    try {
        $text = $enc.GetString($bytes)
    }
    catch {
        Stop-Chroma 2 "Theme file is not valid UTF-8: $Path"
    }
    if ($text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) {
        Stop-Chroma 2 "Theme file starts with a UTF-8 BOM: $Path"
    }
    try {
        $doc = Read-ChromaStrictJson $text
    }
    catch {
        if (Test-ChromaExceptionKind $_.Exception 'StrictJson') {
            Stop-Chroma 2 $_.Exception.Message -Kind 'StrictJson'
        }
        Stop-Chroma 2 $_.Exception.Message
    }
    $result = Test-ChromaThemeDocument $doc
    if (-not $result.Ok) {
        Stop-Chroma 2 (Format-ChromaValidationMessage $result.Errors) $result.Errors -Kind 'ThemeSchema'
    }
    $appearance = Get-ChromaDictValue $result.Document 'appearance'
    $image = Get-ChromaDictValue $appearance 'backgroundImage'
    if ($RequireAsset -and $image) {
        $dir = Split-Path -Parent $Path
        $null = Resolve-ChromaAssetFile -ThemeDirectory $dir -Relative ([string]$image)
    }
    # validate audits every file under assets/, including one the theme does
    # not name. The catalog already hashed those bytes, so it does not audit
    # them again while it parses.
    if ($AuditAssets) {
        $dir = Split-Path -Parent $Path
        $assetRoot = Join-Path $dir 'assets'
        if ($assetRoot -and (Test-Path -LiteralPath $assetRoot -PathType Container)) {
            $assetFiles = @(Get-ChildItem -LiteralPath $assetRoot -Recurse -File -ErrorAction SilentlyContinue)
            foreach ($assetFile in $assetFiles) {
                if ($null -eq $assetFile) { continue }
                try {
                    $null = [System.IO.File]::ReadAllBytes([string]$assetFile.FullName)
                }
                catch {
                    Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
                    Stop-Chroma 3 ("Can't read '" + [string]$assetFile.FullName + "'.") -VerboseDetail ([string]$_.Exception.Message) -Exception $_.Exception
                }
            }
        }
    }
    return $result.Document
}
