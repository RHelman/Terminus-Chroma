$script:ChromaInteractiveOverride = $null

function Test-ChromaInteractiveHost {
    if ($null -ne $script:ChromaInteractiveOverride) {
        return [bool]$script:ChromaInteractiveOverride
    }
    try {
        if (-not [Environment]::UserInteractive) { return $false }
    }
    catch { return $false }
    foreach ($arg in @([Environment]::GetCommandLineArgs())) {
        switch ($arg) {
            '-NonInteractive' { return $false }
            '-noninteractive' { return $false }
            '-Command' { return $false }
            '-c' { return $false }
            '-File' { return $false }
            '-f' { return $false }
        }
    }
    return $true
}

function Test-ChromaSkipSessionColors {
    param([bool]$ModuleLoaded, [bool]$Interactive)
    if (-not $ModuleLoaded) { return $true }
    if (-not $Interactive) { return $true }
    return $false
}

function Update-ChromaSessionColors {
    param($Document)
    $loaded = $null -ne (Get-Module -Name PSReadLine)
    if (Test-ChromaSkipSessionColors -ModuleLoaded $loaded -Interactive (Test-ChromaInteractiveHost)) {
        return
    }
    Set-ChromaPsReadLineColors $Document -Quiet
}

function Get-ChromaPsReadLineModule {
    $loaded = Get-Module -Name PSReadLine
    if ($loaded) { return $loaded }
    $available = @(Get-Module -ListAvailable -Name PSReadLine | Sort-Object Version -Descending)
    if ($available.Count -eq 0) { return $null }
    if ($available[0].Version -lt $script:ChromaPsReadLineMinimum) { return $available[0] }
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    return (Get-Module -Name PSReadLine)
}

function Get-ChromaPsReadLineColorMap {
    return @{
        ContinuationPrompt      = 'ContinuationPromptColor'
        Emphasis                = 'EmphasisColor'
        Error                   = 'ErrorColor'
        Selection               = 'SelectionColor'
        Default                 = 'DefaultTokenColor'
        Comment                 = 'CommentColor'
        Keyword                 = 'KeywordColor'
        String                  = 'StringColor'
        Operator                = 'OperatorColor'
        Variable                = 'VariableColor'
        Command                 = 'CommandColor'
        Parameter               = 'ParameterColor'
        Type                    = 'TypeColor'
        Number                  = 'NumberColor'
        Member                  = 'MemberColor'
        InlinePrediction        = 'InlinePredictionColor'
        ListPrediction          = 'ListPredictionColor'
        ListPredictionSelected  = 'ListPredictionSelectedColor'
    }
}

function Get-ChromaPsReadLineSnapshot {
    $module = Get-ChromaPsReadLineModule
    if (-not $module -or $module.Version -lt $script:ChromaPsReadLineMinimum) { return $null }
    try {
        $options = Get-PSReadLineOption
    }
    catch {
        return $null
    }
    if (-not $options) { return $null }
    $copy = New-Object System.Collections.Specialized.OrderedDictionary
    $colorsProperty = $options.PSObject.Properties['Colors']
    if ($colorsProperty -and $colorsProperty.Value) {
        foreach ($key in @($colorsProperty.Value.Keys)) {
            $copy.Add([string]$key, [string]$colorsProperty.Value[$key])
        }
    }
    else {
        $names = Get-ChromaPsReadLineColorMap
        foreach ($key in @($names.Keys)) {
            $prop = $options.PSObject.Properties[$names[$key]]
            if ($prop -and $null -ne $prop.Value) {
                $copy.Add([string]$key, [string]$prop.Value)
            }
        }
    }
    if ($copy.Count -eq 0) { return $null }
    return ,$copy
}

