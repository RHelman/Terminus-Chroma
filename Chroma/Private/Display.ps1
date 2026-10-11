function Test-ChromaHostPlain {
    param($Cmdlet)
    if ($null -ne [Environment]::GetEnvironmentVariable('NO_COLOR')) { return $true }
    try {
        if ([Console]::IsOutputRedirected) { return $true }
    }
    catch { }
    if ($Cmdlet) {
        $invocation = $Cmdlet.MyInvocation
        if ($invocation -and ($invocation.PipelineLength -gt $invocation.PipelinePosition)) { return $true }
    }
    return $false
}

function Test-ChromaPlainOutput {
    param($Cmdlet)
    if ($script:ChromaForcePlain) { return $true }
    return (Test-ChromaHostPlain -Cmdlet $Cmdlet)
}

function Get-ChromaWindowWidth {
    try {
        $width = [int]$Host.UI.RawUI.WindowSize.Width
        if ($width -gt 0) { return $width }
    }
    catch { }
    return 80
}

function Get-ChromaActiveSlug {
    $path = Get-ChromaStatePath
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    try {
        $state = Read-ChromaState
    }
    catch { return '' }
    if (-not $state) { return '' }
    $slug = Get-ChromaDictValue $state 'activeSlug'
    if (-not $slug) { return '' }
    return [string]$slug
}

function Get-ChromaPreviewTokenHex {
    param($TokenColors, $Palette, [string]$Token)
    $direct = Get-ChromaDictValue $TokenColors $Token
    if ($direct) { return [string]$direct }
    $slots = @('foreground')
    switch ($Token) {
        'Command' { $slots = @('blue', 'brightBlue') }
        'Parameter' { $slots = @('cyan', 'brightCyan') }
        'String' { $slots = @('green', 'brightGreen') }
        'Variable' { $slots = @('purple', 'red') }
        'Operator' { $slots = @('foreground', 'brightWhite', 'white') }
        'Number' { $slots = @('yellow', 'brightYellow') }
        'Comment' { $slots = @('brightBlack', 'black') }
        'InlinePrediction' { $slots = @('brightBlack', 'black') }
        'Keyword' { $slots = @('purple', 'brightPurple') }
        'Member' { $slots = @('cyan', 'foreground') }
        'Type' { $slots = @('yellow', 'brightYellow') }
        'Error' { $slots = @('red', 'brightRed') }
        'Default' { $slots = @('foreground') }
        'Selection' { $slots = @('selectionBackground', 'brightBlack') }
        'ListPrediction' { $slots = @('cyan', 'brightCyan') }
        'ListPredictionSelected' { $slots = @('selectionBackground', 'brightBlack') }
        default { $slots = @('foreground') }
    }
    foreach ($slot in $slots) {
        $value = Get-ChromaDictValue $Palette $slot
        if ($value) { return [string]$value }
    }
    return '#808080'
}

function Get-ChromaContrastRatioText {
    param([string]$Foreground, [string]$Background)
    $first = Get-ChromaRelativeLuminance (ConvertTo-ChromaRgb $Foreground)
    $second = Get-ChromaRelativeLuminance (ConvertTo-ChromaRgb $Background)
    $lighter = $first
    $darker = $second
    if ($second -gt $first) {
        $lighter = $second
        $darker = $first
    }
    $ratio = ($lighter + 0.05) / ($darker + 0.05)
    return $ratio.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)
}

function Get-ChromaSampleErrorText {
    return "Get-Nope : The term 'Get-Nope' is not recognized."
}

function New-ChromaSegment {
    param([string]$Text, [string]$Foreground, [string]$Background)
    return [pscustomobject]@{
        Text       = $Text
        Foreground = $Foreground
        Background = $Background
    }
}

function Add-ChromaTextSegment {
    param($List, [string]$Text, [string]$Foreground, [string]$Background)
    $List.Add((New-ChromaSegment -Text $Text -Foreground $Foreground -Background $Background))
}

