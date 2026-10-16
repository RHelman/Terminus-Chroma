# Assert a real packaged install is visible through the per-user AppModel registry key.
# On x64, a missing registration fails the job. Skip only when the runner is not
# x64, because the pinned package cannot be installed there. A registered package
# whose detection does not report that registry version also fails.
$ErrorActionPreference = 'Stop'
$arch = [string]$env:PROCESSOR_ARCHITECTURE
if ($arch -ne 'AMD64' -and $arch -ne 'x64') {
    Write-Host "SKIP: pinned Windows Terminal packages are x64. This runner is $arch, so registry detection was not tested."
    exit 0
}
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Chroma/Chroma.psd1') -Force
$module = Get-Module Chroma
$names = @(& $module { @(Get-ChromaAppxRepositoryPackageNames) })
$stable = @($names | Where-Object { $_ -like 'Microsoft.WindowsTerminal_*' -and $_ -notlike 'Microsoft.WindowsTerminalPreview_*' })
if ($stable.Count -lt 1) {
    Write-Host 'FAIL: Microsoft.WindowsTerminal is not registered under the current user AppModel key.'
    exit 1
}
$settings = 'C:\Users\Public\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
$result = & $module { param($SettingsPath) Get-ChromaWindowsTerminalVersion -SettingsPath $SettingsPath } $settings
if ($null -eq $result -or $result.Status -ne 'supported' -or $result.Source -ne 'registry') {
    $status = ''
    $source = ''
    $detail = ''
    if ($result) {
        $status = [string]$result.Status
        $source = [string]$result.Source
        $detail = [string]$result.Detail
    }
    throw "Windows Terminal is registered ($($stable -join ', ')) but detection returned status '$status' source '$source'. $detail"
}
if ($result.Version -lt [version]'1.16.0.0') {
    throw "Registry detection returned $($result.Version), which is older than 1.16."
}
Write-Host "PASS registry $($result.Version) from $($stable[0])"
exit 0
