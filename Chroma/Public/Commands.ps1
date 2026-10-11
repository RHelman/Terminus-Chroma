function ConvertTo-ChromaResultJson {
    param($Value)
    $json = ConvertTo-ChromaJsonText -Value $Value -Pretty
    if (-not $json.EndsWith("`n")) { $json += "`n" }
    return $json
}

function Write-ChromaFailure {
    param([int]$Code, [string]$Message, [object[]]$Errors, [switch]$Json, [switch]$Valid)
    $global:LASTEXITCODE = $Code
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $false)
        $payload.Add('code', $Code)
        $payload.Add('error', $Message)
        if ($PSBoundParameters.ContainsKey('Valid')) { $payload.Add('valid', [bool]$Valid) }
        if ($Errors -and @($Errors).Count -gt 0) {
            $items = New-Object System.Collections.Generic.List[psobject]
            foreach ($err in @($Errors)) {
                $row = New-Object System.Collections.Specialized.OrderedDictionary
                $row.Add('path', [string]$err.Path)
                $row.Add('keyword', [string]$err.Keyword)
                $row.Add('message', [string]$err.Message)
                $items.Add($row)
            }
            $payload.Add('errors', $items.ToArray())
        }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Stop-Chroma -Code $Code -Message $Message -Errors $Errors
}

