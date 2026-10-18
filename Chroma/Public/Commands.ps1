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
        # Same rule as Write-ChromaCliError: one chroma: prefix, and only when
        # the message does not already start with it.
        $text = [string]$Message
        if ($text -notlike 'chroma:*') { $text = 'chroma: ' + $text }
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $false)
        $payload.Add('code', $Code)
        $payload.Add('error', $text)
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
    $errorText = Get-ChromaSampleErrorText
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
    $plain = Test-ChromaPlainOutput -Cmdlet $PSCmdlet
    $previewLines = Get-ChromaPreviewLines -Record $record -Plain:$plain
    foreach ($previewLine in $previewLines) { Write-Output $previewLine }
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

function Get-ChromaRethemeHint {
    param(
        [Parameter(Mandatory = $true)][string]$Slug,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$TabName
    )
    # Doubles ' and the curly quotes PowerShell treats as single quotes, on 5.1 and 7.
    $quotedTab = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($TabName)
    return ("To theme it again, run: chroma apply $Slug -Profiles '$quotedTab'")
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
        [switch]$Force,
        [switch]$NoWindowTheme,
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Profiles,
        [switch]$AllProfiles,
        [switch]$Json
    )
    if ($AllProfiles -and $PSBoundParameters.ContainsKey('Profiles')) {
        Write-ChromaFailure -Code 2 -Message 'chroma: Pass -Profiles or -AllProfiles, not both.' -Json:$Json
        return
    }
    if ($PSBoundParameters.ContainsKey('Profiles')) {
        $requestedCheck = @($Profiles)
        $blankName = ($requestedCheck.Count -eq 0)
        foreach ($requestedName in $requestedCheck) {
            if (-not $requestedName -or -not ([string]$requestedName).Trim()) { $blankName = $true }
        }
        if ($blankName) {
            Write-ChromaFailure -Code 2 -Message 'chroma: -Profiles needs a profile name.' -Json:$Json
            return
        }
    }
    # Quiet here so a theme that cannot be read does not warn before apply
    # decides whether that theme is the one being requested.
    $loadedThemes = @(Get-ChromaThemeRecords -Quiet)
    $unreadableMessage = Get-ChromaUnreadableThemeFailure -Slug $Slug
    if ($unreadableMessage) {
        Stop-Chroma 3 $unreadableMessage
    }
    foreach ($skippedTheme in $script:ChromaUnreadableThemeFiles) {
        if ($null -eq $skippedTheme) { continue }
        Write-Warning ("Skipped theme file " + [string]$skippedTheme.Path + ": " + [string]$skippedTheme.Detail)
    }
    $record = $null
    foreach ($candidate in $loadedThemes) {
        if ($null -eq $candidate) { continue }
        if ([string]$candidate.Slug -ceq $Slug) { $record = $candidate }
    }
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
    # A recorded settings file that is now a folder stops apply before any
    # write, including when this session's discovery points at a different file.
    # The record stays. Undo and uninstall use this same sentence.
    if ($state) {
        foreach ($recordedFile in @(Get-ChromaDictValue $state 'files')) {
            if ($null -eq $recordedFile) { continue }
            if ([string](Get-ChromaDictValue $recordedFile 'kind') -ne 'settings') { continue }
            $recordedPath = [string](Get-ChromaDictValue $recordedFile 'path')
            if ($recordedPath -and (Test-Path -LiteralPath $recordedPath -PathType Container)) {
                Write-ChromaFailure -Code 3 -Message ("Can't read '" + $recordedPath + "' because it's a folder, not a file.") -Json:$Json
                return
            }
        }
    }
    $previousSlug = $null
    if ($state) { $previousSlug = Get-ChromaDictValue $state 'activeSlug' }
    $owned = @()
    $ownedWindow = @()
    if ($state) {
        $rawOwned = Get-ChromaDictValue $state 'ownedSchemes'
        if ($rawOwned) { $owned = @($rawOwned) }
        $rawWindow = Get-ChromaDictValue $state 'ownedWindowThemes'
        if ($rawWindow) { $ownedWindow = @($rawWindow) }
    }
    $plans = @()
    $versionCache = @()
    if ($state) {
        $rawCache = Get-ChromaDictValue $state 'terminalVersions'
        if ($rawCache) { $versionCache = Get-ChromaCacheEntries $rawCache }
    }
    $useRememberedProfiles = $false
    $requestedProfiles = $null
    if ($AllProfiles) {
        $useRememberedProfiles = $false
    }
    elseif ($PSBoundParameters.ContainsKey('Profiles')) {
        $requestedProfiles = @($Profiles)
    }
    else {
        $useRememberedProfiles = $true
    }
    $rememberedProfiles = @()
    if ($useRememberedProfiles -and $state) {
        $rawExtra = Get-ChromaDictValue $state 'extraProfiles'
        if ($null -ne $rawExtra) { $rememberedProfiles = @($rawExtra) }
    }
    # A saved tab whose settings path is not on disk never appears in the
    # per-file loop. Warn once and drop it. A folder still exists, so it stays.
    $missingSettingsWarnings = New-Object System.Collections.Generic.List[string]
    if ($useRememberedProfiles) {
        $keptRemembered = New-Object System.Collections.Generic.List[object]
        foreach ($identity in @($rememberedProfiles)) {
            if ($null -eq $identity) { continue }
            $savedPath = ''
            if (-not (Test-ChromaPowerShellProfileRecord $identity)) {
                $savedPath = Get-ChromaIdentityPath $identity
            }
            if ($savedPath -and -not (Test-ChromaRecordedPathExists $savedPath)) {
                $missingSettingsWarnings.Add((Get-ChromaGoneSettingsFileMessage -Label (Get-ChromaProfileLabel $identity) -Action 'apply' -SettingsPath $savedPath))
                continue
            }
            $keptRemembered.Add($identity)
        }
        $rememberedProfiles = @($keptRemembered.ToArray())
    }
    # A plain apply used to parse every settings file twice: once to see which
    # tabs exist, and again to write the theme. The extra parse is only needed
    # when a remembered tab might have moved to another file.
    $needsKnownProfiles = $false
    if ($useRememberedProfiles) {
        foreach ($identity in @($rememberedProfiles)) {
            if ($null -eq $identity) { continue }
            if (Test-ChromaPowerShellProfileRecord $identity) { continue }
            $needsKnownProfiles = $true
            break
        }
    }
    $loadedSettings = New-Object System.Collections.Generic.List[object]
    $knownList = New-Object System.Collections.Generic.List[object]
    foreach ($settingsPath in $settingsPaths) {
        try {
            $file = Read-ChromaUtf8File $settingsPath
            $baseline = $file.Text
            # Revert the previous theme first so keys it set, and this theme does not, return to the pre-Chroma values.
            $previousFile = Find-ChromaStateFile -State $state -Path $settingsPath -Kind 'settings'
            $removedSchemes = New-Object System.Collections.Generic.List[string]
            $removedWindowThemes = New-Object System.Collections.Generic.List[string]
            $colorConflicts = New-Object System.Collections.Generic.List[object]
            if ($previousFile) {
                $reverted = Undo-ChromaRecordedSettings -Text $baseline -FileRecord $previousFile
                $baseline = $reverted.Text
                foreach ($name in @($reverted.RemovedSchemes)) {
                    if ($name) { $removedSchemes.Add([string]$name) }
                }
                foreach ($name in @($reverted.RemovedWindowThemes)) {
                    if ($name) { $removedWindowThemes.Add([string]$name) }
                }
                foreach ($colorConflict in @($reverted.ColorSchemeConflicts)) {
                    if ($null -ne $colorConflict) { $colorConflicts.Add($colorConflict) }
                }
            }
            $parsed = $null
            try {
                $parsed = Read-ChromaJsonCDocument $baseline
            }
            catch {
                Stop-Chroma 3 ("Could not parse settings.json: " + $_.Exception.Message)
            }
            if ($needsKnownProfiles) {
                foreach ($knownProfile in @(Get-ChromaSettingsProfiles $parsed.Root)) {
                    if ($null -ne $knownProfile) { $knownList.Add($knownProfile) }
                }
            }
            $loadedSettings.Add([pscustomobject]@{
                Path                = $settingsPath
                File                = $file
                Baseline            = $baseline
                Document            = $parsed
                RemovedSchemes      = $removedSchemes
                RemovedWindowThemes = $removedWindowThemes
                ColorConflicts      = $colorConflicts
            })
        }
        catch {
            $code = Get-ChromaErrorCode $_
            $message = $_.Exception.Message
            $isChroma = $false
            if ($_.Exception -and $_.Exception.Data -and $_.Exception.Data.Contains('ChromaExitCode')) { $isChroma = $true }
            if (-not $isChroma) {
                $code = 3
                $message = Get-ChromaFileAccessMessage -Action 'read' -Path $settingsPath -Exception $_.Exception
            }
            Write-ChromaFailure -Code $code -Message $message -Json:$Json
            return
        }
    }
    if ($null -ne $requestedProfiles) {
        $catalog = @()
        foreach ($loaded in $loadedSettings) {
            foreach ($catalogProfile in @(Get-ChromaSettingsProfiles $loaded.Document.Root)) {
                if ($null -ne $catalogProfile) { $catalog += $catalogProfile }
            }
        }
        $availableProfiles = @(Get-ChromaAvailableProfileNames $catalog)
        $missingProfiles = New-Object System.Collections.Generic.List[string]
        foreach ($requestedName in @($requestedProfiles)) {
            $wanted = [string]$requestedName
            $matchedName = $false
            foreach ($candidateName in @($availableProfiles)) {
                if (Test-ChromaSameProfileName $candidateName $wanted) { $matchedName = $true }
            }
            if (-not $matchedName) { $missingProfiles.Add($wanted) }
        }
        if ($missingProfiles.Count -gt 0) {
            Write-ChromaFailure -Code 2 -Message (Get-ChromaUnknownProfileMessage -Missing @($missingProfiles.ToArray()) -Available $availableProfiles) -Json:$Json
            return
        }
    }
    $skippedExtraNames = New-Object System.Collections.Generic.List[object]
    $knownProfiles = @()
    if ($needsKnownProfiles) { $knownProfiles = $knownList.ToArray() }
    foreach ($loaded in $loadedSettings) {
        $settingsPath = [string]$loaded.Path
        try {
            $file = $loaded.File
            $baseline = [string]$loaded.Baseline
            foreach ($name in $loaded.RemovedSchemes) {
                $owned = @(Remove-ChromaOwnedScheme -OwnedList $owned -SettingsPath $settingsPath -SchemeName $name)
            }
            foreach ($name in $loaded.RemovedWindowThemes) {
                $ownedWindow = @(Remove-ChromaOwnedWindowTheme -OwnedList $ownedWindow -SettingsPath $settingsPath -ThemeName $name)
            }
            $skippedHere = New-Object System.Collections.Generic.List[string]
            if ($useRememberedProfiles) {
                foreach ($colorConflict in $loaded.ColorConflicts) {
                    if ($null -eq $colorConflict) { continue }
                    if ([string]$colorConflict.Kind -ne 'extra') { continue }
                    $tabName = [string]$colorConflict.Name
                    if (-not $tabName) { continue }
                    $knownHere = $false
                    foreach ($existingHere in $skippedHere) {
                        if (Test-ChromaSameProfileName $existingHere $tabName) { $knownHere = $true }
                    }
                    if (-not $knownHere) { $skippedHere.Add($tabName) }
                    $knownTab = $false
                    foreach ($existingTab in $skippedExtraNames) {
                        if ($null -eq $existingTab) { continue }
                        if (Test-ChromaSameProfileName ([string]$existingTab.Name) $tabName) { $knownTab = $true }
                    }
                    if (-not $knownTab) {
                        $skippedExtraNames.Add([pscustomobject]@{ Name = $tabName; SettingsPath = $settingsPath })
                    }
                }
            }
            $ownedWindowNames = @(Get-ChromaOwnedNamesFromList -OwnedList $ownedWindow -SettingsPath $settingsPath)
            $planParams = @{
                Record                 = $record
                SettingsPath           = $settingsPath
                Text                   = $baseline
                Document               = $loaded.Document
                Bom                    = $file.Bom
                CurrentOnly            = [bool]$CurrentOnly
                State                  = $state
                NoWindowTheme          = [bool]$NoWindowTheme
                OwnedWindowThemes      = $ownedWindowNames
                VersionCache           = $versionCache
                SelectAllProfiles      = [bool]$AllProfiles
                UseRememberedProfiles  = [bool]$useRememberedProfiles
                RememberedProfiles     = $rememberedProfiles
                SkipExtraNames         = @($skippedHere.ToArray())
                KnownProfiles          = $knownProfiles
            }
            # An omitted -Profiles must stay unbound. Binding $null as a
            # string array becomes empty and would hide the remembered set.
            if ($null -ne $requestedProfiles) { $planParams['ProfileNames'] = @($requestedProfiles) }
            $plan = New-ChromaSettingsPlan @planParams
            $versionCache = Get-ChromaCacheEntries $plan.VersionCache
            # Rollback must restore the bytes that were on disk, not the in-memory baseline.
            $plan.OriginalText = $file.Text
            $owned = @(Add-ChromaOwnedScheme -OwnedList $owned -SettingsPath $settingsPath -SchemeName $plan.SchemeName)
            if ($plan.WindowThemeWritten) {
                $ownedWindow = @(Add-ChromaOwnedWindowTheme -OwnedList $ownedWindow -SettingsPath $settingsPath -ThemeName $plan.SchemeName)
            }
            $plans += $plan
        }
        catch {
            $code = Get-ChromaErrorCode $_
            $message = $_.Exception.Message
            $isChroma = $false
            if ($_.Exception -and $_.Exception.Data -and $_.Exception.Data.Contains('ChromaExitCode')) { $isChroma = $true }
            if (-not $isChroma) {
                $code = 3
                $message = Get-ChromaFileAccessMessage -Action 'read' -Path $settingsPath -Exception $_.Exception
            }
            Write-ChromaFailure -Code $code -Message $message -Json:$Json
            return
        }
    }
    $matchedProfiles = 0
    $extraWrittenCount = 0
    foreach ($plan in $plans) {
        $matchedProfiles += [int]$plan.MatchedProfiles
        $extraWrittenCount += @($plan.ExtraWritten | Where-Object { $_ }).Count
    }
    if ($matchedProfiles -eq 0 -and $extraWrittenCount -eq 0 -and -not $Force) {
        Write-ChromaFailure -Code 1 -Message 'No Windows PowerShell or PowerShell profile was found in settings.json. No changes were written. Pass -Force to write the color scheme anyway.' -Json:$Json
        return
    }
    $warnings = New-Object System.Collections.Generic.List[string]
    foreach ($missingWarning in @($missingSettingsWarnings.ToArray())) {
        if (-not $missingWarning) { continue }
        $knownWarning = $false
        foreach ($existingWarning in $warnings) {
            if ([string]$existingWarning -eq [string]$missingWarning) { $knownWarning = $true }
        }
        if (-not $knownWarning) { $warnings.Add([string]$missingWarning) }
    }
    foreach ($skippedTab in $skippedExtraNames) {
        if ($null -eq $skippedTab) { continue }
        $tabName = [string]$skippedTab.Name
        if (-not $tabName) { continue }
        $warnings.Add((Get-ChromaHandEditedTabMessage -Label $tabName -SettingsPath ([string]$skippedTab.SettingsPath)))
        $warnings.Add((Get-ChromaRethemeHint -Slug $record.Slug -TabName $tabName))
    }
    if ($matchedProfiles -eq 0 -and $Force -and $extraWrittenCount -eq 0) {
        $warnings.Add('No Windows PowerShell or PowerShell profile was found in settings.json. The color scheme was written because -Force was specified.')
    }
    $extraProfiles = New-Object System.Collections.Generic.List[object]
    $extraWrittenNames = New-Object System.Collections.Generic.List[string]
    foreach ($plan in $plans) {
        foreach ($extraWarning in @($plan.ExtraWarnings)) {
            if (-not $extraWarning) { continue }
            $knownWarning = $false
            foreach ($existingWarning in $warnings) {
                if ([string]$existingWarning -eq [string]$extraWarning) { $knownWarning = $true }
            }
            if (-not $knownWarning) { $warnings.Add([string]$extraWarning) }
        }
        foreach ($writtenName in @($plan.ExtraWritten)) {
            if (-not $writtenName) { continue }
            $knownName = $false
            foreach ($existingName in @($extraWrittenNames)) {
                if (Test-ChromaSameProfileName $existingName $writtenName) { $knownName = $true }
            }
            if (-not $knownName) { $extraWrittenNames.Add([string]$writtenName) }
        }
        foreach ($identity in @($plan.ExtraProfiles)) {
            if ($null -eq $identity) { continue }
            $knownIdentity = $false
            # extraProfiles is List[object]. @() on that list throws.
            foreach ($existingIdentity in $extraProfiles) {
                if (Test-ChromaIdentitySame $existingIdentity $identity) { $knownIdentity = $true }
            }
            if (-not $knownIdentity) { $extraProfiles.Add($identity) }
        }
    }
    # A recorded settings file that is still on disk, but not in this session's
    # discovery, keeps its record and its saved tabs. It is not "no longer there".
    # The helper returns one array. @() would wrap that array instead of
    # listing the file records, so a single preserved file would not match.
    $preservedSettings = Get-ChromaPreservedSettingsFiles -State $state -DiscoveredPaths $settingsPaths
    if ($null -eq $preservedSettings) { $preservedSettings = @() }
    if ($state) {
        foreach ($identity in @(Get-ChromaDictValue $state 'extraProfiles')) {
            if ($null -eq $identity) { continue }
            $savedPath = Get-ChromaIdentityPath $identity
            if (-not $savedPath) { continue }
            $keepIdentity = $false
            foreach ($preserved in $preservedSettings) {
                if ($null -eq $preserved) { continue }
                if (Test-ChromaSameSettingsPath $savedPath ([string](Get-ChromaDictValue $preserved 'path'))) { $keepIdentity = $true }
            }
            if (-not $keepIdentity) { continue }
            $knownIdentity = $false
            foreach ($existingIdentity in $extraProfiles) {
                if (Test-ChromaIdentitySame $existingIdentity $identity) { $knownIdentity = $true }
            }
            if (-not $knownIdentity) { $extraProfiles.Add($identity) }
        }
    }
    $extraNote = ''
    if ($extraWrittenNames.Count -gt 0) {
        $extraVerb = 'get'
        if ($extraWrittenNames.Count -eq 1) { $extraVerb = 'gets' }
        $extraNote = (Format-ChromaEnglishList -Items @($extraWrittenNames.ToArray())) + ' ' + $extraVerb + ' the color scheme only: the 16 colors, background, foreground, and cursor. The prompt, PSReadLine, and PSStyle stay on PowerShell.'
    }
    foreach ($plan in $plans) {
        if ($plan.WindowThemeWarn -and $plan.WindowThemeReason) {
            $warnings.Add([string]$plan.WindowThemeReason)
        }
    }
    $profilePlans = @()
    $line = Get-ChromaProfileLine
    foreach ($target in @(Get-ChromaProfileTargets -CurrentOnly:$CurrentOnly)) {
        $existed = Test-Path -LiteralPath $target.Path
        $original = ''
        $bom = $false
        if ($existed) {
            $profileFile = Read-ChromaUtf8File $target.Path
            $original = $profileFile.Text
            $bom = [bool]$profileFile.Bom
        }
        elseif ($target.Edition -eq 'Desktop') {
            # New Windows PowerShell 5.1 profiles are UTF-8 with a BOM so non-ASCII text is not misread.
            $bom = $true
        }
        $updated = Set-ChromaProfileContent -Text $original -Line $line
        $profilePlans += [pscustomobject]@{
            Path         = $target.Path
            Edition      = $target.Edition
            Existed      = $existed
            OriginalText = $original
            NewText      = $updated
            Line         = $line
            Bom          = $bom
        }
    }
    $planLines = @()
    foreach ($plan in $plans) { $planLines += @($plan.Lines) }
    if ($extraNote) { $planLines += $extraNote }
    foreach ($profilePlan in $profilePlans) {
        $planLines += ("Profile line in " + $profilePlan.Path)
    }
    $stylePlan = Invoke-ChromaPsStyleApply -Document $record.Document -State $state
    foreach ($styleLine in @($stylePlan.PlanLines)) {
        if ($styleLine) { $planLines += [string]$styleLine }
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
            $payload.Add('extraProfiles', @($extraWrittenNames.ToArray()))
            $payload.Add('windowTheme', (New-ChromaWindowThemeJson $plans))
            $payload.Add('psStyle', (ConvertTo-ChromaPsStyleJson $stylePlan))
            $payload.Add('warnings', @($warnings.ToArray()))
            Write-Output (ConvertTo-ChromaResultJson $payload)
        }
        else {
            foreach ($planLine in $planLines) { Write-ChromaHostMessage -Message ("What if: " + $planLine) }
        }
        return
    }
    $backups = New-Object System.Collections.Generic.List[string]
    $files = New-Object System.Collections.Generic.List[psobject]
    foreach ($plan in $plans) {
        $file = New-Object System.Collections.Specialized.OrderedDictionary
        $file.Add('path', $plan.Path)
        $file.Add('kind', 'settings')
        $file.Add('hash', (Get-ChromaSha256Text -Text $plan.NewText -Bom $plan.Bom))
        $file.Add('bom', [bool]$plan.Bom)
        $file.Add('createdSchemesProperty', [bool]$plan.CreatedSchemesProperty)
        $file.Add('createdThemesProperty', [bool]$plan.CreatedThemesProperty)
        $file.Add('entries', @($plan.Entries))
        $files.Add($file)
    }
    foreach ($preserved in $preservedSettings) {
        if ($null -ne $preserved) { $files.Add($preserved) }
    }
    foreach ($profilePlan in $profilePlans) {
        $file = New-Object System.Collections.Specialized.OrderedDictionary
        $file.Add('path', $profilePlan.Path)
        $file.Add('kind', 'profile')
        $file.Add('hash', (Get-ChromaSha256Text -Text $profilePlan.NewText -Bom ([bool]$profilePlan.Bom)))
        $file.Add('bom', [bool]$profilePlan.Bom)
        # Record the line just written, including a migrated replacement of an older marked line.
        $file.Add('line', $profilePlan.Line)
        $file.Add('existed', [bool]$profilePlan.Existed)
        $files.Add($file)
    }
    # Keep the first pre-Chroma PSReadLine snapshot across later applies.
    $snapshot = $null
    if ($state) { $snapshot = Get-ChromaDictValue $state 'psReadLinePrevious' }
    if (-not $snapshot) { $snapshot = Get-ChromaPsReadLineSnapshot }
    $newState = New-Object System.Collections.Specialized.OrderedDictionary
    $newState.Add('version', 1)
    $newState.Add('activeSlug', $record.Slug)
    if ($previousSlug) { $newState.Add('previousSlug', [string]$previousSlug) } else { $newState.Add('previousSlug', $null) }
    $newState.Add('ownedSchemes', @($owned))
    $newState.Add('ownedWindowThemes', @($ownedWindow))
    $newState.Add('terminalVersions', (Get-ChromaCacheEntries $versionCache))
    $newState.Add('extraProfiles', @($extraProfiles.ToArray()))
    $newState.Add('files', $files.ToArray())
    if ($snapshot) { $newState.Add('psReadLinePrevious', $snapshot) } else { $newState.Add('psReadLinePrevious', $null) }
    if ($stylePlan.Previous) { $newState.Add('psStylePrevious', $stylePlan.Previous) } else { $newState.Add('psStylePrevious', $null) }
    if ($stylePlan.Applied) { $newState.Add('psStyleApplied', $stylePlan.Applied) } else { $newState.Add('psStyleApplied', $null) }
    $previousState = $null
    if (Test-Path -LiteralPath $statePath) {
        $previousState = Read-ChromaUtf8File $statePath
    }
    try {
        Write-ChromaState $newState
    }
    catch {
        $message = $_.Exception.Message
        if ($message -notmatch 'No changes were written') {
            $message = Get-ChromaFileAccessMessage -Action 'write' -Path $statePath -Exception $_.Exception
        }
        Write-ChromaFailure -Code 3 -Message $message -Json:$Json
        return
    }
    $imageCopies = New-Object System.Collections.Generic.List[psobject]
    try {
        foreach ($plan in $plans) {
            foreach ($image in @($plan.Images)) {
                if (-not (Test-Path -LiteralPath $image.Directory)) {
                    New-Item -ItemType Directory -Path $image.Directory -Force | Out-Null
                }
                $imageExisted = Test-Path -LiteralPath $image.Destination
                $imageBackup = $null
                if ($imageExisted) {
                    $imageBackup = Join-Path ([System.IO.Path]::GetTempPath()) ('chroma-img-' + [guid]::NewGuid().ToString('n'))
                    Copy-Item -LiteralPath $image.Destination -Destination $imageBackup -Force
                }
                Copy-Item -LiteralPath $image.Source -Destination $image.Destination -Force
                $imageCopies.Add([pscustomobject]@{
                        Destination = $image.Destination
                        Existed     = $imageExisted
                        Backup      = $imageBackup
                    })
            }
            $backup = Backup-ChromaFile $plan.Path
            if ($backup) { $backups.Add($backup) }
            Write-ChromaUtf8File -Path $plan.Path -Text $plan.NewText -Bom $plan.Bom
        }
        foreach ($profilePlan in $profilePlans) {
            if ($profilePlan.Existed) {
                $backup = Backup-ChromaFile $profilePlan.Path
                if ($backup) { $backups.Add($backup) }
            }
            Write-ChromaUtf8File -Path $profilePlan.Path -Text $profilePlan.NewText -Bom ([bool]$profilePlan.Bom)
        }
    }
    catch {
        foreach ($plan in $plans) {
            try {
                if ($null -ne $plan.OriginalText -and (Test-Path -LiteralPath $plan.Path)) {
                    Write-ChromaUtf8File -Path $plan.Path -Text $plan.OriginalText -Bom $plan.Bom
                }
            }
            catch { }
        }
        foreach ($profilePlan in $profilePlans) {
            try {
                if ($profilePlan.Existed) {
                    $profileBom = $false
                    if ($profilePlan.PSObject.Properties['Bom']) { $profileBom = [bool]$profilePlan.Bom }
                    Write-ChromaUtf8File -Path $profilePlan.Path -Text $profilePlan.OriginalText -Bom $profileBom
                }
                elseif (Test-Path -LiteralPath $profilePlan.Path) {
                    Remove-Item -LiteralPath $profilePlan.Path -Force
                }
            }
            catch { }
        }
        foreach ($imageCopy in @($imageCopies)) {
            try {
                if ($imageCopy.Existed -and $imageCopy.Backup -and (Test-Path -LiteralPath $imageCopy.Backup)) {
                    Copy-Item -LiteralPath $imageCopy.Backup -Destination $imageCopy.Destination -Force
                }
                elseif (-not $imageCopy.Existed -and (Test-Path -LiteralPath $imageCopy.Destination)) {
                    Remove-Item -LiteralPath $imageCopy.Destination -Force
                }
                if ($imageCopy.Backup -and (Test-Path -LiteralPath $imageCopy.Backup)) {
                    Remove-Item -LiteralPath $imageCopy.Backup -Force
                }
            }
            catch { }
        }
        try {
            if ($previousState) {
                Write-ChromaUtf8File -Path $statePath -Text $previousState.Text -Bom $previousState.Bom
            }
            elseif (Test-Path -LiteralPath $statePath) {
                Remove-Item -LiteralPath $statePath -Force
            }
        }
        catch { }
        $message = $_.Exception.Message
        if ($message -notmatch 'No changes were written') {
            $message = 'Could not write the theme because a file could not be updated. No changes were written.'
        }
        Write-ChromaFailure -Code 3 -Message $message -Json:$Json
        return
    }
    try {
        Set-ChromaSessionFromDocument -Document $record.Document -State $state
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ("The theme was written, but the current session could not be updated: " + $_.Exception.Message)
    }
    foreach ($warning in @($warnings)) {
        $hintPrefix = 'To theme it again, run: '
        if ($warning -like ($hintPrefix + '*')) {
            $command = $warning.Substring($hintPrefix.Length)
            Write-ChromaHostMessage -Warning -Literal -Message ('To theme it again, run:' + "`n" + '  ' + $command)
            continue
        }
        Write-ChromaHostMessage -Warning -Message $warning
    }
    $checkoutTip = Get-ChromaCheckoutTip
    $clearTip = Get-ChromaClearTip -PreviousSlug ([string]$previousSlug) -NextTone ([string]$record.Tone)
    # The tip lookup can skip a broken library theme. The success code is set
    # after that lookup so a skipped file cannot replace it.
    $global:LASTEXITCODE = 0
    if ($checkoutTip) { Write-ChromaHostMessage -HostOnly -Message $checkoutTip }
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
        $payload.Add('extraProfiles', @($extraWrittenNames.ToArray()))
        $payload.Add('backups', @($backups.ToArray()))
        $payload.Add('windowTheme', (New-ChromaWindowThemeJson $plans))
        $payload.Add('psStyle', (ConvertTo-ChromaPsStyleJson $stylePlan))
        $payload.Add('warnings', @($warnings.ToArray()))
        if ($checkoutTip) { $payload.Add('tip', $checkoutTip) }
        if ($clearTip) { $payload.Add('clearTip', $clearTip) }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-ChromaHostMessage -Message ("Applied " + $record.Slug + " (" + $record.Scheme + ")")
    if ($extraNote) { Write-ChromaHostMessage -Message $extraNote }
    $wroteWindowTheme = $false
    foreach ($plan in $plans) {
        if ($plan.WindowThemeWritten) { $wroteWindowTheme = $true }
    }
    if ($wroteWindowTheme) { Write-ChromaHostMessage -Message $script:ChromaWindowThemeScope }
    foreach ($plan in $plans) {
        if (-not $plan.WindowThemeWritten -and $plan.WindowThemeReason -and -not $plan.WindowThemeWarn) {
            Write-ChromaHostMessage -Message $plan.WindowThemeReason
        }
    }
    if ($clearTip) { Write-ChromaHostMessage -Message $clearTip }
}

