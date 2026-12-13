# Apply and undo through the real Windows Terminal discovery path.
# Clears every CHROMA_* override, points LOCALAPPDATA and the profile
# environment at a temp directory, and refuses to write unless every
# discovered path stays inside that directory.
#
# Known-folder lookup can ignore a USERPROFILE change when Documents is an
# absolute path, and the current process may already have resolved it.
# The check therefore runs in a child process started with the temp
# environment. If Documents is still outside the temp root, the child exits
# 20 without writing. The parent retries once after pointing the Documents
# known folder at the temp directory, and only when GITHUB_ACTIONS is true
# or -AllowKnownFolderRedirect is passed. A local run skips that rewrite so
# a killed process cannot leave Documents aimed at a deleted temp folder.

param(
    [switch]$Run,
    [switch]$AllowKnownFolderRedirect,
    [string]$Root,
    [string]$LocalAppData
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ConfirmPreference = 'None'
$WhatIfPreference = $false

function Test-PathUnderRoot {
    param([string]$Path, [string]$RootPath)
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($RootPath)) { return $false }
    $full = [System.IO.Path]::GetFullPath($Path)
    $rootFull = [System.IO.Path]::GetFullPath($RootPath)
    $sep = [System.IO.Path]::DirectorySeparatorChar
    if (-not $rootFull.EndsWith([string]$sep)) { $rootFull += $sep }
    $compare = $full
    if (-not $compare.EndsWith([string]$sep)) { $compare += $sep }
    return $compare.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-DiscoverySettingsPaths {
    param([string]$Local)
    return @(
        (Join-Path $Local (Join-Path 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState' 'settings.json')),
        (Join-Path $Local (Join-Path 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState' 'settings.json')),
        (Join-Path $Local (Join-Path 'Microsoft\Windows Terminal' 'settings.json'))
    )
}

function Test-SameBytes {
    param($Before, $After)
    if ($null -eq $Before -and $null -eq $After) { return $true }
    if ($null -eq $Before -or $null -eq $After) { return $false }
    if ($Before.Length -ne $After.Length) { return $false }
    for ($i = 0; $i -lt $Before.Length; $i++) {
        if ($Before[$i] -ne $After[$i]) { return $false }
    }
    return $true
}

function Get-ChromaJsonObject {
    param($Output)
    $text = @($Output) -join "`n"
    $start = $text.IndexOf('{')
    if ($start -lt 0) { throw "Command did not return JSON: $text" }
    return ($text.Substring($start) | ConvertFrom-Json)
}

$script:SettingsText = @'
{
    // user comment
    "profiles": {
        "defaults": {},
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe"
            },
            {
                "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}",
                "name": "PowerShell",
                "source": "Windows.Terminal.PowershellCore"
            }
        ]
    },
    "schemes": [
        {
            "name": "Campbell",
            "background": "#0C0C0C",
            "foreground": "#CCCCCC",
        }
    ]
}
'@

function Invoke-DiscoveryRun {
    if (-not (Test-PathUnderRoot $env:LOCALAPPDATA $Root)) {
        throw "LOCALAPPDATA '$($env:LOCALAPPDATA)' is outside the temp root."
    }
    if (-not (Test-PathUnderRoot $env:USERPROFILE $Root)) {
        throw "USERPROFILE '$($env:USERPROFILE)' is outside the temp root."
    }
    foreach ($name in @('HOME', 'APPDATA')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value -and -not (Test-PathUnderRoot $value $Root)) {
            throw "$name '$value' is outside the temp root."
        }
    }
    $expectedLocal = [System.IO.Path]::GetFullPath($LocalAppData)
    $actualLocal = [System.IO.Path]::GetFullPath($env:LOCALAPPDATA)
    if ($actualLocal -ne $expectedLocal) {
        throw "LOCALAPPDATA is '$actualLocal', expected '$expectedLocal'."
    }

    foreach ($item in @(Get-ChildItem -Path Env:\)) {
        if ($item.Name -like 'CHROMA_*') {
            [Environment]::SetEnvironmentVariable($item.Name, $null)
        }
    }
    $left = @()
    foreach ($item in @(Get-ChildItem -Path Env:\)) {
        if ($item.Name -like 'CHROMA_*') { $left += $item.Name }
    }
    if ($left.Count -gt 0) {
        throw ("CHROMA_* is still set: " + ($left -join ', '))
    }
    # $HOME is a constant. The child is started with the HOME environment
    # variable already set, and every discovered write path is checked
    # against the temp root before apply.

    $documents = [Environment]::GetFolderPath('MyDocuments')
    if (-not (Test-PathUnderRoot $documents $Root)) {
        Write-Output "MyDocuments '$documents' is outside '$Root'. No files were written."
        [Console]::Out.Flush()
        exit 20
    }

    $repo = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repo 'Chroma\Chroma.psd1') -Force
    $module = Get-Module Chroma
    $onWindows = & $module { Test-ChromaWindows }
    if ($onWindows -ne $true) {
        throw "Test-ChromaWindows returned '$onWindows'."
    }
    $edition = & $module { Get-ChromaEdition }
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        if ($edition -ne 'Desktop') { throw "Expected Desktop edition, got '$edition'." }
    }
    elseif ($edition -ne 'Core') {
        throw "Expected Core edition, got '$edition'."
    }

    $settings = @(& $module { Get-ChromaSettingsPaths })
    $expected = @(Get-DiscoverySettingsPaths $env:LOCALAPPDATA)
    if ($settings.Count -ne 3) {
        throw "Expected 3 discovered settings files, got $($settings.Count): $($settings -join '; ')"
    }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        $got = [System.IO.Path]::GetFullPath([string]$settings[$i])
        $want = [System.IO.Path]::GetFullPath($expected[$i])
        if ($got -ne $want) { throw "Discovered settings[$i] is '$got', expected '$want'." }
        if (-not (Test-PathUnderRoot $got $Root)) { throw "Settings path is outside the temp root: $got" }
    }

    $targets = @(& $module { Get-ChromaProfileTargets })
    if ($targets.Count -ne 2) {
        throw "Expected desktop and core profile targets, got $($targets.Count)."
    }
    $desktop = @($targets | Where-Object { $_.Edition -eq 'Desktop' })
    $core = @($targets | Where-Object { $_.Edition -eq 'Core' })
    if ($desktop.Count -ne 1 -or $core.Count -ne 1) {
        throw "Expected one desktop and one core profile."
    }
    if ($desktop[0].Path -notmatch 'WindowsPowerShell') {
        throw "Desktop profile path is '$($desktop[0].Path)'."
    }
    if ($core[0].Path -match 'WindowsPowerShell') {
        throw "Core profile path is '$($core[0].Path)'."
    }
    $chromaHome = & $module { Get-ChromaHome }
    $statePath = & $module { Get-ChromaStatePath }
    foreach ($path in @($desktop[0].Path, $core[0].Path, $chromaHome, $statePath)) {
        if (-not (Test-PathUnderRoot $path $Root)) {
            throw "Discovered path is outside the temp root: $path"
        }
    }

    Write-Output ("Discovery host: " + $PSVersionTable.PSEdition + ' ' + $PSVersionTable.PSVersion)
    Write-Output "MyDocuments: $documents"
    foreach ($path in $settings) { Write-Output "settings: $path" }
    foreach ($target in $targets) { Write-Output "profile: $($target.Edition) $($target.Path)" }

    $utf8 = New-Object System.Text.UTF8Encoding $false
    $seeds = @{
        Desktop = "# user desktop`n"
        Core    = "# user core`n"
    }
    $before = @{}
    foreach ($path in $settings) {
        $before[$path] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
    foreach ($target in $targets) {
        $parent = Split-Path -Parent $target.Path
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        [System.IO.File]::WriteAllText($target.Path, $seeds[$target.Edition], $utf8)
        $before[$target.Path] = (Get-FileHash -LiteralPath $target.Path -Algorithm SHA256).Hash
    }

    # This discovery check exercises both profile paths, not the current-edition default.
    $applyOutput = chroma apply cyberpunk -Scope BothEditions -Json
    $applyCode = $LASTEXITCODE
    if ($applyCode -ne 0) {
        throw "chroma apply exited $applyCode`n$(@($applyOutput) -join "`n")"
    }
    $applied = Get-ChromaJsonObject $applyOutput
    if (-not $applied.ok -or $applied.code -ne 0 -or $applied.whatIf) {
        throw "chroma apply did not write the theme: $(@($applyOutput) -join "`n")"
    }
    $reportedSettings = @($applied.settings)
    $reportedProfiles = @($applied.profiles)
    if ($reportedSettings.Count -ne 3 -or $reportedProfiles.Count -ne 2) {
        throw "apply reported $($reportedSettings.Count) settings and $($reportedProfiles.Count) profiles."
    }
    foreach ($path in @($reportedSettings + $reportedProfiles)) {
        if (-not (Test-PathUnderRoot ([string]$path) $Root)) {
            throw "apply reported a path outside the temp root: $path"
        }
    }
    foreach ($path in $settings) {
        $text = [System.IO.File]::ReadAllText($path)
        if ($text -notmatch '"name": "Chroma - Cyberpunk"') { throw "Scheme was not written to $path" }
        if ($text -notmatch '"name": "Campbell"') { throw "Campbell was dropped from $path" }
        if ($text -notmatch 'user comment') { throw "JSONC comment was dropped from $path" }
    }
    foreach ($target in $targets) {
        $text = [System.IO.File]::ReadAllText($target.Path)
        if ($text -notmatch '# chroma:active') { throw "Profile line was not written to $($target.Path)" }
        if ($text -notmatch [regex]::Escape($seeds[$target.Edition].TrimEnd())) {
            throw "Original profile text was dropped from $($target.Path)"
        }
    }

    $undoOutput = chroma undo -Json
    $undoCode = $LASTEXITCODE
    if ($undoCode -ne 0) {
        throw "chroma undo exited $undoCode`n$(@($undoOutput) -join "`n")"
    }
    $undone = Get-ChromaJsonObject $undoOutput
    if (-not $undone.ok -or $undone.code -ne 0 -or $undone.hashMismatch) {
        throw "chroma undo did not restore cleanly: $(@($undoOutput) -join "`n")"
    }
    foreach ($path in @($settings + @($targets | ForEach-Object { $_.Path }))) {
        $now = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
        if ($now -ne $before[$path]) { throw "undo did not restore $path" }
    }
    foreach ($path in $settings) {
        $text = [System.IO.File]::ReadAllText($path)
        if ($text -match 'Chroma - Cyberpunk') { throw "Scheme remained in $path after undo" }
    }
    Write-Output 'PASS apply and undo through discovered settings and profiles.'
}