function Get-ChromaTheme {
    <#
    .SYNOPSIS
        Lists Chroma themes bundled with the module, shipped as examples, and installed in the theme library.
    #>
    [CmdletBinding()]
    param([switch]$Json)
    $records = @(Get-ChromaThemeRecords)
    if ($Json) {
        $themes = New-Object System.Collections.Generic.List[psobject]
        foreach ($record in $records) {
            $row = New-Object System.Collections.Specialized.OrderedDictionary
            $row.Add('slug', $record.Slug)
            $row.Add('name', $record.Name)
            $row.Add('author', $record.Author)
            $row.Add('version', $record.Version)
            $row.Add('description', $record.Description)
            $row.Add('tone', $record.Tone)
            $row.Add('source', $record.Source)
            $row.Add('path', $record.Path)
            $row.Add('preset', $record.Preset)
            $row.Add('scheme', $record.Scheme)
            $row.Add('colors', $record.Colors)
            $themes.Add($row)
        }
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('themes', $themes.ToArray())
        $global:LASTEXITCODE = 0
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    $global:LASTEXITCODE = 0
    return $records
}

function Show-ChromaTheme {
    <#
    .SYNOPSIS
        Renders a canned prompt, git status, and error line in a theme's colors without applying it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Slug,
        [switch]$Json
    )
    $record = Resolve-ChromaThemeRecord -Slug $Slug
    if (-not $record) {
        Write-ChromaFailure -Code 1 -Message "Theme '$Slug' was not found." -Json:$Json
        return
    }
    $colors = $record.Colors
    $foreground = [string](Get-ChromaDictValue $colors 'foreground')
    $background = [string](Get-ChromaDictValue $colors 'background')
    $green = [string](Get-ChromaDictValue $colors 'green')
    $red = [string](Get-ChromaDictValue $colors 'red')
    $errorHex = $red
    $prompt = Get-ChromaDictValue $record.Document 'prompt'
    $ps = Get-ChromaDictValue $prompt 'psReadLine'
    $tokenColors = Get-ChromaDictValue $ps 'colors'
    $tokenError = Get-ChromaDictValue $tokenColors 'Error'
    if ($tokenError) { $errorHex = [string]$tokenError }
    $preset = $record.Preset
    $location = 'C:\src\chroma'
    $promptLines = @()
    if ($preset -ceq 'twoLine') {
        $promptLines = @($location, '>')
    }
    elseif ($preset -ceq 'pathAndBranch') {
        $promptLines = @($location + ' main >')
    }
    else {
        $promptLines = @($location + ' >')
    }
    $gitRows = @(
        [pscustomobject]@{ Path = 'src/Ready.ps1'; State = 'staged'; Color = $green },
        [pscustomobject]@{ Path = 'src/Theme.ps1'; State = 'unstaged'; Color = $red }
    )
    $errorText = "The term 'Get-Nope' is not recognized as a name of a cmdlet, function, script file, or executable program."
    if ($Json) {
        $git = New-Object System.Collections.Generic.List[psobject]
        foreach ($row in $gitRows) {
            $item = New-Object System.Collections.Specialized.OrderedDictionary
            $item.Add('path', $row.Path)
            $item.Add('state', $row.State)
            $item.Add('color', $row.Color)
            $git.Add($item)
        }
        $promptObj = New-Object System.Collections.Specialized.OrderedDictionary
        $promptObj.Add('preset', $preset)
        $promptObj.Add('lines', @($promptLines))
        $promptObj.Add('foreground', $foreground)
        $promptObj.Add('background', $background)
        $errorObj = New-Object System.Collections.Specialized.OrderedDictionary
        $errorObj.Add('text', $errorText)
        $errorObj.Add('color', $errorHex)
        $samples = New-Object System.Collections.Specialized.OrderedDictionary
        $samples.Add('prompt', $promptObj)
        $samples.Add('gitStatus', $git.ToArray())
        $samples.Add('error', $errorObj)
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('slug', $record.Slug)
        $payload.Add('name', $record.Name)
        $payload.Add('tone', $record.Tone)
        $payload.Add('preset', $preset)
        $payload.Add('scheme', $record.Scheme)
        $payload.Add('samples', $samples)
        $global:LASTEXITCODE = 0
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    $reset = [string][char]27 + '[0m'
    $fg = Format-ChromaForeground $foreground
    $bg = Format-ChromaBackground $background
    Write-Output ($record.Slug + '  ' + $record.Name + '  ' + $preset)
    foreach ($line in $promptLines) {
        Write-Output ($bg + $fg + $line + $reset)
    }
    Write-Output 'Changes to be committed:'
    Write-Output ('  new file:   ' + (Format-ChromaForeground $green) + 'src/Ready.ps1' + $reset)
    Write-Output 'Changes not staged for commit:'
    Write-Output ('  modified:   ' + (Format-ChromaForeground $red) + 'src/Theme.ps1' + $reset)
    Write-Output ((Format-ChromaForeground $errorHex) + $errorText + $reset)
    $global:LASTEXITCODE = 0
}

function Import-ChromaTheme {
    <#
    .SYNOPSIS
        Validates a theme file and copies it into the Chroma theme library.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [Alias('File')]
        [string]$Path,
        [switch]$Force,
        [switch]$Json
    )
    $full = $Path
    if (-not [System.IO.Path]::IsPathRooted($full)) {
        $full = Join-Path (Get-Location) $Path
    }
    try {
        $doc = Read-ChromaThemeDocument -Path $full -RequireAsset
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        Write-ChromaFailure -Code $code -Message $_.Exception.Message -Errors $details -Json:$Json -Valid:($code -eq 2)
        return
    }
    $slug = [string](Get-ChromaDictValue (Get-ChromaDictValue $doc 'metadata') 'slug')
    $destDir = Join-Path (Get-ChromaLibraryPath) $slug
    $destFile = Join-Path $destDir ($slug + '.tctheme.json')
    $exists = Test-Path -LiteralPath $destDir
    if ($exists -and -not $Force) {
        Write-ChromaFailure -Code 1 -Message "Theme '$slug' is already installed. Use -Force to replace it." -Json:$Json
        return
    }
    $appearance = Get-ChromaDictValue $doc 'appearance'
    $image = Get-ChromaDictValue $appearance 'backgroundImage'
    if ($image) {
        $appearance['backgroundImage'] = 'assets/' + (Get-ChromaNormalizedAssetName ([string]$image))
    }
    $plan = "Copy theme '$slug' to $destDir"
    if (-not $PSCmdlet.ShouldProcess($destDir, "Import theme $slug")) {
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', $true)
            $payload.Add('slug', $slug)
            $payload.Add('destination', $destDir)
            $payload.Add('plan', @($plan))
            Write-Output (ConvertTo-ChromaResultJson $payload)
        }
        else {
            Write-Output ("What if: " + $plan)
        }
        return
    }
    $backup = $null
    if ($exists) {
        if (Test-Path -LiteralPath $destFile) { $backup = Backup-ChromaFile $destFile }
        Remove-Item -LiteralPath $destDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    $themeText = ConvertTo-ChromaJsonText -Value $doc -Pretty
    if (-not $themeText.EndsWith("`n")) { $themeText += "`n" }
    Write-ChromaUtf8File -Path $destFile -Text $themeText -Bom $false
    $sourceAssets = Join-Path (Split-Path -Parent $full) 'assets'
    if (Test-Path -LiteralPath $sourceAssets) {
        $destAssets = Join-Path $destDir 'assets'
        New-Item -ItemType Directory -Path $destAssets -Force | Out-Null
        $seen = @{}
        foreach ($file in @(Get-ChildItem -LiteralPath $sourceAssets -File)) {
            $name = $file.BaseName + $file.Extension.ToLowerInvariant()
            if ($seen.ContainsKey($name)) {
                Stop-Chroma 2 "Asset names collide after normalizing extensions: $name"
            }
            $seen[$name] = $true
            Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $destAssets $name)
        }
    }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', $false)
        $payload.Add('slug', $slug)
        $payload.Add('destination', $destDir)
        if ($backup) { $payload.Add('backup', $backup) }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-Output ("Imported " + $slug + " to " + $destDir)
}