function Format-ChromaPaintedLine {
    param(
        [object[]]$Segments,
        [string]$BackgroundHex,
        [switch]$Plain,
        [int]$Width = 80
    )
    $visible = 0
    $plainText = New-Object System.Text.StringBuilder
    foreach ($seg in @($Segments)) {
        if (-not $seg) { continue }
        $visible += $seg.Text.Length
        $null = $plainText.Append($seg.Text)
    }
    if ($Plain -or -not $BackgroundHex) { return $plainText.ToString() }
    $esc = [string][char]27
    $sb = New-Object System.Text.StringBuilder
    $null = $sb.Append((Format-ChromaBackground $BackgroundHex))
    foreach ($seg in @($Segments)) {
        if (-not $seg) { continue }
        if ($seg.Background) {
            $null = $sb.Append((Format-ChromaBackground $seg.Background))
        }
        elseif ($BackgroundHex) {
            $null = $sb.Append((Format-ChromaBackground $BackgroundHex))
        }
        if ($seg.Foreground) {
            $null = $sb.Append((Format-ChromaForeground $seg.Foreground))
        }
        else {
            $null = $sb.Append($esc + '[39m')
        }
        $null = $sb.Append($seg.Text)
    }
    # Erase-in-line paints the theme background without a space that would wrap.
    # Below 80 columns, skip the fill so a short window does not gain a colored extra row.
    if ($Width -ge 80 -and $visible -lt $Width) {
        $null = $sb.Append($esc + '[K')
    }
    $null = $sb.Append($esc + '[0m')
    return $sb.ToString()
}

function Format-ChromaThemeLine {
    param($Record, [switch]$Plain, [switch]$Color)
    $usePlain = (Test-ChromaPlainOutput)
    if ($Plain) { $usePlain = $true }
    if ($Color) { $usePlain = $false }
    $marker = ' '
    $active = Get-ChromaActiveSlug
    if ($active -and $active -ceq [string]$Record.Slug) { $marker = '*' }
    $slugText = $marker + ' ' + [string]$Record.Slug
    if ($slugText.Length -lt 16) { $slugText = $slugText.PadRight(16) } else { $slugText += ' ' }
    $name = [string]$Record.Name
    if ($name.Length -lt 16) { $name = $name.PadRight(16) } else { $name += ' ' }
    $tone = [string]$Record.Tone
    if ($tone.Length -lt 6) { $tone = $tone.PadRight(6) } else { $tone += ' ' }
    $swatch = Format-ChromaSwatch -Colors $Record.Colors -Plain:$usePlain
    return ($slugText + $name + $tone + $swatch)
}

function Format-ChromaThemeDescription {
    param($Record)
    $text = [string]$Record.Description
    if (-not $text) { return '' }
    return ('  ' + $text)
}

function Write-ChromaThemeListing {
    $records = @(Get-ChromaThemeRecords)
    $previousTone = ''
    foreach ($record in $records) {
        if ($previousTone -and [string]$record.Tone -cne $previousTone) {
            Write-Output ''
        }
        $previousTone = [string]$record.Tone
        Write-Output (Format-ChromaThemeLine -Record $record)
        $description = Format-ChromaThemeDescription -Record $record
        if ($description) { Write-Output $description }
    }
    $global:LASTEXITCODE = 0
}

function Format-ChromaPreviewSwatchLine {
    param($Colors, [string]$Background, [switch]$Plain, [int]$Width)
    if ($Plain) { return (Format-ChromaSwatch -Colors $Colors -Plain) }
    $esc = [string][char]27
    $body = Format-ChromaSwatch -Colors $Colors -RestoreBackground $Background
    $prefix = Format-ChromaBackground $Background
    $suffix = ''
    $visible = 64
    if ($Width -ge 80 -and $visible -lt $Width) { $suffix = $esc + '[K' }
    return ($prefix + $body + $suffix + $esc + '[0m')
}

function Add-ChromaPreviewRow {
    param($Lines, [object[]]$Segments, [string]$Background, [switch]$Plain, [int]$Width)
    $Lines.Add((Format-ChromaPaintedLine -Segments $Segments -BackgroundHex $Background -Plain:$Plain -Width $Width))
}

