function ConvertTo-ChromaResultJson {
    param($Value)
    $json = ConvertTo-ChromaJsonText -Value $Value -Pretty
    if (-not $json.EndsWith("`n")) { $json += "`n" }
    return $json
}

function Write-ChromaFailure {
    param([int]$Code, [string]$Message, [object[]]$Errors, [switch]$Json, [switch]$Valid, [string[]]$Warnings, $Exception)
    $global:LASTEXITCODE = $Code
    $script:ChromaKeepExitCode = $true
    if ($Json) {
        # Same rule as Write-ChromaCliError: one chroma: prefix, and only when
        # the message does not already start with it.
        $text = [string]$Message
        if ($text -notlike 'chroma:*') { $text = 'chroma: ' + $text }
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $false)
        $payload.Add('code', $Code)
        $payload.Add('error', $text)
        if ($Warnings) {
            $warnItems = New-Object System.Collections.Generic.List[string]
            foreach ($warning in @($Warnings)) {
                if ($warning) { $warnItems.Add([string]$warning) }
            }
            if ($warnItems.Count -gt 0) { $payload.Add('warnings', @($warnItems.ToArray())) }
        }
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
    Stop-Chroma -Code $Code -Message $Message -Errors $Errors -Exception $Exception
}

function Get-ChromaTheme {
    <#
    .SYNOPSIS
        Lists Chroma themes bundled with the module, shipped as examples, and installed in the theme library.
    #>
    [CmdletBinding()]
    param([switch]$Json)
    $script:ChromaKeepExitCode = $false
    $global:LASTEXITCODE = 0
    Enter-ChromaErrorCall -Cmdlet $PSCmdlet
    try {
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
            $row.Add('scheme', $record.Scheme)
            $row.Add('colors', $record.Colors)
            $themes.Add($row)
        }
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('themes', $themes.ToArray())
        $skipWarnings = New-Object System.Collections.Generic.List[string]
        foreach ($skippedTheme in $script:ChromaUnreadableThemeFiles) {
            if ($null -eq $skippedTheme) { continue }
            $skipLine = ''
            $lineProp = $skippedTheme.PSObject.Properties['Line']
            if ($lineProp) { $skipLine = [string]$lineProp.Value }
            if (-not $skipLine) {
                $skipLine = "Skipped theme file " + [string]$skippedTheme.Path + ": " + [string]$skippedTheme.Detail
            }
            $skipWarnings.Add($skipLine)
        }
        if ($themes.Count -eq 0) {
            $skipWarnings.Add((Get-ChromaEmptyThemeListMessage))
        }
        if ($skipWarnings.Count -gt 0) {
            $payload.Add('warnings', @($skipWarnings.ToArray()))
        }
        $global:LASTEXITCODE = 0
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    $global:LASTEXITCODE = 0
    return $records
    }
    finally {
        Exit-ChromaErrorCall
    }
}

# Sentences for chroma current.
$script:ChromaCurrentNoTheme = 'No palette is active. Run chroma to pick one.'
$script:ChromaDesktopPromptHint = "Windows PowerShell 5.1 tabs need chroma install to load PowerShell output colors."
$script:ChromaCurrentNotFoundSuffix = ' (its theme file is no longer installed)'
$script:ChromaCurrentUnreadableSuffix = " (its theme file couldn't be read)"
$script:ChromaCurrentInvalidSuffix = " (its theme file isn't a valid theme)"

function Get-ChromaCurrentStateMessage {
    param([Parameter(Mandatory = $true)][string]$Path)
    return ("Can't read Chroma's saved state in '" + $Path + "', so the current theme is unknown.")
}

function Format-ChromaCurrentText {
    param(
        [AllowEmptyString()][string]$Slug,
        [AllowEmptyString()][string]$Name,
        [AllowEmptyString()][string]$Tone,
        [switch]$Missing,
        [string]$Broken
    )
    if (-not $Slug) { return $script:ChromaCurrentNoTheme }
    if ($Broken -eq 'invalid') { return ($Slug + $script:ChromaCurrentInvalidSuffix) }
    if ($Broken -eq 'read') { return ($Slug + $script:ChromaCurrentUnreadableSuffix) }
    if ($Missing) { return ($Slug + $script:ChromaCurrentNotFoundSuffix) }
    return ("Active palette: $Name ($Tone)`nChange palette: chroma | Restore pre-Chroma colors: chroma undo")
}

function Get-ChromaCurrentTheme {
    <#
    .SYNOPSIS
        Shows the theme Chroma last applied, from the saved active slug.
    #>
    [CmdletBinding()]
    param([switch]$Json)
    $script:ChromaKeepExitCode = $false
    $global:LASTEXITCODE = 0
    # A missing state file is no theme. A theme file that cannot be read, or
    # that is not a valid theme, names that fact and leaves the raw detail for
    # -Verbose. The name and tone stay empty.
    $state = $null
    try {
        $state = Read-ChromaState
    }
    catch {
        Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
        Stop-Chroma 3 (Get-ChromaCurrentStateMessage -Path (Get-ChromaStatePath)) -Exception $_.Exception
    }
    $slug = ''
    if ($state -and ($state -is [System.Collections.IDictionary]) -and $state.Contains('activeSlug')) {
        $rawSlug = $state['activeSlug']
        # JSON null, and a missing key, mean no theme. An empty string is not
        # a slug, and neither is a number or any other non-string.
        if ($null -eq $rawSlug) {
            $slug = ''
        }
        elseif ($rawSlug -isnot [string]) {
            Stop-Chroma 3 (Get-ChromaCurrentStateMessage -Path (Get-ChromaStatePath))
        }
        elseif (-not ([string]$rawSlug).Trim()) {
            Stop-Chroma 3 (Get-ChromaCurrentStateMessage -Path (Get-ChromaStatePath))
        }
        else {
            $slug = [string]$rawSlug
        }
    }
    $name = $null
    $tone = $null
    $missing = $false
    $broken = ''
    $brokenWarning = ''
    $brokenDetail = ''
    if ($slug) {
        # A slug that is not a theme id is unreadable state. Do not print it
        # and do not build a path from it.
        if ($slug -notmatch $script:ChromaSlugRegex) {
            Stop-Chroma 3 (Get-ChromaCurrentStateMessage -Path (Get-ChromaStatePath))
        }
        $found = Find-ChromaCurrentThemeName -Slug $slug
        if ($null -eq $found) { $missing = $true }
        elseif ($found.Unreadable) {
            $kind = [string]$found.Kind
            if ($kind -eq 'invalid') { $broken = 'invalid' }
            else { $broken = 'read' }
            $brokenWarning = Get-ChromaSkippedThemeLine -Path ([string]$found.Path) -Kind $kind -Detail ([string]$found.Message) -FailedPath ([string]$found.FailedPath)
            $brokenDetail = [string]$found.Detail
        }
        else {
            $name = [string]$found.Name
            $tone = [string]$found.Tone
        }
    }
    $global:LASTEXITCODE = 0
    $line = Format-ChromaCurrentText -Slug $slug -Name ([string]$name) -Tone ([string]$tone) -Missing:$missing -Broken $broken
    if ($brokenDetail) { Write-ChromaSkippedThemeDetail $brokenDetail }
    $versionNote = Get-ChromaEditionVersionMismatchMessage
    if ($versionNote) { Write-ChromaSkippedThemeDetail $versionNote }
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        if ($slug) { $payload.Add('slug', $slug) }
        else { $payload.Add('slug', $null) }
        if ($slug -and -not $missing -and -not $broken) {
            $payload.Add('name', $name)
            $payload.Add('tone', $tone)
        }
        else {
            $payload.Add('name', $null)
            $payload.Add('tone', $null)
        }
        $warningList = New-Object System.Collections.Generic.List[string]
        if ($missing) { $warningList.Add($line) }
        elseif ($broken) { $warningList.Add($brokenWarning) }
        if ($versionNote) { $warningList.Add($versionNote) }
        if ($warningList.Count -gt 0) { $payload.Add('warnings', @($warningList.ToArray())) }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-Output $line
}