function Update-ChromaRecordedFileHash {
    param($State, [string]$Path, [AllowEmptyString()][string]$Text, [bool]$Bom)
    if (-not $State -or -not $Path) { return }
    $hash = Get-ChromaSha256Text -Text $Text -Bom $Bom
    $updated = $false
    foreach ($file in @(Get-ChromaDictValue $State 'files')) {
        if ($null -eq $file) { continue }
        $filePath = [string](Get-ChromaDictValue $file 'path')
        # Windows paths compare case-insensitively. Other platforms keep the
        # recorded casing, so a case-only change still refreshes the hash there.
        if ($env:OS -eq 'Windows_NT') {
            if ($filePath -ne $Path) { continue }
        }
        elseif ($filePath -cne $Path) { continue }
        if ($file -is [System.Collections.IDictionary]) {
            $file['hash'] = $hash
            $updated = $true
        }
    }
    if ($updated) { Write-ChromaState $State }
}

function Restore-ChromaTheme {
    <#
    .SYNOPSIS
        Reverts the keys Chroma wrote, keeping later user edits that changed those keys.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [switch]$Json,
        [switch]$SuppressModuleWarning,
        [string]$GoneSettingsAction = 'undo'
    )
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
    $styleUndoPlan = Restore-ChromaPsStyle -State $state
    foreach ($styleLine in @($styleUndoPlan.PlanLines)) {
        if ($styleLine) { $planLines += [string]$styleLine }
    }
    foreach ($folderFile in @($files)) {
        if ($null -eq $folderFile) { continue }
        $folderPath = [string](Get-ChromaDictValue $folderFile 'path')
        if ($folderPath -and (Test-Path -LiteralPath $folderPath -PathType Container)) {
            Write-ChromaFailure -Code 3 -Message ("Can't read '" + $folderPath + "' because it's a folder, not a file.") -Json:$Json
            return
        }
    }
    if (-not $PSCmdlet.ShouldProcess('Chroma theme', 'Undo')) {
        $global:LASTEXITCODE = 0
        if ($Json) {
            $payload = New-Object System.Collections.Specialized.OrderedDictionary
            $payload.Add('ok', $true)
            $payload.Add('code', 0)
            $payload.Add('whatIf', $true)
            $payload.Add('plan', @($planLines))
            $payload.Add('psStyle', (ConvertTo-ChromaPsStyleUndoJson $styleUndoPlan))
            Write-Output (ConvertTo-ChromaResultJson $payload)
        }
        else {
            foreach ($planLine in $planLines) { Write-ChromaHostMessage -Message ("What if: " + $planLine) }
        }
        return
    }
    foreach ($file in @($files)) {
        if ($null -eq $file) { continue }
        $probePath = [string](Get-ChromaDictValue $file 'path')
        $probeKind = [string](Get-ChromaDictValue $file 'kind')
        if (-not $probePath -or -not (Test-Path -LiteralPath $probePath)) { continue }
        $probe = $null
        try { $probe = Read-ChromaUtf8File $probePath }
        catch {
            $detail = ''
            if ($_.Exception -and $_.Exception.Message) { $detail = [string]$_.Exception.Message }
            if ($detail -match 'folder, not a file') {
                Write-ChromaFailure -Code 3 -Message $detail -Json:$Json
                return
            }
            $why = 'it could not be read'
            if ($detail -match 'access was denied') { $why = 'access was denied' }
            elseif ($detail -match 'UTF-16') { $why = 'it is UTF-16 and cannot be edited safely' }
            Write-ChromaFailure -Code 3 -Message ("Could not restore '" + $probePath + "' because " + $why + ". The installed module was left in place.") -Json:$Json
            return
        }
        if ($probeKind -ne 'settings') { continue }
        try { $null = Read-ChromaJsonCDocument $probe.Text }
        catch {
            Write-ChromaHostMessage -Warning -Message 'Left settings.json could not be parsed unchanged'
            Write-ChromaFailure -Code 3 -Message ("Could not restore '" + $probePath + "' because it could not be parsed. The installed module was left in place.") -Json:$Json
            return
        }
    }
    $warnings = New-Object System.Collections.Generic.List[string]
    $goneSettings = Get-ChromaGoneSettingsTabs -State $state -Action $GoneSettingsAction
    foreach ($goneWarning in @($goneSettings.Warnings)) {
        if ($goneWarning) { $warnings.Add([string]$goneWarning) }
    }
    $moduleWarning = ''
    if (-not $SuppressModuleWarning) { $moduleWarning = Get-ChromaUndoModuleWarning }
    if ($moduleWarning) { Write-ChromaHostMessage -Warning -Message $moduleWarning }
    $parseFailed = $false
    $parseWarned = $false
    $unparsedPath = ''
    $conflicts = New-Object System.Collections.Generic.List[string]
    $reverted = New-Object System.Collections.Generic.List[string]
    $hashMismatch = $false
    $owned = @(Get-ChromaDictValue $state 'ownedSchemes')
    $ownedWindow = @()
    $rawWindow = Get-ChromaDictValue $state 'ownedWindowThemes'
    if ($rawWindow) { $ownedWindow = @($rawWindow) }
    $versionCache = @()
    $rawCache = Get-ChromaDictValue $state 'terminalVersions'
    if ($rawCache) { $versionCache = Get-ChromaCacheEntries $rawCache }
    foreach ($file in @($files)) {
        if ($null -eq $file) { continue }
        $path = [string](Get-ChromaDictValue $file 'path')
        $kind = [string](Get-ChromaDictValue $file 'kind')
        $leaveGoneFile = $false
        if ($kind -eq 'settings') {
            foreach ($gonePath in @($goneSettings.Paths)) {
                if (Test-ChromaSameSettingsPath $gonePath $path) { $leaveGoneFile = $true }
            }
        }
        if ($leaveGoneFile) { continue }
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
                $existedBefore = Get-ChromaDictValue $file 'existed'
                if ($null -ne $existedBefore -and -not [bool]$existedBefore -and [string]::IsNullOrWhiteSpace($removed.Text)) {
                    Remove-Item -LiteralPath $path -Force
                }
                else {
                    Write-ChromaUtf8File -Path $path -Text $removed.Text -Bom $current.Bom
                }
                $reverted.Add($path)
                if (Test-Path -LiteralPath $path) {
                    $writtenFile = Read-ChromaUtf8File $path
                    Update-ChromaRecordedFileHash -State $state -Path $path -Text $writtenFile.Text -Bom $writtenFile.Bom
                }
            }
            continue
        }
        $text = $current.Text
        $changed = $false
        $removedScheme = $false
        $removedWindowTheme = $false
        $undo = Invoke-ChromaSettingsEntryUndo -Text $text -Entries @(Get-ChromaDictValue $file 'entries')
        $text = [string]$undo.Text
        foreach ($result in @($undo.Results)) {
            if ($null -eq $result) { continue }
            if ($result.Status -eq 'conflict') {
                if ([string]$result.Detail -eq 'settings.json could not be parsed') {
                    $parseFailed = $true
                    if (-not $unparsedPath) { $unparsedPath = $path }
                    if (-not $parseWarned) {
                        $parseWarned = $true
                        $warnings.Add('Left settings.json could not be parsed unchanged')
                    }
                }
                else {
                    $conflicts.Add([string]$result.Detail)
                    if ([string]$result.Detail -eq 'colorScheme' -and [string]$result.ProfileName) {
                        $warnings.Add((Get-ChromaHandEditedTabMessage -Label ([string]$result.ProfileName) -SettingsPath $path))
                    }
                    else {
                        $warnings.Add("Left '$($result.Detail)' unchanged because it no longer matches the value Chroma wrote.")
                    }
                }
            }
            elseif ($result.Status -eq 'reverted') {
                $changed = $true
                $reverted.Add([string]$result.Detail)
                if ($result.RemovedScheme) {
                    $removedScheme = $true
                    $owned = @(Remove-ChromaOwnedScheme -OwnedList $owned -SettingsPath $path -SchemeName ([string]$result.Detail))
                }
                if ($result.RemovedWindowTheme) {
                    $removedWindowTheme = $true
                    $ownedWindow = @(Remove-ChromaOwnedWindowTheme -OwnedList $ownedWindow -SettingsPath $path -ThemeName ([string]$result.Detail))
                }
            }
        }
        $created = Get-ChromaDictValue $file 'createdSchemesProperty'
        if ($created -and $removedScheme) {
            $stripped = Remove-ChromaEmptySchemesProperty $text
            if ($stripped -cne $text) { $text = $stripped; $changed = $true }
        }
        $createdThemes = Get-ChromaDictValue $file 'createdThemesProperty'
        if ($createdThemes -and $removedWindowTheme) {
            $strippedThemes = Remove-ChromaEmptyJsonArrayProperty -Text $text -Name 'themes'
            if ($strippedThemes -cne $text) { $text = $strippedThemes; $changed = $true }
        }
        if ($changed) {
            $null = Backup-ChromaFile $path
            Write-ChromaUtf8File -Path $path -Text $text -Bom $current.Bom
            $writtenFile = Read-ChromaUtf8File $path
            Update-ChromaRecordedFileHash -State $state -Path $path -Text $writtenFile.Text -Bom $writtenFile.Bom
        }
    }
    if ($parseFailed) {
        foreach ($warning in @($warnings)) { Write-ChromaHostMessage -Warning -Message $warning }
        if (-not $unparsedPath) { $unparsedPath = 'settings.json' }
        Write-ChromaFailure -Code 3 -Message ("Could not restore '" + $unparsedPath + "' because it could not be parsed. The installed module was left in place.") -Json:$Json
        return
    }
    $newState = New-Object System.Collections.Specialized.OrderedDictionary
    $newState.Add('version', 1)
    $newState.Add('activeSlug', $null)
    $newState.Add('previousSlug', $null)
    $newState.Add('ownedSchemes', @($owned))
    $newState.Add('ownedWindowThemes', @($ownedWindow))
    $newState.Add('terminalVersions', (Get-ChromaCacheEntries $versionCache))
    $newState.Add('files', @())
    $newState.Add('psReadLinePrevious', $null)
    $newState.Add('psStylePrevious', $null)
    $newState.Add('psStyleApplied', $null)
    Write-ChromaState $newState
    Restore-ChromaPsReadLineColors (Get-ChromaDictValue $state 'psReadLinePrevious')
    Reset-ChromaPrompt
    try {
        $styleUndoPlan = Restore-ChromaPsStyle -State $state -Apply
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not restore PSStyle formatting colors: ' + $_.Exception.Message)
    }
    foreach ($warning in @($warnings)) { Write-ChromaHostMessage -Warning -Message $warning }
    $global:LASTEXITCODE = 0
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', $false)
        $payload.Add('hashMismatch', [bool]$hashMismatch)
        $payload.Add('reverted', @($reverted.ToArray()))
        $payload.Add('conflicts', @($conflicts.ToArray()))
        $undoWarnings = @()
        if ($moduleWarning) { $undoWarnings += $moduleWarning }
        $undoWarnings += @($warnings.ToArray())
        $payload.Add('warnings', @($undoWarnings))
        $payload.Add('psStyle', (ConvertTo-ChromaPsStyleUndoJson $styleUndoPlan))
        if (Test-ChromaModuleOnPath) {
            $payload.Add('notice', 'The theme is removed and chroma is still available in new tabs.')
        }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    if ($conflicts.Count -eq 0) { Write-ChromaHostMessage -Message 'Restored the previous Chroma settings.' }
    else { Write-ChromaHostMessage -Message 'Restored unchanged Chroma settings and left edited keys in place.' }
    if (Test-ChromaModuleOnPath) {
        Write-ChromaHostMessage -Message 'The theme is removed and chroma is still available in new tabs.'
    }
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
        Loads the active theme's prompt, PSReadLine colors, and PSStyle formatting colors.
    #>
    [CmdletBinding()]
    param()
    $state = $null
    if (Test-Path -LiteralPath (Get-ChromaStatePath)) {
        try { $state = Read-ChromaState }
        catch {
            Write-ChromaHostMessage -Warning -Message $_.Exception.Message
            return
        }
    }
    $slug = $null
    if ($state) { $slug = Get-ChromaDictValue $state 'activeSlug' }
    if (-not $slug) { return }
    $record = Resolve-ChromaThemeRecord -Slug ([string]$slug)
    if (-not $record) {
        Write-ChromaHostMessage -Warning -Message "Chroma theme '$slug' is not available."
        return
    }
    Set-ChromaPromptFromDocument $record.Document
    # Profile startup in pwsh -Command or a script must not warn about PSReadLine.
    Update-ChromaSessionColors $record.Document
    try {
        $stylePlan = Invoke-ChromaPsStyleApply -Document $record.Document -State $state -Apply
        Save-ChromaPsStyleOwnership -State $state -Plan $stylePlan
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not apply PSStyle formatting colors: ' + $_.Exception.Message)
    }
}

