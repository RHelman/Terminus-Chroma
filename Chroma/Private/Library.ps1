function Get-ChromaLiteralDirectories {
    param([Parameter(Mandatory = $true)][string]$Path)
    # Get-ChildItem -LiteralPath still treats * as a wildcard when a sibling
    # directory matches. A path that contains *, ?, or [ is listed with
    # Directory.GetDirectories. Every other library path stays on Get-ChildItem.
    $wild = $Path.IndexOf([char]'*') -ge 0 -or $Path.IndexOf([char]'?') -ge 0 -or $Path.IndexOf([char]'[') -ge 0
    if (-not $wild) {
        return @(Get-ChildItem -LiteralPath $Path -Force -Directory -ErrorAction SilentlyContinue)
    }
    $dirs = New-Object System.Collections.Generic.List[object]
    try {
        foreach ($full in @([System.IO.Directory]::GetDirectories($Path))) {
            $dirs.Add([pscustomobject]@{
                    Name     = [System.IO.Path]::GetFileName($full)
                    FullName = $full
                })
        }
    }
    catch { return @() }
    return @($dirs.ToArray())
}

function Get-ChromaThemeFilesIn {
    param([string]$Root, [string]$Source, [bool]$Nested, [switch]$ReportUnreadable, [switch]$Quiet)
    $found = @()
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    if ($Nested) {
        foreach ($dir in @(Get-ChromaLiteralDirectories -Path $Root)) {
            # A staging or set-aside folder starts with '.'. It is not a slug.
            if ($dir.Name.StartsWith('.', [System.StringComparison]::Ordinal)) { continue }
            $entries = @()
            try {
                # -File -Filter returns nothing and does not throw when the
                # directory itself cannot be listed. -Force does throw, so a
                # mode 000 theme folder is reported instead of disappearing.
                $entries = @(Get-ChildItem -LiteralPath $dir.FullName -Force -ErrorAction Stop)
            }
            catch {
                if ($ReportUnreadable) {
                    $slug = ''
                    if ($dir.Name -match $script:ChromaSlugRegex) { $slug = $dir.Name }
                    $kind = 'read'
                    if (Test-ChromaAccessDeniedException $_.Exception) { $kind = 'folder' }
                    Add-ChromaSkippedThemeFile -Path $dir.FullName -FailedPath $dir.FullName -Detail ([string]$_.Exception.Message) -Kind $kind -Exception $_.Exception -Slug $slug -Quiet:$Quiet
                }
                continue
            }
            $files = @()
            foreach ($entry in $entries) {
                if ($null -eq $entry -or $entry.PSIsContainer) { continue }
                if ($entry.Name -like '*.tctheme.json') { $files += $entry }
            }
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

function Get-ChromaBundledThemesRoot {
    if ($env:CHROMA_THEMES_PATH) { return $env:CHROMA_THEMES_PATH }
    return (Join-Path (Get-ChromaRepoRoot) 'themes')
}

function Get-ChromaExamplesRoot {
    if ($env:CHROMA_EXAMPLES_PATH) { return $env:CHROMA_EXAMPLES_PATH }
    return (Join-Path (Get-ChromaRepoRoot) 'examples')
}

function Get-ChromaDiscoverableFiles {
    param([switch]$Quiet)
    $files = @()
    $files += @(Get-ChromaThemeFilesIn -Root (Get-ChromaExamplesRoot) -Source 'example' -Nested $false)
    $files += @(Get-ChromaThemeFilesIn -Root (Get-ChromaBundledThemesRoot) -Source 'bundled' -Nested $true -ReportUnreadable -Quiet:$Quiet)
    $files += @(Get-ChromaThemeFilesIn -Root (Get-ChromaLibraryPath) -Source 'installed' -Nested $true -ReportUnreadable -Quiet:$Quiet)
    return $files
}

function Get-ChromaSlugThemePath {
    param(
        [string]$Root,
        [Parameter(Mandatory = $true)][string]$Slug,
        [bool]$Nested
    )
    if (-not $Root) { return $null }
    if ($Slug -notmatch $script:ChromaSlugRegex) { return $null }
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $null }
    if (-not $Nested) {
        $flat = Join-Path $Root ($Slug + '.tctheme.json')
        if (Test-Path -LiteralPath $flat -PathType Leaf) { return $flat }
        return $null
    }
    $dir = Join-Path $Root $Slug
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return $null }
    $files = @(Get-ChildItem -LiteralPath $dir -File -Filter '*.tctheme.json' -ErrorAction SilentlyContinue)
    $preferred = $null
    foreach ($file in $files) {
        if ($file.BaseName -ceq $Slug) { $preferred = $file; break }
    }
    if (-not $preferred -and $files.Count -gt 0) { $preferred = $files[0] }
    if ($preferred) { return [string]$preferred.FullName }
    return $null
}

function Find-ChromaCurrentThemeName {
    param([Parameter(Mandatory = $true)][string]$Slug)
    # Installed replaces bundled, which replaces examples. Stop at the first
    # path whose metadata slug matches, and parse only that file. A miss does
    # not hash or read the rest of the catalog.
    $exitVariable = Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
    $hadExit = $null -ne $exitVariable
    $savedExit = $null
    if ($hadExit) { $savedExit = $exitVariable.Value }
    $savedKeep = [bool]$script:ChromaKeepExitCode
    $roots = @(
        @{ Root = (Get-ChromaLibraryPath); Nested = $true },
        @{ Root = (Get-ChromaBundledThemesRoot); Nested = $true },
        @{ Root = (Get-ChromaExamplesRoot); Nested = $false }
    )
    try {
        foreach ($root in $roots) {
            $path = $null
            try {
                $path = Get-ChromaSlugThemePath -Root ([string]$root.Root) -Slug $Slug -Nested ([bool]$root.Nested)
            }
            catch { continue }
            if (-not $path) { continue }
            $errorBefore = Get-ChromaErrorReferenceList
            $framesBefore = Get-ChromaErrorFrameSnapshots
            $doc = $null
            try {
                $doc = Read-ChromaThemeDocument -Path $path -RequireAsset
            }
            catch {
                Remove-ChromaCaughtErrorRecords -ErrorBefore $errorBefore -FramesBefore $framesBefore
                # The first file for this slug is the one chroma current would use.
                # A later copy must not supply a name or tone for it.
                $message = ''
                if ($_.Exception) { $message = [string]$_.Exception.Message }
                $kind = 'other'
                if (Test-ChromaInvalidThemeError $_) { $kind = 'invalid' }
                elseif ($message -like "Can't read '*") { $kind = 'read' }
                $detail = ''
                if ($_.Exception -and $_.Exception.Data -and $_.Exception.Data.Contains('ChromaVerbose')) {
                    $detail = [string]$_.Exception.Data['ChromaVerbose']
                }
                if (-not $detail) { $detail = $message }
                $failedPath = $path
                if ($message -match "^Can't read '(.+)'\.$") { $failedPath = $Matches[1] }
                return [pscustomobject]@{
                    Name       = ''
                    Tone       = ''
                    Unreadable = $true
                    Kind       = $kind
                    Path       = $path
                    FailedPath = $failedPath
                    Message    = $message
                    Detail     = $detail
                }
            }
            $meta = Get-ChromaDictValue $doc 'metadata'
            $fileSlug = [string](Get-ChromaDictValue $meta 'slug')
            if ($fileSlug -cne $Slug) { continue }
            return [pscustomobject]@{
                Name       = [string](Get-ChromaDictValue $meta 'name')
                Tone       = [string](Get-ChromaDictValue $meta 'tone')
                Unreadable = $false
            }
        }
        return $null
    }
    finally {
        $script:ChromaKeepExitCode = $savedKeep
        if ($hadExit) {
            $global:LASTEXITCODE = $savedExit
        }
        elseif (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore) {
            Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
        }
    }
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
    if ($name.Equals($Slug + '.tctheme.json', [System.StringComparison]::Ordinal)) { return $true }
    # A file that cannot be read has no slug inside it. The directory name is
    # the other identity the catalog uses when the file name is not the slug.
    $directory = [System.IO.Path]::GetDirectoryName($Path)
    if (-not $directory) { return $false }
    $parent = [System.IO.Path]::GetFileName($directory)
    if (-not $parent) { return $false }
    return $parent.Equals($Slug, [System.StringComparison]::Ordinal)
}

function Test-ChromaInvalidThemeError {
    param($ErrorRecord)
    # Strict JSON and schema failures are marked. Matching the sentence misses
    # "Expected true." and "Expected ':' after JSON key", and those then skip
    # the warning and -Json.
    if (-not $ErrorRecord -or -not $ErrorRecord.Exception) { return $false }
    if (Test-ChromaExceptionKind $ErrorRecord.Exception 'StrictJson') { return $true }
    if (Test-ChromaExceptionKind $ErrorRecord.Exception 'ThemeSchema') { return $true }
    return $false
}

function Test-ChromaEncodingSkipMessage {
    param([AllowEmptyString()][string]$Message)
    if (-not $Message) { return $false }
    if ($Message.StartsWith('Theme file starts with a UTF-8 BOM:')) { return $true }
    if ($Message.StartsWith('Theme file must be UTF-8 without a BOM:')) { return $true }
    if ($Message.StartsWith('Theme file is not valid UTF-8:')) { return $true }
    return $false
}

function Get-ChromaEmptyThemeListMessage {
    $root = Get-ChromaBundledThemesRoot
    return ("No themes found in '" + $root + "'. Reinstall Chroma to get the bundled themes back.")
}

function Get-ChromaEditionModuleDirectory {
    param([Parameter(Mandatory = $true)][string]$EditionFolder)
    $docs = ''
    try { $docs = Get-ChromaDocumentsPath }
    catch { return '' }
    if (-not $docs) { return '' }
    return (Join-Path $docs (Join-Path $EditionFolder (Join-Path 'Modules' 'Chroma')))
}

function Get-ChromaManifestVersionText {
    param([string]$Path)
    if (-not $Path) { return '' }
    $text = $null
    try { $text = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop }
    catch { return '' }
    if (-not $text) { return '' }
    $match = [regex]::Match($text, "ModuleVersion\s*=\s*'([^']+)'")
    if ($match.Success) { return $match.Groups[1].Value }
    $match = [regex]::Match($text, 'ModuleVersion\s*=\s*"([^"]+)"')
    if ($match.Success) { return $match.Groups[1].Value }
    return ''
}

function Get-ChromaInstalledEditionVersion {
    param([Parameter(Mandatory = $true)][string]$EditionFolder)
    $moduleDir = Get-ChromaEditionModuleDirectory -EditionFolder $EditionFolder
    if (-not $moduleDir) { return '' }
    $direct = Join-Path $moduleDir 'Chroma.psd1'
    if (Test-ChromaManifestFile $direct) {
        return (Get-ChromaManifestVersionText $direct)
    }
    if (-not (Test-Path -LiteralPath $moduleDir -PathType Container)) { return '' }
    $best = ''
    $bestVersion = $null
    foreach ($dir in @(Get-ChildItem -LiteralPath $moduleDir -Directory -ErrorAction SilentlyContinue)) {
        if ($null -eq $dir) { continue }
        if (-not (Test-ChromaModuleVersionName $dir.Name)) { continue }
        $manifest = Join-Path $dir.FullName 'Chroma.psd1'
        if (-not (Test-ChromaManifestFile $manifest)) { continue }
        $text = Get-ChromaManifestVersionText $manifest
        if (-not $text) { continue }
        $parsed = $null
        $parsedOk = $false
        try {
            $parsed = [version]$text
            $parsedOk = $true
        }
        catch {
            $parsedOk = $false
        }
        if (-not $best) {
            $best = $text
            if ($parsedOk) { $bestVersion = $parsed }
            continue
        }
        if ($parsedOk -and ($null -eq $bestVersion -or $parsed -gt $bestVersion)) {
            $bestVersion = $parsed
            $best = $text
        }
    }
    return $best
}

function Test-ChromaDesktopEditionInstalled {
    $version = Get-ChromaInstalledEditionVersion -EditionFolder 'WindowsPowerShell'
    if ($version) { return $true }
    return $false
}

function Get-ChromaDesktopModuleRoots {
    # Windows PowerShell 5.1 loads a module by name from these folders only.
    $roots = New-Object System.Collections.Generic.List[string]
    $docs = ''
    try { $docs = Get-ChromaDocumentsPath }
    catch { $docs = '' }
    if ($docs) {
        $roots.Add((Join-Path $docs (Join-Path 'WindowsPowerShell' 'Modules')))
    }
    if ($env:ProgramFiles) {
        $roots.Add((Join-Path ([string]$env:ProgramFiles) (Join-Path 'WindowsPowerShell' 'Modules')))
    }
    $windir = ''
    if ($env:windir) { $windir = [string]$env:windir }
    elseif ($env:SystemRoot) { $windir = [string]$env:SystemRoot }
    if ($windir) {
        $roots.Add((Join-Path $windir (Join-Path 'System32' (Join-Path 'WindowsPowerShell' (Join-Path 'v1.0' 'Modules')))))
    }
    return @($roots.ToArray())
}

function Test-ChromaNamedModulePresent {
    param([string]$ModulesRoot)
    if (-not $ModulesRoot) { return $false }
    $direct = Join-Path $ModulesRoot (Join-Path 'Chroma' 'Chroma.psd1')
    if (Test-ChromaManifestFile $direct) { return $true }
    $versioned = Join-Path $ModulesRoot 'Chroma'
    try {
        if (-not [System.IO.Directory]::Exists($versioned)) { return $false }
        foreach ($dir in @([System.IO.Directory]::GetDirectories($versioned))) {
            $name = [System.IO.Path]::GetFileName($dir)
            if (-not (Test-ChromaModuleVersionName $name)) { continue }
            if (Test-ChromaManifestFile (Join-Path $dir 'Chroma.psd1')) { return $true }
        }
    }
    catch { return $false }
    return $false
}

function Test-ChromaDesktopCanLoadByName {
    # Inside Windows PowerShell 5.1 the reminder would be talking to itself.
    if ((Get-ChromaEdition) -eq 'Desktop') { return $true }
    foreach ($root in @(Get-ChromaDesktopModuleRoots)) {
        if (Test-ChromaNamedModulePresent $root) { return $true }
    }
    return $false
}

function Get-ChromaEditionVersionMismatchMessage {
    $desktop = Get-ChromaInstalledEditionVersion -EditionFolder 'WindowsPowerShell'
    $core = Get-ChromaInstalledEditionVersion -EditionFolder 'PowerShell'
    if (-not $desktop -or -not $core) { return '' }
    $same = $false
    if ($desktop -ceq $core) {
        $same = $true
    }
    else {
        $leftOk = $false
        $rightOk = $false
        $left = $null
        $right = $null
        try {
            $left = [version]$desktop
            $leftOk = $true
        }
        catch { $leftOk = $false }
        try {
            $right = [version]$core
            $rightOk = $true
        }
        catch { $rightOk = $false }
        if ($leftOk -and $rightOk -and ($left -eq $right)) { $same = $true }
    }
    if (-not $same -and (Test-ChromaSameModuleVersion $desktop $core)) { $same = $true }
    if ($same) { return '' }
    return ("Windows PowerShell 5.1 has Chroma " + $desktop + " and PowerShell 7 has Chroma " + $core + ". To match them, run chroma install from PowerShell 7.")
}

function Test-ChromaSameModuleVersion {
    param([AllowNull()][string]$Left, [AllowNull()][string]$Right)
    # [version] treats a missing build as -1, so 1.0 and 1.0.0 would differ.
    # Missing parts are zeros here.
    if (-not $Left -or -not $Right) { return $false }
    $a = $null
    $b = $null
    try { $a = [version]$Left } catch { return $false }
    try { $b = [version]$Right } catch { return $false }
    $aBuild = $a.Build
    $bBuild = $b.Build
    $aRev = $a.Revision
    $bRev = $b.Revision
    if ($aBuild -lt 0) { $aBuild = 0 }
    if ($bBuild -lt 0) { $bBuild = 0 }
    if ($aRev -lt 0) { $aRev = 0 }
    if ($bRev -lt 0) { $bRev = 0 }
    if ($a.Major -ne $b.Major) { return $false }
    if ($a.Minor -ne $b.Minor) { return $false }
    if ($aBuild -ne $bBuild) { return $false }
    if ($aRev -ne $bRev) { return $false }
    return $true
}

function Test-ChromaCreatedProfileUntouched {
    param(
        $File,
        [string]$Path,
        [AllowEmptyString()][string]$RemovedText
    )
    # Old state has no creation record. A later edit, including one that left
    # the file empty, keeps the file.
    if (-not $File -or -not $Path) { return $false }
    if (-not [string]::IsNullOrEmpty($RemovedText)) { return $false }
    $created = Get-ChromaDictValue $File 'created'
    if ($null -eq $created -or -not [bool]$created) { return $false }
    $sizeValue = Get-ChromaDictValue $File 'size'
    if ($null -eq $sizeValue -or "$sizeValue" -eq '') { return $false }
    $writtenAt = Get-ChromaDictValue $File 'writtenAt'
    if ($null -eq $writtenAt -or "$writtenAt" -eq '') { return $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Path
    $size = [int64]0
    $ticks = [int64]0
    try {
        $size = [int64]$sizeValue
        $ticks = [int64]$writtenAt
    }
    catch { return $false }
    if ([int64]$item.Length -ne $size) { return $false }
    if ([int64]$item.LastWriteTimeUtc.Ticks -ne $ticks) { return $false }
    return $true
}

function Get-ChromaSkippedThemeLine {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Kind,
        [AllowEmptyString()][string]$Detail,
        [AllowEmptyString()][string]$FailedPath,
        [switch]$AccessDenied
    )
    if (Test-ChromaEncodingSkipMessage $Detail) {
        return ("Skipped theme file '" + $Path + "' because it isn't saved as UTF-8 without a BOM.")
    }
    if ($Kind -eq 'folder') {
        return ("Skipped theme folder '" + $Path + "' because access was denied.")
    }
    if ($Kind -eq 'read') {
        # An unreadable asset keeps the "its file" sentence. Access denied on
        # the theme file itself is the shorter line.
        $themeDenied = $AccessDenied -and ((-not $FailedPath) -or ($FailedPath -ceq $Path))
        if ($themeDenied) {
            return ("Skipped theme file '" + $Path + "' because access was denied.")
        }
        if ($FailedPath -and ($FailedPath -cne $Path)) {
            return ("Skipped theme file '" + $Path + "' because its file '" + $FailedPath + "' couldn't be read.")
        }
        return ("Skipped theme file '" + $Path + "' because it couldn't be read.")
    }
    if ($Kind -eq 'invalid') {
        $shown = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Path)
        return ("Skipped theme file '" + $Path + "' because it isn't a valid theme. For details, run chroma validate '" + $shown + "'.")
    }
    return ("Skipped theme file " + $Path + ": " + $Detail)
}