function Show-ChromaTheme {
    <#
    .SYNOPSIS
        Previews palette colors and sample PowerShell output without applying them.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Slug,
        [switch]$Json
    )
    $record = Resolve-ChromaThemeRecord -Slug $Slug
    if (-not $record) {
        $unreadableTheme = Get-ChromaUnreadableThemeFailure -Slug $Slug
        if ($unreadableTheme) {
            Write-ChromaFailure -Code 3 -Message ([string]$unreadableTheme.Message) -Json:$Json -Exception $unreadableTheme.Exception
            return
        }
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
    $errorText = Get-ChromaSampleErrorText
    if ($Json) {
        $errorObj = New-Object System.Collections.Specialized.OrderedDictionary
        $errorObj.Add('text', $errorText)
        $errorObj.Add('color', $errorHex)
        $samples = New-Object System.Collections.Specialized.OrderedDictionary
        $samples.Add('foreground', $foreground)
        $samples.Add('background', $background)
        $samples.Add('success', $green)
        $samples.Add('warning', [string](Get-ChromaDictValue $colors 'yellow'))
        $samples.Add('error', $errorObj)
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('slug', $record.Slug)
        $payload.Add('name', $record.Name)
        $payload.Add('tone', $record.Tone)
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

function Move-ChromaImportDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    # Rename-Item -LiteralPath still treats '[' in the parent path as a
    # wildcard on Windows PowerShell 5.1. Directory.Move does not.
    [System.IO.Directory]::Move($Path, $Destination)
}

function Remove-ChromaImportDirectory {
    param([Parameter(Mandatory = $true)][string]$Path)
    # Directory.Delete(path, true) on .NET Framework follows a directory
    # junction and deletes the target. A cloud-files tag (the allowlist in
    # Test-ChromaCloudReparseTag) is a OneDrive folder that holds real files,
    # so it is emptied like a normal directory. Any other reparse point,
    # including a tag that could not be read, is removed as a link.
    $attrs = [System.IO.File]::GetAttributes($Path)
    $isDir = ($attrs -band [System.IO.FileAttributes]::Directory) -ne 0
    $reparse = ($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    if (-not $isDir) {
        # Copy-Item keeps the source ReadOnly bit. Clearing it on a reparse
        # point can change the target, so only a normal file is cleared.
        if (-not $reparse -and (($attrs -band [System.IO.FileAttributes]::ReadOnly) -ne 0)) {
            $cleared = $attrs -band (-bnot [System.IO.FileAttributes]::ReadOnly)
            [System.IO.File]::SetAttributes($Path, $cleared)
        }
        [System.IO.File]::Delete($Path)
        return
    }
    $unlink = $false
    if ($reparse) {
        $tag = Get-ChromaReparseTag -Path $Path
        $cloud = $false
        if ($null -ne $tag) { $cloud = [bool](Test-ChromaCloudReparseTag $tag) }
        if (-not $cloud) { $unlink = $true }
    }
    if (-not $unlink) {
        foreach ($child in @([System.IO.Directory]::GetFileSystemEntries($Path))) {
            Remove-ChromaImportDirectory -Path $child
        }
    }
    [System.IO.Directory]::Delete($Path, $false)
}

function Test-ChromaPathOccupied {
    param([Parameter(Mandatory = $true)][string]$Path)
    # Get-Item -LiteralPath and Test-Path -LiteralPath on Windows PowerShell
    # 5.1 still treat [ ] in a parent directory as wildcards, and Get-Item can
    # return nothing without throwing. GetAttributes does not glob. A missing
    # path throws FileNotFound or DirectoryNotFound and is clear. Success, a
    # dangling link, and any other exception count as occupied.
    try {
        $null = [System.IO.File]::GetAttributes($Path)
        return $true
    }
    catch [System.IO.FileNotFoundException] { return $false }
    catch [System.IO.DirectoryNotFoundException] { return $false }
    catch { return $true }
}

function Assert-ChromaImportStageClear {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Slug
    )
    if (Test-ChromaPathOccupied $Path) {
        $message = "Couldn't import '" + $Slug + "' because '" + $Path + "' already exists. No changes were written."
        $occupiedEx = New-Object System.ArgumentException $message, 'path'
        Stop-Chroma 3 $message -Exception $occupiedEx
    }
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
    $stateLock = $null
    try {
    $stateLock = Enter-ChromaStateLock
    try {
        $full = Resolve-ChromaThemeInputPath $Path
        $doc = Read-ChromaThemeDocument -Path $full -RequireAsset
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        Write-ChromaFailure -Code $code -Message $_.Exception.Message -Errors $details -Json:$Json -Valid:($code -eq 2) -Exception $_.Exception
        return
    }
    $slug = [string](Get-ChromaDictValue (Get-ChromaDictValue $doc 'metadata') 'slug')
    # Directory.CreateDirectory resolves a relative path against the process
    # directory. Turn a PowerShell-relative library path into a full provider
    # path first, then normalize it. An absolute path is left as that path.
    $library = Get-ChromaLibraryPath
    if (-not [System.IO.Path]::IsPathRooted($library)) {
        $library = $PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($library)
    }
    $library = [System.IO.Path]::GetFullPath($library)
    $destDir = [System.IO.Path]::Combine($library, $slug)
    $destFile = [System.IO.Path]::Combine($destDir, ($slug + '.tctheme.json'))
    $exists = Test-ChromaPathOccupied $destDir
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
    # Tests pin this so a pre-existing stage or aside path can be planted.
    # Import leaves it alone. An empty value keeps the random name.
    $token = [guid]::NewGuid().ToString('n')
    if ($script:ChromaImportNameToken) { $token = [string]$script:ChromaImportNameToken }
    $stageName = '.' + $slug + '.staging-' + $token
    $asideName = '.' + $slug + '.aside-' + $token
    $stage = [System.IO.Path]::Combine($library, $stageName)
    $aside = [System.IO.Path]::Combine($library, $asideName)
    $displaced = $false
    $swapped = $false
    $restored = $false
    $restoreFailed = $false
    $createdStage = $false
    $createdAside = $false
    $cleanupWarning = ''
    try {
        if (-not [System.IO.Directory]::Exists($library)) {
            $null = [System.IO.Directory]::CreateDirectory($library)
        }
        Assert-ChromaImportStageClear -Path $stage -Slug $slug
        if ($exists -and (Test-ChromaPathOccupied $destFile)) { $backup = Backup-ChromaFile $destFile }
        # New-Item -Path treats *, ?, and [ as wildcards, so a library path
        # like "Sam [Work]" would create the stage beside the library.
        $null = [System.IO.Directory]::CreateDirectory($stage)
        $createdStage = $true
        $themeText = ConvertTo-ChromaJsonText -Value $doc -Pretty
        if (-not $themeText.EndsWith("`n")) { $themeText += "`n" }
        $stageFile = [System.IO.Path]::Combine($stage, ($slug + '.tctheme.json'))
        Write-ChromaUtf8File -Path $stageFile -Text $themeText -Bom $false
        $sourceAssets = Join-Path (Split-Path -Parent $full) 'assets'
        # Exists is false for a dangling link and for a file named assets.
        # Occupied would be true, and GetFiles would then throw.
        if ([System.IO.Directory]::Exists($sourceAssets)) {
            $destAssets = [System.IO.Path]::Combine($stage, 'assets')
            $null = [System.IO.Directory]::CreateDirectory($destAssets)
            $seen = @{}
            # Get-ChildItem -LiteralPath and Copy-Item -Destination still glob
            # [ ] in a parent path on Windows PowerShell 5.1. Get-ChildItem
            # -File also skips Hidden and System files. GetFiles does not.
            $skipAttributes = [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
            foreach ($assetPath in @([System.IO.Directory]::GetFiles($sourceAssets))) {
                $assetAttributes = [System.IO.File]::GetAttributes($assetPath)
                if (($assetAttributes -band $skipAttributes) -ne 0) { continue }
                $name = [System.IO.Path]::GetFileNameWithoutExtension($assetPath) + [System.IO.Path]::GetExtension($assetPath).ToLowerInvariant()
                if ($seen.ContainsKey($name)) {
                    Stop-Chroma 2 "Asset names collide after normalizing extensions: $name"
                }
                $seen[$name] = $true
                [System.IO.File]::Copy($assetPath, ([System.IO.Path]::Combine($destAssets, $name)), $false)
            }
        }
        if ($exists -and (Test-ChromaPathOccupied $destDir)) {
            Move-ChromaImportDirectory -Path $destDir -Destination $aside
            $displaced = $true
            $createdAside = $true
        }
        Move-ChromaImportDirectory -Path $stage -Destination $destDir
        $swapped = $true
        if ($createdAside -and (Test-ChromaPathOccupied $aside)) {
            Remove-ChromaImportDirectory -Path $aside
        }
    }
    catch {
        $already = $_.Exception
        # The swap flag, not the step that threw, picks the outcome. Once the
        # staged copy is in place, keep it. A failed delete of the old copy
        # is a warning and exit 0.
        if ($swapped) {
            $cleanupWarning = "Imported " + $slug + ", but couldn't delete the old copy in '" + $aside + "'. You can delete that folder."
        }
        else {
            if ($displaced -and -not (Test-ChromaPathOccupied $destDir) -and (Test-ChromaPathOccupied $aside)) {
                try {
                    Move-ChromaImportDirectory -Path $aside -Destination $destDir
                    $restored = $true
                }
                catch {
                    $restored = $false
                    $restoreFailed = $true
                }
            }
            elseif (-not $displaced) { $restored = $true }
            # Only a folder this run created may be removed. A refused
            # pre-existing stage or aside path stays byte for byte.
            if ($createdStage -and (Test-ChromaPathOccupied $stage)) {
                try { Remove-ChromaImportDirectory -Path $stage }
                catch { }
            }
            if ($restoreFailed) {
                Stop-Chroma 3 ("Couldn't replace theme '" + $slug + "' or put the old copy back. The old copy is in '" + $aside + "'. To get it back, rename that folder to '" + $slug + "'.") -Exception $already
            }
            if ($already -and $already.Data -and $already.Data.Contains('ChromaExitCode')) { throw }
            Set-ChromaExceptionOp -Exception $already -Op 'write'
            # Nothing removed, or the old copy put back, is unchanged.
            $unchanged = (-not $displaced) -or $restored
            if ($unchanged) {
                Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'write' -Path $destDir -Exception $already) -Exception $already
            }
            $because = 'the file could not be accessed'
            if (Test-ChromaAccessDeniedException $already) { $because = 'access was denied' }
            Stop-Chroma 3 ("Could not write '" + $destDir + "' because " + $because + ".") -Exception $already
        }
    }
    $global:LASTEXITCODE = 0
    if ($cleanupWarning) { Write-ChromaHostMessage -Warning -Message $cleanupWarning -Literal }
    if ($Json) {
        $payload = New-Object System.Collections.Specialized.OrderedDictionary
        $payload.Add('ok', $true)
        $payload.Add('code', 0)
        $payload.Add('whatIf', $false)
        $payload.Add('slug', $slug)
        $payload.Add('destination', $destDir)
        if ($backup) { $payload.Add('backup', $backup) }
        if ($cleanupWarning) { $payload.Add('warnings', @($cleanupWarning)) }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-Output ("Imported " + $slug + " to " + $destDir)
    } finally { Exit-ChromaStateLock $stateLock }
}

function Get-ChromaUndoFailureCategory {
    param($Failure)
    # The operation flag decides read versus write for I/O exceptions.
    # Access and argument exceptions have their own categories. The message
    # text and the settings path do not.
    $typeName = ''
    $kind = ''
    $op = ''
    if ($Failure) {
        $typeProp = $Failure.PSObject.Properties['ExceptionType']
        if ($typeProp) { $typeName = [string]$typeProp.Value }
        $kindProp = $Failure.PSObject.Properties['ExceptionKind']
        if ($kindProp) { $kind = [string]$kindProp.Value }
        $opProp = $Failure.PSObject.Properties['ChromaOp']
        if ($opProp -and $null -ne $opProp.Value) { $op = [string]$opProp.Value }
    }
    if (-not $typeName -and $kind -ne 'StrictJson' -and $kind -ne 'ThemeSchema') {
        return [System.Management.Automation.ErrorCategory]::WriteError
    }
    return (Get-ChromaCategoryFromTypeName -TypeName $typeName -Op $op -Kind $kind)
}

function Write-ChromaUndoEntryFailures {
    param(
        $Failures,
        [switch]$Json,
        $Cmdlet,
        [string]$RetryCommand = 'undo',
        [string]$Slug = '',
        [string[]]$Warnings
    )
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($failure in $Failures) {
        if ($null -ne $failure) { $items.Add($failure) }
    }
    if ($items.Count -eq 0) { return }
    $script:ChromaUndoEntryFailed = $true
    foreach ($failure in $items) {
        Write-ChromaSkippedThemeDetail ([string]$failure.Detail)
    }
    $lines = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($failure in $items) {
        $entryType = ''
        $typeProp = $failure.PSObject.Properties['EntryType']
        if ($typeProp) { $entryType = [string]$typeProp.Value }
        $tab = [string]$failure.ProfileName
        if (-not (Test-ChromaUndoHasName $tab)) { $tab = '' }
        $key = $entryType + '|' + $tab
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        if ($entryType -eq 'scheme') {
            if ($tab) { $lines.Add("Couldn't remove the '" + $tab + "' color scheme, so it was left in settings.json.") }
            else { $lines.Add("Couldn't remove a color scheme, so it was left in settings.json.") }
        }
        elseif ($entryType -eq 'windowTheme') {
            if ($tab) { $lines.Add("Couldn't remove the '" + $tab + "' window theme, so it was left in settings.json.") }
            else { $lines.Add("Couldn't remove Chroma's window theme, so it was left in settings.json.") }
        }
        elseif ($RetryCommand -eq 'apply') {
            if ($tab) { $lines.Add("Couldn't update the '" + $tab + "' tab, so it still has the previous theme.") }
            else { $lines.Add("Couldn't update a tab, so it still has the previous theme.") }
        }
        else {
            if ($tab) { $lines.Add("Couldn't restore the '" + $tab + "' tab, so it was left as it is.") }
            else { $lines.Add("Couldn't restore a tab, so it was left as it is.") }
        }
    }
    if ($RetryCommand -eq 'apply') {
        $lines.Add('Run chroma apply ' + $Slug + ' again to retry it.')
    }
    elseif ($RetryCommand -eq 'uninstall') {
        $lines.Add('Run chroma uninstall again to retry it.')
    }
    else {
        $lines.Add('Run chroma undo again to retry it.')
    }
    $prefixed = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) { $prefixed.Add('chroma: ' + $line) }
    $message = [string]::Join([Environment]::NewLine, $prefixed.ToArray())
    if ($Json) {
        Write-ChromaFailure -Code 3 -Message $message -Json -Warnings $Warnings
        return
    }
    $global:LASTEXITCODE = 3
    $script:ChromaKeepExitCode = $true
    if ($script:ChromaInsideCli) {
        # The wrapper keeps every line in one record and then drops that
        # record from $Error. -ErrorVariable still has it.
        $action = 'Continue'
        if ($Cmdlet) {
            $action = Get-ChromaEffectiveErrorAction -Cmdlet $Cmdlet -LocalAction ([string]$ErrorActionPreference)
        }
        $errorBefore = Get-ChromaErrorReferenceList
        Write-ChromaCliError -Message $message -Cmdlet $Cmdlet -Action $action -PreserveBreaks
        Remove-ChromaNewErrorRecords -ErrorBefore $errorBefore
        return
    }
    $first = ''
    if ($prefixed.Count -gt 0) { $first = [string]$prefixed[0] }
    $retry = ''
    if ($lines.Count -gt 0) { $retry = [string]$lines[$lines.Count - 1] }
    $errorId = 'ChromaTabRestoreFailed'
    $category = [System.Management.Automation.ErrorCategory]::WriteError
    $target = $null
    $firstFailure = $items[0]
    $entryType = ''
    $typeProp = $firstFailure.PSObject.Properties['EntryType']
    if ($typeProp) { $entryType = [string]$typeProp.Value }
    if ($entryType -eq 'scheme') { $errorId = 'ChromaSchemeRestoreFailed' }
    elseif ($entryType -eq 'windowTheme') { $errorId = 'ChromaWindowThemeRestoreFailed' }
    elseif ($RetryCommand -eq 'apply') { $errorId = 'ChromaTabUpdateFailed' }
    $category = Get-ChromaUndoFailureCategory $firstFailure
    $pathProp = $firstFailure.PSObject.Properties['SettingsPath']
    if ($pathProp -and $pathProp.Value) { $target = [string]$pathProp.Value }
    if ($script:ChromaDirectCallDepth -gt 1) {
        if (-not $script:ChromaDirectErrorLine) {
            $script:ChromaDirectErrorLine = $first
            $script:ChromaDirectErrorAction = $retry
            $script:ChromaDirectErrorId = $errorId
            $script:ChromaDirectErrorCategory = $category
            $script:ChromaDirectErrorTarget = $target
        }
        return
    }
    Write-ChromaOrdinaryError -Message $first -RecommendedAction $retry -Cmdlet $Cmdlet -ErrorId $errorId -Category $category -TargetObject $target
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
        [string]$Scope,
        [switch]$KeepPrompt,
        [switch]$Force,
        [switch]$NoWindowTheme,
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Profiles,
        [switch]$AllProfiles,
        [switch]$Json
    )
    Enter-ChromaErrorCall -Cmdlet $PSCmdlet
    Enter-ChromaDirectCall
    $stateLock = $null
    try {
    $stateLock = Enter-ChromaStateLock
    Reset-ChromaUndoAttempt
    if ($PSBoundParameters.ContainsKey('Scope')) {
        if ($Scope -notin @('CurrentEdition', 'BothEditions', 'AllProfiles')) {
            Write-ChromaFailure -Code 2 -Message '-Scope must be CurrentEdition, BothEditions, or AllProfiles.' -Json:$Json
            return
        }
        if ($PSBoundParameters.ContainsKey('CurrentOnly') -or $PSBoundParameters.ContainsKey('AllProfiles')) {
            Write-ChromaFailure -Code 2 -Message 'Pass -Scope or the legacy scope switches, not both.' -Json:$Json
            return
        }
        $CurrentOnly = ($Scope -eq 'CurrentEdition')
        $AllProfiles = ($Scope -eq 'AllProfiles')
    }
    elseif (-not $PSBoundParameters.ContainsKey('CurrentOnly') -and -not $AllProfiles) {
        $CurrentOnly = $true
    }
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
    $unreadableTheme = Get-ChromaUnreadableThemeFailure -Slug $Slug
    if ($unreadableTheme) {
        Stop-Chroma 3 ([string]$unreadableTheme.Message) -Exception $unreadableTheme.Exception
    }
    $skippedThemeWarnings = New-Object System.Collections.Generic.List[string]
    foreach ($skippedTheme in $script:ChromaUnreadableThemeFiles) {
        if ($null -eq $skippedTheme) { continue }
        $skipLine = ''
        $lineProp = $skippedTheme.PSObject.Properties['Line']
        if ($lineProp) { $skipLine = [string]$lineProp.Value }
        if (-not $skipLine) {
            $skipLine = "Skipped theme file " + [string]$skippedTheme.Path + ": " + [string]$skippedTheme.Detail
        }
        $hostLine = ''
        $hostProp = $skippedTheme.PSObject.Properties['HostLine']
        if ($hostProp) { $hostLine = [string]$hostProp.Value }
        if (-not $hostLine) { $hostLine = $skipLine }
        $skippedThemeWarnings.Add($skipLine)
        Write-Warning $hostLine
        $kind = ''
        $kindProp = $skippedTheme.PSObject.Properties['Kind']
        if ($kindProp) { $kind = [string]$kindProp.Value }
        if ($kind -eq 'read' -or $kind -eq 'invalid' -or $kind -eq 'encoding' -or $kind -eq 'other') {
            Write-ChromaSkippedThemeDetail ([string]$skippedTheme.Detail)
        }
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
        $missingSettings = New-Object System.IO.FileNotFoundException 'Windows Terminal settings.json was not found. No changes were written.'
        Set-ChromaExceptionOp -Exception $missingSettings -Op 'read'
        Write-ChromaFailure -Code 3 -Message 'Windows Terminal settings.json was not found. No changes were written.' -Json:$Json -Exception $missingSettings
        return
    }
    foreach ($settingsPath in $settingsPaths) {
        if (-not (Test-Path -LiteralPath $settingsPath)) {
            $missingSettings = New-Object System.IO.FileNotFoundException ("Could not read settings.json: " + $settingsPath), $settingsPath
            Set-ChromaExceptionOp -Exception $missingSettings -Op 'read'
            Write-ChromaFailure -Code 3 -Message "Could not read settings.json: $settingsPath" -Json:$Json -Exception $missingSettings
            return
        }
    }
    $state = $null
    $statePath = Get-ChromaStatePath
    if (Test-Path -LiteralPath $statePath) {
        try { $state = Read-ChromaState } catch {
            Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
            Write-ChromaFailure -Code 3 -Message $_.Exception.Message -Json:$Json -Exception $_.Exception
            return
        }
    }
    if (Test-ChromaPendingSessionRestore $state) {
        Write-ChromaFailure -Code 3 -Message 'Finish restoring session colors with chroma undo before applying another palette.' -Json:$Json
        return
    }
    # Kept in the state/JSON contract for older clients: prompts are always preserved.
    $preservePrompt = $true
    # A recorded settings file that is now a folder stops apply before any
    # write, including when this session's discovery points at a different file.
    # The record stays. Undo and uninstall use this same sentence.
    if ($state) {
        foreach ($recordedFile in @(Get-ChromaDictValue $state 'files')) {
            if ($null -eq $recordedFile) { continue }
            if ([string](Get-ChromaDictValue $recordedFile 'kind') -ne 'settings') { continue }
            $recordedPath = [string](Get-ChromaDictValue $recordedFile 'path')
            if ($recordedPath -and (Test-Path -LiteralPath $recordedPath -PathType Container)) {
                $folderEx = New-Object System.IO.IOException ("Can't read '" + $recordedPath + "' because it's a folder, not a file.")
                Set-ChromaExceptionOp -Exception $folderEx -Op 'read'
                Write-ChromaFailure -Code 3 -Message ("Can't read '" + $recordedPath + "' because it's a folder, not a file.") -Json:$Json -Exception $folderEx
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
            $undoFailures = New-Object System.Collections.Generic.List[object]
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
                foreach ($failedUndo in @($reverted.Failed)) {
                    if ($null -eq $failedUndo) { continue }
                    $failedUndo | Add-Member -NotePropertyName SettingsPath -NotePropertyValue $settingsPath -Force
                    $undoFailures.Add($failedUndo)
                }
            }
            $parsed = $null
            try {
                $parsed = Read-ChromaJsonCDocument $baseline
            }
            catch {
                Stop-Chroma 3 ("Could not parse settings.json: " + $_.Exception.Message) -Exception $_.Exception -Kind StrictJson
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
                UndoFailures        = $undoFailures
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
            Write-ChromaFailure -Code $code -Message $message -Json:$Json -Exception $_.Exception
            return
        }
    }
    $applyUndoFailures = New-Object System.Collections.Generic.List[object]
    foreach ($loaded in $loadedSettings) {
        foreach ($failedUndo in $loaded.UndoFailures) {
            if ($null -ne $failedUndo) { $applyUndoFailures.Add($failedUndo) }
        }
    }
    if ($applyUndoFailures.Count -gt 0) {
        # The new theme is not written. Other tabs stay as they are on disk
        # because this apply has not committed the in-memory restore. chroma
        # undo is the command that keeps restoring the tabs that succeeded.
        Write-ChromaUndoEntryFailures -Failures $applyUndoFailures -Json:$Json -Cmdlet $PSCmdlet -RetryCommand 'apply' -Slug $Slug -Warnings @($skippedThemeWarnings.ToArray())
        return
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
                Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
                $message = Get-ChromaFileAccessMessage -Action 'read' -Path $settingsPath -Exception $_.Exception
            }
            Write-ChromaFailure -Code $code -Message $message -Json:$Json -Exception $_.Exception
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
    foreach ($skipWarning in $skippedThemeWarnings) {
        if ($skipWarning) { $warnings.Add([string]$skipWarning) }
    }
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
        $extraNote = (Format-ChromaEnglishList -Items @($extraWrittenNames.ToArray())) + ' ' + $extraVerb + ' the color scheme only. Syntax and output colors apply only in PowerShell.'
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
    if ($preservePrompt) { $planLines += 'Keep your existing prompt' }
    $planLines += 'The tab row affects every Windows Terminal profile unless -NoWindowTheme is set.'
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
            $payload.Add('keepPrompt', $preservePrompt)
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
        $file.Add('insertedCommentComma', [bool]$plan.InsertedCommentComma)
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
        # A theme switch sees the profile Chroma created last time, so the file
        # exists now. Keep the creation record so undo can still delete it.
        $carryCreated = -not [bool]$profilePlan.Existed
        if (-not $carryCreated -and $state) {
            foreach ($oldFile in @(Get-ChromaDictValue $state 'files')) {
                if ($null -eq $oldFile) { continue }
                if ([string](Get-ChromaDictValue $oldFile 'kind') -ne 'profile') { continue }
                $oldPath = [string](Get-ChromaDictValue $oldFile 'path')
                if (-not (Test-ChromaSameSettingsPath $oldPath ([string]$profilePlan.Path))) { continue }
                $oldCreated = Get-ChromaDictValue $oldFile 'created'
                if ($null -ne $oldCreated -and [bool]$oldCreated) { $carryCreated = $true }
                break
            }
        }
        if ($carryCreated) { $file.Add('created', $true) }
        $files.Add($file)
    }
    foreach ($oldFile in @(Get-ChromaDictValue $state 'files')) {
        if ($null -eq $oldFile -or (Get-ChromaDictValue $oldFile 'kind') -ne 'profile') { continue }
        $oldPath = [string](Get-ChromaDictValue $oldFile 'path')
        $included = $false
        foreach ($plan in $profilePlans) {
            if (Test-ChromaSameSettingsPath $oldPath $plan.Path) { $included = $true; break }
        }
        if (-not $included) { $files.Add($oldFile) }
    }
    $newState = New-Object System.Collections.Specialized.OrderedDictionary
    $newState.Add('version', 1)
    $newState.Add('activeSlug', $record.Slug)
    $newState.Add('keepPrompt', $preservePrompt)
    $newState.Add('activeEditions', @($profilePlans | ForEach-Object { $_.Edition }))
    if ($previousSlug) { $newState.Add('previousSlug', [string]$previousSlug) } else { $newState.Add('previousSlug', $null) }
    $newState.Add('ownedSchemes', @($owned))
    $newState.Add('ownedWindowThemes', @($ownedWindow))
    $newState.Add('terminalVersions', (Get-ChromaCacheEntries $versionCache))
    $newState.Add('extraProfiles', @($extraProfiles.ToArray()))
    $newState.Add('files', $files.ToArray())
    Update-ChromaReadLineState -State $newState -PreviousState $state -Document $record.Document
    if ($stylePlan.Previous) { $newState.Add('psStylePrevious', $stylePlan.Previous) } else { $newState.Add('psStylePrevious', $null) }
    if ($stylePlan.Applied) { $newState.Add('psStyleApplied', $stylePlan.Applied) } else { $newState.Add('psStyleApplied', $null) }
    $hintAlready = $false
    if ($state) {
        $rawHint = Get-ChromaDictValue $state 'desktopPromptHintShown'
        if ($null -ne $rawHint -and [bool]$rawHint) { $hintAlready = $true }
    }
    $wroteDesktop = $false
    foreach ($profilePlan in $profilePlans) {
        if ([string]$profilePlan.Edition -eq 'Desktop') { $wroteDesktop = $true }
    }
    $desktopHint = ''
    if ($wroteDesktop -and -not $hintAlready -and -not (Test-ChromaDesktopCanLoadByName)) {
        $desktopHint = $script:ChromaDesktopPromptHint
    }
    $showDesktopHint = $false
    if ($desktopHint) { $showDesktopHint = $true }
    $newState.Add('desktopPromptHintShown', [bool]($hintAlready -or $showDesktopHint))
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
        Set-ChromaExceptionOp -Exception $_.Exception -Op 'write'
        Write-ChromaFailure -Code 3 -Message $message -Json:$Json -Exception $_.Exception
        return
    }
    $imageCopies = New-Object System.Collections.Generic.List[psobject]
    $writtenSettings = New-Object System.Collections.Generic.List[object]
    $writtenProfiles = New-Object System.Collections.Generic.List[object]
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
            Assert-ChromaSettingsJsonC -Path $plan.Path -Text $plan.NewText
            Assert-ChromaPlanUnchanged -Path $plan.Path -Existed $true -Text $plan.OriginalText -Bom $plan.Bom
            $backup = Backup-ChromaFile $plan.Path
            if ($backup) { $backups.Add($backup) }
            Write-ChromaUtf8File -Path $plan.Path -Text $plan.NewText -Bom $plan.Bom
            $writtenSettings.Add($plan)
        }
        foreach ($profilePlan in $profilePlans) {
            Assert-ChromaPlanUnchanged -Path $profilePlan.Path -Existed ([bool]$profilePlan.Existed) -Text $profilePlan.OriginalText -Bom ([bool]$profilePlan.Bom)
            if ($profilePlan.Existed) {
                $backup = Backup-ChromaFile $profilePlan.Path
                if ($backup) { $backups.Add($backup) }
            }
            Write-ChromaUtf8File -Path $profilePlan.Path -Text $profilePlan.NewText -Bom ([bool]$profilePlan.Bom)
            $writtenProfiles.Add($profilePlan)
        }
        Update-ChromaCreatedProfileStamps -State $newState -Paths @($profilePlans | ForEach-Object { $_.Path })
    }
    catch {
        $caughtFailure = $_
        $rollbackFailed = $false
        $pendingWrites = New-Object System.Collections.Generic.List[string]
        foreach ($written in @($writtenSettings.ToArray()) + @($writtenProfiles.ToArray())) { $pendingWrites.Add($written.Path) }
        foreach ($plan in $writtenSettings) {
            try {
                Assert-ChromaPlanUnchanged -Path $plan.Path -Existed $true -Text $plan.NewText -Bom $plan.Bom
                if ($null -ne $plan.OriginalText -and (Test-Path -LiteralPath $plan.Path)) {
                    Assert-ChromaSettingsJsonC -Path $plan.Path -Text $plan.OriginalText
                    Write-ChromaUtf8File -Path $plan.Path -Text $plan.OriginalText -Bom $plan.Bom
                }
                $null = $pendingWrites.Remove($plan.Path)
            }
            catch { $rollbackFailed = $true }
        }
        foreach ($profilePlan in $writtenProfiles) {
            try {
                Assert-ChromaPlanUnchanged -Path $profilePlan.Path -Existed $true -Text $profilePlan.NewText -Bom ([bool]$profilePlan.Bom)
                if ($profilePlan.Existed) {
                    $profileBom = $false
                    if ($profilePlan.PSObject.Properties['Bom']) { $profileBom = [bool]$profilePlan.Bom }
                    Write-ChromaUtf8File -Path $profilePlan.Path -Text $profilePlan.OriginalText -Bom $profileBom
                }
                elseif (Test-Path -LiteralPath $profilePlan.Path) {
                    Remove-Item -LiteralPath $profilePlan.Path -Force
                }
                $null = $pendingWrites.Remove($profilePlan.Path)
            }
            catch { $rollbackFailed = $true }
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
            catch { $rollbackFailed = $true }
        }
        try {
            if ($rollbackFailed) {
                # Keep the already-written recovery records for a partial apply.
                $newState['restoreInProgress'] = $true
                # Only unsuccessful rollbacks still own the new values. Untouched
                # and successfully rolled-back files retain their earlier ownership.
                $recoveryFiles = New-Object System.Collections.Generic.List[object]
                foreach ($file in @(Get-ChromaDictValue $newState 'files')) {
                    $path = [string](Get-ChromaDictValue $file 'path')
                    if ($pendingWrites.Contains($path)) {
                        $recoveryFiles.Add($file)
                        continue
                    }
                    foreach ($oldFile in @(Get-ChromaDictValue $state 'files')) {
                        if ($null -ne $oldFile -and (Test-ChromaSameSettingsPath $path ([string](Get-ChromaDictValue $oldFile 'path')))) {
                            $recoveryFiles.Add($oldFile)
                            break
                        }
                    }
                }
                $newState['files'] = @($recoveryFiles.ToArray())
                # Session colors are applied only after all file writes succeed.
                # A failed switch still owns the previous palette's session colors.
                if ($state) {
                    foreach ($key in @('psReadLinePrevious', 'psReadLineApplied', 'psReadLineByEdition', 'psStylePrevious', 'psStyleApplied')) {
                        $newState[$key] = Get-ChromaDictValue $state $key
                    }
                }
                Write-ChromaState $newState
            }
            elseif ($previousState) {
                Write-ChromaUtf8File -Path $statePath -Text $previousState.Text -Bom $previousState.Bom
            }
            elseif (Test-Path -LiteralPath $statePath) {
                Remove-Item -LiteralPath $statePath -Force
            }
        }
        catch { $rollbackFailed = $true }
        $message = ''
        if ($caughtFailure -and $caughtFailure.Exception) { $message = [string]$caughtFailure.Exception.Message }
        if ($rollbackFailed) {
            $message = 'Apply failed and some changes could not be rolled back. Recovery settings were kept; run chroma undo to finish restoring them.'
        }
        elseif ($message -notmatch 'No changes were written' -and $message -notmatch 'unable to read it' -and $message -notmatch 'changed while Chroma') {
            $message = 'Could not write the theme because a file could not be updated. No changes were written.'
        }
        Write-ChromaFailure -Code 3 -Message $message -Json:$Json -Exception $caughtFailure.Exception
        return
    }
    try {
        Set-ChromaSessionFromDocument -Document $record.Document -State $state -RecoveryState $newState
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ("The theme was written, but the current session could not be updated: " + $_.Exception.Message)
    }
    foreach ($warning in @($warnings)) {
        # Already written once, when the catalog was read. The JSON warnings
        # array still carries the same text.
        if ($warning -like 'Skipped theme file *') { continue }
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
        $payload.Add('keepPrompt', $preservePrompt)
        $payload.Add('settings', @($plans | ForEach-Object { $_.Path }))
        $payload.Add('profiles', @($profilePlans | ForEach-Object { $_.Path }))
        $payload.Add('extraProfiles', @($extraWrittenNames.ToArray()))
        $payload.Add('backups', @($backups.ToArray()))
        $payload.Add('windowTheme', (New-ChromaWindowThemeJson $plans))
        $payload.Add('psStyle', (ConvertTo-ChromaPsStyleJson $stylePlan))
            $reportedWarnings = New-Object System.Collections.Generic.List[string]
            foreach ($warning in @($warnings)) {
                if ($warning) { $reportedWarnings.Add([string]$warning) }
            }
            if ($desktopHint) { $reportedWarnings.Add($desktopHint) }
            $payload.Add('warnings', @($reportedWarnings.ToArray()))
            if ($checkoutTip) { $payload.Add('tip', $checkoutTip) }
        if ($clearTip) { $payload.Add('clearTip', $clearTip) }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    Write-ChromaHostMessage -Message ("Applied " + $record.Slug + " (" + $record.Scheme + ")")
    if ($desktopHint) { Write-ChromaHostMessage -Message $desktopHint }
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
    finally {
        Exit-ChromaStateLock $stateLock
        Exit-ChromaDirectCall
        Exit-ChromaErrorCall
    }
}