function Get-ChromaEditDistance {
    param([AllowNull()][string]$Left, [AllowNull()][string]$Right)
    if ($null -eq $Left) { $Left = '' }
    if ($null -eq $Right) { $Right = '' }
    $Left = $Left.ToLowerInvariant()
    $Right = $Right.ToLowerInvariant()
    $a = $Left.Length
    $b = $Right.Length
    if ($a -eq 0) { return $b }
    if ($b -eq 0) { return $a }
    $prev = New-Object int[] ($b + 1)
    $curr = New-Object int[] ($b + 1)
    for ($j = 0; $j -le $b; $j++) { $prev[$j] = $j }
    for ($i = 1; $i -le $a; $i++) {
        $curr[0] = $i
        for ($j = 1; $j -le $b; $j++) {
            $cost = 1
            if ($Left[$i - 1] -eq $Right[$j - 1]) { $cost = 0 }
            $del = $prev[$j] + 1
            $ins = $curr[$j - 1] + 1
            $sub = $prev[$j - 1] + $cost
            $best = $del
            if ($ins -lt $best) { $best = $ins }
            if ($sub -lt $best) { $best = $sub }
            $curr[$j] = $best
        }
        $swap = $prev
        $prev = $curr
        $curr = $swap
    }
    return [int]$prev[$b]
}

