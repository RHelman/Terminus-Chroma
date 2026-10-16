# Install a pinned Windows Terminal build so CI can test registry version detection.
# A download or hash mismatch fails, because the pins are wrong. A package that is
# already equal to or newer than its pin is left in place. If a package is registered
# after the install attempt, detection must report 1.24. Exit 0 without that check
# only when this user has no Windows Terminal package at all (some Windows Server images).
$ErrorActionPreference = 'Stop'

$arch = [string]$env:PROCESSOR_ARCHITECTURE
if ($arch -ne 'AMD64' -and $arch -ne 'x64') {
    Write-Host "SKIP: pinned Windows Terminal packages are x64. This runner is $arch, so the package was not installed."
    exit 0
}

$tag = 'v1.24.11321.0'
$terminalPin = [version]'1.24.11321.0'
$bundleName = 'Microsoft.WindowsTerminal_1.24.11321.0_8wekyb3d8bbwe.msixbundle'
$bundleUrl = "https://github.com/microsoft/terminal/releases/download/$tag/$bundleName"
$bundleHash = '8c162040b3e96c6dbd558fb991e79bc2adff7281ef431ed694554ac6fbe50887'

$kitName = 'Microsoft.WindowsTerminal_1.24.11321.0_8wekyb3d8bbwe.msixbundle_Windows10_PreinstallKit.zip'
$kitUrl = "https://github.com/microsoft/terminal/releases/download/$tag/$kitName"
$kitHash = '8610440b34ba500738c54ae9a4e398677f6169bf3f123b1939f19740f67b7232'
$xamlName = 'Microsoft.UI.Xaml.2.8_8.2501.31001.0_x64__8wekyb3d8bbwe.appx'
$xamlHash = '2e7c2397d95f415ff97e26e3a63d52be4c2e4be3f885517e522b8e94e37b4fe2'
$xamlPackage = 'Microsoft.UI.Xaml.2.8'
$xamlPin = [version]'8.2501.31001.0'

$vclibsUrl = 'https://aka.ms/Microsoft.VCLibs.x64.14.00.Desktop.appx'
$vclibsHash = 'b56a9101f706f9d95f815f5b7fa6efbac972e86573d378b96a07cff5540c5961'
$vclibsName = 'Microsoft.VCLibs.140.00.UWPDesktop'
$vclibsPin = [version]'14.0.33321.0'

function Save-ChromaPinnedFile {
    param([string]$Url, [string]$Destination, [string]$ExpectedHash)
    Write-Host "Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing
    $hash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $ExpectedHash) {
        throw "Hash mismatch for $Destination. Expected $ExpectedHash and got $hash."
    }
}

function Get-ChromaHighestAppxVersion {
    param([string]$Name)
    $packages = @(Get-AppxPackage -Name $Name -ErrorAction SilentlyContinue)
    $highest = $null
    foreach ($package in $packages) {
        if (-not $package -or -not $package.Version) { continue }
        $parsed = $null
        try { $parsed = [version]([string]$package.Version) } catch { continue }
        if ($null -eq $highest -or $parsed -gt $highest) { $highest = $parsed }
    }
    return $highest
}

$installedTerminal = Get-ChromaHighestAppxVersion -Name 'Microsoft.WindowsTerminal'
if ($installedTerminal -and $installedTerminal -ge $terminalPin) {
    Write-Host "SKIP: Microsoft.WindowsTerminal $installedTerminal is already installed, which is equal to or newer than $terminalPin."
    exit 0
}

$installedVclibs = Get-ChromaHighestAppxVersion -Name $vclibsName
$skipVclibs = $false
if ($installedVclibs -and $installedVclibs -ge $vclibsPin) {
    Write-Host "SKIP: $vclibsName $installedVclibs is already installed, which is equal to or newer than $vclibsPin."
    $skipVclibs = $true
}

$installedXaml = Get-ChromaHighestAppxVersion -Name $xamlPackage
$skipXaml = $false
if ($installedXaml -and $installedXaml -ge $xamlPin) {
    Write-Host "SKIP: $xamlPackage $installedXaml is already installed, which is equal to or newer than $xamlPin."
    $skipXaml = $true
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) 'chroma-windows-terminal'
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Path $work | Out-Null

$bundle = Join-Path $work $bundleName
Save-ChromaPinnedFile -Url $bundleUrl -Destination $bundle -ExpectedHash $bundleHash

$vclibs = $null
if (-not $skipVclibs) {
    $vclibs = Join-Path $work 'Microsoft.VCLibs.140.00.UWPDesktop_14.0.33321.0_x64__8wekyb3d8bbwe.appx'
    Save-ChromaPinnedFile -Url $vclibsUrl -Destination $vclibs -ExpectedHash $vclibsHash
}

$xaml = $null
if (-not $skipXaml) {
    $kit = Join-Path $work $kitName
    Save-ChromaPinnedFile -Url $kitUrl -Destination $kit -ExpectedHash $kitHash
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($kit)
    try {
        $entry = $zip.GetEntry($xamlName)
        if (-not $entry) { throw "Preinstall kit does not contain $xamlName." }
        $xaml = Join-Path $work $xamlName
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $xaml, $true)
    }
    finally {
        $zip.Dispose()
    }
    $xamlActual = (Get-FileHash -LiteralPath $xaml -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($xamlActual -ne $xamlHash) {
        throw "Hash mismatch for $xamlName. Expected $xamlHash and got $xamlActual."
    }
}