function Update-ChromaCreatedProfileStamps {
    param($State, [string[]]$Paths)
    if (-not $State) { return }
    $changed = $false
    foreach ($file in @(Get-ChromaDictValue $State 'files')) {
        if ($null -eq $file) { continue }
        if ([string](Get-ChromaDictValue $file 'kind') -ne 'profile') { continue }
        $created = Get-ChromaDictValue $file 'created'
        if ($null -eq $created -or -not [bool]$created) { continue }
        $path = [string](Get-ChromaDictValue $file 'path')
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        if ($Paths -and $path -notin $Paths) { continue }
        $item = Get-Item -LiteralPath $path
        if ($file -is [System.Collections.IDictionary]) {
            $file['size'] = [int64]$item.Length
            $file['writtenAt'] = [int64]$item.LastWriteTimeUtc.Ticks
            $changed = $true
        }
    }
    if ($changed) { Write-ChromaState $State }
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
    Enter-ChromaErrorCall -Cmdlet $PSCmdlet
    Enter-ChromaDirectCall
    $stateLock = $null
    try {
    $stateLock = Enter-ChromaStateLock
    Reset-ChromaUndoAttempt
    $state = $null
    if (Test-Path -LiteralPath (Get-ChromaStatePath)) {
        try { $state = Read-ChromaState }
        catch {
            Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
            Write-ChromaFailure -Code 3 -Message $_.Exception.Message -Json:$Json -Exception $_.Exception
            return
        }
    }
    $files = @()
    if (Test-ChromaPendingSessionRestore $state) {
        $pendingEdition = Get-ChromaDictValue $state 'sessionRestoreEdition'
        if ($pendingEdition -and $pendingEdition -ne (Get-ChromaEdition)) {
            Write-ChromaFailure -Code 3 -Message ("Session color restoration is pending in PowerShell edition '" + $pendingEdition + "'. Run chroma undo in that edition to finish.") -Json:$Json
            return
        }
    }
    if ($state) { $files = @(Get-ChromaDictValue $state 'files') }
    if (-not (Test-ChromaPendingSessionRestore $state) -and (-not $state -or $files.Count -eq 0 -or $null -eq $files[0])) {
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
            $folderEx = New-Object System.IO.IOException ("Can't read '" + $folderPath + "' because it's a folder, not a file.")
            Set-ChromaExceptionOp -Exception $folderEx -Op 'read'
            Write-ChromaFailure -Code 3 -Message ("Can't read '" + $folderPath + "' because it's a folder, not a file.") -Json:$Json -Exception $folderEx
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
    $probedSettings = @{}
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
                Write-ChromaFailure -Code 3 -Message $detail -Json:$Json -Exception $_.Exception
                return
            }
            $why = 'it could not be read'
            if ($detail -match 'access was denied') { $why = 'access was denied' }
            elseif ($detail -match 'UTF-16') { $why = 'it is UTF-16 and cannot be edited safely' }
            $leftInPlace = ''
            if ($GoneSettingsAction -eq 'uninstall') { $leftInPlace = ' The installed module was left in place.' }
            Write-ChromaFailure -Code 3 -Message ("Could not restore '" + $probePath + "' because " + $why + "." + $leftInPlace) -Json:$Json -Exception $_.Exception
            return
        }
        if ($probeKind -ne 'settings') { continue }
        try {
            $probedSettings[$probePath] = [pscustomobject]@{
                Text     = $probe.Text
                Document = (Read-ChromaJsonCDocument $probe.Text)
            }
        }
        catch {
            $parseWarning = "Left settings.json unchanged because Chroma couldn't read it as JSON."
            Write-ChromaHostMessage -Warning -Message $parseWarning
            $leftInPlace = ''
            if ($GoneSettingsAction -eq 'uninstall') { $leftInPlace = ' The installed module was left in place.' }
            Write-ChromaFailure -Code 3 -Message ("Could not restore '" + $probePath + "' because Chroma couldn't read it as JSON." + $leftInPlace) -Json:$Json -Warnings @($parseWarning)
            return
        }
    }
    $keptByPath = @{}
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
    $failedRestores = New-Object System.Collections.Generic.List[object]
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
                $deleteCreated = $false
                if (-not $mismatch) {
                    $deleteCreated = Test-ChromaCreatedProfileUntouched -File $file -Path $path -RemovedText ([string]$removed.Text)
                }
                if ($deleteCreated) {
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
        $cachedDocument = $null
        if ($probedSettings.ContainsKey($path)) {
            $cached = $probedSettings[$path]
            if ($cached.Text -ceq $text) { $cachedDocument = $cached.Document }
        }
        $createdSchemesFlag = [bool](Get-ChromaDictValue $file 'createdSchemesProperty')
        $createdThemesFlag = [bool](Get-ChromaDictValue $file 'createdThemesProperty')
        $undo = Invoke-ChromaSettingsEntryUndo -Text $text -Entries @(Get-ChromaDictValue $file 'entries') -Document $cachedDocument -RemoveEmptySchemes:$createdSchemesFlag -RemoveEmptyThemes:$createdThemesFlag
        $text = [string]$undo.Text
        $keptEntries = @()
        if ($undo.PSObject.Properties['KeptEntries'] -and $null -ne $undo.KeptEntries) {
            $keptEntries = @($undo.KeptEntries)
        }
        $keptByPath[$path] = $keptEntries
        foreach ($result in @($undo.Results)) {
            if ($null -eq $result) { continue }
            if ($result.Status -eq 'conflict') {
                if ([string]$result.Detail -eq 'settings.json could not be parsed') {
                    $parseFailed = $true
                    if (-not $unparsedPath) { $unparsedPath = $path }
                    if (-not $parseWarned) {
                        $parseWarned = $true
                        $warnings.Add("Left settings.json unchanged because Chroma couldn't read it as JSON.")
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
            elseif ($result.Status -eq 'failed') {
                $result | Add-Member -NotePropertyName SettingsPath -NotePropertyValue $path -Force
                $failedRestores.Add($result)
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
        if ($created -and $removedScheme -and -not $undo.RemovedEmptySchemes) {
            $stripped = Remove-ChromaEmptySchemesProperty $text
            if ($stripped -cne $text) { $text = $stripped; $changed = $true }
        }
        $createdThemes = Get-ChromaDictValue $file 'createdThemesProperty'
        if ($createdThemes -and $removedWindowTheme -and -not $undo.RemovedEmptyThemes) {
            $strippedThemes = Remove-ChromaEmptyJsonArrayProperty -Text $text -Name 'themes'
            if ($strippedThemes -cne $text) { $text = $strippedThemes; $changed = $true }
        }
        if (Get-ChromaDictValue $file 'insertedCommentComma') {
            $strippedComma = Remove-ChromaInsertedCommentComma -Text $text
            if ($strippedComma -cne $text) { $text = $strippedComma; $changed = $true }
        }
        if ($changed) {
            Assert-ChromaSettingsJsonC -Path $path -Text $text
            $null = Backup-ChromaFile $path
            Write-ChromaUtf8File -Path $path -Text $text -Bom $current.Bom
            $writtenFile = Read-ChromaUtf8File $path
            Update-ChromaRecordedFileHash -State $state -Path $path -Text $writtenFile.Text -Bom $writtenFile.Bom
        }
    }
    if ($parseFailed) {
        foreach ($warning in @($warnings)) { Write-ChromaHostMessage -Warning -Message $warning }
        if (-not $unparsedPath) { $unparsedPath = 'settings.json' }
        $leftInPlace = ''
        if ($GoneSettingsAction -eq 'uninstall') { $leftInPlace = ' The installed module was left in place.' }
        Write-ChromaFailure -Code 3 -Message ("Could not restore '" + $unparsedPath + "' because Chroma couldn't read it as JSON." + $leftInPlace) -Json:$Json -Warnings @($warnings.ToArray())
        return
    }
    $newState = New-Object System.Collections.Specialized.OrderedDictionary
    $newState.Add('version', 1)
    $keptFiles = New-Object System.Collections.Generic.List[object]
    if ($failedRestores.Count -gt 0) {
        foreach ($file in @($files)) {
            if ($null -eq $file) { continue }
            $keptPath = [string](Get-ChromaDictValue $file 'path')
            $keptKind = [string](Get-ChromaDictValue $file 'kind')
            if ($keptKind -ne 'settings' -or -not $keptPath) { continue }
            $keptEntries = @()
            if ($keptByPath.ContainsKey($keptPath)) { $keptEntries = @($keptByPath[$keptPath]) }
            if ($keptEntries.Count -eq 0) { continue }
            $copy = New-Object System.Collections.Specialized.OrderedDictionary
            foreach ($key in @(Get-ChromaDictKeys $file)) {
                if ($key -ceq 'entries') { continue }
                $copy.Add($key, (Get-ChromaDictValue $file $key))
            }
            $copy.Add('entries', @($keptEntries))
            $keptFiles.Add($copy)
        }
    }
    if ($keptFiles.Count -gt 0) {
        $newState.Add('activeSlug', (Get-ChromaDictValue $state 'activeSlug'))
        $newState.Add('previousSlug', (Get-ChromaDictValue $state 'previousSlug'))
    }
    else {
        $newState.Add('activeSlug', $null)
        $newState.Add('previousSlug', $null)
    }
    $newState.Add('ownedSchemes', @($owned))
    $newState.Add('ownedWindowThemes', @($ownedWindow))
    $newState.Add('terminalVersions', (Get-ChromaCacheEntries $versionCache))
    $keptExtras = New-Object System.Collections.Generic.List[object]
    if ($keptFiles.Count -gt 0) {
        $keptNames = @{}
        foreach ($keptFile in $keptFiles) {
            foreach ($keptEntry in @(Get-ChromaDictValue $keptFile 'entries')) {
                $keptName = [string](Get-ChromaDictValue $keptEntry 'profileName')
                if ($keptName) { $keptNames[$keptName] = $true }
            }
        }
        foreach ($identity in @(Get-ChromaDictValue $state 'extraProfiles')) {
            if ($null -eq $identity) { continue }
            $label = Get-ChromaProfileLabel $identity
            if ($label -and $keptNames.ContainsKey($label)) { $keptExtras.Add($identity) }
        }
        $newState.Add('extraProfiles', @($keptExtras.ToArray()))
    }
    $newState.Add('activeEditions', @(Get-ChromaDictValue $state 'activeEditions'))
    $newState.Add('files', @($keptFiles.ToArray()))
    # Persist recovery information before trying session mutations. A failed
    # PSReadLine/PSStyle setter must leave enough state for another undo.
    $newState['restoreInProgress'] = $true
    $newState['sessionRestorePending'] = $true
    $newState['sessionRestoreEdition'] = Get-ChromaEdition
    foreach ($key in @('psReadLinePrevious', 'psReadLineApplied', 'psReadLineByEdition', 'psStylePrevious', 'psStyleApplied')) {
        $newState[$key] = Get-ChromaDictValue $state $key
    }
    Write-ChromaState $newState
    $readlineState = Get-ChromaReadLineState $state
    $readlineRestored = Restore-ChromaPsReadLineColors -Snapshot (Get-ChromaDictValue $readlineState 'Previous') -Applied (Get-ChromaDictValue $readlineState 'Applied') -AppliedBeforeAttempt (Get-ChromaDictValue $readlineState 'AppliedBeforeAttempt')
    $styleRestored = $false
    try {
        $styleUndoPlan = Restore-ChromaPsStyle -State $state -Apply
        $styleRestored = (@($styleUndoPlan.Failed).Count -eq 0)
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not restore PSStyle formatting colors: ' + $_.Exception.Message)
    }
    if ($readlineRestored -and $styleRestored) {
        $newState['sessionRestorePending'] = $false
        $newState['sessionRestoreEdition'] = $null
        foreach ($key in @('psReadLinePrevious', 'psReadLineApplied', 'psReadLineByEdition', 'psStylePrevious', 'psStyleApplied')) { $newState[$key] = $null }
        Write-ChromaState $newState
    }
    else {
        Write-ChromaFailure -Code 3 -Message 'Some PowerShell session colors could not be restored. Recovery settings were kept; run chroma undo again in this PowerShell edition.' -Json:$Json
        return
    }
    foreach ($warning in @($warnings)) { Write-ChromaHostMessage -Warning -Message $warning }
    if ($failedRestores.Count -gt 0) {
        $undoWarnings = New-Object System.Collections.Generic.List[string]
        if ($moduleWarning) { $undoWarnings.Add([string]$moduleWarning) }
        foreach ($warning in @($warnings)) {
            if ($warning) { $undoWarnings.Add([string]$warning) }
        }
        $retryCommand = 'undo'
        if ($GoneSettingsAction -eq 'uninstall') { $retryCommand = 'uninstall' }
        Write-ChromaUndoEntryFailures -Failures $failedRestores -Json:$Json -Cmdlet $PSCmdlet -Warnings @($undoWarnings.ToArray()) -RetryCommand $retryCommand
        return
    }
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
            $payload.Add('notice', 'Chroma is still installed. Run chroma to pick another palette.')
        }
        Write-Output (ConvertTo-ChromaResultJson $payload)
        return
    }
    if ($conflicts.Count -eq 0) { Write-ChromaHostMessage -Message 'Restored your pre-Chroma colors.' }
    else { Write-ChromaHostMessage -Message 'Restored your pre-Chroma colors where possible and kept settings you edited afterward.' }
    if (Test-ChromaModuleOnPath) {
        Write-ChromaHostMessage -Message 'Chroma is still installed. Run chroma to pick another palette.'
    }
    }
    finally {
        Exit-ChromaStateLock $stateLock
        Exit-ChromaDirectCall
        Exit-ChromaErrorCall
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
    # GetFullPath follows the process directory, which Set-Location does not update.
    try {
        $full = Resolve-ChromaThemeInputPath $Path
        $null = Read-ChromaThemeDocument -Path $full -RequireAsset -AuditAssets
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        $verbose = ''
        if ($_.Exception -and $_.Exception.Data -and $_.Exception.Data.Contains('ChromaVerbose')) {
            $verbose = [string]$_.Exception.Data['ChromaVerbose']
        }
        if ($verbose) { Write-ChromaSkippedThemeDetail $verbose }
        if ($Json) {
            Write-ChromaFailure -Code $code -Message $_.Exception.Message -Errors $details -Json -Valid:$false -Exception $_.Exception
            return
        }
        Stop-Chroma -Code $code -Message $_.Exception.Message -Errors $details -Exception $_.Exception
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
    Write-Output ("'" + $full + "' is a valid theme.")
}

function Import-ChromaSession {
    <#
    .SYNOPSIS
        Loads the active palette's PSReadLine and PowerShell output colors.
    #>
    [CmdletBinding()]
    param()
    $stateLock = $null
    try {
    $stateLock = Enter-ChromaStateLock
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
    if (-not $slug -or (Get-ChromaDictValue $state 'restoreInProgress')) { return }
    $editions = Get-ChromaDictValue $state 'activeEditions'
    if ($editions -and (Get-ChromaEdition) -notin $editions) { return }
    if (([string]$slug) -notmatch $script:ChromaSlugRegex) { return }
    $record = Resolve-ChromaThemeRecord -Slug ([string]$slug)
    if (-not $record) {
        Write-ChromaHostMessage -Warning -Message "Chroma theme '$slug' is not available."
        return
    }
    # Capture a new edition's baseline before its first startup application.
    if ((Test-ChromaInteractiveHost) -and (Get-Module -Name PSReadLine)) {
        Update-ChromaReadLineState -State $state -PreviousState $state -Document $record.Document
        Write-ChromaState $state
    }
    # Profile startup in pwsh -Command or a script must not warn about PSReadLine.
    Update-ChromaSessionColors $record.Document -State $state
    try {
        $stylePlan = Invoke-ChromaPsStyleApply -Document $record.Document -State $state -Apply
        Save-ChromaPsStyleOwnership -State $state -Plan $stylePlan
    }
    catch {
        Write-ChromaHostMessage -Warning -Message ('Could not apply PSStyle formatting colors: ' + $_.Exception.Message)
    }
    } finally { Exit-ChromaStateLock $stateLock }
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
    $base = "Unknown command '$shown'. Use list, current, preview, apply, pick, doctor, import, install, uninstall, undo, validate, or help."
    $bestDistance = [int]::MaxValue
    $bestKind = ''
    $bestName = ''
    foreach ($candidate in @('list', 'current', 'preview', 'apply', 'pick', 'doctor', 'import', 'install', 'uninstall', 'undo', 'validate', 'help')) {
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
        Dispatches Chroma commands, including pick, doctor, and help.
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
        [string]$Scope,
        [switch]$KeepPrompt,
        [switch]$NoWindowTheme,
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Profiles,
        [switch]$AllProfiles,
        [switch]$Uninstall,
        [switch]$RemoveThemes,
        [switch]$RemoveBackups
    )
    $name = ''
    if ($Command) { $name = $Command.ToLowerInvariant() }
    $cliAction = Get-ChromaEffectiveErrorAction -Cmdlet $PSCmdlet -LocalAction ([string]$ErrorActionPreference)
    if (-not $name) { $name = 'home' }
    $script:ChromaUndoEntryFailed = $false
    $script:ChromaInsideCli = $true
    # Hash the theme catalog once for this command. Help returns above and
    # never reaches a lookup. current, undo, install, and validate hash only
    # when a lookup actually runs. current reads the active file and does not.
    $script:ChromaCatalogStamp++
    $script:ChromaCatalogDepth++
    $errorBefore = $null
    $framesBefore = $null
    try {
        Enter-ChromaErrorCall -Cmdlet $PSCmdlet
        $errorBefore = Get-ChromaErrorReferenceList
        $framesBefore = Get-ChromaErrorFrameSnapshots
        try {
        $known = @{
            home      = $true
            help      = $true
            doctor    = $true
            pick      = $true
            list      = $true
            current   = $true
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
                $unreadableTheme = Get-ChromaUnreadableThemeFailure -Slug $name
                if ($unreadableTheme) { Stop-Chroma 3 ([string]$unreadableTheme.Message) -Exception $unreadableTheme.Exception }
            }
        }
        Assert-ChromaCliParameters -Command $name -Bound $PSBoundParameters
        $profilesBound = $PSBoundParameters.ContainsKey('Profiles')
        if ($name -notin @('apply', 'pick')) {
            if ($profilesBound -or $AllProfiles) {
                $flag = '-Profiles'
                if ($AllProfiles -and -not $profilesBound) { $flag = '-AllProfiles' }
                Stop-Chroma 2 ($flag + ' is only valid with apply.')
            }
        }
        elseif ($profilesBound -and $AllProfiles) {
            Stop-Chroma 2 'Pass -Profiles or -AllProfiles, not both.'
        }
        # Nested catalog lookups restore LASTEXITCODE. Capture 0 first so a
        # leftover code cannot come back, then set 0 again after success.
        $script:ChromaKeepExitCode = $false
        $global:LASTEXITCODE = 0
        switch ($name) {
            'home' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                if (-not $Json -and (Test-ChromaPickerHost)) { Select-ChromaTheme }
                else { Write-ChromaWelcome -Json:$Json }
            }
            'help' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                $lines = @(Get-ChromaHelpLines)
                if ($Json) { Write-Output (ConvertTo-ChromaResultJson ([ordered]@{ ok = $true; code = 0; help = $lines })) }
                else { $lines | Write-Output }
            }
            'doctor' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                Get-ChromaDiagnostic -Json:$Json
            }
            'pick' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                $pickerParams = @{ Json = [bool]$Json }
                foreach ($flag in @('Scope', 'KeepPrompt', 'CurrentOnly', 'AllProfiles', 'Profiles', 'NoWindowTheme', 'Force', 'WhatIf', 'Confirm')) {
                    if ($PSBoundParameters.ContainsKey($flag)) { $pickerParams[$flag] = $PSBoundParameters[$flag] }
                }
                Select-ChromaTheme @pickerParams
            }
            'current' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                Get-ChromaCurrentTheme -Json:$Json
            }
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
                    Force          = [bool]$Force
                    NoWindowTheme  = [bool]$NoWindowTheme
                    Json           = [bool]$Json
                }
                foreach ($flag in @('Scope', 'KeepPrompt', 'CurrentOnly')) {
                    if ($PSBoundParameters.ContainsKey($flag)) { $applyParams[$flag] = $PSBoundParameters[$flag] }
                }
                if ($PSBoundParameters.ContainsKey('Scope')) { $applyParams.Remove('CurrentOnly') }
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
                    Uninstall-ChromaModule -Json:$Json -RemoveThemes:$RemoveThemes -RemoveBackups:$RemoveBackups
                    break
                }
                Install-ChromaModule -Json:$Json
            }
            'uninstall' {
                if ($Target) { Stop-Chroma 2 "Unexpected argument '$Target'." }
                Uninstall-ChromaModule -Json:$Json -RemoveThemes:$RemoveThemes -RemoveBackups:$RemoveBackups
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
        if (-not $script:ChromaKeepExitCode) { $global:LASTEXITCODE = 0 }
    }
    catch {
        $code = Get-ChromaErrorCode $_
        $details = Get-ChromaErrorDetails $_
        $message = $_.Exception.Message
        $global:LASTEXITCODE = $code
        Remove-ChromaCaughtErrorRecords -ErrorBefore $errorBefore -FramesBefore $framesBefore
        $caughtCategory = [System.Management.Automation.ErrorCategory]::NotSpecified
        if ($_.CategoryInfo) { $caughtCategory = $_.CategoryInfo.Category }
        if ($Json) {
            Write-ChromaFailure -Code $code -Message $message -Errors $details -Json -Exception $_.Exception
            return
        }
        Write-ChromaCliError -Message $message -Cmdlet $PSCmdlet -Action $cliAction -Category $caughtCategory
        }
    }
    finally {
        $script:ChromaInsideCli = $false
        Exit-ChromaErrorCall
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

Register-ArgumentCompleter -CommandName chroma -ParameterName Command -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameter)
    foreach ($name in @('list', 'current', 'preview', 'apply', 'pick', 'doctor', 'import', 'install', 'uninstall', 'undo', 'validate', 'help')) {
        if ($name -like ($wordToComplete + '*')) {
            [System.Management.Automation.CompletionResult]::new($name, $name, 'ParameterValue', $name)
        }
    }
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

