function Get-ChromaThemeFilesIn {
    param([string]$Root, [string]$Source, [bool]$Nested)
    $found = @()
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    if ($Nested) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
            $files = @(Get-ChildItem -LiteralPath $dir.FullName -File -Filter '*.tctheme.json' -ErrorAction SilentlyContinue)
            $preferred = $null
            foreach ($file in $files) {
                if ($file.BaseName -ceq $dir.Name) { $preferred = $file; break }
            }
            if (-not $preferred -and $files.Count -gt 0) { $preferred = $files[0] }
            if ($preferred) {
                $found += [pscustomobject]@{
                    Source    = $Source
                    Path      = $preferred.FullName
                    Directory = $dir.FullName
                }
            }
        }
        return $found
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -File -Filter '*.tctheme.json' -ErrorAction SilentlyContinue)) {
        $found += [pscustomobject]@{
            Source    = $Source
            Path      = $file.FullName
            Directory = $Root
        }
    }
    return $found
}

function Get-ChromaDiscoverableFiles {
    $files = @()
    $contentRoot = Get-ChromaRepoRoot
    $bundled = $env:CHROMA_THEMES_PATH
    if (-not $bundled) { $bundled = Join-Path $contentRoot 'themes' }
    $examples = $env:CHROMA_EXAMPLES_PATH
    if (-not $examples) { $examples = Join-Path $contentRoot 'examples' }
    $files += @(Get-ChromaThemeFilesIn -Root $examples -Source 'example' -Nested $false)
    $files += @(Get-ChromaThemeFilesIn -Root $bundled -Source 'bundled' -Nested $true)
    $files += @(Get-ChromaThemeFilesIn -Root (Get-ChromaLibraryPath) -Source 'installed' -Nested $true)
    return $files
}

function ConvertTo-ChromaThemeRecord {
    param($Document, [string]$Source, [string]$Path, [string]$Directory)
    $meta = Get-ChromaDictValue $Document 'metadata'
    $colors = Get-ChromaDictValue $Document 'colors'
    $prompt = Get-ChromaDictValue $Document 'prompt'
    $layout = Get-ChromaDictValue $prompt 'layout'
    $preset = Get-ChromaDictValue $layout 'preset'
    if (-not $preset) { $preset = 'classic' }
    $name = [string](Get-ChromaDictValue $meta 'name')
    $slug = [string](Get-ChromaDictValue $meta 'slug')
    $colorMap = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($key in $script:ChromaSchemeColorKeys) {
        if ($colors -and $colors.Contains($key)) { $colorMap.Add($key, [string]$colors[$key]) }
    }
    $record = [pscustomobject]@{
        Slug        = $slug
        Name        = $name
        Author      = [string](Get-ChromaDictValue $meta 'author')
        Version     = [string](Get-ChromaDictValue $meta 'version')
        Description = [string](Get-ChromaDictValue $meta 'description')
        Tone        = [string](Get-ChromaDictValue $meta 'tone')
        Source      = $Source
        Path        = $Path
        Directory   = $Directory
        Preset      = [string]$preset
        Scheme      = (Get-ChromaSchemeName $name)
        Colors      = $colorMap
        Document    = $Document
    }
    $record.PSObject.TypeNames.Insert(0, 'Chroma.Theme')
    return $record
}

$script:ChromaThemeRecordCacheKey = $null
$script:ChromaThemeRecordCache = $null
$script:ChromaUnreadableThemeFiles = @()
# One chroma command may look the catalog up more than once. The first lookup
# hashes each theme and asset. Later lookups in that same command reuse the
# result, including a catalog that skipped an unreadable file. Calls from
# outside chroma still hash, so a direct read sees a new CHROMA_THEMES_PATH.
$script:ChromaCatalogStamp = 0
$script:ChromaCatalogDepth = 0
$script:ChromaCatalogCommandResult = $null
$script:ChromaCatalogCommandStamp = -1

function Test-ChromaThemeFileMatchesSlug {
    param([AllowNull()][string]$Path, [AllowNull()][string]$Slug)
    if (-not $Path -or -not $Slug) { return $false }
    $name = [System.IO.Path]::GetFileName($Path)
    return $name.Equals($Slug + '.tctheme.json', [System.StringComparison]::Ordinal)
}

