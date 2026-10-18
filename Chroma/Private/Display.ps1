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

function Get-ChromaHostWidth {
    # Zero means the host did not report a width. Callers then leave text unwrapped.
    try {
        $size = $Host.UI.RawUI.WindowSize
        if ($null -eq $size) { return 0 }
        $width = [int]$size.Width
        if ($width -gt 0) { return $width }
    }
    catch { }
    return 0
}

function Test-ChromaCommandHead {
    param([string]$Word)
    if (-not $Word) { return $false }
    return $Word -match '^[A-Za-z][A-Za-z0-9]*-[A-Za-z][A-Za-z0-9]*$'
}

function Get-ChromaMessageTokens {
    param([AllowNull()][string]$Text)
    $tokens = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrEmpty($Text)) { return @() }
    $tick = [char]96
    $raw = New-Object System.Collections.Generic.List[string]
    $i = 0
    $n = $Text.Length
    while ($i -lt $n) {
        if ($Text[$i] -eq ' ') { $i++; continue }
        if ($Text[$i] -eq $tick) {
            $end = $Text.IndexOf($tick, $i + 1)
            if ($end -lt 0) { $end = $n - 1 }
            $raw.Add($Text.Substring($i, $end - $i + 1))
            $i = $end + 1
            continue
        }
        $start = $i
        while ($i -lt $n -and $Text[$i] -ne ' ' -and $Text[$i] -ne $tick) { $i++ }
        $raw.Add($Text.Substring($start, $i - $start))
    }
    $index = 0
    while ($index -lt $raw.Count) {
        $word = [string]$raw[$index]
        $quoted = ($word.Length -gt 0 -and $word[0] -eq $tick)
        if ($quoted -or -not (Test-ChromaCommandHead $word)) {
            $tokens.Add($word)
            $index++
            continue
        }
        $parts = New-Object System.Collections.Generic.List[string]
        $parts.Add($word)
        $index++
        $expectValue = $false
        while ($index -lt $raw.Count) {
            $next = [string]$raw[$index]
            if ($next.Length -gt 0 -and $next[0] -eq $tick) { break }
            if ($next.StartsWith('-')) {
                $parts.Add($next)
                $expectValue = $true
                $index++
                continue
            }
            $keep = $false
            if ($expectValue) { $keep = $true }
            elseif ($next -cmatch '^[A-Z]') { $keep = $true }
            elseif ($next -match '^(\.[\\/]|[A-Za-z]:\\)') { $keep = $true }
            elseif ($next.StartsWith("'") -or $next.StartsWith('"')) { $keep = $true }
            if (-not $keep) { break }
            if ($next -match '[.!?]$' -and $next -notmatch '\.(ps1|psd1|psm1|exe)$') { break }
            $parts.Add($next)
            $expectValue = $false
            $index++
        }
        $tokens.Add([string]::Join(' ', $parts.ToArray()))
    }
    return @($tokens.ToArray())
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
    $text = [string]$slug
    if ($text -notmatch $script:ChromaSlugRegex) { return '' }
    return $text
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
    $ratio = Get-ChromaContrastRatio -Foreground $Foreground -Background $Background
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
    [void]$List.Add((New-ChromaSegment -Text $Text -Foreground $Foreground -Background $Background))
}

function Get-ChromaWrapEnd {
    param($Cells, [int]$Offset, [int]$Limit)
    $count = $Cells.Count
    $roomEnd = $Offset + $Limit
    if ($roomEnd -gt $count) { $roomEnd = $count }
    $end = $roomEnd
    $next = $roomEnd
    # Break on a space so a hex color or a slug is not cut in half.
    if ($roomEnd -lt $count) {
        $spaceAt = -1
        for ($j = $roomEnd - 1; $j -gt $Offset; $j--) {
            if ([string]$Cells[$j].Char -ceq ' ') {
                $spaceAt = $j
                break
            }
        }
        if ($spaceAt -gt $Offset) {
            $end = $spaceAt
            $next = $spaceAt + 1
        }
    }
    if ($end -le $Offset) {
        $end = $roomEnd
        if ($end -le $Offset) { $end = $Offset + 1 }
        $next = $end
    }
    return [pscustomobject]@{ End = $end; Next = $next }
}