function Get-ChromaLegendRows {
    param($Colors, [int]$MaxWidth)
    if ($MaxWidth -lt 24) { $MaxWidth = 24 }
    $items = New-Object System.Collections.Generic.List[psobject]
    foreach ($key in $script:ChromaAnsiKeys) {
        $hex = [string](Get-ChromaDictValue $Colors $key)
        if (-not $hex) { $hex = '#000000' }
        $items.Add([pscustomobject]@{ Key = $key; Hex = $hex; Label = ($key + ' ' + $hex) })
    }
    $rows = New-Object System.Collections.Generic.List[object]
    $current = New-Object System.Collections.Generic.List[psobject]
    $width = 0
    foreach ($item in $items) {
        $need = 3 + 1 + $item.Label.Length
        $extra = 0
        if ($current.Count -gt 0) { $extra = 2 }
        if ($current.Count -gt 0 -and (($width + $extra + $need) -gt $MaxWidth)) {
            $rows.Add($current.ToArray())
            $current = New-Object System.Collections.Generic.List[psobject]
            $width = 0
            $extra = 0
        }
        if ($current.Count -gt 0) { $width += 2 }
        $current.Add($item)
        $width += $need
    }
    if ($current.Count -gt 0) { $rows.Add($current.ToArray()) }
    return ,$rows.ToArray()
}