function Set-ChromaTheme {
    <#
    .SYNOPSIS
        Applies a Chroma theme to Windows Terminal and the PowerShell profile.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Slug,
        [switch]$CurrentOnly,
        [switch]$Json
    )
    $record = Resolve-ChromaThemeRecord -Slug $Slug
    if (-not $record) {
        Write-ChromaFailure -Code 1 -Message "Theme '$Slug' was not found." -Json:$Json
        return
    }
    $settingsPaths = @(Get-ChromaSettingsPaths)
    if ($settingsPaths.Count -eq 0) {
        Write-ChromaFailure -Code 3 -Message 'Windows Terminal settings.json was not found. No changes were written.' -Json:$Json
        return
    }
    foreach ($settingsPath in $settingsPaths) {
        if (-not (Test-Path -LiteralPath $settingsPath)) {
            Write-ChromaFailure -Code 3 -Message "Could not read settings.json: $settingsPath" -Json:$Json
            return
        }
    }
    $state = $null
    $statePath = Get-ChromaStatePath
    if (Test-Path -LiteralPath $statePath) {
        try { $state = Read-ChromaState } catch {
            Write-ChromaFailure -Code 3 -Message $_.Exception.Message -Json:$Json
            return
        }
    }
    $previousSlug = $null
    if ($state) { $previousSlug = Get-ChromaDictValue $state 'activeSlug' }
    $plans = @()
    foreach ($settingsPath in $settingsPaths) {
        try {
            $file = Read-ChromaUtf8File $settingsPath
            $plans += New-ChromaSettingsPlan -Record $record -SettingsPath $settingsPath -Text $file.Text -Bom $file.Bom -CurrentOnly ([bool]$CurrentOnly) -State $state
        }
        catch {
            $code = Get-ChromaErrorCode $_
            Write-ChromaFailure -Code $code -Message $_.Exception.Message -Json:$Json
            return
        }
    }
    $profilePlans = @()
    $line = Get-ChromaProfileLine
    foreach ($target in @(Get-ChromaProfileTargets -CurrentOnly:$CurrentOnly)) {
        $existed = Test-Path -LiteralPath $target.Path
        $original = ''
        if ($existed) {
            $original = (Read-ChromaUtf8File $target.Path).Text
        }
        $updated = Set-ChromaProfileContent -Text $original -Line $line
        $profilePlans += [pscustomobject]@{
            Path         = $target.Path
            Edition      = $target.Edition
            Existed      = $existed
            OriginalText = $original
            NewText      = $updated
            Line         = $line
        }
    }
    $planLines = @()
    foreach ($plan in $plans) { $planLines += @($plan.Lines) }
    foreach ($profilePlan in $profilePlans) {
        $planLines += ("Profile line in " + $profilePlan.Path)
    }
    $targetName = $record.Scheme
    if (-not $PSCmdlet.ShouldProcess($targetName, "Apply theme $($record.Slug)")) {
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', $true)
            $payload.Add('slug', $record.Slug)
            $payload.Add('scheme', $record.Scheme)
            $payload.Add('plan', @($planLines))
            Write-Output (ConvertTo-ChromaResultJson $payload)
        }
        else {
            foreach ($planLine in $planLines) { Write-Output ("What if: " + $planLine) }
        }
        return
    }
    $backups = New-Object System.Collections.Generic.List[string]
    $written = @()
    try {
        foreach ($plan in $plans) {
            foreach ($image in @($plan.Images)) {
                if (-not (Test-Path -LiteralPath $image.Directory)) {
                    New-Item -ItemType Directory -Path $image.Directory -Force | Out-Null
                }
                Copy-Item -LiteralPath $image.Source -Destination $image.Destination -Force
            }
            $backup = Backup-ChromaFile $plan.Path
            if ($backup) { $backups.Add($backup) }
            Write-ChromaUtf8File -Path $plan.Path -Text $plan.NewText -Bom $plan.Bom
            $written += $plan.Path
        }
        foreach ($profilePlan in $profilePlans) {
            if ($profilePlan.Existed) {
                $backup = Backup-ChromaFile $profilePlan.Path
                if ($backup) { $backups.Add($backup) }
            }
            Write-ChromaUtf8File -Path $profilePlan.Path -Text $profilePlan.NewText -Bom $false
            $written += $profilePlan.Path
        }
    }
    catch {
        foreach ($plan in $plans) {
            if ($plan.OriginalText -ne $null -and (Test-Path -LiteralPath $plan.Path)) {
                Write-ChromaUtf8File -Path $plan.Path -Text $plan.OriginalText -Bom $plan.Bom
            }
        }
        foreach ($profilePlan in $profilePlans) {
            if ($profilePlan.Existed) {
                Write-ChromaUtf8File -Path $profilePlan.Path -Text $profilePlan.OriginalText -Bom $false
            }
            elseif (Test-Path -LiteralPath $profilePlan.Path) {
                Remove-Item -LiteralPath $profilePlan.Path -Force
            }
        }
        Write-ChromaFailure -Code 3 -Message ("Could not write Chroma changes: " + $_.Exception.Message) -Json:$Json
        return
    }
    $owned = @()
    if ($state) { $owned = @(Get-ChromaDictValue $state 'ownedSchemes') }
    foreach ($plan in $plans) {
        $owned = @(Add-ChromaOwnedScheme -OwnedList $owned -SettingsPath $plan.Path -SchemeName $plan.SchemeName)
    }
    $files = New-Object System.Collections.Generic.List[psobject]
    foreach ($plan in $plans) {
        $file = New-Object System.Collections.Specialized.OrderedDictionary
        $file.Add('path', $plan.Path)
        $file.Add('kind', 'settings')
        $file.Add('hash', (Get-ChromaSha256Text -Text $plan.NewText -Bom $plan.Bom))
        $file.Add('bom', [bool]$plan.Bom)
        $file.Add('createdSchemesProperty', [bool]$plan.CreatedSchemesProperty)
        $file.Add('entries', @($plan.Entries))
        $files.Add($file)
    }
    foreach ($profilePlan in $profilePlans) {
        $file = New-Object System.Collections.Specialized.OrderedDictionary
        $file.Add('path', $profilePlan.Path)
        $file.Add('kind', 'profile')
        $file.Add('hash', (Get-ChromaSha256Text -Text $profilePlan.NewText -Bom $false))
        $file.Add('line', $profilePlan.Line)
        $file.Add('existed', [bool]$profilePlan.Existed)
        $files.Add($file)
    }
    $snapshot = Get-ChromaPsReadLineSnapshot
    $newState = New-Object System.Collections.Specialized.OrderedDictionary
    $newState.Add('version', 1)
    $newState.Add('activeSlug', $record.Slug)
    if ($previousSlug) { $newState.Add('previousSlug', [string]$previousSlug) } else { $newState.Add('previousSlug', $null) }
    $newState.Add('ownedSchemes', @($owned))
    $newState.Add('files', $files.ToArray())
    if ($snapshot) { $newState.Add('psReadLinePrevious', $snapshot) } else { $newState.Add('psReadLinePrevious', $null) }
    Write-ChromaState $newState
    Set-ChromaSessionFromDocument $record.Document
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', $false)
        $payload.Add('slug', $record.Slug)
        $payload.Add('name', $record.Name)
        $payload.Add('scheme', $record.Scheme)
        $payload.Add('settings', @($plans | ForEach-Object { $_.Path }))
        $payload.Add('profiles', @($profilePlans | ForEach-Object { $_.Path }))
        $payload.Add('backups', @($backups.ToArray()))
        $payload.Add('warnings', @())
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-Output ("Applied " + $record.Slug + " (" + $record.Scheme + ")")
}

