function Get-ChromaHelpLines {
    @(
        'Chroma - pick a palette, apply it, undo whenever you like.',
        '  chroma                   Open the palette picker',
        '  list                     List themes, dark then light, with a 16-color swatch',
        '  current                  Show the applied theme slug, name, and tone',
        '  preview <slug>           Render a sample session and a 16-color swatch',
        '  pick                     Browse previews with arrow keys; Enter applies, Escape cancels',
        '  apply <slug>             Apply a theme; chroma <slug> is the short form',
        '  doctor                   Check your setup and show the correct update command',
        '  import <file>            Validate and install a theme (-Force to replace)',
        '  install                  Copy Chroma into the user module folders',
        '  uninstall                Undo the theme and remove the installed module',
        '  undo                     Revert keys Chroma wrote. Chroma stays installed',
        '  validate <file>          Check a theme file',
        '  help                     Show this help',
        'Applies to the current PowerShell edition. Your prompt, font, wallpaper, and tab bar stay yours.',
        'Optional: -Scope BothEditions includes both PowerShell editions; -Profiles <name> includes other Terminal profiles.',
        'Use -Json for one JSON document. Changes support -WhatIf and -Confirm.',
        'Exit codes: 0 success, 1 unknown slug, 2 usage or validation error, 3 file access error.'
    )
}

function Assert-ChromaCliParameters {
    param([string]$Command, $Bound)
    if ($Bound.ContainsKey('Scope') -and ($Bound.ContainsKey('CurrentOnly') -or $Bound.ContainsKey('AllProfiles'))) {
        Stop-Chroma 2 'Pass -Scope or the legacy scope switches, not both.'
    }
    $allowed = @{
        Force = @('apply', 'pick', 'import')
        CurrentOnly = @('apply', 'pick'); Scope = @('apply', 'pick'); KeepPrompt = @('apply', 'pick')
        NoWindowTheme = @('apply', 'pick'); Profiles = @('apply', 'pick'); AllProfiles = @('apply', 'pick')
        Uninstall = @('install'); RemoveThemes = @('uninstall'); RemoveBackups = @('uninstall')
        WhatIf = @('apply', 'pick', 'import', 'install', 'uninstall', 'undo')
        Confirm = @('apply', 'pick', 'import', 'install', 'uninstall', 'undo')
    }
    foreach ($flag in $allowed.Keys) {
        if (-not $Bound.ContainsKey($flag)) { continue }
        if ($flag -in @('RemoveThemes', 'RemoveBackups') -and $Command -eq 'install' -and $Bound.ContainsKey('Uninstall') -and $Bound['Uninstall']) { continue }
        if ($Command -notin $allowed[$flag]) {
            $commands = $allowed[$flag] -join ' or '
            Stop-Chroma 2 ("-$flag is only valid with $commands.")
        }
    }
}

function Write-ChromaWelcome {
    param([switch]$Json)
    $state = Read-ChromaState
    $slug = [string](Get-ChromaDictValue $state 'activeSlug')
    $steps = @('chroma', 'chroma apply ember', 'chroma undo')
    $global:LASTEXITCODE = 0
    if ($Json) {
        Write-Output (ConvertTo-ChromaResultJson ([ordered]@{ ok = $true; code = 0; activeSlug = $slug; nextSteps = $steps }))
        return
    }
    Write-Output 'Chroma - pick a palette, apply it, undo whenever you like.'
    if ($slug) { Write-Output ("Active theme: $slug") }
    else { Write-Output 'No theme is applied yet.' }
    Write-Output 'Run chroma in an interactive terminal to pick a palette.'
    Write-Output 'Or use chroma list, chroma apply ember, and chroma undo.'
}

