# Install a pinned Windows Terminal build so CI can test registry version detection.
# Add-AppxPackage fails on some hosted images (Windows Server). That case skips with
# exit 0 and a log line. A download or hash mismatch fails, because the pins are wrong.
$ErrorActionPreference = 'Stop'

$arch = [string]$env:PROCESSOR_ARCHITECTURE
if ($arch -ne 'AMD64' -and $arch -ne 'x64') {
    Write-Host "SKIP: pinned Windows Terminal packages are x64. This runner is $arch, so the package was not installed."
    exit 0
}

$tag = 'v1.24.11321.0'
$bundleName = 'Microsoft.WindowsTerminal_1.24.11321.0_8wekyb3d8bbwe.msixbundle'
$bundleUrl = "https://github.com/microsoft/terminal/releases/download/$tag/$bundleName"
$bundleHash = '8c162040b3e96c6dbd558fb991e79bc2adff7281ef431ed694554ac6fbe50887'

$kitName = 'Microsoft.WindowsTerminal_1.24.11321.0_8wekyb3d8bbwe.msixbundle_Windows10_PreinstallKit.zip'
$kitUrl = "https://github.com/microsoft/terminal/releases/download/$tag/$kitName"
$kitHash = '8610440b34ba500738c54ae9a4e398677f6169bf3f123b1939f19740f67b7232'
$xamlName = 'Microsoft.UI.Xaml.2.8_8.2501.31001.0_x64__8wekyb3d8bbwe.appx'
$xamlHash = '2e7c2397d95f415ff97e26e3a63d52be4c2e4be3f885517e522b8e94e37b4fe2'

$vclibsUrl = 'https://aka.ms/Microsoft.VCLibs.x64.14.00.Desktop.appx'
$vclibsHash = 'b56a9101f706f9d95f815f5b7fa6efbac972e86573d378b96a07cff5540c5961'
$vclibsVersion = '14.0.33321.0'

function Save-ChromaPinnedFile {
    param([string]$Url, [string]$Destination, [string]$ExpectedHash)
    Write-Host "Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing
    $hash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $ExpectedHash) {
        throw "Hash mismatch for $Destination. Expected $ExpectedHash and got $hash."
    }
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) 'chroma-windows-terminal'
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Path $work | Out-Null

$vclibs = Join-Path $work 'Microsoft.VCLibs.140.00.UWPDesktop_14.0.33321.0_x64__8wekyb3d8bbwe.appx'
$bundle = Join-Path $work $bundleName
$kit = Join-Path $work $kitName
Save-ChromaPinnedFile -Url $vclibsUrl -Destination $vclibs -ExpectedHash $vclibsHash
Save-ChromaPinnedFile -Url $bundleUrl -Destination $bundle -ExpectedHash $bundleHash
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

try {
    Write-Host "Installing VCLibs $vclibsVersion, UI.Xaml 8.2501.31001.0, and Windows Terminal $tag"
    Add-AppxPackage -Path $vclibs
    Add-AppxPackage -Path $xaml
    Add-AppxPackage -Path $bundle -DependencyPath @($vclibs, $xaml)
}
catch {
    Write-Host "SKIP: Windows Terminal could not be installed on this runner. $($_.Exception.Message)"
    Write-Host 'Registry detection was not run. Hosted Windows Server images often reject the packaged app.'
    exit 0
}

$package = Get-AppxPackage -Name 'Microsoft.WindowsTerminal' -ErrorAction SilentlyContinue
if (-not $package) {
    Write-Host 'SKIP: Add-AppxPackage returned, but Microsoft.WindowsTerminal is not registered for this user. Registry detection was not run.'
    exit 0
}
Write-Host "Installed $($package.PackageFullName)"
exit 0
