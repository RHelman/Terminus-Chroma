# Windows Terminal window themes arrived in 1.16. settings.json does not record
# the app version, so Chroma reads the install that owns each settings file.
# A version that cannot be confirmed is not guessed: the window theme is skipped.

$script:ChromaWindowThemeMinimum = [version]'1.16.0.0'
$script:ChromaAppxTimeoutMs = 8000
$script:ChromaTerminalVersionCacheDays = 7
$script:ChromaWindowThemeScope = 'The window theme is global. It recolors the tab row for every Windows Terminal profile, including Command Prompt and WSL. -CurrentOnly does not limit it.'
$script:ChromaWindowThemeUnknown = 'Skipped the window theme because the Windows Terminal version could not be confirmed. Themes were not written. Windows Terminal 1.16 or newer is required. Pass -NoWindowTheme to skip this check without a warning.'
# Per-user package registrations. Subkey names are package full names
# (Name_Version_Architecture_ResourceId_PublisherId). Get-AppxPackage reads this key.
# https://learn.microsoft.com/windows/apps/desktop/modernize/package-identity-overview
$script:ChromaAppxRepositoryKey = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'

# CascadiaSettingsSerialization.cpp builtinThemes (microsoft/terminal main, 2026-10-11).
$script:ChromaBuiltInWindowThemes = @(
    'system',
    'light',
    'dark',
    'legacySystem',
    'legacyLight',
    'legacyDark'
)

function Get-ChromaMixedChannel {
    param([int]$From, [int]$Toward, [int]$Percent)
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    # Half away from zero, then integer division. PowerShell's [int] cast rounds,
    # and / is floating division, so the remainder is dropped with modulo.
    # tools/design/check.py uses the same formula.
    $sum = ($From * (100 - $Percent)) + ($Toward * $Percent) + 50
    $rounded = [int](($sum - ($sum % 100)) / 100)
    if ($rounded -lt 0) { return 0 }
    if ($rounded -gt 255) { return 255 }
    return $rounded
}

function Get-ChromaMixedHex {
    param(
        [Parameter(Mandatory = $true)][string]$Background,
        [Parameter(Mandatory = $true)][string]$Foreground,
        [Parameter(Mandatory = $true)][int]$Percent
    )
    $from = ConvertTo-ChromaRgb $Background
    $toward = ConvertTo-ChromaRgb $Foreground
    $red = Get-ChromaMixedChannel -From $from.R -Toward $toward.R -Percent $Percent
    $green = Get-ChromaMixedChannel -From $from.G -Toward $toward.G -Percent $Percent
    $blue = Get-ChromaMixedChannel -From $from.B -Toward $toward.B -Percent $Percent
    return ('#{0:X2}{1:X2}{2:X2}' -f $red, $green, $blue)
}

function ConvertTo-ChromaTerminalVersion {
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $trimmed = $Text.Trim()
    # Three or four numeric parts only. "1.16" is not enough to confirm a build.
    $match = [regex]::Match($trimmed, '^(\d{1,5})\.(\d{1,5})\.(\d{1,5})(?:\.(\d{1,5}))?(?:[-+].*)?$')
    if (-not $match.Success) { return $null }
    $revision = '0'
    if ($match.Groups[4].Success) { $revision = $match.Groups[4].Value }
    $literal = $match.Groups[1].Value + '.' + $match.Groups[2].Value + '.' + $match.Groups[3].Value + '.' + $revision
    try { return [version]$literal } catch { return $null }
}

function Test-ChromaWindowThemeSupported {
    param($Version)
    if ($null -eq $Version) { return $false }
    $parsed = $Version
    if ($parsed -isnot [version]) { return $false }
    return ($parsed -ge $script:ChromaWindowThemeMinimum)
}

function Test-ChromaBuiltInWindowTheme {
    param([AllowNull()][string]$Name)
    if (-not $Name) { return $false }
    foreach ($builtIn in $script:ChromaBuiltInWindowThemes) {
        if ($builtIn -ceq $Name) { return $true }
    }
    return $false
}