function Get-ChromaDiagnostic {
    <# .SYNOPSIS
        Reports Terminal profiles, prerequisites, module locations, and update guidance without changing settings.
    #>
    [CmdletBinding()]
    param([switch]$Json)
    $terminals = @()
    $warnings = New-Object System.Collections.Generic.List[string]
    foreach ($path in @(Get-ChromaSettingsPaths)) {
        try {
            $text = Read-ChromaUtf8File $path
            $doc = Read-ChromaJsonCDocument $text.Text
            $profiles = @(Get-ChromaSettingsProfiles $doc.Root | ForEach-Object {
                [ordered]@{ name = $_.Name; kind = $_.Kind; guid = $_.Guid }
            })
            $terminals += [ordered]@{ path = $path; profiles = $profiles }
            if (@($profiles | Where-Object { $_.kind }).Count -eq 0) { $warnings.Add("No PowerShell profile was detected in '$path'. Add a PowerShell profile in Windows Terminal, or select a tab with -Profiles.") }
        }
        catch {
            $warnings.Add("Could not inspect '$path': " + $_.Exception.Message)
        }
    }
    if ($terminals.Count -eq 0) { $warnings.Add('No readable Windows Terminal settings found. Open Windows Terminal, open Settings, and run chroma doctor again.') }
    $readline = @(Get-Module -ListAvailable PSReadLine | Sort-Object Version -Descending | Select-Object -First 1)
    $loadedReadline = Get-Module PSReadLine
    $readlineVersion = ''
    if ($readline.Count) { $readlineVersion = [string]$readline[0].Version }
    if ($loadedReadline) { $readlineVersion = [string]$loadedReadline.Version }
    if (-not $readlineVersion -or [version]$readlineVersion -lt [version]'2.0.0') {
        $warnings.Add('For PowerShell syntax colors, run Install-Module PSReadLine -Scope CurrentUser -Force, then open a new tab.')
    }
    elseif ([version]$readlineVersion -lt [version]'2.2.0') {
        $warnings.Add('For command suggestion colors (optional), run Install-Module PSReadLine -Scope CurrentUser -Force, then open a new tab. Your palette and normal syntax colors already work.')
    }
    $onPath = Test-ChromaModuleOnPath
    if (-not $onPath) { $warnings.Add('Run .\install.ps1 from the checkout, or chroma install, so new tabs can find Chroma.') }
    $report = [ordered]@{
        ok = $true; code = 0; ready = ($warnings.Count -eq 0)
        powerShell = [string]$PSVersionTable.PSVersion; edition = Get-ChromaEdition
        psReadLine = $readlineVersion; modulePath = $script:ChromaModuleRoot
        moduleVersion = Get-ChromaManifestVersionText (Get-ChromaModuleManifestPath)
        source = Get-ChromaInstallSourceKind $script:ChromaModuleRoot
        installed = [ordered]@{ desktop = Get-ChromaInstalledEditionVersion 'WindowsPowerShell'; core = Get-ChromaInstalledEditionVersion 'PowerShell' }
        onModulePath = $onPath; library = Get-ChromaLibraryPath; statePath = Get-ChromaStatePath
        profilePaths = @(Get-ChromaProfileTargets | ForEach-Object { $_.Path })
        terminals = @($terminals); update = Get-ChromaInstallUpdateLine; warnings = @($warnings.ToArray())
    }
    $global:LASTEXITCODE = 0
    if ($Json) { Write-Output (ConvertTo-ChromaResultJson $report); return }
    $shellName = 'PowerShell'
    if ($report.edition -eq 'Desktop') { $shellName = 'Windows PowerShell' }
    $shellVersion = ([version]$report.powerShell).ToString(2)
    Write-Output ("Chroma $($report.moduleVersion) | $shellName $shellVersion")
    $kinds = @{}
    foreach ($terminal in $terminals) {
        foreach ($profile in $terminal.profiles) {
            if ($profile.kind) { $kinds[[string]$profile.kind] = $true }
        }
    }
    $shells = @()
    if ($kinds.ContainsKey('desktop')) { $shells += 'Windows PowerShell' }
    if ($kinds.ContainsKey('core')) { $shells += 'PowerShell 7' }
    if ($shells.Count) { Write-Output ('Windows Terminal: found ' + ($shells -join ' and ') + '.') }
    elseif ($terminals.Count) { Write-Output 'Windows Terminal: settings found.' }
    else { Write-Output 'Windows Terminal: settings not found.' }
    if ($readlineVersion) { Write-Output ("PSReadLine $readlineVersion") }
    else { Write-Output 'PSReadLine: not found.' }
    if ($report.ready) { Write-Output 'Ready to use.' }
    foreach ($warning in $warnings) { Write-Output ("Action: $warning") }
    Write-Output 'More details: chroma doctor -Json'
}

