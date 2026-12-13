# Build a nupkg from out/Chroma, install it to a temp path, and check list, apply, and undo.
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$build = Join-Path $repo (Join-Path 'tools' 'build.ps1')
& $build
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$stage = Join-Path $repo (Join-Path 'out' 'Chroma')
if (-not (Test-Path -LiteralPath (Join-Path $stage 'Chroma.psd1'))) {
    throw 'out/Chroma has no manifest.'
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) ('chroma-nupkg-' + [guid]::NewGuid().ToString('n'))
$repoDir = Join-Path $work 'repo'
$installDir = Join-Path $work 'modules'
New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
New-Item -ItemType Directory -Path $installDir -Force | Out-Null
$repoName = 'ChromaNupkg' + [guid]::NewGuid().ToString('N')
$useResourceGet = $false
$repoRegistered = $false
$saved = @{
    HOME      = $env:CHROMA_HOME
    STATE     = $env:CHROMA_STATE_PATH
    SETTINGS  = $env:CHROMA_SETTINGS_PATH
    DESKTOP   = $env:CHROMA_PROFILE_DESKTOP
    CORE      = $env:CHROMA_PROFILE_CORE
    DOCS      = $env:CHROMA_DOCUMENTS
    THEMES    = $env:CHROMA_THEMES_PATH
    EXAMPLES  = $env:CHROMA_EXAMPLES_PATH
    EDITION   = $env:CHROMA_EDITION
    WT        = $env:CHROMA_WT_VERSION
}
try {
    # Windows PowerShell 5.1 uses the built-in PowerShellGet file repository.
    # PSResourceGet is not installed from PSGallery on that edition.
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        $existing = @(Get-Module -ListAvailable -Name Microsoft.PowerShell.PSResourceGet | Sort-Object Version -Descending)
        if ($existing.Count -eq 0) {
            Install-Module Microsoft.PowerShell.PSResourceGet -Force -Scope CurrentUser -AllowClobber
            $existing = @(Get-Module -ListAvailable -Name Microsoft.PowerShell.PSResourceGet | Sort-Object Version -Descending)
        }
        if ($existing.Count -gt 0) {
            Import-Module Microsoft.PowerShell.PSResourceGet -RequiredVersion $existing[0].Version -Force
            $useResourceGet = $true
        }
    }
    if ($useResourceGet) {
        Register-PSResourceRepository -Name $repoName -Uri $repoDir -Trusted -Force
        $repoRegistered = $true
        Publish-PSResource -Path $stage -Repository $repoName
        Save-PSResource -Name Chroma -Repository $repoName -Path $installDir -TrustRepository
    }
    else {
        Register-PSRepository -Name $repoName -SourceLocation $repoDir -PublishLocation $repoDir -InstallationPolicy Trusted
        $repoRegistered = $true
        Publish-Module -Path $stage -Repository $repoName -NuGetApiKey 'local' -Force
        Save-Module -Name Chroma -Repository $repoName -Path $installDir
    }
    $manifest = @(Get-ChildItem -LiteralPath $installDir -Recurse -Filter 'Chroma.psd1' -File | Select-Object -First 1)
    if ($manifest.Count -ne 1) { throw 'The installed package has no Chroma.psd1.' }

    $env:CHROMA_HOME = Join-Path $work 'home'
    $env:CHROMA_STATE_PATH = Join-Path $work 'state.json'
    $env:CHROMA_SETTINGS_PATH = Join-Path $work 'settings.json'
    $env:CHROMA_PROFILE_DESKTOP = Join-Path $work 'desktop.ps1'
    $env:CHROMA_PROFILE_CORE = Join-Path $work 'core.ps1'
    $env:CHROMA_DOCUMENTS = Join-Path $work 'documents'
    $env:CHROMA_EDITION = 'Core'
    Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
    Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue
    Remove-Item Env:CHROMA_WT_VERSION -ErrorAction SilentlyContinue
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $settings = "{`n  `"profiles`": { `"defaults`": {}, `"list`": [`n    { `"guid`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`", `"name`": `"Windows PowerShell`", `"commandline`": `"powershell.exe`" },`n    { `"guid`": `"{574e775e-4f2a-5b96-ac1e-a2962a402336}`", `"name`": `"PowerShell`", `"source`": `"Windows.Terminal.PowershellCore`" }`n  ] },`n  `"schemes`": []`n}`n"
    [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settings, $utf8)
    [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_DESKTOP, "# desktop`n", $utf8)
    [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, "# core`n", $utf8)
    $before = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)

    Import-Module -Name $manifest[0].FullName -Force
    $listedText = @(chroma list -Json) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "chroma list failed: $listedText" }
    $listed = $listedText | ConvertFrom-Json
    $bundled = @($listed.themes | Where-Object { $_.source -eq 'bundled' })
    $examples = @($listed.themes | Where-Object { $_.source -eq 'example' })
    if ($bundled.Count -ne 9) { throw ('Expected 9 bundled themes, found ' + $bundled.Count) }
    if ('cosmic-candy' -notin @($bundled.slug)) { throw 'Cosmic Candy is missing from the bundled palettes.' }
    if ('ink-and-scroll' -in @($listed.themes.slug)) { throw 'Ink and Scroll must remain an optional import.' }
    if ($examples.Count -ne 2) { throw ('Expected 2 examples, found ' + $examples.Count) }

    $help = @(chroma help -Json) -join "`n" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or -not $help.ok) { throw 'Packaged JSON help failed.' }
    $doctor = @(chroma doctor -Json) -join "`n" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or -not $doctor.ok -or @($doctor.terminals).Count -ne 1) {
        throw 'The packaged diagnostic command could not inspect the fixture.'
    }
    if (-not (Get-Command Select-ChromaTheme -Module Chroma -ErrorAction SilentlyContinue)) {
        throw 'The package does not export the theme picker.'
    }

    $appliedText = @(chroma apply ember -KeepPrompt -NoWindowTheme -Json) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "chroma apply failed: $appliedText" }
    if (-not ($appliedText | ConvertFrom-Json).keepPrompt) { throw 'The package did not retain the prompt preference.' }
    $undoneText = @(chroma undo -Json) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "chroma undo failed: $undoneText" }
    $after = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
    if ([Convert]::ToBase64String($before) -ne [Convert]::ToBase64String($after)) {
        throw 'settings.json was not byte-identical after undo.'
    }
    $installText = @(chroma install -Json) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "chroma install failed: $installText" }
    $otherRoot = Join-Path $env:CHROMA_DOCUMENTS (Join-Path 'WindowsPowerShell' (Join-Path 'Modules' 'Chroma'))
    $versionDir = @(Get-ChildItem -LiteralPath $otherRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '.*' } | Select-Object -First 1)
    if ($versionDir.Count -lt 1) { throw 'chroma install did not write the Windows PowerShell edition.' }
    if (Test-Path -LiteralPath (Join-Path $versionDir[0].FullName 'PSGetModuleInfo.xml')) {
        throw 'The other edition has PSGetModuleInfo.xml.'
    }
    $markerPath = Join-Path $versionDir[0].FullName '.chroma-copied-from.json'
    if (-not (Test-Path -LiteralPath $markerPath)) { throw 'The other edition has no .chroma-copied-from.json.' }
    Write-Output 'nupkg smoke ok'
}
finally {
    if ($repoRegistered) {
        if ($useResourceGet) {
            Unregister-PSResourceRepository -Name $repoName -ErrorAction SilentlyContinue
        }
        else {
            Unregister-PSRepository -Name $repoName -ErrorAction SilentlyContinue
        }
    }
    Remove-Module Chroma -Force -ErrorAction SilentlyContinue
    function Restore-ChromaSmokeEnv {
        param([string]$Name, $Value)
        if ($null -eq $Value) { Remove-Item -Path ('Env:' + $Name) -ErrorAction SilentlyContinue }
        else { Set-Item -Path ('Env:' + $Name) -Value $Value }
    }
    Restore-ChromaSmokeEnv -Name 'CHROMA_HOME' -Value $saved.HOME
    Restore-ChromaSmokeEnv -Name 'CHROMA_STATE_PATH' -Value $saved.STATE
    Restore-ChromaSmokeEnv -Name 'CHROMA_SETTINGS_PATH' -Value $saved.SETTINGS
    Restore-ChromaSmokeEnv -Name 'CHROMA_PROFILE_DESKTOP' -Value $saved.DESKTOP
    Restore-ChromaSmokeEnv -Name 'CHROMA_PROFILE_CORE' -Value $saved.CORE
    Restore-ChromaSmokeEnv -Name 'CHROMA_DOCUMENTS' -Value $saved.DOCS
    Restore-ChromaSmokeEnv -Name 'CHROMA_THEMES_PATH' -Value $saved.THEMES
    Restore-ChromaSmokeEnv -Name 'CHROMA_EXAMPLES_PATH' -Value $saved.EXAMPLES
    Restore-ChromaSmokeEnv -Name 'CHROMA_EDITION' -Value $saved.EDITION
    Restore-ChromaSmokeEnv -Name 'CHROMA_WT_VERSION' -Value $saved.WT
    if (Test-Path -LiteralPath $work) {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}
exit 0