function Restore-ChromaTheme {
    <#
    .SYNOPSIS
        Reverts the keys Chroma wrote, keeping later user edits that changed those keys.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param([switch]$Json)
    $state = $null
    if (Test-Path -LiteralPath (Get-ChromaStatePath)) {
        try { $state = Read-ChromaState }
        catch {
            Write-ChromaFailure -Code 3 -Message $_.Exception.Message -Json:$Json
            return
        }
    }
    $files = @()
    if ($state) { $files = @(Get-ChromaDictValue $state 'files') }
    if (-not $state -or $files.Count -eq 0 -or $null -eq $files[0]) {
        # An empty JSON array parses as a zero-length array. A missing property is null.
        if (-not $state -or $null -eq (Get-ChromaDictValue $state 'files') -or @((Get-ChromaDictValue $state 'files')).Count -eq 0) {
            Write-ChromaFailure -Code 1 -Message 'Nothing to undo.' -Json:$Json
            return
        }
        $files = @(Get-ChromaDictValue $state 'files')
    }
    $planLines = @('Revert Chroma keys in settings.json and remove the profile line')
    if (-not $PSCmdlet.ShouldProcess('Chroma theme', 'Undo')) {
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', $true)
            $payload.Add('plan', @($planLines))
            Write-Output (ConvertTo-ChromaResultJson $payload)
        }
        else { Write-Output 'What if: Revert Chroma keys and remove the profile line' }
        return
    }
    $warnings = New-Object System.Collections.Generic.List[string]
    $conflicts = New-Object System.Collections.Generic.List[string]
    $reverted = New-Object System.Collections.Generic.List[string]
    $hashMismatch = $false
    $owned = @(Get-ChromaDictValue $state 'ownedSchemes')
    foreach ($file in @($files)) {
        if ($null -eq $file) { continue }
        $path = [string](Get-ChromaDictValue $file 'path')
        $kind = [string](Get-ChromaDictValue $file 'kind')
        if (-not (Test-Path -LiteralPath $path)) {
            $warnings.Add("File is missing and was left unchanged: $path")
            continue
        }
        $current = Read-ChromaUtf8File $path
        $recordedHash = [string](Get-ChromaDictValue $file 'hash')
        $actualHash = Get-ChromaSha256Text -Text $current.Text -Bom $current.Bom
        $mismatch = ($actualHash -cne $recordedHash)
        if ($mismatch) {
            $hashMismatch = $true
            if ($kind -eq 'settings') {
                $warnings.Add("settings.json was edited after apply ($path). Only unchanged Chroma keys will be reverted.")
            }
            else {
                $warnings.Add("The PowerShell profile was edited after apply ($path). The Chroma line is removed only if it is unchanged.")
            }
        }
        if ($kind -eq 'profile') {
            $expected = [string](Get-ChromaDictValue $file 'line')
            $removed = Remove-ChromaProfileContent -Text $current.Text -ExpectedLine $expected
            if ($removed.Conflict) {
                $conflicts.Add($path)
                $warnings.Add("Left the Chroma profile line unchanged because it was edited: $path")
            }
            if ($removed.Removed -and ($removed.Text -cne $current.Text)) {
                $null = Backup-ChromaFile $path
                Write-ChromaUtf8File -Path $path -Text $removed.Text -Bom $current.Bom
                $reverted.Add($path)
            }
            continue
        }
        $text = $current.Text
        $changed = $false
        $removedScheme = $false
        foreach ($entry in @(Get-ChromaDictValue $file 'entries')) {
            if ($null -eq $entry) { continue }
            $result = Undo-ChromaSettingsEntry -Text $text -Entry $entry
            if ($result.Status -eq 'conflict') {
                $conflicts.Add([string]$result.Detail)
                $warnings.Add("Left '$($result.Detail)' unchanged because it no longer matches the value Chroma wrote.")
            }
            elseif ($result.Status -eq 'reverted') {
                $text = $result.Text
                $changed = $true
                $reverted.Add([string]$result.Detail)
                if ($result.RemovedScheme) {
                    $removedScheme = $true
                    $owned = @(Remove-ChromaOwnedScheme -OwnedList $owned -SettingsPath $path -SchemeName ([string]$result.Detail))
                }
            }
        }
        $created = Get-ChromaDictValue $file 'createdSchemesProperty'
        if ($created -and $removedScheme) {
            $stripped = Remove-ChromaEmptySchemesProperty $text
            if ($stripped -cne $text) { $text = $stripped; $changed = $true }
        }
        if ($changed) {
            $null = Backup-ChromaFile $path
            Write-ChromaUtf8File -Path $path -Text $text -Bom $current.Bom
        }
    }
    $newState = New-Object System.Collections.Specialized.OrderedDictionary
    $newState.Add('version', 1)
    $newState.Add('activeSlug', $null)
    $newState.Add('previousSlug', $null)
    $newState.Add('ownedSchemes', @($owned))
    $newState.Add('files', @())
    $newState.Add('psReadLinePrevious', $null)
    Write-ChromaState $newState
    Restore-ChromaPsReadLineColors (Get-ChromaDictValue $state 'psReadLinePrevious')
    Reset-ChromaPrompt
    foreach ($warning in @($warnings)) { Write-Warning $warning }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', $false)
        $payload.Add('hashMismatch', [bool]$hashMismatch)
        $payload.Add('reverted', @($reverted.ToArray()))
        $payload.Add('conflicts', @($conflicts.ToArray()))
        $payload.Add('warnings', @($warnings.ToArray()))
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    if ($conflicts.Count -eq 0) { Write-Output 'Restored the previous Chroma settings.' }
    else { Write-Output 'Restored unchanged Chroma settings and left edited keys in place.' }
}

