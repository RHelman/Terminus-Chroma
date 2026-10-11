# Windows Terminal window themes arrived in 1.16. settings.json does not record
# the app version, so Chroma reads the install that owns each settings file.
# A version that cannot be confirmed is not guessed: the window theme is skipped.

$script:ChromaWindowThemeMinimum = [version]'1.16.0.0'
$script:ChromaAppxTimeoutMs = 3000
$script:ChromaWindowThemeScope = 'The window theme is global. It recolors the tab row for every Windows Terminal profile, including Command Prompt and WSL. -CurrentOnly does not limit it.'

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
    return [version]$literal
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

function ConvertTo-ChromaPackageFolderVersion {
    param([AllowNull()][string]$FolderName, [string]$Kind)
    if (-not $FolderName) { return $null }
    $prefix = 'Microsoft\.WindowsTerminal_'
    if ($Kind -eq 'preview') { $prefix = 'Microsoft\.WindowsTerminalPreview_' }
    $pattern = '^' + $prefix + '(\d+\.\d+\.\d+\.\d+)_[A-Za-z0-9]+__8wekyb3d8bbwe$'
    $match = [regex]::Match($FolderName, $pattern)
    if (-not $match.Success) { return $null }
    return (ConvertTo-ChromaTerminalVersion $match.Groups[1].Value)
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

function Get-ChromaAppxPackageVersion {
    param([Parameter(Mandatory = $true)][string]$PackageName)
    if (-not (Test-ChromaWindows)) { return $null }
    if ($PackageName -notmatch '^[A-Za-z0-9.]+$') { return $null }
    $cmd = Get-Command -Name Get-AppxPackage -ErrorAction SilentlyContinue
    if ($cmd) {
        return (Invoke-ChromaTimedAppxVersion -PackageName $PackageName)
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

function Get-ChromaPackagedTerminalVersion {
    param([string]$Kind)
    $root = $null
    if ($env:ProgramFiles) { $root = Join-Path $env:ProgramFiles 'WindowsApps' }
    $fromFolder = Get-ChromaPackagedVersionFromRoot -Root $root -Kind $Kind
    if ($fromFolder) { return $fromFolder }
    $packageName = 'Microsoft.WindowsTerminal'
    if ($Kind -eq 'preview') { $packageName = 'Microsoft.WindowsTerminalPreview' }
    return (Get-ChromaAppxPackageVersion -PackageName $packageName)
}

function Test-ChromaStoreAliasPath {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return $false }
    $normalized = $Path.Replace('\', '/')
    return $normalized -match '(^|/)WindowsApps/'
}

function Get-ChromaExecutableVersion {
    param([AllowNull()][string]$Path)
    if (-not $Path) { return $null }
    if (Test-ChromaStoreAliasPath $Path) { return $null }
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
    param([string]$Status, $Version, [string]$Detail)
    return [pscustomobject]@{
        Status  = $Status
        Version = $Version
        Detail  = $Detail
    }
}

function Get-ChromaWindowsTerminalVersion {
    param([AllowNull()][string]$SettingsPath)
    $unknown = 'Skipped the window theme because the Windows Terminal version could not be confirmed. Themes were not written. Windows Terminal 1.16 or newer is required.'
    if ($env:CHROMA_WT_VERSION) {
        $parsed = ConvertTo-ChromaTerminalVersion $env:CHROMA_WT_VERSION
        if (-not $parsed) {
            return (New-ChromaTerminalVersionResult -Status 'unknown' -Version $null -Detail ("Skipped the window theme because CHROMA_WT_VERSION '" + $env:CHROMA_WT_VERSION + "' is not a Major.Minor.Build[.Revision] version. The version was not guessed, and themes were not written."))
        }
        if (Test-ChromaWindowThemeSupported $parsed) {
            return (New-ChromaTerminalVersionResult -Status 'supported' -Version $parsed -Detail '')
        }
        return (New-ChromaTerminalVersionResult -Status 'too-old' -Version $parsed -Detail ("Skipped the window theme because Windows Terminal " + $parsed.ToString() + " is older than 1.16. Themes were not written."))
    }
    $kind = Get-ChromaTerminalInstallKind $SettingsPath
    if (-not $kind -or -not (Test-ChromaWindows)) {
        return (New-ChromaTerminalVersionResult -Status 'unknown' -Version $null -Detail $unknown)
    }
    $version = $null
    try {
        if ($kind -eq 'unpackaged') {
            $version = Get-ChromaUnpackagedTerminalVersion
        }
        else {
            $version = Get-ChromaPackagedTerminalVersion -Kind $kind
        }
    }
    catch {
        $version = $null
    }
    if (-not $version) {
        return (New-ChromaTerminalVersionResult -Status 'unknown' -Version $null -Detail $unknown)
    }
    if (-not (Test-ChromaWindowThemeSupported $version)) {
        return (New-ChromaTerminalVersionResult -Status 'too-old' -Version $version -Detail ("Skipped the window theme because Windows Terminal " + $version.ToString() + " is older than 1.16. Themes were not written."))
    }
    return (New-ChromaTerminalVersionResult -Status 'supported' -Version $version -Detail '')
}

function Format-ChromaWindowThemeText {
    param(
        [string]$ThemeName,
        [string]$TabRowBackground,
        [string]$UnfocusedBackground,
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
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'unfocusedBackground') + ': ' + (ConvertTo-ChromaJsonString $UnfocusedBackground))
    $null = $sb.Append($Newline + $child + '},')
    $null = $sb.Append($Newline + $child + (ConvertTo-ChromaJsonString 'tabRow') + ': {')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'background') + ': ' + (ConvertTo-ChromaJsonString $TabRowBackground) + ',')
    $null = $sb.Append($Newline + $grand + (ConvertTo-ChromaJsonString 'unfocusedBackground') + ': ' + (ConvertTo-ChromaJsonString $UnfocusedBackground))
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
        if ($plan.WindowThemeReason) { $row.Add('reason', [string]$plan.WindowThemeReason) }
        $results.Add($row)
    }
    $payload = New-Object System.Collections.Specialized.OrderedDictionary
    $payload.Add('scope', $script:ChromaWindowThemeScope)
    $payload.Add('results', $results.ToArray())
    return $payload
}