function Get-ChromaPreviewLines {
    param($Record, [switch]$Plain)
    $colors = $Record.Colors
    $foreground = [string](Get-ChromaDictValue $colors 'foreground')
    $background = [string](Get-ChromaDictValue $colors 'background')
    $green = [string](Get-ChromaDictValue $colors 'green')
    $red = [string](Get-ChromaDictValue $colors 'red')
    $cyan = [string](Get-ChromaDictValue $colors 'cyan')
    if (-not $cyan) { $cyan = $foreground }
    $prompt = Get-ChromaDictValue $Record.Document 'prompt'
    $ps = Get-ChromaDictValue $prompt 'psReadLine'
    $tokenColors = Get-ChromaDictValue $ps 'colors'
    $width = Get-ChromaWindowWidth
    $lines = New-Object System.Collections.Generic.List[string]
    $location = 'C:\dev\terminus-chroma'

    $promptRow = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $promptRow 'PS ' '' ''
    Add-ChromaTextSegment $promptRow $location $foreground ''
    if ($Record.Preset -ceq 'pathAndBranch') {
        Add-ChromaTextSegment $promptRow ' [' '' ''
        Add-ChromaTextSegment $promptRow 'main' $cyan ''
        Add-ChromaTextSegment $promptRow ']' '' ''
        Add-ChromaTextSegment $promptRow '>' '' ''
        Add-ChromaPreviewRow $lines $promptRow.ToArray() $background -Plain:$Plain -Width $width
    }
    elseif ($Record.Preset -ceq 'twoLine') {
        Add-ChromaPreviewRow $lines $promptRow.ToArray() $background -Plain:$Plain -Width $width
        $chevron = New-Object System.Collections.Generic.List[psobject]
        Add-ChromaTextSegment $chevron '>' '' ''
        Add-ChromaPreviewRow $lines $chevron.ToArray() $background -Plain:$Plain -Width $width
    }
    else {
        Add-ChromaTextSegment $promptRow '>' '' ''
        Add-ChromaPreviewRow $lines $promptRow.ToArray() $background -Plain:$Plain -Width $width
    }

    $command = New-Object System.Collections.Generic.List[psobject]
    $commandHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Command'
    $parameterHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Parameter'
    $stringHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'String'
    $operatorHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Operator'
    $variableHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Variable'
    $memberHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Member'
    $numberHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Number'
    Add-ChromaTextSegment $command 'Get-ChildItem' $commandHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '-Path' $parameterHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command "'src'" $stringHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '|' $operatorHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command 'Where-Object' $commandHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '{' $operatorHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '$_' $variableHex ''
    Add-ChromaTextSegment $command '.Length' $memberHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '-gt' $operatorHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '12' $numberHex ''
    Add-ChromaTextSegment $command ' ' '' ''
    Add-ChromaTextSegment $command '}' $operatorHex ''
    Add-ChromaPreviewRow $lines $command.ToArray() $background -Plain:$Plain -Width $width

    $inline = New-Object System.Collections.Generic.List[psobject]
    $inlineHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'InlinePrediction'
    Add-ChromaTextSegment $inline 'Get-Ch' $commandHex ''
    Add-ChromaTextSegment $inline 'ildItem' $inlineHex ''
    Add-ChromaPreviewRow $lines $inline.ToArray() $background -Plain:$Plain -Width $width

    $comment = New-Object System.Collections.Generic.List[psobject]
    $commentHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Comment'
    Add-ChromaTextSegment $comment '# cached theme' $commentHex ''
    Add-ChromaPreviewRow $lines $comment.ToArray() $background -Plain:$Plain -Width $width

    $gitHead = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $gitHead 'Changes to be committed:' $foreground ''
    Add-ChromaPreviewRow $lines $gitHead.ToArray() $background -Plain:$Plain -Width $width
    $staged = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $staged '  new file:   ' $foreground ''
    Add-ChromaTextSegment $staged 'src/Ready.ps1' $green ''
    Add-ChromaPreviewRow $lines $staged.ToArray() $background -Plain:$Plain -Width $width
    $dirtyHead = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $dirtyHead 'Changes not staged for commit:' $foreground ''
    Add-ChromaPreviewRow $lines $dirtyHead.ToArray() $background -Plain:$Plain -Width $width
    $unstaged = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $unstaged '  modified:   ' $foreground ''
    Add-ChromaTextSegment $unstaged 'src/Theme.ps1' $red ''
    Add-ChromaPreviewRow $lines $unstaged.ToArray() $background -Plain:$Plain -Width $width

    $mode = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $mode 'd----  ' '' ''
    Add-ChromaTextSegment $mode 'src' $foreground ''
    Add-ChromaPreviewRow $lines $mode.ToArray() $background -Plain:$Plain -Width $width
    $file = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $file '-a---  ' '' ''
    Add-ChromaTextSegment $file 'Ready.ps1' $foreground ''
    Add-ChromaPreviewRow $lines $file.ToArray() $background -Plain:$Plain -Width $width

    $selection = New-Object System.Collections.Generic.List[psobject]
    $selectionHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Selection'
    Add-ChromaTextSegment $selection 'preview ' '' ''
    Add-ChromaTextSegment $selection 'ember' $foreground $selectionHex
    Add-ChromaPreviewRow $lines $selection.ToArray() $background -Plain:$Plain -Width $width

    $picked = New-Object System.Collections.Generic.List[psobject]
    $pickedBg = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'ListPredictionSelected'
    $pickedFg = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'ListPrediction'
    Add-ChromaTextSegment $picked '> chroma preview cyberpunk   ' $foreground $pickedBg
    Add-ChromaTextSegment $picked '[History]' $pickedFg $pickedBg
    Add-ChromaPreviewRow $lines $picked.ToArray() $background -Plain:$Plain -Width $width

    $errorRow = New-Object System.Collections.Generic.List[psobject]
    $errorHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Error'
    Add-ChromaTextSegment $errorRow (Get-ChromaSampleErrorText) $errorHex ''
    Add-ChromaPreviewRow $lines $errorRow.ToArray() $background -Plain:$Plain -Width $width

    $success = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $success 'True' $green ''
    Add-ChromaPreviewRow $lines $success.ToArray() $background -Plain:$Plain -Width $width

    $contrast = Get-ChromaContrastRatioText -Foreground $foreground -Background $background
    $footerText = $Record.Name + '  -  chroma apply ' + $Record.Slug + '  -  ' + $Record.Tone + '  -  bg ' + $background + ' fg ' + $foreground + '  (contrast:' + $contrast + ')'
    $footer = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $footer $footerText $foreground ''
    Add-ChromaPreviewRow $lines $footer.ToArray() $background -Plain:$Plain -Width $width

    $pack = 78
    if ($width -gt 0 -and $width -lt 80) {
        $pack = $width - 1
        if ($pack -lt 24) { $pack = 24 }
    }
    $legendRows = Get-ChromaLegendRows -Colors $colors -MaxWidth $pack
    foreach ($row in $legendRows) {
        if ($Plain) {
            $labels = New-Object System.Collections.Generic.List[string]
            foreach ($item in @($row)) { $labels.Add([string]$item.Label) }
            $lines.Add([string]::Join('  ', $labels.ToArray()))
        }
        else {
            $segments = New-Object System.Collections.Generic.List[psobject]
            $firstItem = $true
            foreach ($item in @($row)) {
                if (-not $firstItem) { Add-ChromaTextSegment $segments '  ' $foreground '' }
                $firstItem = $false
                $tick = [string][char]0x258C
                Add-ChromaTextSegment $segments ($tick + '  ') (Get-ChromaTickHex $item.Hex) $item.Hex
                Add-ChromaTextSegment $segments (' ' + $item.Label) $foreground ''
            }
            Add-ChromaPreviewRow $lines $segments.ToArray() $background -Plain:$false -Width $width
        }
    }

    $lines.Add((Format-ChromaPreviewSwatchLine -Colors $colors -Background $background -Plain:$Plain -Width $width))
    return ,$lines.ToArray()
}