function Test-ChromaTheme {
    <#
    .SYNOPSIS
        Validates a theme file against the Chroma 1.0 rules.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Path,
        [switch]$Json
    )
    $full = $Path
    if (-not [System.IO.Path]::IsPathRooted($full)) {
        $full = Join-Path (Get-Location) $Path
    }
    try {
        $null = Read-ChromaThemeDocument -Path $full -RequireAsset
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        if ($Json) {
            Write-ChromaFailure -Code $code -Message $_.Exception.Message -Errors $details -Json -Valid $false
            return
        }
        Stop-Chroma -Code $code -Message $_.Exception.Message -Errors $details
    }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('valid', $true)
        $payload.Add('path', $full)
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-Output $true
}

function Import-ChromaSession {
    <#
    .SYNOPSIS
        Loads the active theme's prompt and PSReadLine colors. The profile line calls this.
    #>
    [CmdletBinding()]
    param()
    $state = $null
    if (Test-Path -LiteralPath (Get-ChromaStatePath)) {
        try { $state = Read-ChromaState }
        catch {
            Write-Warning $_.Exception.Message
            return
        }
    }
    $slug = $null
    if ($state) { $slug = Get-ChromaDictValue $state 'activeSlug' }
    if (-not $slug) { return }
    $record = Resolve-ChromaThemeRecord -Slug ([string]$slug)
    if (-not $record) {
        Write-Warning "Chroma theme '$slug' is not available."
        return
    }
    Set-ChromaSessionFromDocument $record.Document
}