function Format-ChromaPaintedLine {
    param(
        [object[]]$Segments,
        [string]$BackgroundHex,
        [string]$DefaultForeground,
        [switch]$Plain,
        [int]$Width = 80
    )
    if ($Width -lt 2) { $Width = 2 }
    # Previews stay 24-bit on purpose, same as the swatch. The sample shows the
    # theme file's exact hex, so it does not follow the terminal's palette slots.
    # Keep each piece narrower than the window so erase-in-line stays on that row.
    $limit = $Width - 1
    $cells = New-Object System.Collections.Generic.List[object]
    foreach ($seg in @($Segments)) {
        if (-not $seg -or $null -eq $seg.Text -or $seg.Text.Length -eq 0) { continue }
        $fg = [string]$seg.Foreground
        if (-not $fg) { $fg = [string]$DefaultForeground }
        $bg = [string]$seg.Background
        foreach ($ch in $seg.Text.ToCharArray()) {
            [void]$cells.Add([pscustomobject]@{ Char = [string]$ch; Foreground = $fg; Background = $bg })
        }
    }
    if ($cells.Count -eq 0) { return '' }
    if ($Plain -or -not $BackgroundHex) {
        $plainBuilder = New-Object System.Text.StringBuilder
        $offset = 0
        $firstPiece = $true
        while ($offset -lt $cells.Count) {
            $wrap = Get-ChromaWrapEnd -Cells $cells -Offset $offset -Limit $limit
            if (-not $firstPiece) { $null = $plainBuilder.Append("`n") }
            $firstPiece = $false
            for ($i = $offset; $i -lt $wrap.End; $i++) {
                $null = $plainBuilder.Append($cells[$i].Char)
            }
            $offset = $wrap.Next
        }
        return $plainBuilder.ToString()
    }
    $esc = [string][char]27
    $sb = New-Object System.Text.StringBuilder
    $offset = 0
    $firstPiece = $true
    while ($offset -lt $cells.Count) {
        $wrap = Get-ChromaWrapEnd -Cells $cells -Offset $offset -Limit $limit
        if (-not $firstPiece) { [void]$sb.Append("`n") }
        $firstPiece = $false
        $end = $wrap.End
        [void]$sb.Append((Format-ChromaBackground $BackgroundHex))
        $activeFg = ''
        $activeBg = $BackgroundHex
        for ($i = $offset; $i -lt $end; $i++) {
            $cell = $cells[$i]
            $bg = [string]$cell.Background
            if (-not $bg) { $bg = $BackgroundHex }
            if ($bg -cne $activeBg) {
                [void]$sb.Append((Format-ChromaBackground $bg))
                $activeBg = $bg
            }
            $fg = [string]$cell.Foreground
            if ($fg -and ($fg -cne $activeFg)) {
                [void]$sb.Append((Format-ChromaForeground $fg))
                $activeFg = $fg
            }
            [void]$sb.Append([string]$cell.Char)
        }
        # Selection and list-prediction backgrounds must stop at their text.
        # Re-emit the theme background before erase-in-line, then reset.
        [void]$sb.Append((Format-ChromaBackground $BackgroundHex))
        [void]$sb.Append($esc + '[K')
        [void]$sb.Append($esc + '[0m')
        $offset = $wrap.Next
    }
    return $sb.ToString()
}

function Get-ChromaColoredSwatchCells {
    $cells = 0
    $index = 0
    foreach ($key in $script:ChromaAnsiKeys) {
        if ($index -gt 0) {
            $gap = 1
            if ($key -ceq 'brightBlack') { $gap = 2 }
            $cells += $gap
        }
        $cells += 3
        $index++
    }
    return $cells
}