function Get-ChromaSkippedThemeHostLine {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Kind,
        [AllowEmptyString()][string]$Detail,
        [AllowEmptyString()][string]$FailedPath,
        [switch]$AccessDenied
    )
    # -Json uses these same words on one line. The host warning puts the
    # command on the next line, and both escape the path inside the command.
    if ($Kind -eq 'invalid') {
        $shown = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Path)
        return ("Skipped theme file '" + $Path + "' because it isn't a valid theme. For details, run:`n  chroma validate '" + $shown + "'")
    }
    return (Get-ChromaSkippedThemeLine -Path $Path -Kind $Kind -Detail $Detail -FailedPath $FailedPath -AccessDenied:$AccessDenied)
}

function Write-ChromaSkippedThemeDetail {
    param([AllowEmptyString()][string]$Detail)
    if (-not $Detail) { return }
    if (Test-ChromaVerboseRequested) { Write-Verbose -Message $Detail -Verbose }
}

function Add-ChromaSkippedThemeFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$FailedPath,
        [AllowEmptyString()][string]$Detail,
        [Parameter(Mandatory = $true)][string]$Kind,
        [AllowNull()]$Exception,
        [AllowEmptyString()][string]$Slug,
        [switch]$Quiet
    )
    $storedKind = $Kind
    if (Test-ChromaEncodingSkipMessage $Detail) { $storedKind = 'encoding' }
    $accessDenied = Test-ChromaAccessDeniedException $Exception
    if ($storedKind -eq 'folder') { $accessDenied = $true }
    $line = Get-ChromaSkippedThemeLine -Path $Path -Kind $storedKind -Detail $Detail -FailedPath $FailedPath -AccessDenied:$accessDenied
    $hostLine = Get-ChromaSkippedThemeHostLine -Path $Path -Kind $storedKind -Detail $Detail -FailedPath $FailedPath -AccessDenied:$accessDenied
    # Every skip line is stored so list and apply can put the same sentence in
    # -Json warnings. An encoding skip is not a read failure.
    $script:ChromaUnreadableThemeFiles.Add([pscustomobject]@{
            Path       = $Path
            FailedPath = $FailedPath
            Detail     = $Detail
            Kind       = $storedKind
            Line       = $line
            HostLine   = $hostLine
            Exception  = $Exception
            Slug       = $Slug
        })
    if ($Quiet) { return }
    Write-Warning $hostLine
    $encodingSkip = Test-ChromaEncodingSkipMessage $Detail
    if ($Kind -eq 'read' -or $Kind -eq 'invalid' -or $encodingSkip) {
        Write-ChromaSkippedThemeDetail $Detail
    }
}

