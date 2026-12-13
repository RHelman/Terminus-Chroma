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
    param($Document, $State)
    $loaded = $null -ne (Get-Module -Name PSReadLine)
    if (Test-ChromaSkipSessionColors -ModuleLoaded $loaded -Interactive (Test-ChromaInteractiveHost)) {
        return
    }
    Set-ChromaPsReadLineColors $Document -Quiet
    if ($State) { Complete-ChromaReadLineApply $State }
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
    param($Snapshot, $Applied, $AppliedBeforeAttempt)
    if (-not $Snapshot) { return $true }
    $module = Get-ChromaPsReadLineModule
    if (-not $module -or $module.Version -lt $script:ChromaPsReadLineMinimum) {
        # There is no compatible syntax-color subsystem to restore in this
        # process. Do not turn a removed dependency into permanent recovery debt.
        Write-ChromaHostMessage -Warning -Message 'PSReadLine syntax colors could not be restored because a compatible PSReadLine module is unavailable. Restart other open PowerShell tabs to clear their session colors.'
        return $true
    }
    $map = @{}
    $current = Get-ChromaPsReadLineSnapshot
    if (-not $current) { return $false }
    foreach ($key in @(Get-ChromaDictKeys $Snapshot)) {
        # Respect colors the user changed after apply. Old state without an
        # applied snapshot retains the historical restore behavior.
        if ($null -ne $Applied) {
            $last = Get-ChromaDictValue $Applied $key
            $earlier = Get-ChromaDictValue $AppliedBeforeAttempt $key
            $value = Get-ChromaDictValue $current $key
            if (($null -eq $last -or $value -cne $last) -and ($null -eq $earlier -or $value -cne $earlier)) { continue }
        }
        $map[$key] = [string]$Snapshot[$key]
    }
    if ($map.Count -eq 0) { return $true }
    try {
        Set-PSReadLineOption -Colors $map
        return $true
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not restore PSReadLine colors: ' + $_.Exception.Message)
        return $false
    }
}

function Get-ChromaReadLineState {
    param($State)
    $editions = Get-ChromaDictValue $State 'psReadLineByEdition'
    if ($null -ne $editions) { return (Get-ChromaDictValue $editions (Get-ChromaEdition)) }
    # Legacy state had a single snapshot. Keep it readable without guessing a
    # second edition's baseline once an edition-specific map exists.
    return @{ Previous = (Get-ChromaDictValue $State 'psReadLinePrevious'); Applied = (Get-ChromaDictValue $State 'psReadLineApplied') }
}

function Update-ChromaReadLineState {
    param($State, $PreviousState, $Document)
    $priorEntry = Get-ChromaReadLineState $PreviousState
    if (Get-ChromaDictValue $priorEntry 'AttemptPending') {
        Complete-ChromaReadLineApply -State $PreviousState -RequireReadback
    }
    $editions = New-Object System.Collections.Specialized.OrderedDictionary
    $oldEditions = Get-ChromaDictValue $PreviousState 'psReadLineByEdition'
    foreach ($key in @(Get-ChromaDictKeys $oldEditions)) { $editions[$key] = Get-ChromaDictValue $oldEditions $key }
    $entry = Get-ChromaReadLineState $PreviousState
    $previous = Get-ChromaDictValue $entry 'Previous'
    if (-not $previous) { $previous = Get-ChromaPsReadLineSnapshot }
    $applied = $null
    $readline = Get-ChromaPsReadLineModule
    if ($readline -and $readline.Version -ge $script:ChromaPsReadLineMinimum) {
        $applied = (Get-ChromaPsReadLineAppliedColors -Document $Document -Version $readline.Version -PredictionVersion $script:ChromaPsReadLinePrediction).Map
    }
    $editions[(Get-ChromaEdition)] = @{ Previous = $previous; Applied = $applied; AppliedBeforeAttempt = (Get-ChromaDictValue $entry 'Applied'); AttemptPending = ($null -ne $applied) }
    $State['psReadLineByEdition'] = $editions
    # Retain these fields for old readers and existing saved-state tooling.
    $State['psReadLinePrevious'] = $previous
    $State['psReadLineApplied'] = $applied
}

function Complete-ChromaReadLineApply {
    param($State, [switch]$RequireReadback)
    $entry = Get-ChromaReadLineState $State
    $current = Get-ChromaPsReadLineSnapshot
    # If readback fails, keep both the previous and attempted ownership maps
    # so undo can recover either outcome without claiming unrelated colors.
    if ($null -eq $current) {
        if ($RequireReadback) { Stop-Chroma 3 'Could not read syntax colors from the previous apply attempt. Run chroma undo before applying another palette.' }
        return
    }
    $intended = Get-ChromaDictValue $entry 'Applied'
    $earlier = Get-ChromaDictValue $entry 'AppliedBeforeAttempt'
    $actual = @{}
    foreach ($key in @(Get-ChromaDictKeys $current)) {
        $value = Get-ChromaDictValue $current $key
        $target = Get-ChromaDictValue $intended $key
        $old = Get-ChromaDictValue $earlier $key
        if (($null -ne $target -and $value -ceq $target) -or ($null -ne $old -and $value -ceq $old)) {
            $actual[$key] = $value
        }
    }
    $entry['Applied'] = $actual
    $entry['AppliedBeforeAttempt'] = $null
    $entry['AttemptPending'] = $false
    $State['psReadLineApplied'] = $actual
    Write-ChromaState $State
}

function Set-ChromaSessionFromDocument {
    param($Document, $State, $RecoveryState)
    # Optional prediction-color upgrades belong in doctor, not every palette change.
    Set-ChromaPsReadLineColors $Document -Quiet
    if ($RecoveryState) { Complete-ChromaReadLineApply $RecoveryState }
    try {
        $null = Invoke-ChromaPsStyleApply -Document $Document -State $State -Apply
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not apply PSStyle formatting colors: ' + $_.Exception.Message)
    }
}