function Test-ChromaPickerHost {
    try {
        if (@([Environment]::GetCommandLineArgs()) -contains '-NonInteractive') { return $false }
        return [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected
    }
    catch { return $false }
}

function Read-ChromaPickerKey { return [Console]::ReadKey($true).Key.ToString() }

function Test-ChromaPickerScreen {
    try { return $Host.UI.SupportsVirtualTerminal -and -not [Console]::IsOutputRedirected }
    catch { return $false }
}

function Select-ChromaTheme {
    <# .SYNOPSIS
        Browses theme previews with arrow keys and applies the selected theme on Enter.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([switch]$Json, [string]$Scope, [switch]$CurrentOnly, [switch]$AllProfiles,
        [string[]]$Profiles, [switch]$KeepPrompt, [switch]$NoWindowTheme, [switch]$Force)
    if ($Json) {
        Write-ChromaFailure -Code 2 -Message 'pick needs an interactive terminal. Use chroma list -Json and chroma apply <slug> -Json for scripts.' -Json
        return
    }
    if (-not (Test-ChromaPickerHost)) { Stop-Chroma 2 'pick needs an interactive terminal. Run chroma list, then chroma apply <slug>.' }
    $themes = @(Get-ChromaThemeRecords)
    if (-not $themes.Count) { Stop-Chroma 1 'No themes are available. Import a theme first.' }
    $selected = 0
    $state = Read-ChromaState
    for ($i = 0; $i -lt $themes.Count; $i++) { if ($themes[$i].Slug -eq (Get-ChromaDictValue $state 'activeSlug')) { $selected = $i } }
    $options = @{}
    foreach ($flag in @('Scope', 'CurrentOnly', 'AllProfiles', 'Profiles', 'KeepPrompt', 'NoWindowTheme', 'Force', 'WhatIf', 'Confirm')) {
        if ($PSBoundParameters.ContainsKey($flag)) { $options[$flag] = $PSBoundParameters[$flag] }
    }
    $screen = Test-ChromaPickerScreen
    $escape = [string][char]27
    $apply = $false
    $done = $false
    $redraw = $true
    try {
      if ($screen) { Write-Host -NoNewline ($escape + '[?1049h' + $escape + '[?25l') }
      while (-not $done) {
       if ($redraw) {
        if ($screen) { Write-Host -NoNewline ($escape + '[2J' + $escape + '[H') }
        Write-Host ("Palette $($selected + 1)/$($themes.Count): $($themes[$selected].Name)")
        $preview = @(Show-ChromaTheme -Slug $themes[$selected].Slug)
        $height = 0
        if ($screen) { try { $height = [Console]::WindowHeight } catch { } }
        if ($height -gt 0) { $preview = @($preview | Select-Object -First ([Math]::Max(0, $height - 5))) }
        foreach ($line in $preview) { Write-Host $line }
        $scopeLabel = 'this PowerShell edition'
        if ($Scope) { $scopeLabel = $Scope }
        elseif ($CurrentOnly) { $scopeLabel = 'this PowerShell edition' }
        elseif ($AllProfiles) { $scopeLabel = 'all Windows Terminal profiles' }
        if ($Profiles) { $scopeLabel += '; additional tabs: ' + ($Profiles -join ', ') }
        Write-Host ("Apply to: $scopeLabel.")
        Write-Host 'Left/Right or Up/Down: browse | Enter: apply | Escape: cancel'
        $redraw = $false
       }
        switch (Read-ChromaPickerKey) {
            { $_ -in @('LeftArrow', 'UpArrow') } { $selected = ($selected + $themes.Count - 1) % $themes.Count; $redraw = $true }
            { $_ -in @('RightArrow', 'DownArrow') } { $selected = ($selected + 1) % $themes.Count; $redraw = $true }
            'Enter' { $apply = $true; $done = $true }
            'Escape' { $done = $true }
        }
      }
    }
    finally {
        if ($screen) { Write-Host -NoNewline ($escape + '[0m' + $escape + '[?25h' + $escape + '[?1049l') }
    }
    if ($apply) { Set-ChromaTheme -Slug $themes[$selected].Slug @options }
    else { $global:LASTEXITCODE = 0; Write-Output 'Cancelled. No settings were changed.' }
}