function Format-ChromaWordWrap {
    param([string]$Text, [int]$Width, [int]$Indent = 0, [switch]$AtomicTokens)
    if ($Width -lt 1) { $Width = 80 }
    if ($Indent -lt 0) { $Indent = 0 }
    if ($Indent -ge $Width) { $Indent = 0 }
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $pad = ' ' * $Indent
    $room = $Width - $Indent
    if ($room -lt 1) { $room = $Width }
    $lines = New-Object System.Collections.Generic.List[string]
    $current = $pad
    $words = @($Text -split ' ')
    if ($AtomicTokens) { $words = @(Get-ChromaMessageTokens $Text) }
    foreach ($word in $words) {
        if (-not $word) { continue }
        $candidate = $current
        if ($current.Length -gt $Indent) { $candidate = $current + ' ' + $word }
        else { $candidate = $pad + $word }
        if ($candidate.Length -le $Width -and $word.Length -le $room) {
            $current = $candidate
            continue
        }
        if ($current.Length -gt $Indent) {
            [void]$lines.Add($current)
            $current = $pad
        }
        if ($AtomicTokens) {
            # A command or backticked token longer than the width stays whole, on its own line.
            if ($word.Length -gt $room) {
                [void]$lines.Add($pad + $word)
                $current = $pad
                continue
            }
            $current = $pad + $word
            continue
        }
        $rest = $word
        while ($rest.Length -gt $room) {
            [void]$lines.Add($pad + $rest.Substring(0, $room))
            $rest = $rest.Substring($room)
        }
        $current = $pad + $rest
    }
    if ($current.Length -gt $Indent -or $lines.Count -eq 0) { [void]$lines.Add($current) }
    return ([string]::Join("`n", $lines.ToArray()))
}

function Format-ChromaHostMessage {
    param(
        [AllowNull()][string]$Text,
        [int]$Width = -1,
        [int]$Prefix = 0
    )
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    if ($Width -lt 0) { $Width = Get-ChromaHostWidth }
    if ($Width -lt 1) { return $Text }
    if ($Prefix -lt 0) { $Prefix = 0 }
    $room = $Width - $Prefix
    if ($room -lt 1) { return $Text }
    return (Format-ChromaWordWrap -Text $Text -Width $room -AtomicTokens)
}

function Write-ChromaHostMessage {
    param(
        [AllowNull()][string]$Message,
        [switch]$Warning,
        [switch]$HostOnly,
        [switch]$Literal
    )
    if ([string]::IsNullOrEmpty($Message)) { return }
    # Literal skips width formatting. The re-theme command uses it so a long line stays intact.
    if ($Literal) {
        $text = [string]$Message
    }
    else {
        # Write-Warning prints "WARNING: " before the text. Leave room for that prefix.
        $prefix = 0
        if ($Warning) { $prefix = 9 }
        $text = Format-ChromaHostMessage -Text $Message -Prefix $prefix
    }
    if ($Warning) {
        Write-Warning $text
        return
    }
    if ($HostOnly) {
        Write-Host $text
        return
    }
    Write-Output $text
}

function Format-ChromaThemeLine {
    param($Record, [switch]$Plain, [switch]$Color, [int]$Width = 0)
    $usePlain = (Test-ChromaPlainOutput)
    if ($Plain) { $usePlain = $true }
    if ($Color) { $usePlain = $false }
    if ($Width -le 0) { $Width = Get-ChromaWindowWidth }
    if ($Width -lt 1) { $Width = 80 }
    $marker = ' '
    $active = Get-ChromaActiveSlug
    if ($active -and $active -ceq [string]$Record.Slug) { $marker = '*' }
    $slugText = $marker + ' ' + [string]$Record.Slug
    if ($slugText.Length -lt 16) { $slugText = $slugText.PadRight(16) } else { $slugText += ' ' }
    $name = [string]$Record.Name
    if ($name.Length -lt 16) { $name = $name.PadRight(16) } else { $name += ' ' }
    $tone = [string]$Record.Tone
    if ($tone.Length -lt 6) { $tone = $tone.PadRight(6) } else { $tone += ' ' }
    $header = $slugText + $name + $tone
    $swatch = Format-ChromaSwatch -Colors $Record.Colors -Plain:$usePlain
    $rows = @($swatch -split "`n")
    $fits = $true
    foreach ($row in $rows) {
        $rowWidth = $row.Length
        if (-not $usePlain) { $rowWidth = Get-ChromaColoredSwatchCells }
        if (($header.Length + $rowWidth) -gt $Width) { $fits = $false }
    }
    if (-not $fits) {
        $block = New-Object System.Text.StringBuilder
        [void]$block.Append($header.TrimEnd())
        foreach ($row in $rows) {
            [void]$block.Append("`n  ")
            [void]$block.Append($row)
        }
        return $block.ToString()
    }
    $kept = New-Object System.Text.StringBuilder
    [void]$kept.Append($header)
    [void]$kept.Append($rows[0])
    for ($i = 1; $i -lt $rows.Count; $i++) {
        [void]$kept.Append("`n")
        [void]$kept.Append((' ' * $header.Length))
        [void]$kept.Append($rows[$i])
    }
    return $kept.ToString()
}