function Get-ChromaUnreadableThemeFailure {
    param([Parameter(Mandatory = $true)][string]$Slug)
    foreach ($item in $script:ChromaUnreadableThemeFiles) {
        if ($null -eq $item) { continue }
        if (-not (Test-ChromaThemeFileMatchesSlug -Path ([string]$item.Path) -Slug $Slug)) { continue }
        $failedPath = [string]$item.FailedPath
        if (-not $failedPath) { $failedPath = [string]$item.Path }
        $ex = New-Object System.Exception ([string]$item.Detail)
        return (Get-ChromaFileAccessMessage -Action 'read' -Path $failedPath -Exception $ex)
    }
    return $null
}

function Save-ChromaCatalogCommandResult {
    param($Records)
    if ($script:ChromaCatalogDepth -le 0) { return }
    $script:ChromaCatalogCommandStamp = $script:ChromaCatalogStamp
    $script:ChromaCatalogCommandResult = @($Records)
}

function Get-ChromaThemeRecords {
    param([switch]$Quiet)
    # Reuse this command's catalog before clearing the unreadable-file list.
    # A second lookup must not hash again or drop the warning detail.
    if ($script:ChromaCatalogDepth -gt 0 -and $script:ChromaCatalogCommandStamp -eq $script:ChromaCatalogStamp -and $null -ne $script:ChromaCatalogCommandResult) {
        return @($script:ChromaCatalogCommandResult)
    }
    # A skipped file calls Stop-Chroma before the catch. That must not leak
    # into the command that is only looking up a tone or a suggestion.
    $exitVariable = Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
    $hadExit = $null -ne $exitVariable
    $savedExit = $null
    if ($hadExit) { $savedExit = $exitVariable.Value }
    $map = New-Object System.Collections.Specialized.OrderedDictionary
    $failed = $false
    $script:ChromaUnreadableThemeFiles = New-Object System.Collections.Generic.List[object]
    try {
        $discovered = @(Get-ChromaDiscoverableFiles)
        $keyParts = New-Object System.Collections.Generic.List[string]
        $payloads = New-Object System.Collections.Generic.List[object]
        foreach ($file in $discovered) {
            # A theme or asset that cannot be read is skipped. The other themes
            # still list and apply. Hashing sits in this try so one bad file
            # does not throw out of the whole catalog. The warning text is the
            # same sentence the catalog printed before the hash was added.
            $failedPath = [string]$file.Path
            try {
                $themeBytes = [System.IO.File]::ReadAllBytes([string]$file.Path)
                $themeHash = Get-ChromaSha256Bytes -Bytes $themeBytes
                $keyParts.Add([string]$file.Source + '|' + [string]$file.Path + '|' + $themeHash)
                $assetDir = ''
                if ($file.PSObject.Properties['Directory']) { $assetDir = [string]$file.Directory }
                if ($assetDir) { $assetDir = Join-Path $assetDir 'assets' }
                if ($assetDir -and (Test-Path -LiteralPath $assetDir -PathType Container)) {
                    $assets = @(Get-ChildItem -LiteralPath $assetDir -Recurse -File -ErrorAction SilentlyContinue | Sort-Object -Property FullName)
                    foreach ($asset in $assets) {
                        if ($null -eq $asset) { continue }
                        $failedPath = [string]$asset.FullName
                        $assetBytes = [System.IO.File]::ReadAllBytes($asset.FullName)
                        $assetHash = Get-ChromaSha256Bytes -Bytes $assetBytes
                        $keyParts.Add([string]$file.Source + '|' + [string]$asset.FullName + '|' + $assetHash)
                    }
                }
                $payloads.Add([pscustomobject]@{ File = $file; Bytes = $themeBytes })
            }
            catch {
                $failed = $true
                $script:ChromaUnreadableThemeFiles.Add([pscustomobject]@{
                        Path       = [string]$file.Path
                        FailedPath = $failedPath
                        Detail     = [string]$_.Exception.Message
                    })
                if (-not $Quiet) {
                    Write-Warning ("Skipped theme file " + $file.Path + ": " + $_.Exception.Message)
                }
            }
        }
        $cacheKey = [string]::Join("`n", $keyParts.ToArray())
        if ($script:ChromaThemeRecordCacheKey -eq $cacheKey -and $null -ne $script:ChromaThemeRecordCache) {
            $cached = @($script:ChromaThemeRecordCache)
            Save-ChromaCatalogCommandResult $cached
            return $cached
        }
        foreach ($payload in $payloads) {
            $file = $payload.File
            try {
                $doc = Read-ChromaThemeDocument -Path $file.Path -Content $payload.Bytes -RequireAsset
            }
            catch {
                $failed = $true
                if (-not $Quiet) {
                    Write-Warning ("Skipped theme file " + $file.Path + ": " + $_.Exception.Message)
                }
                continue
            }
            $record = ConvertTo-ChromaThemeRecord -Document $doc -Source $file.Source -Path $file.Path -Directory $file.Directory
            if ($map.Contains($record.Slug)) {
                $map[$record.Slug] = $record
            }
            else {
                $map.Add($record.Slug, $record)
            }
        }
        $records = @($map.Values)
        $sorted = @(
            $records | Sort-Object @{ Expression = {
                    if ($_.Tone -ceq 'dark') { 0 }
                    elseif ($_.Tone -ceq 'light') { 1 }
                    else { 2 }
                }
            }, @{ Expression = { $_.Slug } }
        )
        # Reuse the parsed themes until a theme file or one of its assets changes.
        # The key is a SHA256 of those bytes, so a rewrite that keeps the same
        # length and timestamp still misses.
        if (-not $failed) {
            $script:ChromaThemeRecordCacheKey = $cacheKey
            $script:ChromaThemeRecordCache = $sorted
        }
        Save-ChromaCatalogCommandResult $sorted
        return $sorted
    }
    finally {
        if ($hadExit) {
            $global:LASTEXITCODE = $savedExit
        }
        elseif (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore) {
            Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
        }
    }
}