function ConvertTo-ChromaPackageIdentityVersion {
    param([AllowNull()][string]$Name, [string]$Kind)
    if (-not $Name) { return $null }
    # Stable must not match Preview: the stable prefix is followed by a version, not "Preview_".
    $prefix = 'Microsoft\.WindowsTerminal_'
    if ($Kind -eq 'preview') { $prefix = 'Microsoft\.WindowsTerminalPreview_' }
    $pattern = '^' + $prefix + '(\d+\.\d+\.\d+\.\d+)_[A-Za-z0-9]+__8wekyb3d8bbwe$'
    $match = [regex]::Match($Name, $pattern)
    if (-not $match.Success) { return $null }
    return (ConvertTo-ChromaTerminalVersion $match.Groups[1].Value)
}

function ConvertTo-ChromaPackageFolderVersion {
    param([AllowNull()][string]$FolderName, [string]$Kind)
    return (ConvertTo-ChromaPackageIdentityVersion -Name $FolderName -Kind $Kind)
}

function ConvertTo-ChromaAppxIdentityVersion {
    param([AllowNull()][string]$Xml)
    if (-not $Xml) { return $null }
    $match = [regex]::Match($Xml, '<Identity\b[^>]*\bVersion="(\d+\.\d+\.\d+\.\d+)"')
    if (-not $match.Success) { return $null }
    return (ConvertTo-ChromaTerminalVersion $match.Groups[1].Value)
}

function Get-ChromaTerminalInstallKind {
    param([AllowNull()][string]$SettingsPath)
    if (-not $SettingsPath) { return $null }
    $normalized = $SettingsPath.Replace('\', '/')
    if ($normalized -match '(^|/)Packages/Microsoft\.WindowsTerminal_8wekyb3d8bbwe/') { return 'stable' }
    if ($normalized -match '(^|/)Packages/Microsoft\.WindowsTerminalPreview_8wekyb3d8bbwe/') { return 'preview' }
    if ($normalized -match '(^|/)Microsoft/Windows Terminal/settings\.json$') { return 'unpackaged' }
    return $null
}

function Select-ChromaSingleVersion {
    param([object[]]$Versions)
    $unique = @()
    foreach ($version in @($Versions)) {
        if ($null -eq $version -or $version -isnot [version]) { continue }
        $seen = $false
        foreach ($existing in $unique) {
            if ($existing -eq $version) { $seen = $true }
        }
        if (-not $seen) { $unique += $version }
    }
    if ($unique.Count -eq 1) { return $unique[0] }
    return $null
}

# An update can leave two package names for one install kind. Every listed
# version must be 1.16 or newer; then the highest is the install. Any older
# version, or no version, stays unknown. One version is returned as-is, even
# when it is older than 1.16, so the caller can report too-old.
function Select-ChromaRegistryVersion {
    param([object[]]$Versions)
    $unique = @()
    foreach ($version in @($Versions)) {
        if ($null -eq $version -or $version -isnot [version]) { continue }
        $seen = $false
        foreach ($existing in $unique) {
            if ($existing -eq $version) { $seen = $true }
        }
        if (-not $seen) { $unique += $version }
    }
    if ($unique.Count -eq 0) { return $null }
    if ($unique.Count -eq 1) { return $unique[0] }
    foreach ($version in $unique) {
        if (-not (Test-ChromaWindowThemeSupported $version)) { return $null }
    }
    $highest = $unique[0]
    for ($i = 1; $i -lt $unique.Count; $i++) {
        if ($unique[$i] -gt $highest) { $highest = $unique[$i] }
    }
    return $highest
}

function Get-ChromaPackagedVersionFromRoot {
    param([AllowNull()][string]$Root, [string]$Kind)
    if (-not $Root) { return $null }
    if (-not (Test-Path -LiteralPath $Root)) { return $null }
    $prefix = 'Microsoft.WindowsTerminal_'
    if ($Kind -eq 'preview') { $prefix = 'Microsoft.WindowsTerminalPreview_' }
    $dirs = @()
    try {
        $dirs = @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction Stop | Where-Object { $_.Name.StartsWith($prefix, [System.StringComparison]::Ordinal) })
    }
    catch {
        return $null
    }
    $parsed = @()
    foreach ($dir in $dirs) {
        $folderVersion = ConvertTo-ChromaPackageFolderVersion -FolderName $dir.Name -Kind $Kind
        if (-not $folderVersion) { continue }
        $manifestVersion = $null
        $manifestPath = Join-Path $dir.FullName 'AppxManifest.xml'
        $manifestExists = $false
        try { $manifestExists = [System.IO.File]::Exists($manifestPath) } catch { $manifestExists = $false }
        if ($manifestExists) {
            try {
                $xml = [System.IO.File]::ReadAllText($manifestPath)
                $manifestVersion = ConvertTo-ChromaAppxIdentityVersion $xml
            }
            catch {
                # The folder name is the package version. An unreadable manifest does not contradict it.
                $manifestVersion = $folderVersion
            }
            if (-not $manifestVersion -or $manifestVersion -ne $folderVersion) { continue }
        }
        $parsed += $folderVersion
    }
    return (Select-ChromaSingleVersion $parsed)
}