function Get-ChromaUnknownCommandMessage {
    param([AllowNull()][string]$Command)
    $shown = [string]$Command
    $base = "Unknown command '$shown'. Use list, preview, apply, import, install, uninstall, undo, or validate."
    $bestDistance = [int]::MaxValue
    $bestKind = ''
    $bestName = ''
    foreach ($candidate in @('list', 'preview', 'apply', 'import', 'install', 'uninstall', 'undo', 'validate')) {
        $distance = Get-ChromaEditDistance -Left $shown -Right $candidate
        if ($distance -lt $bestDistance) {
            $bestDistance = $distance
            $bestKind = 'command'
            $bestName = $candidate
        }
    }
    foreach ($record in @(Get-ChromaThemeRecords -Quiet)) {
        $distance = Get-ChromaEditDistance -Left $shown -Right ([string]$record.Slug)
        if ($distance -lt $bestDistance) {
            $bestDistance = $distance
            $bestKind = 'theme'
            $bestName = [string]$record.Slug
        }
    }
    # One or two edits is a close match. Anything farther stays silent, so a
    # word like xyzzy never becomes "Did you mean chroma apply?".
    if (-not $bestName -or $bestDistance -eq 0 -or $bestDistance -gt 2) {
        return ("chroma: Unknown command '" + $shown + "'. Run chroma help to see commands.")
    }
    if ($bestKind -eq 'theme') {
        return ('chroma: ' + $base + ' Did you mean chroma apply ' + $bestName + '?')
    }
    return ('chroma: ' + $base + ' Did you mean chroma ' + $bestName + '?')
}