function Invoke-DiscoveryChild {
    param([string]$RootPath, [string]$LocalPath, [string]$UserProfile)
    $exe = (Get-Process -Id $PID).Path
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.WorkingDirectory = (Split-Path -Parent $PSScriptRoot)
    $psi.UseShellExecute = $false
    $quote = {
        param([string]$Value)
        return '"' + $Value.Replace('"', '') + '"'
    }
    $psi.Arguments = @(
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy', 'Bypass',
        '-File', (& $quote $PSCommandPath),
        '-Run',
        '-Root', (& $quote $RootPath.TrimEnd('\')),
        '-LocalAppData', (& $quote $LocalPath.TrimEnd('\'))
    ) -join ' '
    $psi.EnvironmentVariables['LOCALAPPDATA'] = $LocalPath
    $psi.EnvironmentVariables['USERPROFILE'] = $UserProfile
    $psi.EnvironmentVariables['HOME'] = $UserProfile
    $psi.EnvironmentVariables['APPDATA'] = (Join-Path $RootPath 'Roaming')
    $driveRoot = [System.IO.Path]::GetPathRoot($UserProfile)
    $psi.EnvironmentVariables['HOMEDRIVE'] = $driveRoot.TrimEnd('\')
    $psi.EnvironmentVariables['HOMEPATH'] = $UserProfile.Substring($driveRoot.TrimEnd('\').Length)
    $remove = @()
    foreach ($key in @($psi.EnvironmentVariables.Keys)) {
        if ([string]$key -like 'CHROMA_*') { $remove += [string]$key }
    }
    foreach ($key in $remove) {
        [void]$psi.EnvironmentVariables.Remove($key)
    }
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $proc.WaitForExit()
    return [int]$proc.ExitCode
}

$script:RegBackups = New-Object System.Collections.Generic.List[object]
$script:KnownFolderDirty = $false

function Backup-KnownFolder {
    param([string]$Key, [string]$Name, [string]$Value, [string]$Kind)
    if (-not (Test-Path -LiteralPath $Key)) { throw "Registry key not found: $Key" }
    $item = Get-Item -LiteralPath $Key
    $present = $false
    foreach ($existing in @($item.GetValueNames())) {
        if ($existing -eq $Name) { $present = $true }
    }
    $backup = [pscustomobject]@{
        Key     = $Key
        Name    = $Name
        Present = $present
        Value   = $null
        Kind    = $null
    }
    if ($present) {
        # GetValue expands REG_EXPAND_SZ. Keep the stored text so restore
        # puts %USERPROFILE% back instead of an absolute path.
        $backup.Value = $item.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $backup.Kind = [string]$item.GetValueKind($Name)
    }
    $script:RegBackups.Add($backup)
    # Mark dirty before the write so a failed update still restores.
    $script:KnownFolderDirty = $true
    New-ItemProperty -Path $Key -Name $Name -Value $Value -PropertyType $Kind -Force | Out-Null
}

function Restore-KnownFolders {
    for ($i = $script:RegBackups.Count - 1; $i -ge 0; $i--) {
        $backup = $script:RegBackups[$i]
        if (-not $backup.Present) {
            Remove-ItemProperty -LiteralPath $backup.Key -Name $backup.Name -ErrorAction SilentlyContinue
            continue
        }
        New-ItemProperty -Path $backup.Key -Name $backup.Name -Value $backup.Value -PropertyType $backup.Kind -Force | Out-Null
    }
    $script:KnownFolderDirty = $false
}

if ([Environment]::OSVersion.Platform -ne [System.PlatformID]::Win32NT) {
    throw 'windows-discovery.ps1 must run on Windows.'
}

if ($Run) {
    Invoke-DiscoveryRun
    exit 0
}

if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA is not set; refusing to guess a profile path.' }
$realDocs = [Environment]::GetFolderPath('MyDocuments')
$realLocal = $env:LOCALAPPDATA
$sentinelPaths = @(
    (Join-Path $realDocs 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
    (Join-Path $realDocs 'PowerShell\Microsoft.PowerShell_profile.ps1'),
    (Join-Path $realLocal 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
    (Join-Path $realLocal 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'),
    (Join-Path $realLocal 'Microsoft\Windows Terminal\settings.json'),
    (Join-Path $realLocal 'Chroma\state.json')
)
$sentinels = @{}
foreach ($path in $sentinelPaths) {
    if (Test-Path -LiteralPath $path) {
        $sentinels[$path] = [System.IO.File]::ReadAllBytes($path)
    }
    else {
        $sentinels[$path] = $null
    }
}

$rootPath = Join-Path ([System.IO.Path]::GetTempPath()) ('chroma-discovery-' + [guid]::NewGuid().ToString('n'))
$userProfile = Join-Path $rootPath 'UserProfile'
$localPath = Join-Path $rootPath 'LocalAppData'
New-Item -ItemType Directory -Path @(
    (Join-Path $userProfile 'Documents'),
    $localPath,
    (Join-Path $rootPath 'Roaming')
) -Force | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding $false
foreach ($settingsPath in @(Get-DiscoverySettingsPaths $localPath)) {
    $parent = Split-Path -Parent $settingsPath
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($settingsPath, $script:SettingsText, $utf8)
}

$code = 1
try {
    $code = Invoke-DiscoveryChild -RootPath $rootPath -LocalPath $localPath -UserProfile $userProfile
    if ($code -eq 20) {
        $redirectAllowed = ($env:GITHUB_ACTIONS -eq 'true') -or $AllowKnownFolderRedirect
        if (-not $redirectAllowed) {
            Write-Output @'
SKIP: MyDocuments is outside the temp directory, so apply was not run.
HKCU Documents known-folder keys are rewritten only when GITHUB_ACTIONS is true or -AllowKnownFolderRedirect is passed.
No registry changes were made.
'@
            $code = 2
        }
        else {
            $userShell = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
            $shell = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders'
            $docs = Join-Path $userProfile 'Documents'
            try {
                Backup-KnownFolder -Key $userShell -Name '{FDD39AD0-238F-46AF-ADB4-6C85480369C7}' -Value $docs -Kind 'ExpandString'
                Backup-KnownFolder -Key $userShell -Name 'Personal' -Value $docs -Kind 'ExpandString'
                Backup-KnownFolder -Key $shell -Name 'Personal' -Value $docs -Kind 'String'
                $code = Invoke-DiscoveryChild -RootPath $rootPath -LocalPath $localPath -UserProfile $userProfile
                if ($code -eq 20) {
                    throw 'MyDocuments stayed outside the temp root. Apply was not run.'
                }
            }
            finally {
                try {
                    Restore-KnownFolders
                }
                catch {
                    $code = 1
                    Write-Output ("FAIL could not restore the Documents folder: " + $_.Exception.Message)
                }
            }
        }
    }
}
catch {
    Write-Output ("FAIL " + $_.Exception.Message)
    if ($code -eq 0 -or $code -eq 20) { $code = 1 }
}
finally {
    foreach ($path in $sentinelPaths) {
        try {
            $after = $null
            if (Test-Path -LiteralPath $path) { $after = [System.IO.File]::ReadAllBytes($path) }
            if (-not (Test-SameBytes $sentinels[$path] $after)) {
                $code = 1
                Write-Output "FAIL real file changed outside the temp root: $path"
            }
        }
        catch {
            $code = 1
            Write-Output ("FAIL could not compare " + $path + ": " + $_.Exception.Message)
        }
    }
    try {
        Restore-KnownFolders
    }
    catch {
        $code = 1
        Write-Output ("FAIL could not restore the Documents folder: " + $_.Exception.Message)
    }
    if ($script:KnownFolderDirty) {
        $code = 1
        Write-Output ("Left the temp directory in place because HKCU Documents could not be restored: " + $rootPath)
    }
    elseif ($rootPath -and (Test-Path -LiteralPath $rootPath)) {
        Remove-Item -LiteralPath $rootPath -Recurse -Force -ErrorAction SilentlyContinue
    }
    Remove-Module Chroma -Force -ErrorAction SilentlyContinue
}

exit $code