function Resolve-ChromaThemeRecord {
    param([Parameter(Mandatory = $true)][string]$Slug)
    foreach ($record in @(Get-ChromaThemeRecords -Quiet)) {
        if ($record.Slug -ceq $Slug) { return $record }
    }
    return $null
}

function Find-ChromaStateFile {
    param($State, [string]$Path, [string]$Kind)
    if (-not $State) { return $null }
    foreach ($file in @(Get-ChromaDictValue $State 'files')) {
        if ($null -eq $file) { continue }
        if ([string](Get-ChromaDictValue $file 'path') -cne $Path) { continue }
        if ($Kind -and [string](Get-ChromaDictValue $file 'kind') -cne $Kind) { continue }
        return $file
    }
    return $null
}

function Read-ChromaState {
    $path = Get-ChromaStatePath
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $file = Read-ChromaUtf8File $path
    try {
        return (Read-ChromaStrictJson $file.Text)
    }
    catch {
        Stop-Chroma 3 ("Chroma state file is invalid: " + $path + " " + $_.Exception.Message)
    }
}

function Write-ChromaState {
    param($State)
    $json = ConvertTo-ChromaJsonText -Value $State -Pretty
    if (-not $json.EndsWith("`n")) { $json += "`n" }
    Write-ChromaUtf8File -Path (Get-ChromaStatePath) -Text $json -Bom $false
}

function Get-ChromaOwnedSchemeNames {
    param($State, [string]$SettingsPath)
    $names = @()
    if ($null -eq $State) { return @() }
    $owned = Get-ChromaDictValue $State 'ownedSchemes'
    if (-not $owned) { return @() }
    foreach ($entry in @($owned)) {
        $path = [string](Get-ChromaDictValue $entry 'settingsPath')
        if ($path -cne $SettingsPath) { continue }
        $list = Get-ChromaDictValue $entry 'names'
        foreach ($name in @($list)) {
            if ($name) { $names += [string]$name }
        }
    }
    return $names
}