function Stop-ChromaPinnedTerminalProcesses {
    # 0x80073D02: the package is in use. -ForceApplicationShutdown is not enough
    # when Windows Terminal 1.23 is already running on the runner.
    Write-Host 'Stopping Windows Terminal processes so the 1.24 package can replace the one in use.'
    foreach ($name in @('WindowsTerminal', 'OpenConsole')) {
        foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try { Stop-Process -Id $proc.Id -Force -ErrorAction Stop } catch { }
        }
    }
    $packages = @()
    try { $packages = @(Get-AppxPackage -Name 'Microsoft.WindowsTerminal' -ErrorAction SilentlyContinue) } catch { $packages = @() }
    foreach ($package in @($packages)) {
        if (-not $package) { continue }
        $root = [string]$package.InstallLocation
        if (-not $root) { continue }
        foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
            $procPath = ''
            try { $procPath = [string]$proc.Path } catch { $procPath = '' }
            if (-not $procPath) { continue }
            $under = $false
            try { $under = $procPath.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase) } catch { $under = $false }
            if (-not $under) { continue }
            try { Stop-Process -Id $proc.Id -Force -ErrorAction Stop } catch { }
        }
    }
}

function Add-ChromaPinnedTerminalBundle {
    param(
        [string]$BundlePath,
        [string]$VclibsPath,
        [string]$XamlPath,
        [bool]$SkipVclibs,
        [bool]$SkipXaml
    )
    if ($SkipVclibs -and $SkipXaml) {
        Add-AppxPackage -Path $BundlePath -ForceApplicationShutdown
    }
    elseif ($SkipVclibs) {
        Add-AppxPackage -Path $BundlePath -DependencyPath @($XamlPath) -ForceApplicationShutdown
    }
    elseif ($SkipXaml) {
        Add-AppxPackage -Path $BundlePath -DependencyPath @($VclibsPath) -ForceApplicationShutdown
    }
    else {
        Add-AppxPackage -Path $BundlePath -DependencyPath @($VclibsPath, $XamlPath) -ForceApplicationShutdown
    }
}

$installError = ''
try {
    if ($skipVclibs -and $skipXaml) {
        Write-Host "Installing Windows Terminal $tag"
    }
    elseif ($skipVclibs) {
        Write-Host "Installing UI.Xaml $xamlPin and Windows Terminal $tag"
    }
    elseif ($skipXaml) {
        Write-Host "Installing VCLibs $vclibsPin and Windows Terminal $tag"
    }
    else {
        Write-Host "Installing VCLibs $vclibsPin, UI.Xaml $xamlPin, and Windows Terminal $tag"
    }
    if (-not $skipVclibs) { Add-AppxPackage -Path $vclibs }
    if (-not $skipXaml) { Add-AppxPackage -Path $xaml }
    Stop-ChromaPinnedTerminalProcesses
    $attempt = 0
    while ($attempt -lt 3) {
        $attempt++
        try {
            Add-ChromaPinnedTerminalBundle -BundlePath $bundle -VclibsPath $vclibs -XamlPath $xaml -SkipVclibs $skipVclibs -SkipXaml $skipXaml
            $installError = ''
            break
        }
        catch {
            $installError = [string]$_.Exception.Message
            $inUse = $installError -match '80073[Dd]02'
            if (-not $inUse -or $attempt -ge 3) { break }
            Write-Host 'Add-AppxPackage failed because the package is in use. Stopping Windows Terminal and retrying.'
            Stop-ChromaPinnedTerminalProcesses
            Start-Sleep -Seconds 2
        }
    }
}
catch {
    if (-not $installError) { $installError = [string]$_.Exception.Message }
}

# A registered package must reach the 1.24 check. Skipping here used to hide
# 0x80073D02 and leave the runner on 1.23.
$package = $null
try { $package = Get-AppxPackage -Name 'Microsoft.WindowsTerminal' -ErrorAction SilentlyContinue } catch { $package = $null }
if (-not $package) {
    Write-Host "SKIP: Windows Terminal could not be installed on this runner. $installError"
    Write-Host 'No Microsoft.WindowsTerminal package is registered for this user.'
    Write-Host 'The next step still runs registry detection against any Windows Terminal package already registered for this user.'
    exit 0
}
Write-Host "Installed $($package.PackageFullName)"
$moduleRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $moduleRoot 'Chroma/Chroma.psd1') -Force
$module = Get-Module Chroma
$settings = 'C:\Users\Public\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
$detected = & $module { param($SettingsPath) Get-ChromaWindowsTerminalVersion -SettingsPath $SettingsPath } $settings
$detectedVersion = ''
$detectedStatus = ''
$detectedSource = ''
if ($detected) {
    $detectedVersion = [string]$detected.Version
    $detectedStatus = [string]$detected.Status
    $detectedSource = [string]$detected.Source
}
if ($detectedStatus -ne 'supported' -or $detectedSource -ne 'registry' -or $detectedVersion -notlike '1.24*') {
    $detail = "Detection reported status '$detectedStatus' source '$detectedSource' version '$detectedVersion'. Expected registry version 1.24."
    if ($installError) { $detail = $detail + ' Install failed: ' + $installError }
    throw $detail
}
Write-Host "PASS detection $detectedVersion"
exit 0