Register-ArgumentCompleter -CommandName chroma, Set-ChromaTheme, Select-ChromaTheme -ParameterName Profiles -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameter)
    $seen = @{}
    foreach ($path in @(Get-ChromaSettingsPaths)) {
        try {
            $file = Read-ChromaUtf8File $path
            $doc = Read-ChromaJsonCDocument $file.Text
            foreach ($profile in @(Get-ChromaSettingsProfiles $doc.Root)) {
                $name = [string]$profile.Name
                if (-not $name -or $seen.ContainsKey($name) -or $name -notlike ($wordToComplete.Trim("'", '"') + '*')) { continue }
                $seen[$name] = $true
                $quoted = "'" + $name.Replace("'", "''") + "'"
                [System.Management.Automation.CompletionResult]::new($quoted, $name, 'ParameterValue', $name)
            }
        }
        catch { }
    }
}

Register-ArgumentCompleter -CommandName chroma, Set-ChromaTheme, Select-ChromaTheme -ParameterName Scope -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete)
    foreach ($name in @('CurrentEdition', 'BothEditions', 'AllProfiles')) {
        if ($name -like ($wordToComplete + '*')) {
            [System.Management.Automation.CompletionResult]::new($name, $name, 'ParameterValue', $name)
        }
    }
}