function Get-ChromaAppxProbeMode {
    param([string]$Edition, $Version)
    if (-not $Edition) {
        $Edition = ''
        if ($PSVersionTable -and $PSVersionTable.PSEdition) { $Edition = [string]$PSVersionTable.PSEdition }
    }
    if (-not $Version -and $PSVersionTable) { $Version = $PSVersionTable.PSVersion }
    $major = 0
    if ($Version) { $major = [int]$Version.Major }
    # pwsh loads Get-AppxPackage through the Windows PowerShell compatibility layer, which can
    # run past a short timeout. Core goes straight to powershell.exe. 5.1 calls the cmdlet.
    if ($Edition -eq 'Core' -or $major -ge 6) { return 'process' }
    return 'inproc'
}

function Get-ChromaAppxPackageVersion {
    param([Parameter(Mandatory = $true)][string]$PackageName)
    if (-not (Test-ChromaWindows)) { return $null }
    if ($PackageName -notmatch '^[A-Za-z0-9.]+$') { return $null }
    if ((Get-ChromaAppxProbeMode) -eq 'inproc') {
        $cmd = Get-Command -Name Get-AppxPackage -ErrorAction SilentlyContinue
        if ($cmd) { return (Invoke-ChromaTimedAppxVersion -PackageName $PackageName) }
        return $null
    }
    $powershell = $null
    if ($env:SystemRoot) {
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    }
    if (-not $powershell -or -not (Test-Path -LiteralPath $powershell)) { return $null }
    return (Invoke-ChromaTimedAppxProcess -PowerShellPath $powershell -PackageName $PackageName)
}

function Invoke-ChromaTimedAppxVersion {
    param([string]$PackageName)
    $ps = $null
    try {
        $ps = [powershell]::Create()
        $null = $ps.AddScript({
            param($Name)
            $pkg = @(Get-AppxPackage -Name $Name -ErrorAction SilentlyContinue)
            if ($pkg.Count -lt 1 -or $null -eq $pkg[0]) { return $null }
            return [string]$pkg[0].Version
        }).AddArgument($PackageName)
        $handle = $ps.BeginInvoke()
        if (-not $handle.AsyncWaitHandle.WaitOne($script:ChromaAppxTimeoutMs)) {
            try { $ps.Stop() } catch { }
            return $null
        }
        $result = @($ps.EndInvoke($handle))
        if ($result.Count -lt 1 -or $null -eq $result[0]) { return $null }
        return (ConvertTo-ChromaTerminalVersion ([string]$result[0]))
    }
    catch {
        return $null
    }
    finally {
        if ($ps) { $ps.Dispose() }
    }
}