function Format-ChromaThemeDescription {
    param($Record, [int]$Width = 0)
    $text = [string]$Record.Description
    if (-not $text) { return '' }
    if ($Width -le 0) { $Width = Get-ChromaWindowWidth }
    return (Format-ChromaWordWrap -Text $text -Width $Width -Indent 2)
}

function Write-ChromaThemeListing {
    param([int]$Width = 0)
    if ($Width -le 0) { $Width = Get-ChromaWindowWidth }
    $records = @(Get-ChromaThemeRecords)
    if ($records.Count -eq 0) {
        Write-Output (Get-ChromaEmptyThemeListMessage)
        $global:LASTEXITCODE = 0
        return
    }
    $previousTone = ''
    foreach ($record in $records) {
        if ($previousTone -and [string]$record.Tone -cne $previousTone) {
            Write-Output ''
        }
        $previousTone = [string]$record.Tone
        Write-Output (Format-ChromaThemeLine -Record $record -Width $Width)
        $description = Format-ChromaThemeDescription -Record $record -Width $Width
        if ($description) { Write-Output $description }
    }
    $global:LASTEXITCODE = 0
}

function Format-ChromaPreviewPlainSwatch {
    param($Colors, [int]$Width)
    if ($Width -lt 1) { $Width = 1 }
    $hexes = New-Object System.Collections.Generic.List[string]
    foreach ($key in $script:ChromaAnsiKeys) {
        $hex = [string](Get-ChromaDictValue $Colors $key)
        if (-not $hex) { $hex = '#000000' }
        [void]$hexes.Add($hex)
    }
    $starts = @(0, 8)
    $count = 8
    if ($Width -lt 63) {
        $starts = @(0, 4, 8, 12)
        $count = 4
    }
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($start in $starts) {
        $group = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $count; $i++) {
            [void]$group.Add($hexes[$start + $i])
        }
        $line = [string]::Join(' ', $group.ToArray())
        if ($line.Length -gt $Width) { $line = $line.Substring(0, $Width) }
        [void]$lines.Add($line)
    }
    return ([string]::Join("`n", $lines.ToArray()))
}

