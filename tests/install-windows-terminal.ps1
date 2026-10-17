# Install a pinned Windows Terminal build so CI can test registry version detection.
# A download, hash mismatch, or install error fails on x64. The check accepts
# 1.24 or any newer registered build, so a runner image that already has 1.25
# does not fail. The only skip is a runner that is not x64, because the pin is
# an x64 package. A package already equal to or newer than its pin is left in
# place, then still checked.
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 draws a progress bar for Invoke-WebRequest, and that
# bar stretches these downloads to about two minutes. The Core edition
# re-runs this script under powershell.exe, so the preference has to be set
# here, before that child starts the downloads.
$ProgressPreference = 'SilentlyContinue'

# pwsh 7 can see Add-AppxPackage, but -UseWindowsPowerShell joins a string array
# into one path, so neither dependency registers. Run this script in Windows
# PowerShell, where -DependencyPath stays a real array.
if ($PSVersionTable.PSEdition -eq 'Core') {
    $winps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $winps)) {
        Write-Host "FAIL: Windows PowerShell was not found at $winps, so the pinned package cannot be installed."
        exit 1
    }
    & $winps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath
    exit $LASTEXITCODE
}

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
    $packages = @(Get-AppxPackage -Name $Name)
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
$alreadyCurrent = $false
if ($installedTerminal -and $installedTerminal -ge $terminalPin) {
    Write-Host "Microsoft.WindowsTerminal $installedTerminal is already installed, which is equal to or newer than $terminalPin."
    $alreadyCurrent = $true
}

$installError = ''
if (-not $alreadyCurrent) {
    $installedVclibs = Get-ChromaHighestAppxVersion -Name $vclibsName
    $skipVclibs = $false
    if ($installedVclibs -and $installedVclibs -ge $vclibsPin) {
        Write-Host "$vclibsName $installedVclibs is already installed, which is equal to or newer than $vclibsPin."
        $skipVclibs = $true
    }

    $installedXaml = Get-ChromaHighestAppxVersion -Name $xamlPackage
    $skipXaml = $false
    if ($installedXaml -and $installedXaml -ge $xamlPin) {
        Write-Host "$xamlPackage $installedXaml is already installed, which is equal to or newer than $xamlPin."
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
        $attempt = 0
        while ($attempt -lt 3) {
            $attempt++
            try {
                if ($skipVclibs -and $skipXaml) {
                    Add-AppxPackage -Path $bundle -ForceApplicationShutdown
                }
                elseif ($skipVclibs) {
                    Add-AppxPackage -Path $bundle -DependencyPath @($xaml) -ForceApplicationShutdown
                }
                elseif ($skipXaml) {
                    Add-AppxPackage -Path $bundle -DependencyPath @($vclibs) -ForceApplicationShutdown
                }
                else {
                    Add-AppxPackage -Path $bundle -DependencyPath @($vclibs, $xaml) -ForceApplicationShutdown
                }
                $installError = ''
                break
            }
            catch {
                $installError = [string]$_.Exception.Message
                $inUse = $installError -match '80073[Dd]02'
                if (-not $inUse -or $attempt -ge 3) { break }
                Write-Host 'Add-AppxPackage failed because the package is in use. Retrying with -ForceApplicationShutdown.'
                Start-Sleep -Seconds 2
            }
        }
    }
    catch {
        if (-not $installError) { $installError = [string]$_.Exception.Message }
    }
}

# x64 must end with Windows Terminal 1.24 or newer registered. An install error
# or a missing package fails the job. There is no skip on this architecture.
if ($installError) {
    Write-Host "FAIL: Windows Terminal could not be installed on this x64 runner. $installError"
    exit 1
}
$minimumTerminal = [version]'1.24.0.0'
$package = $null
$packageVersion = $null
foreach ($candidate in @(Get-AppxPackage -Name 'Microsoft.WindowsTerminal')) {
    if (-not $candidate -or -not $candidate.Version) { continue }
    $parsed = $null
    try { $parsed = [version]([string]$candidate.Version) } catch { continue }
    if ($parsed -lt $minimumTerminal) { continue }
    if ($null -eq $packageVersion -or $parsed -gt $packageVersion) {
        $packageVersion = $parsed
        $package = $candidate
    }
}
if (-not $package) {
    $highest = Get-ChromaHighestAppxVersion -Name 'Microsoft.WindowsTerminal'
    $shown = '(not registered)'
    if ($highest) { $shown = [string]$highest }
    Write-Host "FAIL: Get-AppxPackage did not register Windows Terminal 1.24 or newer. Highest version is $shown."
    exit 1
}
Write-Host "Installed $($package.PackageFullName)"
$moduleRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $moduleRoot 'Chroma/Chroma.psd1') -Force
$module = Get-Module Chroma
# This path only selects stable, preview, or unpackaged. It does not need to
# exist. Registry detection reads the package version, not this file.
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
$detectedOk = $false
if ($detectedVersion) {
    try { $detectedOk = ([version]$detectedVersion) -ge $minimumTerminal } catch { $detectedOk = $false }
}
if ($detectedStatus -ne 'supported' -or $detectedSource -ne 'registry' -or -not $detectedOk) {
    $detail = "Detection reported status '$detectedStatus' source '$detectedSource' version '$detectedVersion'. Expected registry version 1.24 or newer."
    if ($installError) { $detail = $detail + ' Install failed: ' + $installError }
    Write-Host $detail
    Write-Host 'Windows Terminal 1.24 or newer is not installed. The registered package was left as-is.'
    exit 1
}
Write-Host "PASS detection $detectedVersion"
exit 0