function chroma {
    <#
    .SYNOPSIS
        Dispatches Chroma commands: list, preview, apply, import, undo, validate.
    .DESCRIPTION
        chroma sets $LASTEXITCODE and returns. It does not call exit.
        From pwsh -Command, finish with exit $LASTEXITCODE when the process exit code matters.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Position = 0)]
        [string]$Command,
        [Parameter(Position = 1)]
        [string]$Target,
        [switch]$Json,
        [switch]$Force,
        [switch]$CurrentOnly
    )
    $name = ''
    if ($Command) { $name = $Command.ToLowerInvariant() }
    if (-not $name -or $name -eq 'help') {
        $help = @(
            'Usage: chroma <command> [argument] [-Json] [-Force] [-CurrentOnly] [-WhatIf]',
            '  list                     List themes and a 16-color swatch',
            '  preview <slug>           Render a sample prompt, git status, and error line',
            '  apply <slug>             Apply a theme (-CurrentOnly for this edition)',
            '  import <file>            Validate and install a theme (-Force to replace)',
            '  undo                     Revert keys Chroma wrote',
            '  validate <file>          Check a theme file',
            'Exit codes: 0 success, 1 bad arguments or unknown slug, 2 invalid theme, 3 file could not be read or written.'
        )
        if (-not $name) {
            $global:LASTEXITCODE = 1
            if ($Json) {
                Write-ChromaFailure -Code 1 -Message 'Missing command. Use list, preview, apply, import, undo, or validate.' -Json
                return
            }
            $help | ForEach-Object { Write-Output $_ }
            Write-Error -Message 'Missing command. Use list, preview, apply, import, undo, or validate.' -ErrorAction Continue
            return
        }
        $global:LASTEXITCODE = 0
        $help | ForEach-Object { Write-Output $_ }
        return
    }
    try {
        switch ($name) {
            'list' {
                if ($Target) { Stop-Chroma 1 "Unexpected argument '$Target'." }
                Get-ChromaTheme -Json:$Json
            }
            'preview' {
                if (-not $Target) { Stop-Chroma 1 'preview requires a theme slug.' }
                Show-ChromaTheme -Slug $Target -Json:$Json
            }
            'apply' {
                if (-not $Target) { Stop-Chroma 1 'apply requires a theme slug.' }
                Set-ChromaTheme -Slug $Target -CurrentOnly:$CurrentOnly -Json:$Json
            }
            'import' {
                if (-not $Target) { Stop-Chroma 1 'import requires a theme file.' }
                Import-ChromaTheme -Path $Target -Force:$Force -Json:$Json
            }
            'undo' {
                if ($Target) { Stop-Chroma 1 "Unexpected argument '$Target'." }
                Restore-ChromaTheme -Json:$Json
            }
            'validate' {
                if (-not $Target) { Stop-Chroma 1 'validate requires a theme file.' }
                Test-ChromaTheme -Path $Target -Json:$Json
            }
            default { Stop-Chroma 1 "Unknown command '$Command'. Use list, preview, apply, import, undo, or validate." }
        }
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        $global:LASTEXITCODE = $code
        if ($Json) {
            Write-ChromaFailure -Code $code -Message $_.Exception.Message -Errors $details -Json
            return
        }
        Write-Error -Message $_.Exception.Message -ErrorId ("Chroma" + $code) -ErrorAction Continue
    }
}