function Format-ChromaPreviewColoredSwatchRow {
    param($Colors, [string]$Background, [string[]]$Keys, [int]$Width)
    if ($Width -lt 1) { $Width = 1 }
    $esc = [string][char]27
    $tickChar = [string][char]0x258C
    $rowBudget = 32
    if ($Width -lt $rowBudget) { $rowBudget = $Width }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append((Format-ChromaBackground $Background))
    $used = 0
    $index = 0
    $complete = $true
    foreach ($key in @($Keys)) {
        if ($used -ge $rowBudget) { $complete = $false; break }
        if ($index -gt 0) {
            [void]$sb.Append((Format-ChromaBackground $Background))
            [void]$sb.Append(' ')
            $used++
        }
        if ($used -ge $rowBudget) { $complete = $false; break }
        $hex = [string](Get-ChromaDictValue $Colors $key)
        if (-not $hex) { $hex = '#000000' }
        $rgb = ConvertTo-ChromaRgb $hex
        $tickRgb = ConvertTo-ChromaRgb (Get-ChromaTickHex $hex)
        [void]$sb.Append($esc + '[48;2;' + $rgb.R + ';' + $rgb.G + ';' + $rgb.B + 'm')
        [void]$sb.Append($esc + '[38;2;' + $tickRgb.R + ';' + $tickRgb.G + ';' + $tickRgb.B + 'm')
        $chip = $tickChar + '  '
        $room = $rowBudget - $used
        if ($chip.Length -gt $room) {
            $chip = $chip.Substring(0, $room)
            $complete = $false
        }
        [void]$sb.Append($chip)
        $used += $chip.Length
        $index++
    }
    if ($index -lt @($Keys).Count) { $complete = $false }
    if ($complete -and $used -lt $rowBudget) {
        [void]$sb.Append((Format-ChromaBackground $Background))
        [void]$sb.Append(' ')
        $used++
    }
    if ($Width -gt $used) {
        [void]$sb.Append((Format-ChromaBackground $Background))
        [void]$sb.Append($esc + '[K')
    }
    [void]$sb.Append($esc + '[0m')
    return $sb.ToString()
}

function Format-ChromaPreviewSwatchLine {
    param($Colors, [string]$Background, [switch]$Plain, [int]$Width)
    if ($Width -lt 1) { $Width = 1 }
    if ($Plain) { return (Format-ChromaPreviewPlainSwatch -Colors $Colors -Width $Width) }
    $full = Get-ChromaColoredSwatchCells
    if ($Width -ge $full) {
        $esc = [string][char]27
        $body = Format-ChromaSwatch -Colors $Colors -RestoreBackground $Background
        $prefix = Format-ChromaBackground $Background
        $suffix = ''
        if ($Width -gt $full) { $suffix = (Format-ChromaBackground $Background) + $esc + '[K' }
        return ($prefix + $body + $suffix + $esc + '[0m')
    }
    $keys = @($script:ChromaAnsiKeys)
    $normal = Format-ChromaPreviewColoredSwatchRow -Colors $Colors -Background $Background -Keys $keys[0..7] -Width $Width
    $bright = Format-ChromaPreviewColoredSwatchRow -Colors $Colors -Background $Background -Keys $keys[8..15] -Width $Width
    return ($normal + "`n" + $bright)
}

function Add-ChromaPreviewRow {
    param($Lines, [object[]]$Segments, [string]$Background, [string]$Foreground, [switch]$Plain, [int]$Width)
    $painted = Format-ChromaPaintedLine -Segments $Segments -BackgroundHex $Background -DefaultForeground $Foreground -Plain:$Plain -Width $Width
    if (-not $painted) { return }
    foreach ($piece in @($painted -split "`n")) {
        [void]$Lines.Add([string]$piece)
    }
}

function Get-ChromaLegendRows {
    param($Colors, [int]$MaxWidth)
    if ($MaxWidth -lt 24) { $MaxWidth = 24 }
    $items = New-Object System.Collections.Generic.List[psobject]
    foreach ($key in $script:ChromaAnsiKeys) {
        $hex = [string](Get-ChromaDictValue $Colors $key)
        if (-not $hex) { $hex = '#000000' }
        [void]$items.Add([pscustomobject]@{ Key = $key; Hex = $hex; Label = ($key + ' ' + $hex) })
    }
    $rows = New-Object System.Collections.Generic.List[object]
    $current = New-Object System.Collections.Generic.List[psobject]
    $width = 0
    foreach ($item in $items) {
        $need = 3 + 1 + $item.Label.Length
        $extra = 0
        if ($current.Count -gt 0) { $extra = 2 }
        if ($current.Count -gt 0 -and (($width + $extra + $need) -gt $MaxWidth)) {
            [void]$rows.Add($current.ToArray())
            $current = New-Object System.Collections.Generic.List[psobject]
            $width = 0
            $extra = 0
        }
        if ($current.Count -gt 0) { $width += 2 }
        [void]$current.Add($item)
        $width += $need
    }
    if ($current.Count -gt 0) { [void]$rows.Add($current.ToArray()) }
    return ,$rows.ToArray()
}