function Get-ChromaPsReadLineAppliedColors {
    param(
        $Document,
        [version]$Version,
        [version]$PredictionVersion
    )
    $prompt = Get-ChromaDictValue $Document 'prompt'
    $ps = Get-ChromaDictValue $prompt 'psReadLine'
    $palette = Get-ChromaDictValue $Document 'colors'
    # A palette alone is enough. Optional v1 token colors override these defaults.
    $colors = New-Object System.Collections.Specialized.OrderedDictionary
    $overrides = Get-ChromaDictValue $ps 'colors'
    foreach ($key in (Get-ChromaPsReadLineColorMap).Keys) {
        $colors[$key] = Get-ChromaPreviewTokenHex -TokenColors $overrides -Palette $palette -Token $key
    }
    $map = New-Object System.Collections.Specialized.OrderedDictionary
    $skipped = New-Object System.Collections.Generic.List[string]
    foreach ($key in @(Get-ChromaDictKeys $colors)) {
        $name = [string]$key
        $predictionKey = ($name -ceq 'InlinePrediction' -or $name -ceq 'ListPrediction' -or $name -ceq 'ListPredictionSelected')
        if ($Version -and $PredictionVersion -and ($Version -lt $PredictionVersion) -and $predictionKey) {
            $skipped.Add($name)
            continue
        }
        $hex = [string](Get-ChromaDictValue $colors $name)
        $background = $false
        if ($name -ceq 'Selection' -or $name -ceq 'ListPredictionSelected') { $background = $true }
        # Selection and ListPredictionSelected are fills. A palette slot uses a
        # background index. A fill equal to colors.background uses ESC[49m].
        # Any other fill, including one equal to colors.foreground, stays
        # 24-bit. Bundled themes keep these selection washes off the palette
        # on purpose, so they are not replaced by a text color.
        $map.Add($name, (Format-ChromaPaletteColor -Palette $palette -Hex $hex -Background:$background))
    }
    return [pscustomobject]@{
        Map     = $map
        Skipped = @($skipped.ToArray())
    }
}

function Set-ChromaPsReadLineColors {
    param(
        $Document,
        [switch]$Quiet
    )
    $module = Get-ChromaPsReadLineModule
    if (-not $module -or $module.Version -lt $script:ChromaPsReadLineMinimum) {
        Write-ChromaHostMessage -Warning -Message 'PSReadLine 2.0.0 or newer is required for #RRGGBB colors. Token colors were not changed.'
        return
    }
    $applied = Get-ChromaPsReadLineAppliedColors -Document $Document -Version $module.Version -PredictionVersion $script:ChromaPsReadLinePrediction
    if (-not $applied) { return }
    if (@($applied.Skipped).Count -gt 0 -and -not $Quiet) {
        Write-ChromaHostMessage -Warning -Message 'PSReadLine 2.2.0 or newer is required for prediction colors. Those keys were skipped. Install-Module PSReadLine -Scope CurrentUser -Force'
    }
    if ($applied.Map.Count -eq 0) { return }
    $map = @{}
    foreach ($key in @(Get-ChromaDictKeys $applied.Map)) {
        $map[$key] = [string]$applied.Map[$key]
    }
    if ($map.Count -eq 0) { return }
    try {
        Set-PSReadLineOption -Colors $map
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not apply PSReadLine colors: ' + $_.Exception.Message)
    }
}

function Restore-ChromaPsReadLineColors {
    param($Snapshot, $Applied)
    if (-not $Snapshot) { return }
    $module = Get-ChromaPsReadLineModule
    if (-not $module -or $module.Version -lt $script:ChromaPsReadLineMinimum) { return }
    $map = @{}
    $current = Get-ChromaPsReadLineSnapshot
    foreach ($key in @(Get-ChromaDictKeys $Snapshot)) {
        # Respect colors the user changed after apply. Old state without an
        # applied snapshot retains the historical restore behavior.
        if ($Applied) {
            $last = Get-ChromaDictValue $Applied $key
            if ($null -eq $last -or (Get-ChromaDictValue $current $key) -cne $last) { continue }
        }
        $map[$key] = [string]$Snapshot[$key]
    }
    if ($map.Count -eq 0) { return }
    try {
        Set-PSReadLineOption -Colors $map
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not restore PSReadLine colors: ' + $_.Exception.Message)
    }
}

function Set-ChromaSessionFromDocument {
    param($Document, $State)
    # Optional prediction-color upgrades belong in doctor, not every palette change.
    Set-ChromaPsReadLineColors $Document -Quiet
    try {
        $null = Invoke-ChromaPsStyleApply -Document $Document -State $State -Apply
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not apply PSStyle formatting colors: ' + $_.Exception.Message)
    }
}
