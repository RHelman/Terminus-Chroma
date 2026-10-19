$script:ChromaPromptState = $null
$script:ChromaSavedPrompt = $null
$script:ChromaPromptCaptured = $false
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

function Get-ChromaExitCodeVariable {
    # Ignore, not SilentlyContinue: a missing variable must not land in $Error.
    return (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore)
}

function Get-ChromaGitBranch {
    # A fresh session has no LASTEXITCODE. Strict mode throws if it is read.
    # Copy the value now. The PSVariable object tracks later writes from git.
    $saved = Get-ChromaExitCodeVariable
    $existed = $null -ne $saved
    $savedValue = $null
    if ($existed) { $savedValue = $saved.Value }
    $savedKeep = [bool]$script:ChromaKeepExitCode
    try {
        $git = Get-Command git -ErrorAction SilentlyContinue
        if (-not $git) { return $null }
        $inside = & git rev-parse --is-inside-work-tree 2>$null
        $code = Get-ChromaExitCodeVariable
        if (-not $code -or $code.Value -ne 0) { return $null }
        if (([string]$inside).Trim() -cne 'true') { return $null }
        $branch = & git rev-parse --abbrev-ref HEAD 2>$null
        $code = Get-ChromaExitCodeVariable
        if (-not $code -or $code.Value -ne 0) { return $null }
        $branch = ([string]$branch).Trim()
        if (-not $branch -or $branch -ceq 'HEAD') { return $null }
        return $branch
    }
    catch {
        return $null
    }
    finally {
        $script:ChromaKeepExitCode = $savedKeep
        if ($existed) {
            $global:LASTEXITCODE = $savedValue
        }
        elseif (Get-ChromaExitCodeVariable) {
            Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
        }
    }
}

function Get-ChromaFallbackPrompt {
    # Plain text, no color. Avoid $nestedPromptLevel; it is unset in some hosts
    # and strict mode would throw, which is what turns the prompt into bare PS>.
    $location = ''
    try {
        $location = [string]$executionContext.SessionState.Path.CurrentLocation
    }
    catch {
        $location = ''
    }
    return ('PS ' + $location + '> ')
}

function Get-ChromaThemedPromptText {
    $state = $script:ChromaPromptState
    if ($null -eq $state) { return '> ' }
    $path = (Get-Location).Path
    $fg = [string]$state.Fg
    $reset = [string]$state.Reset
    # The path and the chevron are both drawn in the theme foreground.
    # The space before ">" stays next to the character so the visible prompt
    # is still " > " with no escape between those three characters.
    if ($state.Preset -ceq 'twoLine') {
        return ($fg + $path + "`n> " + $reset)
    }
    if ($state.Preset -ceq 'pathAndBranch') {
        $branch = Get-ChromaGitBranch
        if ($branch) {
            return ($fg + $path + ' ' + [string]$state.Branch + $branch + $reset + $fg + ' > ' + $reset)
        }
        return ($fg + $path + ' > ' + $reset)
    }
    return ($fg + $path + ' > ' + $reset)
}

function Invoke-ChromaPrompt {
    <#
    .SYNOPSIS
        Returns the themed prompt for the current location.
    .DESCRIPTION
        Import-ChromaSession points the prompt function at Invoke-ChromaPrompt.
        The text uses the applied theme's foreground, and pathAndBranch adds the git branch when git can read it.
        If building that text throws, the function returns an uncolored PS location prompt instead.
    #>
    try {
        return (Get-ChromaThemedPromptText)
    }
    catch {
        return (Get-ChromaFallbackPrompt)
    }
}

function Set-ChromaPromptFromDocument {
    param($Document)
    $colors = Get-ChromaDictValue $Document 'colors'
    $foreground = [string](Get-ChromaDictValue $colors 'foreground')
    $branchHex = Get-ChromaDictValue $colors 'cyan'
    if (-not $branchHex) { $branchHex = $foreground }
    $preset = 'classic'
    $prompt = Get-ChromaDictValue $Document 'prompt'
    $layout = Get-ChromaDictValue $prompt 'layout'
    $chosen = Get-ChromaDictValue $layout 'preset'
    if ($chosen) { $preset = [string]$chosen }
    $script:ChromaPromptState = @{
        Preset = $preset
        Fg     = (Format-ChromaPaletteColor -Palette $colors -Hex $foreground)
        Branch = (Format-ChromaPaletteColor -Palette $colors -Hex ([string]$branchHex))
        Reset  = ([string][char]27 + '[0m')
    }
    if (-not $script:ChromaPromptCaptured) {
        $command = Get-Command prompt -ErrorAction SilentlyContinue
        if ($command -and $command.ScriptBlock) {
            $script:ChromaSavedPrompt = $command.ScriptBlock
        }
        $script:ChromaPromptCaptured = $true
    }
    Set-Item -Path 'function:global:prompt' -Value ([scriptblock]::Create('Invoke-ChromaPrompt'))
}

function Reset-ChromaPrompt {
    if ($script:ChromaSavedPrompt) {
        Set-Item -Path 'function:global:prompt' -Value $script:ChromaSavedPrompt
    }
    else {
        Set-Item -Path 'function:global:prompt' -Value ([scriptblock]::Create('"PS $($executionContext.SessionState.Path.CurrentLocation)$(''>'' * ($nestedPromptLevel + 1)) "'))
    }
    $script:ChromaPromptState = $null
    $script:ChromaSavedPrompt = $null
    $script:ChromaPromptCaptured = $false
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
    $colors = Get-ChromaDictValue $ps 'colors'
    if (-not $colors -or $colors.Count -eq 0) { return $null }
    $palette = Get-ChromaDictValue $Document 'colors'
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
    $prompt = Get-ChromaDictValue $Document 'prompt'
    $ps = Get-ChromaDictValue $prompt 'psReadLine'
    $colors = Get-ChromaDictValue $ps 'colors'
    if (-not $colors -or $colors.Count -eq 0) { return }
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
    param($Snapshot)
    if (-not $Snapshot) { return }
    $module = Get-ChromaPsReadLineModule
    if (-not $module -or $module.Version -lt $script:ChromaPsReadLineMinimum) { return }
    $map = @{}
    foreach ($key in @(Get-ChromaDictKeys $Snapshot)) {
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
    Set-ChromaPromptFromDocument $Document
    Set-ChromaPsReadLineColors $Document
    try {
        $null = Invoke-ChromaPsStyleApply -Document $Document -State $State -Apply
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not apply PSStyle formatting colors: ' + $_.Exception.Message)
    }
}