function Get-ChromaPreviewLines {
    param($Record, [switch]$Plain, [int]$Width = 0)
    $colors = $Record.Colors
    $foreground = [string](Get-ChromaDictValue $colors 'foreground')
    $background = [string](Get-ChromaDictValue $colors 'background')
    $green = [string](Get-ChromaDictValue $colors 'green')
    $red = [string](Get-ChromaDictValue $colors 'red')
    $cyan = [string](Get-ChromaDictValue $colors 'cyan')
    $brightBlack = [string](Get-ChromaDictValue $colors 'brightBlack')
    if (-not $cyan) { $cyan = $foreground }
    if (-not $brightBlack) { $brightBlack = $foreground }
    $prompt = Get-ChromaDictValue $Record.Document 'prompt'
    $ps = Get-ChromaDictValue $prompt 'psReadLine'
    $tokenColors = Get-ChromaDictValue $ps 'colors'
    $width = $Width
    if ($width -le 0) { $width = Get-ChromaWindowWidth }
    $lines = New-Object System.Collections.Generic.List[string]
    $location = 'C:\dev\terminus-chroma'
    $slug = [string]$Record.Slug

    $promptRow = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $promptRow 'PS ' $foreground ''
    Add-ChromaTextSegment $promptRow $location $foreground ''
    if ($Record.Preset -ceq 'pathAndBranch') {
        Add-ChromaTextSegment $promptRow ' [' $foreground ''
        Add-ChromaTextSegment $promptRow 'main' $cyan ''
        Add-ChromaTextSegment $promptRow '] ' $foreground ''
        Add-ChromaTextSegment $promptRow '>' $foreground ''
        Add-ChromaPreviewRow $lines $promptRow.ToArray() $background $foreground -Plain:$Plain -Width $width
    }
    elseif ($Record.Preset -ceq 'twoLine') {
        Add-ChromaPreviewRow $lines $promptRow.ToArray() $background $foreground -Plain:$Plain -Width $width
        $chevron = New-Object System.Collections.Generic.List[psobject]
        Add-ChromaTextSegment $chevron '>' $foreground ''
        Add-ChromaPreviewRow $lines $chevron.ToArray() $background $foreground -Plain:$Plain -Width $width
    }
    else {
        Add-ChromaTextSegment $promptRow ' >' $foreground ''
        Add-ChromaPreviewRow $lines $promptRow.ToArray() $background $foreground -Plain:$Plain -Width $width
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
    Add-ChromaPreviewRow $lines $command.ToArray() $background $foreground -Plain:$Plain -Width $width

    $inline = New-Object System.Collections.Generic.List[psobject]
    $inlineHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'InlinePrediction'
    Add-ChromaTextSegment $inline 'Get-Ch' $commandHex ''
    Add-ChromaTextSegment $inline 'ildItem' $inlineHex ''
    Add-ChromaPreviewRow $lines $inline.ToArray() $background $foreground -Plain:$Plain -Width $width

    $comment = New-Object System.Collections.Generic.List[psobject]
    $commentHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Comment'
    Add-ChromaTextSegment $comment '# cached theme' $commentHex ''
    Add-ChromaPreviewRow $lines $comment.ToArray() $background $foreground -Plain:$Plain -Width $width

    $gitHead = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $gitHead 'Changes to be committed:' $foreground ''
    Add-ChromaPreviewRow $lines $gitHead.ToArray() $background $foreground -Plain:$Plain -Width $width
    $staged = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $staged '  new file:   ' $foreground ''
    Add-ChromaTextSegment $staged 'src/Ready.ps1' $green ''
    Add-ChromaPreviewRow $lines $staged.ToArray() $background $foreground -Plain:$Plain -Width $width
    $dirtyHead = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $dirtyHead 'Changes not staged for commit:' $foreground ''
    Add-ChromaPreviewRow $lines $dirtyHead.ToArray() $background $foreground -Plain:$Plain -Width $width
    $unstaged = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $unstaged '  modified:   ' $foreground ''
    Add-ChromaTextSegment $unstaged 'src/Theme.ps1' $red ''
    Add-ChromaPreviewRow $lines $unstaged.ToArray() $background $foreground -Plain:$Plain -Width $width

    $mode = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $mode 'd----  ' $brightBlack ''
    Add-ChromaTextSegment $mode 'src' $foreground ''
    Add-ChromaPreviewRow $lines $mode.ToArray() $background $foreground -Plain:$Plain -Width $width
    $file = New-Object System.Collections.Generic.List[psobject]
    Add-ChromaTextSegment $file '-a---  ' $brightBlack ''
    Add-ChromaTextSegment $file 'Ready.ps1' $foreground ''
    Add-ChromaPreviewRow $lines $file.ToArray() $background $foreground -Plain:$Plain -Width $width

    $selection = New-Object System.Collections.Generic.List[psobject]
    $selectionHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Selection'
    Add-ChromaTextSegment $selection 'preview ' $foreground ''
    Add-ChromaTextSegment $selection $slug $foreground $selectionHex
    Add-ChromaPreviewRow $lines $selection.ToArray() $background $foreground -Plain:$Plain -Width $width

    $picked = New-Object System.Collections.Generic.List[psobject]
    $pickedBg = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'ListPredictionSelected'
    $pickedFg = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'ListPrediction'
    Add-ChromaTextSegment $picked ('> chroma preview ' + $slug + ' ') $foreground $pickedBg
    Add-ChromaTextSegment $picked '[History]' $pickedFg $pickedBg
    Add-ChromaPreviewRow $lines $picked.ToArray() $background $foreground -Plain:$Plain -Width $width

    $errorRow = New-Object System.Collections.Generic.List[psobject]
    $errorHex = Get-ChromaPreviewTokenHex -TokenColors $tokenColors -Palette $colors -Token 'Error'
    Add-ChromaTextSegment $errorRow (Get-ChromaSampleErrorText) $errorHex ''
    Add-ChromaPreviewRow $lines $errorRow.ToArray() $background $foreground -Plain:$Plain -Width $width

    $contrast = Get-ChromaContrastRatioText -Foreground $foreground -Background $background
    $footerText = $Record.Name + '  -  chroma apply ' + $Record.Slug + '  -  ' + $Record.Tone + '  -  bg ' + $background + ' fg ' + $foreground + '  (contrast:' + $contrast + ')'
    $footerWidth = $width - 1
    if ($footerWidth -lt 1) { $footerWidth = 1 }
    $wrappedFooter = Format-ChromaWordWrap -Text $footerText -Width $footerWidth
    foreach ($footerLine in @($wrappedFooter -split "`n")) {
        $footer = New-Object System.Collections.Generic.List[psobject]
        Add-ChromaTextSegment $footer $footerLine $foreground ''
        Add-ChromaPreviewRow $lines $footer.ToArray() $background $foreground -Plain:$Plain -Width $width
    }

    $pack = $width - 1
    if ($pack -lt 24) { $pack = 24 }
    $legendRows = Get-ChromaLegendRows -Colors $colors -MaxWidth $pack
    foreach ($row in $legendRows) {
        if ($Plain) {
            $labels = New-Object System.Collections.Generic.List[string]
            foreach ($item in @($row)) { [void]$labels.Add([string]$item.Label) }
            $joined = [string]::Join('  ', $labels.ToArray())
            $wrapped = Format-ChromaPaintedLine -Segments @((New-ChromaSegment -Text $joined -Foreground $foreground -Background '')) -Plain -Width $width
            foreach ($piece in @($wrapped -split "`n")) { [void]$lines.Add([string]$piece) }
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
            Add-ChromaPreviewRow $lines $segments.ToArray() $background $foreground -Plain:$false -Width $width
        }
    }

    $swatchText = Format-ChromaPreviewSwatchLine -Colors $colors -Background $background -Plain:$Plain -Width $width
    foreach ($swatchLine in @($swatchText -split "`n")) {
        if ($swatchLine) { [void]$lines.Add($swatchLine) }
    }
    return ,$lines.ToArray()
}