function Add-ChromaOwnedScheme {
    param($OwnedList, [string]$SettingsPath, [string]$SchemeName)
    $list = New-Object System.Collections.Generic.List[psobject]
    $found = $false
    foreach ($entry in @($OwnedList)) {
        $path = [string](Get-ChromaDictValue $entry 'settingsPath')
        $names = New-Object System.Collections.Generic.List[string]
        $existing = Get-ChromaDictValue $entry 'names'
        $has = $false
        foreach ($name in @($existing)) {
            if ($name) {
                $names.Add([string]$name)
                if ([string]$name -ceq $SchemeName -and $path -ceq $SettingsPath) { $has = $true }
            }
        }
        if ($path -ceq $SettingsPath) {
            $found = $true
            if (-not $has) { $names.Add($SchemeName) }
        }
        $item = New-Object System.Collections.Specialized.OrderedDictionary
        $item.Add('settingsPath', $path)
        $item.Add('names', $names.ToArray())
        $list.Add($item)
    }
    if (-not $found) {
        $item = New-Object System.Collections.Specialized.OrderedDictionary
        $item.Add('settingsPath', $SettingsPath)
        $item.Add('names', @($SchemeName))
        $list.Add($item)
    }
    return $list
}

function Remove-ChromaOwnedScheme {
    param($OwnedList, [string]$SettingsPath, [string]$SchemeName)
    $list = New-Object System.Collections.Generic.List[psobject]
    foreach ($entry in @($OwnedList)) {
        $path = [string](Get-ChromaDictValue $entry 'settingsPath')
        $names = New-Object System.Collections.Generic.List[string]
        foreach ($name in @(Get-ChromaDictValue $entry 'names')) {
            if (-not $name) { continue }
            if ($path -ceq $SettingsPath -and [string]$name -ceq $SchemeName) { continue }
            $names.Add([string]$name)
        }
        if ($names.Count -eq 0) { continue }
        $item = New-Object System.Collections.Specialized.OrderedDictionary
        $item.Add('settingsPath', $path)
        $item.Add('names', $names.ToArray())
        $list.Add($item)
    }
    return $list
}

function Get-ChromaOwnedNamesFromList {
    param($OwnedList, [string]$SettingsPath)
    $names = @()
    foreach ($entry in @($OwnedList)) {
        if ($null -eq $entry) { continue }
        $path = [string](Get-ChromaDictValue $entry 'settingsPath')
        if ($path -cne $SettingsPath) { continue }
        foreach ($name in @(Get-ChromaDictValue $entry 'names')) {
            if ($name) { $names += [string]$name }
        }
    }
    return $names
}

function Get-ChromaOwnedWindowThemeNames {
    param($State, [string]$SettingsPath)
    if ($null -eq $State) { return @() }
    return @(Get-ChromaOwnedNamesFromList -OwnedList (Get-ChromaDictValue $State 'ownedWindowThemes') -SettingsPath $SettingsPath)
}

function Add-ChromaOwnedWindowTheme {
    param($OwnedList, [string]$SettingsPath, [string]$ThemeName)
    return (Add-ChromaOwnedScheme -OwnedList $OwnedList -SettingsPath $SettingsPath -SchemeName $ThemeName)
}

function Remove-ChromaOwnedWindowTheme {
    param($OwnedList, [string]$SettingsPath, [string]$ThemeName)
    return (Remove-ChromaOwnedScheme -OwnedList $OwnedList -SettingsPath $SettingsPath -SchemeName $ThemeName)
}

function Test-ChromaManifestFile {
    param([string]$Path)
    try { return [System.IO.File]::Exists($Path) }
    catch { return $false }
}

function Test-ChromaModuleVersionName {
    param([string]$Name)
    # PowerShell loads a version subfolder only when the name parses as [version].
    if (-not $Name) { return $false }
    $parsed = [version]'0.0'
    return [version]::TryParse($Name, [ref]$parsed)
}

function Test-ChromaModuleOnPath {
    if (-not $env:PSModulePath) { return $false }
    $separator = [System.IO.Path]::PathSeparator
    foreach ($root in $env:PSModulePath.Split($separator)) {
        if (-not $root) { continue }
        $direct = Join-Path $root (Join-Path 'Chroma' 'Chroma.psd1')
        # File.Exists returns false when the directory is unreadable. Test-Path throws.
        if (Test-ChromaManifestFile $direct) { return $true }
        $versioned = Join-Path $root 'Chroma'
        try {
            if (-not [System.IO.Directory]::Exists($versioned)) { continue }
            foreach ($dir in @([System.IO.Directory]::GetDirectories($versioned))) {
                $name = [System.IO.Path]::GetFileName($dir)
                if (-not (Test-ChromaModuleVersionName $name)) { continue }
                if (Test-ChromaManifestFile (Join-Path $dir 'Chroma.psd1')) { return $true }
            }
        }
        catch { }
    }
    return $false
}