function Get-ChromaUnreadableThemeFailure {
    param([Parameter(Mandatory = $true)][string]$Slug)
    foreach ($item in $script:ChromaUnreadableThemeFiles) {
        if ($null -eq $item) { continue }
        $kind = ''
        $kindProp = $item.PSObject.Properties['Kind']
        if ($kindProp) { $kind = [string]$kindProp.Value }
        if ($kind -and $kind -ne 'read' -and $kind -ne 'folder') { continue }
        $itemSlug = ''
        $slugProp = $item.PSObject.Properties['Slug']
        if ($slugProp -and $slugProp.Value) { $itemSlug = [string]$slugProp.Value }
        $matched = ($itemSlug -and ($itemSlug -ceq $Slug))
        if (-not $matched) {
            $matched = Test-ChromaThemeFileMatchesSlug -Path ([string]$item.Path) -Slug $Slug
        }
        if (-not $matched) { continue }
        $failedPath = [string]$item.FailedPath
        if (-not $failedPath) { $failedPath = [string]$item.Path }
        $ex = $null
        $exProp = $item.PSObject.Properties['Exception']
        if ($exProp) { $ex = $exProp.Value }
        if (-not $ex) { $ex = New-Object System.Exception ([string]$item.Detail) }
        $themePath = [string]$item.Path
        $themeDenied = (Test-ChromaAccessDeniedException $ex) -and ((-not $failedPath) -or ($failedPath -ceq $themePath))
        if ($kind -eq 'folder' -or $themeDenied) {
            $message = "Can't read theme '" + $Slug + "' because access was denied."
            if (-not (Test-ChromaAccessDeniedException $ex)) {
                $ex = New-Object System.UnauthorizedAccessException $message
                Set-ChromaExceptionOp -Exception $ex -Op 'read'
            }
            return [pscustomobject]@{ Message = $message; Exception = $ex }
        }
        $message = Get-ChromaFileAccessMessage -Action 'read' -Path $failedPath -Exception $ex
        return [pscustomobject]@{ Message = $message; Exception = $ex }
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
    $savedKeep = [bool]$script:ChromaKeepExitCode
    $map = New-Object System.Collections.Specialized.OrderedDictionary
    $failed = $false
    $script:ChromaUnreadableThemeFiles = New-Object System.Collections.Generic.List[object]
    try {
        $discovered = @(Get-ChromaDiscoverableFiles -Quiet:$Quiet)
        $keyParts = New-Object System.Collections.Generic.List[string]
        $payloads = New-Object System.Collections.Generic.List[object]
        foreach ($file in $discovered) {
            # A theme or asset that cannot be read is skipped. The other themes
            # still list and apply. Hashing sits in this try so one bad file
            # does not throw out of the whole catalog.
            $failedPath = [string]$file.Path
            $errorBefore = Get-ChromaErrorReferenceList
            $framesBefore = Get-ChromaErrorFrameSnapshots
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
                Remove-ChromaCaughtErrorRecords -ErrorBefore $errorBefore -FramesBefore $framesBefore
                $failed = $true
                Add-ChromaSkippedThemeFile -Path ([string]$file.Path) -FailedPath $failedPath -Detail ([string]$_.Exception.Message) -Kind 'read' -Exception $_.Exception -Quiet:$Quiet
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
            $errorBefore = Get-ChromaErrorReferenceList
            $framesBefore = Get-ChromaErrorFrameSnapshots
            try {
                $doc = Read-ChromaThemeDocument -Path $file.Path -Content $payload.Bytes -RequireAsset
            }
            catch {
                Remove-ChromaCaughtErrorRecords -ErrorBefore $errorBefore -FramesBefore $framesBefore
                $failed = $true
                $detail = [string]$_.Exception.Message
                $kind = 'other'
                if (Test-ChromaInvalidThemeError $_) { $kind = 'invalid' }
                Add-ChromaSkippedThemeFile -Path ([string]$file.Path) -FailedPath ([string]$file.Path) -Detail $detail -Kind $kind -Quiet:$Quiet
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
        $script:ChromaKeepExitCode = $savedKeep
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
    $parsed = $null
    try {
        $parsed = Read-ChromaStrictJson $file.Text
    }
    catch {
        Stop-Chroma 3 ("Chroma state file is invalid: " + $path + " " + $_.Exception.Message) -Exception $_.Exception -Kind StrictJson
    }
    if (-not ($parsed -is [System.Collections.IDictionary])) {
        Stop-Chroma 3 ("Chroma state file is invalid: " + $path)
    }
    return $parsed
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