Register-ArgumentCompleter -CommandName Set-ChromaTheme, Show-ChromaTheme -ParameterName Slug -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameter)
    foreach ($theme in @(Get-ChromaTheme)) {
        if ($theme.Slug -like ($wordToComplete + '*')) {
            [System.Management.Automation.CompletionResult]::new($theme.Slug, $theme.Slug, 'ParameterValue', $theme.Name)
        }
    }
}

Register-ArgumentCompleter -CommandName chroma -ParameterName Target -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameter)
    $command = ''
    if ($fakeBoundParameter -and $fakeBoundParameter.ContainsKey('Command')) {
        $command = [string]$fakeBoundParameter['Command']
    }
    if (-not $command -and $commandAst -and $commandAst.CommandElements.Count -ge 2) {
        $element = $commandAst.CommandElements[1]
        $valueProp = $element.PSObject.Properties['Value']
        if ($valueProp) { $command = [string]$valueProp.Value }
    }
    if ($command -eq 'apply' -or $command -eq 'preview') {
        foreach ($theme in @(Get-ChromaTheme)) {
            if ($theme.Slug -like ($wordToComplete + '*')) {
                [System.Management.Automation.CompletionResult]::new($theme.Slug, $theme.Slug, 'ParameterValue', $theme.Name)
            }
        }
    }
}