function Get-ChromaCheckoutTip {
    if (Test-ChromaModuleOnPath) { return '' }
    return 'Chroma is running from a path that is not on PSModulePath. Run .\install.ps1 or chroma install so new tabs can find chroma.'
}

function Get-ChromaClearTip {
    param([AllowNull()][string]$PreviousSlug, [AllowNull()][string]$NextTone)
    if (-not $PreviousSlug -or -not $NextTone) { return '' }
    $previous = Resolve-ChromaThemeRecord -Slug $PreviousSlug
    if (-not $previous) { return '' }
    $previousTone = [string]$previous.Tone
    if (-not $previousTone) { return '' }
    if ($previousTone -ceq [string]$NextTone) { return '' }
    return 'Tip: run cls to clear text drawn in the previous theme''s colors.'
}

function Get-ChromaUndoModuleWarning {
    if (Test-ChromaModuleOnPath) { return '' }
    $manifest = Get-ChromaModuleManifestPath
    $escaped = $manifest.Replace("'", "''")
    return ("After this, new tabs won't know chroma. Run chroma install first, or Import-Module '" + $escaped + "' to get it back.")
}

function Get-ChromaProfileLine {
    # -PassThru makes a missing module return nothing, so Import-ChromaSession never runs.
    # The marker stays on the line so a later apply or undo can find an older marked line too.
    $marker = ' ' + $script:ChromaProfileMarker
    if (Test-ChromaModuleOnPath) {
        return ('if (Import-Module Chroma -PassThru -ErrorAction SilentlyContinue) { Import-ChromaSession }' + $marker)
    }
    $manifest = Get-ChromaModuleManifestPath
    $escaped = $manifest.Replace("'", "''")
    return ("if (Import-Module -Name '" + $escaped + "' -PassThru -ErrorAction SilentlyContinue) { Import-ChromaSession }" + $marker)
}

function Split-ChromaLines {
    param([AllowEmptyString()][string]$Text)
    $newline = Get-ChromaNewline $Text
    if (-not $Text) {
        return [pscustomobject]@{ Lines = @(); Newline = "`n"; EndsWithNewline = $false }
    }
    $normalized = $Text -replace "`r`n", "`n" -replace "`r", "`n"
    $ends = $normalized.EndsWith("`n")
    $parts = $normalized.Split([char]10)
    if ($ends -and $parts.Length -gt 0) {
        $parts = $parts[0..($parts.Length - 2)]
    }
    return [pscustomobject]@{ Lines = @($parts); Newline = $newline; EndsWithNewline = $ends }
}

function Join-ChromaLines {
    param([string[]]$Lines, [string]$Newline, [bool]$EndsWithNewline)
    if ($Lines.Count -eq 0) { return '' }
    $text = [string]::Join($Newline, $Lines)
    if ($EndsWithNewline -and -not $text.EndsWith($Newline)) {
        $text += $Newline
    }
    return $text
}

function Set-ChromaProfileContent {
    param([AllowEmptyString()][string]$Text, [string]$Line)
    $split = Split-ChromaLines $Text
    $kept = @()
    foreach ($existing in @($split.Lines)) {
        if ($existing -match [regex]::Escape($script:ChromaProfileMarker)) { continue }
        $kept += $existing
    }
    $kept += $Line
    return (Join-ChromaLines -Lines $kept -Newline $split.Newline -EndsWithNewline $true)
}