function Invoke-ChromaTimedAppxProcess {
    param([string]$PowerShellPath, [string]$PackageName)
    $proc = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $PowerShellPath
        $psi.Arguments = '-NoProfile -NonInteractive -Command "Get-AppxPackage -Name ''' + $PackageName + ''' | Select-Object -First 1 -ExpandProperty Version"'
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        if (-not $proc.Start()) { return $null }
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $null = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($script:ChromaAppxTimeoutMs)) {
            try { $proc.Kill() } catch { }
            return $null
        }
        try { $proc.WaitForExit() } catch { }
        $text = ''
        try { $text = [string]$stdout.Result } catch { $text = '' }
        return (ConvertTo-ChromaTerminalVersion $text.Trim())
    }
    catch {
        return $null
    }
    finally {
        if ($proc) { $proc.Dispose() }
    }
}

function Get-ChromaAppxRepositoryPackageNames {
    if (-not (Test-ChromaWindows)) { return @() }
    $key = $script:ChromaAppxRepositoryKey
    $exists = $false
    try { $exists = Test-Path -LiteralPath $key } catch { return @() }
    if (-not $exists) { return @() }
    $names = @()
    try {
        foreach ($item in @(Get-ChildItem -LiteralPath $key -ErrorAction Stop)) {
            if ($item -and $item.PSChildName) { $names += [string]$item.PSChildName }
        }
    }
    catch {
        return @()
    }
    return $names
}

function Get-ChromaRegistryTerminalVersion {
    param([string]$Kind, [string[]]$PackageNames)
    if ($null -eq $PackageNames) { $PackageNames = @(Get-ChromaAppxRepositoryPackageNames) }
    $parsed = @()
    foreach ($name in @($PackageNames)) {
        $version = ConvertTo-ChromaPackageIdentityVersion -Name $name -Kind $Kind
        if ($version) { $parsed += $version }
    }
    return (Select-ChromaRegistryVersion $parsed)
}

function Test-ChromaStoreAliasPath {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return $false }
    $normalized = $Path.Replace('\', '/')
    return $normalized -match '(^|/)WindowsApps/'
}

function Get-ChromaFileVersion {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return $null }
    $exists = $false
    try { $exists = [System.IO.File]::Exists($Path) } catch { return $null }
    if (-not $exists) { return $null }
    try {
        $length = (Get-Item -LiteralPath $Path -Force).Length
        if ($length -le 0) { return $null }
        $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    }
    catch {
        return $null
    }
    $parsed = ConvertTo-ChromaTerminalVersion ([string]$info.FileVersion)
    if (-not $parsed) { $parsed = ConvertTo-ChromaTerminalVersion ([string]$info.ProductVersion) }
    return $parsed
}

function Get-ChromaExecutableVersion {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return $null }
    if (Test-ChromaStoreAliasPath $Path) { return $null }
    return (Get-ChromaFileVersion $Path)
}

function Get-ChromaProcessExecutablePath {
    param($Process)
    if ($null -eq $Process) { return $null }
    try { return [string]$Process.Path } catch { return $null }
}

function Test-ChromaPackageExecutablePath {
    param([AllowNull()][string]$Path, [string]$Kind)
    if (-not $Path) { return $false }
    $normalized = $Path.Replace('\', '/')
    if ($Kind -eq 'preview') {
        return $normalized -match '/Microsoft\.WindowsTerminalPreview_[^/]+/'
    }
    if ($normalized -match '/Microsoft\.WindowsTerminalPreview_') { return $false }
    return $normalized -match '/Microsoft\.WindowsTerminal_[^/]+/'
}

function Get-ChromaWindowsTerminalProcesses {
    if (-not (Test-ChromaWindows)) { return @() }
    $procs = @()
    try {
        $procs = @(Get-Process -Name 'WindowsTerminal' -ErrorAction SilentlyContinue)
    }
    catch {
        return @()
    }
    $rows = @()
    foreach ($proc in @($procs)) {
        if ($null -eq $proc) { continue }
        $path = Get-ChromaProcessExecutablePath $proc
        if ($path) { $rows += [pscustomobject]@{ Path = $path } }
    }
    return $rows
}

function Get-ChromaRunningTerminalVersion {
    param([string]$Kind, [object[]]$Processes)
    if ($null -eq $Processes) { $Processes = @(Get-ChromaWindowsTerminalProcesses) }
    $found = @()
    foreach ($proc in @($Processes)) {
        if ($null -eq $proc) { continue }
        $path = Get-ChromaProcessExecutablePath $proc
        if (-not (Test-ChromaPackageExecutablePath -Path $path -Kind $Kind)) { continue }
        $found += (Get-ChromaFileVersion $path)
    }
    return (Select-ChromaSingleVersion $found)
}

function Get-ChromaUnpackagedTerminalCandidates {
    $paths = New-Object System.Collections.Generic.List[string]
    if ($env:ProgramFiles) { $paths.Add((Join-Path $env:ProgramFiles 'Windows Terminal\WindowsTerminal.exe')) }
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) { $paths.Add((Join-Path $pf86 'Windows Terminal\WindowsTerminal.exe')) }
    if ($env:LOCALAPPDATA) { $paths.Add((Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\WindowsTerminal.exe')) }
    if ($HOME) { $paths.Add((Join-Path $HOME 'scoop\apps\windows-terminal\current\WindowsTerminal.exe')) }
    foreach ($name in @('WindowsTerminal.exe', 'wt.exe')) {
        $cmds = @(Get-Command -Name $name -ErrorAction SilentlyContinue -CommandType Application)
        foreach ($cmd in $cmds) {
            $source = ''
            if ($cmd.Source) { $source = [string]$cmd.Source }
            elseif ($cmd.Path) { $source = [string]$cmd.Path }
            if ($source) { $paths.Add($source) }
        }
    }
    return @($paths.ToArray())
}

function Get-ChromaUnpackagedTerminalVersion {
    param([string[]]$Candidates)
    if ($null -eq $Candidates) { $Candidates = @(Get-ChromaUnpackagedTerminalCandidates) }
    $found = @()
    foreach ($path in @($Candidates)) {
        $found += (Get-ChromaExecutableVersion $path)
    }
    return (Select-ChromaSingleVersion $found)
}

function New-ChromaTerminalVersionResult {
    param([string]$Status, $Version, [string]$Detail, [string]$Source)
    return [pscustomobject]@{
        Status  = $Status
        Version = $Version
        Detail  = $Detail
        Source  = $Source
    }
}

function Get-ChromaPackagedVersionSource {
    param([string]$Kind)
    $registry = $null
    try { $registry = Get-ChromaRegistryTerminalVersion -Kind $Kind } catch { $registry = $null }
    if ($registry) { return [pscustomobject]@{ Version = $registry; Source = 'registry' } }
    $running = $null
    try { $running = Get-ChromaRunningTerminalVersion -Kind $Kind } catch { $running = $null }
    if ($running) { return [pscustomobject]@{ Version = $running; Source = 'process' } }
    $root = $null
    if ($env:ProgramFiles) { $root = Join-Path $env:ProgramFiles 'WindowsApps' }
    $fromFolder = $null
    try { $fromFolder = Get-ChromaPackagedVersionFromRoot -Root $root -Kind $Kind } catch { $fromFolder = $null }
    if ($fromFolder) { return [pscustomobject]@{ Version = $fromFolder; Source = 'packageFolder' } }
    $packageName = 'Microsoft.WindowsTerminal'
    if ($Kind -eq 'preview') { $packageName = 'Microsoft.WindowsTerminalPreview' }
    $appx = $null
    try { $appx = Get-ChromaAppxPackageVersion -PackageName $packageName } catch { $appx = $null }
    if ($appx) { return [pscustomobject]@{ Version = $appx; Source = 'appx' } }
    return $null
}

function Get-ChromaWindowsTerminalVersion {
    param([AllowNull()][string]$SettingsPath)
    $unknown = $script:ChromaWindowThemeUnknown
    if ($env:CHROMA_WT_VERSION) {
        $parsed = ConvertTo-ChromaTerminalVersion $env:CHROMA_WT_VERSION
        if (-not $parsed) {
            return (New-ChromaTerminalVersionResult -Status 'unknown' -Version $null -Source '' -Detail ("Skipped the window theme because CHROMA_WT_VERSION '" + $env:CHROMA_WT_VERSION + "' is not a Major.Minor.Build[.Revision] version. The version was not guessed, and themes were not written."))
        }
        if (Test-ChromaWindowThemeSupported $parsed) {
            return (New-ChromaTerminalVersionResult -Status 'supported' -Version $parsed -Source 'environment' -Detail '')
        }
        return (New-ChromaTerminalVersionResult -Status 'too-old' -Version $parsed -Source 'environment' -Detail ("Skipped the window theme because Windows Terminal " + $parsed.ToString() + " is older than 1.16. Themes were not written."))
    }
    $kind = Get-ChromaTerminalInstallKind $SettingsPath
    if (-not $kind -or -not (Test-ChromaWindows)) {
        return (New-ChromaTerminalVersionResult -Status 'unknown' -Version $null -Source '' -Detail $unknown)
    }
    $found = $null
    try {
        if ($kind -eq 'unpackaged') {
            $version = Get-ChromaUnpackagedTerminalVersion
            if ($version) { $found = [pscustomobject]@{ Version = $version; Source = 'unpackaged' } }
        }
        else {
            $found = Get-ChromaPackagedVersionSource -Kind $kind
        }
    }
    catch {
        $found = $null
    }
    if (-not $found -or -not $found.Version) {
        return (New-ChromaTerminalVersionResult -Status 'unknown' -Version $null -Source '' -Detail $unknown)
    }
    if (-not (Test-ChromaWindowThemeSupported $found.Version)) {
        return (New-ChromaTerminalVersionResult -Status 'too-old' -Version $found.Version -Source ([string]$found.Source) -Detail ("Skipped the window theme because Windows Terminal " + $found.Version.ToString() + " is older than 1.16. Themes were not written."))
    }
    return (New-ChromaTerminalVersionResult -Status 'supported' -Version $found.Version -Source ([string]$found.Source) -Detail '')
}

function Get-ChromaUtcNow {
    return [datetime]::UtcNow
}

function Get-ChromaCacheEntries {
    param($Cache)
    $list = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Cache) { return ,$list.ToArray() }
    # A dictionary is one entry. @() would enumerate its keys, so handle it before arrays.
    if ($Cache -is [System.Collections.IDictionary]) {
        $list.Add($Cache)
        return ,$list.ToArray()
    }
    $items = $Cache
    if ($Cache -isnot [System.Array] -and -not ($Cache -is [System.Collections.IList])) {
        $items = ,$Cache
    }
    foreach ($entry in $items) {
        if ($null -eq $entry) { continue }
        if ($entry -is [System.Array]) {
            foreach ($inner in $entry) {
                if ($null -ne $inner) { $list.Add($inner) }
            }
            continue
        }
        $list.Add($entry)
    }
    return ,$list.ToArray()
}

function New-ChromaTerminalVersionCacheEntry {
    param([string]$SettingsPath, [string]$Kind, [version]$Version, [string]$Source, [datetime]$DetectedAt)
    $entry = New-Object System.Collections.Specialized.OrderedDictionary
    $entry.Add('settingsPath', $SettingsPath)
    $entry.Add('kind', $Kind)
    $entry.Add('version', $Version.ToString())
    $entry.Add('source', $Source)
    $entry.Add('detectedAt', $DetectedAt.ToUniversalTime().ToString('o'))
    return $entry
}

function Get-ChromaTerminalVersionCacheEntry {
    param($Cache, [string]$SettingsPath, [string]$Kind, [datetime]$Now)
    if (-not $SettingsPath -or -not $Kind) { return $null }
    if (-not $Now) { $Now = Get-ChromaUtcNow }
    foreach ($entry in (Get-ChromaCacheEntries $Cache)) {
        if ($null -eq $entry) { continue }
        $path = [string](Get-ChromaDictValue $entry 'settingsPath')
        $entryKind = [string](Get-ChromaDictValue $entry 'kind')
        if ($path -cne $SettingsPath -or $entryKind -cne $Kind) { continue }
        $version = ConvertTo-ChromaTerminalVersion ([string](Get-ChromaDictValue $entry 'version'))
        if (-not (Test-ChromaWindowThemeSupported $version)) { continue }
        $stampText = [string](Get-ChromaDictValue $entry 'detectedAt')
        $stamp = $null
        try {
            $stamp = [datetime]::Parse($stampText, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        }
        catch {
            continue
        }
        $age = $Now.ToUniversalTime() - $stamp.ToUniversalTime()
        if ($age.TotalDays -ge $script:ChromaTerminalVersionCacheDays) { return $null }
        return $entry
    }
    return $null
}

function Set-ChromaTerminalVersionCacheEntry {
    param($Cache, [string]$SettingsPath, [string]$Kind, [version]$Version, [string]$Source, [datetime]$Now)
    $entries = Get-ChromaCacheEntries $Cache
    if (-not (Test-ChromaWindowThemeSupported $Version) -or -not $SettingsPath -or -not $Kind -or -not $Source) {
        return ,$entries
    }
    if (-not $Now) { $Now = Get-ChromaUtcNow }
    $list = New-Object System.Collections.Generic.List[object]
    $replaced = $false
    foreach ($entry in $entries) {
        if ($null -eq $entry) { continue }
        $path = [string](Get-ChromaDictValue $entry 'settingsPath')
        $entryKind = [string](Get-ChromaDictValue $entry 'kind')
        if ($path -ceq $SettingsPath -and $entryKind -ceq $Kind) {
            $list.Add((New-ChromaTerminalVersionCacheEntry -SettingsPath $SettingsPath -Kind $Kind -Version $Version -Source $Source -DetectedAt $Now))
            $replaced = $true
            continue
        }
        $existing = ConvertTo-ChromaTerminalVersion ([string](Get-ChromaDictValue $entry 'version'))
        if (-not (Test-ChromaWindowThemeSupported $existing)) { continue }
        $list.Add($entry)
    }
    if (-not $replaced) {
        $list.Add((New-ChromaTerminalVersionCacheEntry -SettingsPath $SettingsPath -Kind $Kind -Version $Version -Source $Source -DetectedAt $Now))
    }
    return ,$list.ToArray()
}

function Resolve-ChromaWindowsTerminalVersion {
    param($Cache, [AllowNull()][string]$SettingsPath)
    $entries = Get-ChromaCacheEntries $Cache
    if ($env:CHROMA_WT_VERSION) {
        $result = Get-ChromaWindowsTerminalVersion -SettingsPath $SettingsPath
        return [pscustomobject]@{ Result = $result; Cache = $entries }
    }
    $kind = Get-ChromaTerminalInstallKind $SettingsPath
    $cached = Get-ChromaTerminalVersionCacheEntry -Cache $entries -SettingsPath $SettingsPath -Kind $kind
    if ($cached) {
        $version = ConvertTo-ChromaTerminalVersion ([string](Get-ChromaDictValue $cached 'version'))
        $source = [string](Get-ChromaDictValue $cached 'source')
        $result = New-ChromaTerminalVersionResult -Status 'supported' -Version $version -Source $source -Detail ''
        return [pscustomobject]@{ Result = $result; Cache = $entries }
    }
    $result = Get-ChromaWindowsTerminalVersion -SettingsPath $SettingsPath
    if ($result.Status -eq 'supported' -and $kind -and $result.Source -and $result.Source -ne 'environment') {
        $entries = Set-ChromaTerminalVersionCacheEntry -Cache $entries -SettingsPath $SettingsPath -Kind $kind -Version $result.Version -Source ([string]$result.Source)
    }
    return [pscustomobject]@{ Result = $result; Cache = $entries }
}

function Format-ChromaWindowThemeText {
    param(
        [string]$ThemeName,
        [string]$TabRowBackground,
        [string]$TabUnfocusedBackground,
        [string]$TabRowUnfocusedBackground,
        [string]$ApplicationTheme,
        [string]$Indent,
        [string]$Unit,
        [string]$Newline
    )
    $child = $Indent + $Unit
    $grand = $child + $Unit
    $sb = New-Object System.Text.StringBuilder
    $null = $sb.Append('{')
    $null = $sb.Append($Newline + $child + (ConvertTo-ChromaJsonString 'name') + ': ' + (ConvertTo-ChromaJsonString $ThemeName) + ',')
    $null = $sb.Append($Newline + $child + (ConvertTo-ChromaJsonString 'tab') + ': {')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'background') + ': ' + (ConvertTo-ChromaJsonString 'terminalBackground') + ',')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'unfocusedBackground') + ': ' + (ConvertTo-ChromaJsonString $TabUnfocusedBackground))
    $null = $sb.Append($Newline + $child + '},')
    $null = $sb.Append($Newline + $child + (ConvertTo-ChromaJsonString 'tabRow') + ': {')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'background') + ': ' + (ConvertTo-ChromaJsonString $TabRowBackground) + ',')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'unfocusedBackground') + ': ' + (ConvertTo-ChromaJsonString $TabRowUnfocusedBackground))
    $null = $sb.Append($Newline + $child + '},')
    $null = $sb.Append($Newline + $child + (ConvertTo-ChromaJsonString 'window') + ': {')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'applicationTheme') + ': ' + (ConvertTo-ChromaJsonString $ApplicationTheme) + ',')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'useMica') + ': false')
    $null = $sb.Append($Newline + $child + '}')
    $null = $sb.Append($Newline + $Indent + '}')
    return $sb.ToString()
}

function Get-ChromaWindowThemeBlocker {
    param($Root, [string]$ThemeName, [string[]]$OwnedNames)
    $prop = Find-ChromaJsonProperty $Root 'theme'
    if ($prop -and $prop.Value.Kind -ne 'String') {
        return 'Skipped the window theme because settings.json theme is not a theme name. A custom theme value was left unchanged.'
    }
    if ($prop) {
        $current = [string]$prop.Value.Value
        $owned = $false
        foreach ($name in @($OwnedNames)) {
            if ($name -and ([string]$name -ceq $current)) { $owned = $true }
        }
        if (-not (Test-ChromaBuiltInWindowTheme $current) -and -not $owned) {
            return ("Skipped the window theme because settings.json theme is '" + $current + "', which is not a built-in Windows Terminal theme or a Chroma theme.")
        }
    }
    $themesProp = Find-ChromaJsonProperty $Root 'themes'
    if ($themesProp -and $themesProp.Value.Kind -ne 'Array') {
        Stop-Chroma 3 'settings.json property themes must be an array.'
    }
    if ($themesProp) {
        foreach ($element in @($themesProp.Value.Elements)) {
            if ($element.Kind -ne 'Object') { continue }
            $name = Get-ChromaJsonPropertyString $element 'name'
            if ($name -cne $ThemeName) { continue }
            $isOwned = $false
            foreach ($ownedName in @($OwnedNames)) {
                if ($ownedName -and ([string]$ownedName -ceq $ThemeName)) { $isOwned = $true }
            }
            if (-not $isOwned) {
                return ("Skipped the window theme because '" + $ThemeName + "' already exists in themes and was not created by Chroma.")
            }
        }
    }
    return $null
}

function New-ChromaWindowThemeJson {
    param($Plans)
    $results = New-Object System.Collections.Generic.List[object]
    foreach ($plan in @($Plans)) {
        if ($null -eq $plan) { continue }
        $row = New-Object System.Collections.Specialized.OrderedDictionary
        $row.Add('settings', [string]$plan.Path)
        $row.Add('written', [bool]$plan.WindowThemeWritten)
        $row.Add('name', [string]$plan.SchemeName)
        if ($plan.WindowThemeVersion) { $row.Add('version', [string]$plan.WindowThemeVersion) }
        if ($plan.WindowThemeSource) { $row.Add('source', [string]$plan.WindowThemeSource) }
        if ($plan.WindowThemeReason) { $row.Add('reason', [string]$plan.WindowThemeReason) }
        $results.Add($row)
    }
    $payload = New-Object System.Collections.Specialized.OrderedDictionary
    $payload.Add('scope', $script:ChromaWindowThemeScope)
    $payload.Add('results', $results.ToArray())
    return $payload
}