function chroma {
    <#
    .SYNOPSIS
        Dispatches Chroma commands: list, preview, apply, import, install, uninstall, undo, validate.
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
        [switch]$CurrentOnly,
        [switch]$NoWindowTheme,
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Profiles,
        [switch]$AllProfiles,
        [switch]$Uninstall,
        [switch]$RemoveThemes
    )
    $name = ''
    if ($Command) { $name = $Command.ToLowerInvariant() }
    $cliAction = Get-ChromaEffectiveErrorAction -Cmdlet $PSCmdlet -LocalAction ([string]$ErrorActionPreference)
    if (-not $name -or $name -eq 'help') {
        $help = @(
            'Usage: chroma <command> [argument] [-Json] [-Force] [-CurrentOnly] [-NoWindowTheme] [-Profiles <name>] [-AllProfiles] [-WhatIf]',
            '  list                     List themes, dark then light, with a 16-color swatch',
            '  preview <slug>           Render a sample session and a 16-color swatch',
            '  apply <slug>             Apply a theme (-CurrentOnly for this edition, -NoWindowTheme to skip the tab row)',
            '  <slug>                   Apply that theme. chroma linen is chroma apply linen. -Profiles and -AllProfiles pass through',
            '  import <file>            Validate and install a theme (-Force to replace)',
            '  install                  Copy Chroma into the user module folders',
            '  uninstall                Undo the theme and remove the installed module (-RemoveThemes also deletes imported themes)',
            '  undo                     Revert keys Chroma wrote, including color schemes on other profiles. Chroma stays installed',
            '  validate <file>          Check a theme file',
            'Other Windows Terminal profiles get the color scheme only: the 16 colors, background, foreground, and cursor. The prompt, PSReadLine, and PSStyle stay on PowerShell. Git Bash in its own mintty window, outside Windows Terminal, is not supported yet. chroma undo is the only way back to PowerShell-only.',
            'Exit codes: 0 success, 1 unknown slug, 2 unknown command or usage error or invalid theme, 3 file could not be read or written.'
        )
        if (-not $name) {
            $global:LASTEXITCODE = 2
            if ($Json) {
                Write-ChromaFailure -Code 2 -Message 'Missing command. Use list, preview, apply, import, install, uninstall, undo, or validate.' -Json
                return
            }
            $help | ForEach-Object { Write-Output $_ }
            Write-ChromaCliError -Message 'Missing command. Use list, preview, apply, import, install, uninstall, undo, or validate.' -Cmdlet $PSCmdlet -Action $cliAction
            return
        }
        $global:LASTEXITCODE = 0
        $help | ForEach-Object { Write-Output $_ }
        return
    }
    $errorVariableName = ''
    if ($PSBoundParameters.ContainsKey('ErrorVariable')) {
        $errorVariableName = ([string]$PSBoundParameters['ErrorVariable']).TrimStart('+')
    }
    $savedErrorCount = $global:Error.Count
    $savedErrorVariableCount = 0
    if ($errorVariableName) {
        $savedVariable = $PSCmdlet.SessionState.PSVariable.Get($errorVariableName)
        if ($savedVariable -and $null -ne $savedVariable.Value) {
            $savedErrorVariableCount = @($savedVariable.Value).Count
        }
    }
    # Hash the theme catalog once for this command. Help returns above and
    # never reaches a lookup. undo, install, and validate hash only when a
    # lookup actually runs.
    $script:ChromaCatalogStamp++
    $script:ChromaCatalogDepth++
    try {
        try {
        $known = @{
            list      = $true
            preview   = $true
            apply     = $true
            import    = $true
            install   = $true
            uninstall = $true
            undo      = $true
            validate  = $true
        }
        if (-not $known.ContainsKey($name)) {
            $theme = Resolve-ChromaThemeRecord -Slug $name
            if ($theme) {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                $Target = [string]$theme.Slug
                $name = 'apply'
            }
            else {
                $unreadableMessage = Get-ChromaUnreadableThemeFailure -Slug $name
                if ($unreadableMessage) { Stop-Chroma 3 $unreadableMessage }
            }
        }
        $profilesBound = $PSBoundParameters.ContainsKey('Profiles')
        if ($name -ne 'apply') {
            if ($profilesBound -or $AllProfiles) {
                $flag = '-Profiles'
                if ($AllProfiles -and -not $profilesBound) { $flag = '-AllProfiles' }
                Stop-Chroma 2 ($flag + ' is only valid with apply.')
            }
        }
        elseif ($profilesBound -and $AllProfiles) {
            Stop-Chroma 2 'Pass -Profiles or -AllProfiles, not both.'
        }
        switch ($name) {
            'list' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                if ($Json) {
                    Get-ChromaTheme -Json
                    break
                }
                $savedPlain = $script:ChromaForcePlain
                if (Test-ChromaHostPlain -Cmdlet $PSCmdlet) { $script:ChromaForcePlain = $true }
                try { Write-ChromaThemeListing }
                finally { $script:ChromaForcePlain = $savedPlain }
            }
            'preview' {
                if (-not $Target) { Stop-Chroma 2 'preview requires a theme slug.' }
                $savedPlain = $script:ChromaForcePlain
                if (Test-ChromaHostPlain -Cmdlet $PSCmdlet) { $script:ChromaForcePlain = $true }
                try { Show-ChromaTheme -Slug $Target -Json:$Json }
                finally { $script:ChromaForcePlain = $savedPlain }
            }
            'apply' {
                if (-not $Target) { Stop-Chroma 2 'apply requires a theme slug.' }
                $applyParams = @{
                    Slug           = $Target
                    CurrentOnly    = [bool]$CurrentOnly
                    Force          = [bool]$Force
                    NoWindowTheme  = [bool]$NoWindowTheme
                    Json           = [bool]$Json
                }
                if ($AllProfiles) { $applyParams['AllProfiles'] = $true }
                if ($PSBoundParameters.ContainsKey('Profiles')) { $applyParams['Profiles'] = @($Profiles) }
                Set-ChromaTheme @applyParams
            }
            'import' {
                if (-not $Target) { Stop-Chroma 2 'import requires a theme file.' }
                Import-ChromaTheme -Path $Target -Force:$Force -Json:$Json
            }
            'install' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                if ($Uninstall) {
                    Write-ChromaHostMessage -Warning -Message 'chroma install -Uninstall is deprecated. Use chroma uninstall.'
                    Uninstall-ChromaModule -Json:$Json -RemoveThemes:$RemoveThemes
                    break
                }
                Install-ChromaModule -Json:$Json
            }
            'uninstall' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                Uninstall-ChromaModule -Json:$Json -RemoveThemes:$RemoveThemes
            }
            'undo' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                Restore-ChromaTheme -Json:$Json
            }
            'validate' {
                if (-not $Target) { Stop-Chroma 2 'validate requires a theme file.' }
                Test-ChromaTheme -Path $Target -Json:$Json
            }
            default { Stop-Chroma 2 (Get-ChromaUnknownCommandMessage -Command $Command) }
        }
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        $message = $_.Exception.Message
        $global:LASTEXITCODE = $code
        Clear-ChromaCaughtErrorSpill -Cmdlet $PSCmdlet -ErrorCount $savedErrorCount -VariableName $errorVariableName -VariableCount $savedErrorVariableCount
        if ($Json) {
            Write-ChromaFailure -Code $code -Message $message -Errors $details -Json
            return
        }
        Write-ChromaCliError -Message $message -Cmdlet $PSCmdlet -Action $cliAction
        }
    }
    finally {
        if ($script:ChromaCatalogDepth -gt 0) { $script:ChromaCatalogDepth-- }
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