function Remove-ChromaProfileContent {
    param([AllowEmptyString()][string]$Text, [string]$ExpectedLine)
    $split = Split-ChromaLines $Text
    $kept = @()
    $removed = $false
    $conflict = $false
    foreach ($existing in @($split.Lines)) {
        if ($existing -match [regex]::Escape($script:ChromaProfileMarker)) {
            if ($existing -ceq $ExpectedLine) {
                $removed = $true
                continue
            }
            $conflict = $true
            $kept += $existing
            continue
        }
        $kept += $existing
    }
    $newText = ''
    if ($kept.Count -gt 0) {
        $newText = Join-ChromaLines -Lines $kept -Newline $split.Newline -EndsWithNewline $split.EndsWithNewline
    }
    return [pscustomobject]@{ Text = $newText; Removed = $removed; Conflict = $conflict }
}

function Get-ChromaProfileTargets {
    param([switch]$CurrentOnly)
    $edition = Get-ChromaEdition
    $desktop = $env:CHROMA_PROFILE_DESKTOP
    $core = $env:CHROMA_PROFILE_CORE
    if ((-not $desktop -or -not $core) -and (Test-ChromaWindows)) {
        $docs = [Environment]::GetFolderPath('MyDocuments')
        if (-not $desktop) { $desktop = (Join-Path $docs (Join-Path 'WindowsPowerShell' 'Microsoft.PowerShell_profile.ps1')) }
        if (-not $core) { $core = (Join-Path $docs (Join-Path 'PowerShell' 'Microsoft.PowerShell_profile.ps1')) }
    }
    if (-not $core -and -not (Test-ChromaWindows)) {
        $core = (Join-Path (Join-Path (Join-Path $HOME '.config') 'powershell') 'Microsoft.PowerShell_profile.ps1')
    }
    $targets = @()
    if ($CurrentOnly) {
        if ($edition -eq 'Desktop') {
            if ($desktop) { $targets += [pscustomobject]@{ Edition = 'Desktop'; Path = $desktop } }
        }
        elseif ($core) {
            $targets += [pscustomobject]@{ Edition = 'Core'; Path = $core }
        }
        return $targets
    }
    if ($desktop) { $targets += [pscustomobject]@{ Edition = 'Desktop'; Path = $desktop } }
    if ($core -and ($core -cne $desktop)) { $targets += [pscustomobject]@{ Edition = 'Core'; Path = $core } }
    return $targets
}

function Get-ChromaSettingsPaths {
    if ($env:CHROMA_SETTINGS_PATH) { return @($env:CHROMA_SETTINGS_PATH) }
    if (-not (Test-ChromaWindows)) { return @() }
    $local = $env:LOCALAPPDATA
    if (-not $local) { return @() }
    $candidates = @(
        (Join-Path $local (Join-Path 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState' 'settings.json')),
        (Join-Path $local (Join-Path 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState' 'settings.json')),
        (Join-Path $local (Join-Path 'Microsoft\Windows Terminal' 'settings.json'))
    )
    $found = @()
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { $found += $candidate }
    }
    return $found
}

function Test-ChromaPackagedSettings {
    param([string]$Path)
    return $Path -match 'Packages[\\/]Microsoft\.WindowsTerminal'
}

function Get-ChromaNormalizedAssetName {
    param([string]$Relative)
    $leaf = [System.IO.Path]::GetFileName(($Relative -replace '\\', '/'))
    $ext = [System.IO.Path]::GetExtension($leaf).ToLowerInvariant()
    $base = [System.IO.Path]::GetFileNameWithoutExtension($leaf)
    return ($base + $ext)
}

function Get-ChromaBackgroundPlan {
    param([string]$SettingsPath, [string]$Slug, [string]$Relative, [string]$ThemeDirectory)
    $source = Resolve-ChromaAssetFile -ThemeDirectory $ThemeDirectory -Relative $Relative
    $fileName = Get-ChromaNormalizedAssetName $Relative
    $parent = Split-Path -Parent $SettingsPath
    $destDir = Join-Path (Join-Path $parent 'chroma') $Slug
    $destFile = Join-Path $destDir $fileName
    if (Test-ChromaPackagedSettings $SettingsPath) {
        $reference = 'ms-appdata:///Local/chroma/' + $Slug + '/' + $fileName
    }
    else {
        $reference = $destFile
    }
    return [pscustomobject]@{
        Source      = $source
        Destination = $destFile
        Directory   = $destDir
        Reference   = $reference
    }
}
