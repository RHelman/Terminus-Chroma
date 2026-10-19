BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:Lab = Join-Path ([System.IO.Path]::GetTempPath()) ('chroma-pester-' + [guid]::NewGuid().ToString('n'))
    New-Item -ItemType Directory -Path $script:Lab | Out-Null
    $env:CHROMA_HOME = Join-Path $script:Lab 'home'
    $env:CHROMA_STATE_PATH = Join-Path $script:Lab 'state.json'
    $env:CHROMA_SETTINGS_PATH = Join-Path $script:Lab 'settings.json'
    $env:CHROMA_PROFILE_DESKTOP = Join-Path $script:Lab 'desktop.ps1'
    $env:CHROMA_PROFILE_CORE = Join-Path $script:Lab 'core.ps1'
    $env:CHROMA_EDITION = 'Core'
    Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
    Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue
    Remove-Item Env:CHROMA_WT_VERSION -ErrorAction SilentlyContinue
    $script:Utf8 = New-Object System.Text.UTF8Encoding $false
    $script:SettingsTemplate = @'
{
    // user comment
    "profiles": {
        "defaults": {},
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe",
                "hidden": false
            },
            {
                "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}",
                "name": "PowerShell",
                "source": "Windows.Terminal.PowershellCore"
            },
            {
                "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}",
                "name": "Command Prompt",
                "commandline": "cmd.exe"
            }
        ]
    },
    "schemes": [
        {
            "name": "Campbell",
            "background": "#0C0C0C",
            "foreground": "#CCCCCC",
        },
        {
            "name": "Chroma - Not Chroma",
            "background": "#111111",
            "foreground": "#EEEEEE"
        }
    ]
}
'@
    # Git on Windows checks the test file out with CRLF. The replacements below
    # search for a line feed, so keep the fixture in LF.
    $script:SettingsTemplate = $script:SettingsTemplate.Replace("`r`n", "`n").Replace("`r", "`n")
    function script:Reset-ChromaLab {
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:SettingsTemplate, $script:Utf8)
        [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_DESKTOP, "# user desktop`n", $script:Utf8)
        [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, "# user core`n", $script:Utf8)
        if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) {
            Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
        }
        if (Test-Path -LiteralPath $env:CHROMA_HOME) {
            Remove-Item -LiteralPath $env:CHROMA_HOME -Recurse -Force
        }
        $env:CHROMA_EDITION = 'Core'
        Remove-Item Env:CHROMA_WT_VERSION -ErrorAction SilentlyContinue
    }
    function script:Read-ChromaLabText {
        param([string]$Path)
        return [System.IO.File]::ReadAllText($Path)
    }
    function script:Get-ChromaLabThemeFiles {
        param([Parameter(Mandatory = $true)][string]$Root)
        if (-not (Test-Path -LiteralPath $Root)) { return @() }
        return @(Get-ChildItem -LiteralPath $Root -Recurse -Filter '*.tctheme.json' -File)
    }
    function script:Get-ChromaLabThemeSlug {
        param($File)
        $name = [string]$File.Name
        $suffix = '.tctheme.json'
        if ($name.EndsWith($suffix)) { return $name.Substring(0, $name.Length - $suffix.Length) }
        return [string]$File.BaseName
    }
    $script:ChromaLabAclSaved = New-Object System.Collections.Generic.List[object]
    function script:Disable-ChromaLabFileRead {
        param([Parameter(Mandatory = $true)][string]$Path)
        $acl = Get-Acl -LiteralPath $Path
        $script:ChromaLabAclSaved.Add([pscustomobject]@{
            Path = $Path
            Sddl = [string]$acl.Sddl
        })
        $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        if (-not $account) { $account = $env:USERDOMAIN + '\' + $env:USERNAME }
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($account, 'Read', 'Deny')
        $acl.AddAccessRule($rule)
        Set-Acl -LiteralPath $Path -AclObject $acl
    }
    function script:Get-ChromaLabValidateLines {
        param([Parameter(Mandatory = $true)][string]$Path)
        # Windows PowerShell 5.1 writes the chroma: line with WriteErrorLine.
        # Redirecting the error stream does not capture that host line.
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            return @(chroma validate $Path 2>&1 | ForEach-Object { [string]$_ })
        }
        $ev = $null
        chroma validate $Path -ErrorVariable ev -ErrorAction Continue 2>$null | Out-Null
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($record in $ev) {
            if ($null -eq $record) { continue }
            $lines.Add([string]$record.Exception.Message)
        }
        return @($lines.ToArray())
    }
    function script:Get-ChromaLabInvalidThemeWarning {
        param(
            [Parameter(Mandatory = $true)][string]$Path,
            [switch]$ForHost
        )
        $shown = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Path)
        if ($ForHost) {
            return ("Skipped theme file '$Path' because it isn't a valid theme. For details, run:`n  chroma validate '$shown'")
        }
        return ("Skipped theme file '$Path' because it isn't a valid theme. For details, run chroma validate '$shown'.")
    }
    function script:Restore-ChromaLabFileAcl {
        if (-not $script:ChromaLabAclSaved) { return }
        foreach ($saved in @($script:ChromaLabAclSaved.ToArray())) {
            if ($null -eq $saved -or -not $saved.Path) { continue }
            if (-not (Test-Path -LiteralPath $saved.Path)) { continue }
            try {
                $acl = Get-Acl -LiteralPath $saved.Path
                $acl.SetSecurityDescriptorSddlForm([string]$saved.Sddl)
                Set-Acl -LiteralPath $saved.Path -AclObject $acl
            }
            catch { }
        }
        $script:ChromaLabAclSaved.Clear()
    }
    $script:LabDocuments = Join-Path $script:Lab 'documents-default'
    $desktopStub = Join-Path $script:LabDocuments (Join-Path 'WindowsPowerShell' (Join-Path 'Modules' (Join-Path 'Chroma' '1.0.0')))
    New-Item -ItemType Directory -Path $desktopStub -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $desktopStub 'Chroma.psd1'), "@{ ModuleVersion = '1.0.0' }`n", $script:Utf8)
    $env:CHROMA_DOCUMENTS = $script:LabDocuments
    $warnings = @()
    Import-Module (Join-Path $script:Repo 'Chroma/Chroma.psd1') -Force -WarningVariable warnings
    $script:ImportWarnings = @($warnings)
}

AfterAll {
    Remove-Module Chroma -Force -ErrorAction SilentlyContinue
    if ($script:Lab -and (Test-Path -LiteralPath $script:Lab)) {
        Remove-Item -LiteralPath $script:Lab -Recurse -Force
    }
}

Describe 'module surface' {
    It 'exports the approved commands and chroma' {
        $names = @(Get-Command -Module Chroma | ForEach-Object { $_.Name })
        $names | Should -Contain 'Get-ChromaTheme'
        $names | Should -Contain 'Get-ChromaCurrentTheme'
        $names | Should -Contain 'Set-ChromaTheme'
        $names | Should -Contain 'Show-ChromaTheme'
        $names | Should -Contain 'Import-ChromaTheme'
        $names | Should -Contain 'Restore-ChromaTheme'
        $names | Should -Contain 'Test-ChromaTheme'
        $names | Should -Contain 'Install-ChromaModule'
        $names | Should -Contain 'Uninstall-ChromaModule'
        $names | Should -Contain 'chroma'
    }

    It 'does not warn about unapproved verbs' {
        $script:ImportWarnings | Should -BeNullOrEmpty
    }

    It 'detects Windows without reading the missing 5.1 Platform entry' {
        $common = Get-Content -LiteralPath (Join-Path $script:Repo 'Chroma/Private/Common.ps1') -Raw
        $common | Should -Not -Match '\$PSVersionTable\.Platform'
        $detected = InModuleScope Chroma { Test-ChromaWindows }
        $windows = [Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT
        $detected | Should -Be $windows
    }
}

Describe 'theme validation' {
    It 'prints that a passing file is a valid theme' {
        $path = Join-Path $script:Repo (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
        $line = chroma validate $path
        [string]$line | Should -Be ("'" + $path + "' is a valid theme.")
        $LASTEXITCODE | Should -Be 0
        $json = chroma validate $path -Json | ConvertFrom-Json
        $json.ok | Should -BeTrue
        $json.valid | Should -BeTrue
        [string]$json.path | Should -Be $path
        $LASTEXITCODE | Should -Be 0
    }

    It 'reports a relative theme path from the current location' {
        $dir = Join-Path $script:Lab 'validate-relative'
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
        New-Item -ItemType Directory -Path $dir | Out-Null
        $source = Join-Path $script:Repo (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
        Copy-Item -LiteralPath $source -Destination (Join-Path $dir 'file.tctheme.json')
        $saved = Get-Location
        try {
            Set-Location -LiteralPath $dir
            $expected = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath('.\file.tctheme.json')
            $line = chroma validate '.\file.tctheme.json'
            [string]$line | Should -Be ("'" + $expected + "' is a valid theme.")
            [string]$line | Should -Not -Match '^\s*''\.\\'
            $global:LASTEXITCODE = 3
            $json = chroma validate '.\file.tctheme.json' -Json | ConvertFrom-Json
            [string]$json.path | Should -Be $expected
            [string]$json.path | Should -Not -Match '^\.\\'
            $json.path | Should -Match ([regex]::Escape('file.tctheme.json'))
            $LASTEXITCODE | Should -Be 0
        }
        finally {
            Set-Location -LiteralPath $saved.Path
        }
    }

    It 'clears a leftover LASTEXITCODE after current, list, and help' {
        $global:LASTEXITCODE = 3
        chroma current | Out-Null
        $global:LASTEXITCODE | Should -Be 0
        $global:LASTEXITCODE = 3
        chroma list | Out-Null
        $global:LASTEXITCODE | Should -Be 0
        $global:LASTEXITCODE = 3
        chroma help | Out-Null
        $global:LASTEXITCODE | Should -Be 0
        $global:LASTEXITCODE = 3
        Get-ChromaCurrentTheme | Out-Null
        $global:LASTEXITCODE | Should -Be 0
        $global:LASTEXITCODE = 3
        Get-ChromaTheme | Out-Null
        $global:LASTEXITCODE | Should -Be 0
    }

    It 'accepts bundled themes, examples, and valid fixtures' {
        $files = @()
        $files += @(Get-ChildItem -Path (Join-Path $script:Repo 'themes') -Recurse -Filter '*.tctheme.json')
        $files += @(Get-ChildItem -Path (Join-Path $script:Repo 'examples') -Filter '*.tctheme.json')
        $files += @(Get-ChildItem -Path (Join-Path $script:Repo 'tests/fixtures/valid') -Filter '*.json')
        $files.Count | Should -BeGreaterThan 9
        foreach ($file in $files) {
            $json = chroma validate $file.FullName -Json
            $doc = $json | ConvertFrom-Json
            $doc.ok | Should -BeTrue
            $doc.valid | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
        }
    }

    It 'rejects every invalid fixture on the expected path and keyword' {
        $expected = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/expected-failures.json') -Raw | ConvertFrom-Json
        $invalid = @(Get-ChildItem -Path (Join-Path $script:Repo 'tests/fixtures/invalid') -Filter '*.json')
        $invalid.Count | Should -BeGreaterThan 30
        foreach ($file in $invalid) {
            $spec = $expected.($file.Name)
            $spec | Should -Not -BeNullOrEmpty
            $json = chroma validate $file.FullName -Json
            $doc = $json | ConvertFrom-Json
            $doc.ok | Should -BeFalse
            $doc.code | Should -Be 2
            $doc.valid | Should -BeFalse
            $LASTEXITCODE | Should -Be 2
            $errors = @($doc.errors)
            $errors.Count | Should -BeGreaterThan 0
            $matched = $false
            foreach ($err in $errors) {
                if ($err.path -eq $spec.path -and $err.keyword -eq $spec.keyword) { $matched = $true }
                $err.path | Should -Be $spec.path
            }
            $matched | Should -BeTrue
        }
    }

    It 'rejects a display name that is empty after trimming' {
        $path = Join-Path $script:Lab 'blank-name.json'
        $text = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $text = $text.Replace('"Colors Only"', '"   "')
        [System.IO.File]::WriteAllText($path, $text, $script:Utf8)
        $json = chroma validate $path -Json
        $doc = $json | ConvertFrom-Json
        $doc.code | Should -Be 2
        $doc.valid | Should -BeFalse
        $hit = $false
        foreach ($err in @($doc.errors)) {
            if ($err.path -eq '$.metadata.name' -and $err.keyword -eq 'minLength') { $hit = $true }
        }
        $hit | Should -BeTrue
    }

    It 'trims padded display names on import' {
        Reset-ChromaLab
        $path = Join-Path $script:Lab 'padded-name.json'
        $text = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $text = $text.Replace('"Colors Only"', '"  Colors Only  "')
        $text = $text.Replace('"colors-only"', '"padded-name"')
        [System.IO.File]::WriteAllText($path, $text, $script:Utf8)
        $json = chroma import $path -Json
        $doc = $json | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        $installed = Join-Path $env:CHROMA_HOME 'themes/padded-name/padded-name.tctheme.json'
        $saved = Get-Content -LiteralPath $installed -Raw | ConvertFrom-Json
        $saved.metadata.name | Should -Be 'Colors Only'
    }

    It 'rejects duplicate keys and a leading BOM' {
        $dup = Join-Path $script:Lab 'duplicate.json'
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"tone": "dark"', '"tone": "dark", "tone": "light"')
        [System.IO.File]::WriteAllText($dup, $body, $script:Utf8)
        $json = chroma validate $dup -Json
        ($json | ConvertFrom-Json).code | Should -Be 2
        $json | Should -Match 'Duplicate key'

        $bomPath = Join-Path $script:Lab 'bom.json'
        $clean = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $bytes = $script:Utf8.GetBytes($clean)
        $withBom = New-Object byte[] (3 + $bytes.Length)
        $withBom[0] = 0xEF
        $withBom[1] = 0xBB
        $withBom[2] = 0xBF
        [System.Array]::Copy($bytes, 0, $withBom, 3, $bytes.Length)
        [System.IO.File]::WriteAllBytes($bomPath, $withBom)
        $bomJson = chroma validate $bomPath -Json
        $bomDoc = $bomJson | ConvertFrom-Json
        $bomDoc.code | Should -Be 2
        $bomDoc.error | Should -Match 'BOM'
    }
}

Describe 'list and preview' {
    BeforeAll {
        Reset-ChromaLab
        $script:BeforeSettings = Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH
        $script:CommandBefore = (Get-PSReadLineOption).PSObject.Properties['CommandColor'].Value
    }

    It 'lists the bundled themes and both examples' {
        $records = @(Get-ChromaTheme)
        $slugs = @($records | ForEach-Object { $_.Slug })
        $bundledFiles = @(Get-ChromaLabThemeFiles (Join-Path $script:Repo 'themes'))
        $exampleFiles = @(Get-ChromaLabThemeFiles (Join-Path $script:Repo 'examples'))
        @($records | Where-Object { $_.Source -eq 'bundled' }).Count | Should -Be $bundledFiles.Count
        foreach ($file in $bundledFiles) {
            $slug = Get-ChromaLabThemeSlug $file
            $slugs | Should -Contain $slug
            $match = $records | Where-Object { $_.Slug -eq $slug }
            $match.Source | Should -Be 'bundled'
        }
        foreach ($file in $exampleFiles) {
            $slug = Get-ChromaLabThemeSlug $file
            ($records | Where-Object { $_.Slug -eq $slug }).Source | Should -Be 'example'
        }
        ($records | Where-Object { $_.Slug -eq 'ember' }).Scheme | Should -Be 'Chroma - Ember'
        ($records | Where-Object { $_.Slug -eq 'ember' }).PSObject.Properties.Name | Should -Not -Contain 'Swatch'
        ($records | Where-Object { $_.Slug -eq 'ember' }).Colors['red'] | Should -Be '#E55B4C'
        $records[0].Tone | Should -Be 'dark'
        $records[-1].Tone | Should -Be 'light'
    }

    It 'prints list and preview JSON with no ANSI' {
        $list = chroma list -Json
        $list | Should -Not -Match ([char]27)
        $listDoc = $list | ConvertFrom-Json
        $listDoc.ok | Should -BeTrue
        $bundledCount = @(Get-ChromaLabThemeFiles (Join-Path $script:Repo 'themes')).Count
        $exampleCount = @(Get-ChromaLabThemeFiles (Join-Path $script:Repo 'examples')).Count
        @($listDoc.themes).Count | Should -Be ($bundledCount + $exampleCount)
        $listDoc.PSObject.Properties.Name | Should -Not -Contain 'warnings'

        $previewSlugs = @()
        foreach ($file in @(Get-ChromaLabThemeFiles (Join-Path $script:Repo 'themes'))) { $previewSlugs += (Get-ChromaLabThemeSlug $file) }
        foreach ($file in @(Get-ChromaLabThemeFiles (Join-Path $script:Repo 'examples'))) { $previewSlugs += (Get-ChromaLabThemeSlug $file) }
        foreach ($slug in $previewSlugs) {
            $preview = chroma preview $slug -Json
            $preview | Should -Not -Match ([char]27)
            $doc = $preview | ConvertFrom-Json
            $doc.ok | Should -BeTrue
            $doc.slug | Should -Be $slug
            $doc.samples.gitStatus[0].state | Should -Be 'staged'
            $doc.samples.gitStatus[1].state | Should -Be 'unstaged'
            $doc.samples.prompt.lines[0] | Should -Match 'C:\\src\\chroma'
        }
        $ember = chroma preview ember -Json | ConvertFrom-Json
        $ember.preset | Should -Be 'pathAndBranch'
        $ember.samples.prompt.lines[0] | Should -Be 'C:\src\chroma main >'
        $ember.samples.gitStatus[0].color | Should -Be '#A8DC8F'
        $ember.samples.gitStatus[1].color | Should -Be '#E55B4C'
        $ember.samples.error.color | Should -Be '#FF8A78'
        $moss = chroma preview moss -Json | ConvertFrom-Json
        $moss.preset | Should -Be 'classic'
        $moss.samples.prompt.lines[0] | Should -Be 'C:\src\chroma >'
        $linen = chroma preview linen -Json | ConvertFrom-Json
        $linen.preset | Should -Be 'twoLine'
        @($linen.samples.prompt.lines).Count | Should -Be 2
    }

    It 'does not write settings, the profile, or PSReadLine options' {
        chroma list | Out-Null
        chroma preview ember | Out-Null
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $script:BeforeSettings.Hash
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be "# user core`n"
        $after = (Get-PSReadLineOption).PSObject.Properties['CommandColor'].Value
        "$after" | Should -Be "$($script:CommandBefore)"
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
    }
}

Describe 'apply, undo, and import' {
    BeforeAll {
        Reset-ChromaLab
        $baseline = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
        if (-not $baseline.ok) { throw 'ember baseline apply failed' }
        $script:ChromaEmberApplied = @{
            Settings = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
            State    = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
            Desktop  = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
            Core     = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        }
        Reset-ChromaLab
    }

    BeforeEach {
        Reset-ChromaLab
    }

    function script:Restore-ChromaEmberApplied {
        $saved = $script:ChromaEmberApplied
        [System.IO.File]::WriteAllBytes($env:CHROMA_SETTINGS_PATH, $saved.Settings)
        [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $saved.State)
        [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $saved.Desktop)
        [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $saved.Core)
    }

    AfterEach {
        Restore-ChromaLabFileAcl
    }

    It 'applies each bundled theme and both examples' {
        $expect = @{
            ember         = 'Chroma - Ember'
            tidepool      = 'Chroma - Tidepool'
            moss          = 'Chroma - Moss'
            'neon-arcade' = 'Chroma - Neon Arcade'
            cyberpunk     = 'Chroma - Cyberpunk'
            'machine-cult' = 'Chroma - Machine Cult'
            linen         = 'Chroma - Linen'
            glacier       = 'Chroma - Glacier'
            'harbor-night' = 'Chroma - Harbor Night'
            'paper-lantern' = 'Chroma - Paper Lantern'
        }
        foreach ($slug in @($expect.Keys)) {
            $json = chroma apply $slug -Json
            $doc = $json | ConvertFrom-Json
            $doc.ok | Should -BeTrue
            $doc.code | Should -Be 0
            $doc.scheme | Should -Be $expect[$slug]
            $LASTEXITCODE | Should -Be 0
            $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
            $text | Should -Match ([regex]::Escape($expect[$slug]))
            $text | Should -Match '// user comment'
            $text | Should -Match '"name": "Campbell"'
            $text | Should -Match '"foreground": "#CCCCCC",'
            $text | Should -Match '"name": "Chroma - Not Chroma"'
            $text | Should -Match '"commandline": "cmd.exe"'
            $cmd = [regex]::Match($text, '(?s)"name": "Command Prompt".{0,80}')
            $cmd.Value | Should -Not -Match 'colorScheme'
            if ($slug -eq 'ember') {
                $text | Should -Match '"opacity": 100'
                $text | Should -Match '"cursorShape": "filledBox"'
                $text | Should -Match '"padding": "10, 8"'
                $text | Should -Match '"red": "#E55B4C"'
            }
            if ($slug -eq 'neon-arcade') {
                $text | Should -Match '"cursorShape": "vintage"'
                $text | Should -Match '"cursorHeight": 40'
            }
            if ($slug -eq 'moss') {
                $text | Should -Match '"cursorShape": "underscore"'
            }
            if ($slug -eq 'harbor-night') {
                $text | Should -Match 'harbor-glow.png'
                $text | Should -Not -Match 'https?://'
            }
        }
        $copied = Get-ChildItem -LiteralPath (Join-Path $script:Lab 'chroma') -Recurse -Filter 'harbor-glow.png'
        @($copied).Count | Should -Be 1
        $profile = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        @([regex]::Matches($profile, [regex]::Escape('# chroma:active'))).Count | Should -Be 1
        $profile | Should -Match 'Import-ChromaSession'
        $profile | Should -Not -Match 'Ember'
        $profile | Should -Not -Match '#1A1311'
        $profile | Should -Match '# user core'
    }

    It 'sets the prompt preset for classic, twoLine, and pathAndBranch' {
        chroma apply moss | Out-Null
        $classic = Invoke-ChromaPrompt
        $classic | Should -Match ' > '
        $classic | Should -Not -Match "`n"
        chroma apply linen | Out-Null
        $two = Invoke-ChromaPrompt
        $two | Should -Match "`n> "
        chroma apply ember | Out-Null
        $branch = Invoke-ChromaPrompt
        $branch | Should -Match ' > '
        $branch | Should -Not -Match 'C:\\src\\chroma'
    }

    It 'keeps a themed prompt in a fresh runspace when LASTEXITCODE is unset' {
        $modulePath = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $scriptText = @'
param([string]$ModulePath, [string]$RepoPath)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $RepoPath
if (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore) {
    throw 'LASTEXITCODE was set in the fresh runspace'
}
Import-Module -Name $ModulePath -Force
$module = Get-Module Chroma
$records = @(& $module { @(Get-ChromaThemeRecords | Where-Object { $_.Source -ceq 'bundled' }) })
$themeRoot = Join-Path $RepoPath 'themes'
$expectedThemes = @(Get-ChildItem -LiteralPath $themeRoot -Recurse -Filter '*.tctheme.json' -File).Count
if (@($records).Count -ne $expectedThemes) {
    throw ('expected ' + $expectedThemes + ' bundled themes, got ' + @($records).Count)
}
foreach ($record in $records) {
    & $module { param($Item) Set-ChromaPromptFromDocument $Item.Document } $record
    $text = [string](prompt)
    if ($text -ceq 'PS>') { throw ('bare prompt for ' + $record.Slug) }
    if ($record.Preset -ceq 'twoLine') {
        if ($text -notmatch '\n> ') { throw ('twoLine prompt for ' + $record.Slug) }
    }
    else {
        if ($text -notmatch ' > ') { throw ('prompt for ' + $record.Slug) }
    }
}
if (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore) {
    throw 'prompt left LASTEXITCODE set'
}
$global:LASTEXITCODE = 41
foreach ($record in $records) {
    & $module { param($Item) Set-ChromaPromptFromDocument $Item.Document } $record
    $null = prompt
}
$saved = Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Stop
if ($saved.Value -ne 41) { throw ('LASTEXITCODE changed to ' + $saved.Value) }
if ($Error.Count -ne 0) {
    throw ('prompt recorded errors: ' + (($Error | ForEach-Object { "$_" }) -join ' | '))
}
Write-Output 'ok'
'@
        $ps = [powershell]::Create()
        try {
            $null = $ps.AddScript($scriptText).AddArgument($modulePath).AddArgument($script:Repo)
            $output = @($ps.Invoke())
            $detail = @($ps.Streams.Error | ForEach-Object { "$_" }) -join "`n"
            $detail | Should -Be ''
            $output | Should -Be 'ok'
        }
        finally {
            $ps.Dispose()
        }
    }

    It 'falls back to a plain path prompt when the themed prompt throws' {
        chroma apply moss | Out-Null
        InModuleScope Chroma {
            Mock Get-ChromaThemedPromptText { throw 'forced prompt failure' }
            $expected = 'PS ' + [string]$executionContext.SessionState.Path.CurrentLocation + '> '
            $actual = prompt
            $actual | Should -Be $expected
            $actual | Should -Not -Match ([string][char]27)
            Invoke-ChromaPrompt | Should -Be $expected
        }
    }

    It 'refuses a user scheme with the generated name and writes nothing' {
        $text = $script:SettingsTemplate.Replace('"Chroma - Not Chroma"', '"Chroma - Ember"')
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $before = Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH
        $json = chroma apply ember -Json
        $doc = $json | ConvertFrom-Json
        $doc.ok | Should -BeFalse
        $doc.code | Should -Be 1
        $LASTEXITCODE | Should -Be 1
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before.Hash
        Test-Path -LiteralPath (Join-Path $env:CHROMA_HOME 'backups') | Should -BeFalse
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be "# user core`n"
    }

    It 'supports -WhatIf without writing files' {
        $before = Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH
        $json = chroma apply ember -WhatIf -Json
        $doc = $json | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        $doc.whatIf | Should -BeTrue
        $doc.code | Should -Be 0
        $LASTEXITCODE | Should -Be 0
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before.Hash
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be "# user core`n"
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
    }

    It 'limits -CurrentOnly to the running edition' {
        $json = chroma apply moss -CurrentOnly -Json
        ($json | ConvertFrom-Json).ok | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Match '# chroma:active'
        (Read-ChromaLabText $env:CHROMA_PROFILE_DESKTOP) | Should -Be "# user desktop`n"
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $desktop = $text.Substring($text.IndexOf('61c54bbd'), 220)
        $desktop | Should -Not -Match 'colorScheme'
        $text | Should -Match '"colorScheme": "Chroma - Moss"'
    }

    It 'undoes an unchanged apply and a second undo is empty' {
        chroma apply ember -Json | Out-Null
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.hashMismatch | Should -BeFalse
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Not -Match 'Chroma - Ember'
        $text | Should -Match '// user comment'
        $text | Should -Match '"name": "Campbell"'
        $text | Should -Match '"foreground": "#CCCCCC",'
        $text | Should -Match '"name": "Chroma - Not Chroma"'
        $text | Should -Not -Match 'colorScheme'
        $text | Should -Not -Match 'Cascadia Code'
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be "# user core`n"
        (Read-ChromaLabText $env:CHROMA_PROFILE_DESKTOP) | Should -Be "# user desktop`n"
        $again = chroma undo -Json | ConvertFrom-Json
        $again.ok | Should -BeFalse
        $again.code | Should -Be 1
        $again.error | Should -Match 'Nothing to undo'
    }

    It 'keeps user edits on hash mismatch and reverts unchanged Chroma keys' {
        chroma apply ember -Json | Out-Null
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text = $text.Replace('"background": "#0C0C0C"', '"background": "#010101"')
        $marker = '"colorScheme": "Chroma - Ember"'
        $idx = $text.IndexOf($marker)
        $text = $text.Remove($idx, $marker.Length).Insert($idx, '"colorScheme": "Campbell"')
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.hashMismatch | Should -BeTrue
        @($undo.conflicts).Count | Should -BeGreaterThan 0
        $after = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $after | Should -Match '"background": "#010101"'
        $after | Should -Match '"colorScheme": "Campbell"'
        $after | Should -Not -Match '"colorScheme": "Chroma - Ember"'
        $after | Should -Not -Match 'Chroma - Ember'
        $after | Should -Not -Match '"opacity": 100'
        $after | Should -Match '"name": "Chroma - Not Chroma"'
        $after | Should -Match '// user comment'
    }

    It 'does not warn that settings were edited after Chroma restores them' {
        chroma apply ember -Json | Out-Null
        $profile = $env:CHROMA_PROFILE_DESKTOP
        # Read-only still allows the undo probe to read the file. icacls deny W
        # also denies SYNCHRONIZE, so Windows PowerShell cannot read it either.
        $item = Get-Item -LiteralPath $profile -Force
        $item.IsReadOnly = $true
        $locked = $true
        try {
            $blocked = $false
            try {
                $probe = [System.IO.File]::Open($profile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
                $probe.Dispose()
            }
            catch { $blocked = $true }
            $blocked | Should -BeTrue
            $first = chroma undo -Json | ConvertFrom-Json
            $first.ok | Should -BeFalse
            $first.code | Should -Be 3
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Chroma - Ember'
            $recorded = InModuleScope Chroma {
                $state = Read-ChromaState
                $path = $env:CHROMA_SETTINGS_PATH
                $file = Read-ChromaUtf8File $path
                $actual = Get-ChromaSha256Text -Text $file.Text -Bom $file.Bom
                $hash = ''
                foreach ($entry in @(Get-ChromaDictValue $state 'files')) {
                    if ($null -eq $entry) { continue }
                    if ([string](Get-ChromaDictValue $entry 'kind') -ne 'settings') { continue }
                    if ([string](Get-ChromaDictValue $entry 'path') -cne $path) { continue }
                    $hash = [string](Get-ChromaDictValue $entry 'hash')
                }
                ($hash -and ($hash -ceq $actual))
            }
            $recorded | Should -BeTrue
        }
        finally {
            $item = Get-Item -LiteralPath $profile -Force
            $item.IsReadOnly = $false
            if ($env:OS -ne 'Windows_NT') { & chmod u+w $profile }
        }
        $locked | Should -BeTrue
        $warnings = @()
        $second = chroma undo -Json -WarningVariable warnings | ConvertFrom-Json
        $second.ok | Should -BeTrue
        $second.hashMismatch | Should -BeFalse
        (@($warnings) -join "`n") | Should -Not -Match 'edited after apply'
    }

    It 'returns code 3 when settings.json is missing or UTF-16' {
        Remove-Item -LiteralPath $env:CHROMA_SETTINGS_PATH -Force
        $missing = chroma apply ember -Json | ConvertFrom-Json
        $missing.code | Should -Be 3
        $LASTEXITCODE | Should -Be 3
        $enc = New-Object System.Text.UnicodeEncoding $false, $true
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:SettingsTemplate, $enc)
        $utf16 = chroma apply ember -Json | ConvertFrom-Json
        $utf16.code | Should -Be 3
        $bytes = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $bytes[0] | Should -Be 0xFF
        $bytes[1] | Should -Be 0xFE
    }

    It 'returns code 3 when settings.json is a folder' {
        $path = $env:CHROMA_SETTINGS_PATH
        Remove-Item -LiteralPath $path -Force
        New-Item -ItemType Directory -Path $path | Out-Null
        $expected = "chroma: Can't read '" + $path + "' because it's a folder, not a file."
        try {
            $folder = chroma apply ember -Json | ConvertFrom-Json
            $folder.ok | Should -BeFalse
            $folder.code | Should -Be 3
            $folder.error | Should -Be $expected
            @([regex]::Matches([string]$folder.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            $ev = $null
            chroma apply ember -ErrorVariable ev -ErrorAction Continue 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($ev).Count | Should -Be 1
            [string]$ev[0].Exception.Message | Should -Be $expected
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma apply ember 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
            }
        }
        finally {
            if (Test-Path -LiteralPath $path -PathType Container) {
                Remove-Item -LiteralPath $path -Recurse -Force
            }
        }
    }

    It 'returns code 3 when undo finds settings.json is a folder' {
        Reset-ChromaLab
        chroma apply ember -Json | Out-Null
        $path = $env:CHROMA_SETTINGS_PATH
        $stateBefore = [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH)
        Remove-Item -LiteralPath $path -Force
        New-Item -ItemType Directory -Path $path | Out-Null
        $expected = "chroma: Can't read '" + $path + "' because it's a folder, not a file."
        try {
            $whatIf = chroma undo -WhatIf -Json | ConvertFrom-Json
            $whatIf.ok | Should -BeFalse
            $whatIf.code | Should -Be 3
            $whatIf.error | Should -Be $expected
            $whatIf.error | Should -Not -Match 'installed module was left in place'
            @([regex]::Matches([string]$whatIf.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH) | Should -Be $stateBefore
            $whatIfError = $null
            chroma undo -WhatIf -ErrorVariable whatIfError -ErrorAction Continue 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($whatIfError).Count | Should -Be 1
            [string]$whatIfError[0].Exception.Message | Should -Be $expected
            $folder = chroma undo -Json | ConvertFrom-Json
            $folder.ok | Should -BeFalse
            $folder.code | Should -Be 3
            $folder.error | Should -Be $expected
            $folder.error | Should -Not -Match 'installed module was left in place'
            $folder.error | Should -Not -Match 'cannot be written'
            @([regex]::Matches([string]$folder.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH) | Should -Be $stateBefore
            $ev = $null
            chroma undo -ErrorVariable ev -ErrorAction Continue 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($ev).Count | Should -Be 1
            [string]$ev[0].Exception.Message | Should -Be $expected
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma undo 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
            }
        }
        finally {
            if (Test-Path -LiteralPath $path -PathType Container) {
                Remove-Item -LiteralPath $path -Recurse -Force
            }
        }
    }

    It 'imports, rejects a slug collision, and replaces with -Force' {
        $source = Join-Path $script:Repo 'tests/fixtures/valid/uppercase-extension.json'
        $first = chroma import $source -Json | ConvertFrom-Json
        $first.ok | Should -BeTrue
        $dest = Join-Path $env:CHROMA_HOME 'themes/bg-png/bg-png.tctheme.json'
        $saved = Get-Content -LiteralPath $dest -Raw
        ($saved -cmatch 'assets/bg\.png') | Should -BeTrue
        ($saved -cmatch 'bg\.PNG') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $env:CHROMA_HOME 'themes/bg-png/assets/bg.png') | Should -BeTrue
        $again = chroma import $source -Json | ConvertFrom-Json
        $again.ok | Should -BeFalse
        $again.code | Should -Be 1
        $forced = chroma import $source -Force -Json | ConvertFrom-Json
        $forced.ok | Should -BeTrue
        $whatIfPath = Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json'
        $dry = chroma import $whatIfPath -WhatIf -Json | ConvertFrom-Json
        $dry.whatIf | Should -BeTrue
        $dry.code | Should -Be 0
        Test-Path -LiteralPath (Join-Path $env:CHROMA_HOME 'themes/colors-only') | Should -BeFalse
    }

    It 'rejects two assets that collapse to the same filename' {
        $dir = Join-Path $script:Lab 'asset-clash'
        New-Item -ItemType Directory -Path (Join-Path $dir 'assets') -Force | Out-Null
        $png = Join-Path $script:Repo 'tests/fixtures/valid/assets/bg.PNG'
        Copy-Item -LiteralPath $png -Destination (Join-Path $dir 'assets/bg.PNG')
        Copy-Item -LiteralPath $png -Destination (Join-Path $dir 'assets/bg.png')
        $assetFiles = @(Get-ChildItem -LiteralPath (Join-Path $dir 'assets') -File)
        if ($assetFiles.Count -lt 2) {
            Set-ItResult -Skipped -Because 'This filesystem stores bg.PNG and bg.png as one file, so the name collision cannot occur.'
            return
        }
        $text = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/uppercase-extension.json') -Raw
        $text = $text.Replace('"bg-png"', '"asset-clash"')
        [System.IO.File]::WriteAllText((Join-Path $dir 'theme.json'), $text, $script:Utf8)
        $doc = chroma import (Join-Path $dir 'theme.json') -Json | ConvertFrom-Json
        $doc.code | Should -Be 2
    }

    It 'does not copy a hidden desktop.ini or a system file from assets' {
        $dir = Join-Path $script:Lab 'hidden-assets'
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
        $assets = Join-Path $dir 'assets'
        New-Item -ItemType Directory -Path $assets -Force | Out-Null
        $png = Join-Path $script:Repo 'tests/fixtures/valid/assets/bg.PNG'
        Copy-Item -LiteralPath $png -Destination (Join-Path $assets 'bg.png')
        $desktop = Join-Path $assets 'desktop.ini'
        [System.IO.File]::WriteAllText($desktop, "[.ShellClassInfo]`r`n")
        [System.IO.File]::SetAttributes($desktop, [System.IO.FileAttributes]::Hidden)
        $systemFile = Join-Path $assets 'Thumbs.db'
        [System.IO.File]::WriteAllBytes($systemFile, [byte[]](1, 2, 3))
        [System.IO.File]::SetAttributes($systemFile, [System.IO.FileAttributes]::System)
        $desktopAttributes = [System.IO.File]::GetAttributes($desktop)
        $systemAttributes = [System.IO.File]::GetAttributes($systemFile)
        $hiddenStuck = ($desktopAttributes -band [System.IO.FileAttributes]::Hidden) -ne 0
        $systemStuck = ($systemAttributes -band [System.IO.FileAttributes]::System) -ne 0
        if (-not $hiddenStuck -or -not $systemStuck) {
            Set-ItResult -Skipped -Because 'This filesystem does not store the Hidden or System attribute.'
            return
        }
        $text = Get-Content -LiteralPath (Join-Path $script:Repo 'themes/moss/moss.tctheme.json') -Raw
        [System.IO.File]::WriteAllText((Join-Path $dir 'moss.tctheme.json'), $text, $script:Utf8)
        $imported = chroma import (Join-Path $dir 'moss.tctheme.json') -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        $destAssets = Join-Path (Join-Path $env:CHROMA_HOME 'themes/moss') 'assets'
        Test-Path -LiteralPath (Join-Path $destAssets 'bg.png') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $destAssets 'desktop.ini') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $destAssets 'Thumbs.db') | Should -BeFalse
    }

    It 'skips a file named assets' {
        $dir = Join-Path $script:Lab 'assets-file'
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
        New-Item -ItemType Directory -Path $dir | Out-Null
        $text = Get-Content -LiteralPath (Join-Path $script:Repo 'themes/moss/moss.tctheme.json') -Raw
        $theme = Join-Path $dir 'moss.tctheme.json'
        [System.IO.File]::WriteAllText($theme, $text, $script:Utf8)
        $assets = Join-Path $dir 'assets'
        [System.IO.File]::WriteAllText($assets, 'not-a-directory')
        $imported = chroma import $theme -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        $imported.code | Should -Be 0
        Test-Path -LiteralPath (Join-Path $env:CHROMA_HOME 'themes/moss/moss.tctheme.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $env:CHROMA_HOME 'themes/moss/assets') | Should -BeFalse
        [System.IO.File]::ReadAllText($assets) | Should -Be 'not-a-directory'
    }

    It 'applies a rewritten theme when the length and timestamp stay the same' {
        $emberPath = Join-Path (Join-Path $script:Repo 'themes/ember') 'ember.tctheme.json'
        $original = [System.IO.File]::ReadAllBytes($emberPath)
        $stamp = (Get-Item -LiteralPath $emberPath).LastWriteTimeUtc
        try {
            $first = chroma apply ember -Json | ConvertFrom-Json
            $first.ok | Should -BeTrue
            $raw = [System.IO.File]::ReadAllText($emberPath)
            $rewritten = $raw.Replace('"#1A1311"', '"#123456"')
            $rewritten.Length | Should -Be $raw.Length
            [System.IO.File]::WriteAllText($emberPath, $rewritten, $script:Utf8)
            (Get-Item -LiteralPath $emberPath).LastWriteTimeUtc = $stamp
            (Get-Item -LiteralPath $emberPath).Length | Should -Be $original.Length
            $second = chroma apply ember -Json | ConvertFrom-Json
            $second.ok | Should -BeTrue
            $after = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
            $scheme = [regex]::Match($after, '"name": "Chroma - Ember",\s*"background": "([^"]+)"').Groups[1].Value
            $scheme | Should -Be '#123456'
            $after | Should -Not -Match '#1A1311'
            $listed = chroma list -Json | ConvertFrom-Json
            $ember = @($listed.themes | Where-Object { [string]$_.slug -ceq 'ember' })[0]
            [string]$ember.colors.background | Should -Be '#123456'
        }
        finally {
            [System.IO.File]::WriteAllBytes($emberPath, $original)
            (Get-Item -LiteralPath $emberPath).LastWriteTimeUtc = $stamp
        }
    }

    It 're-reads a theme when an asset changes and its timestamp stays the same' {
        $root = Join-Path $script:Lab 'asset-cache-themes'
        $themeDir = Join-Path $root 'glow'
        $assetDir = Join-Path $themeDir 'assets'
        New-Item -ItemType Directory -Path $assetDir -Force | Out-Null
        $themePath = Join-Path $themeDir 'glow.tctheme.json'
        $assetPath = Join-Path $assetDir 'glow.png'
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Glow"').Replace('"colors-only"', '"glow"')
        $lastBrace = $body.LastIndexOf('}')
        $insert = ",`n  `"appearance`": { `"backgroundImage`": `"assets/glow.png`" }`n"
        $body = $body.Substring(0, $lastBrace) + $insert + $body.Substring($lastBrace)
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $oldAsset = [byte[]](0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41)
        $newAsset = [byte[]](0x42, 0x42, 0x42, 0x42, 0x42, 0x42, 0x42, 0x42)
        [System.IO.File]::WriteAllBytes($assetPath, $oldAsset)
        $assetStamp = (Get-Item -LiteralPath $assetPath).LastWriteTimeUtc
        $savedThemes = $env:CHROMA_THEMES_PATH
        $env:CHROMA_THEMES_PATH = $root
        $copied = Join-Path (Join-Path (Join-Path $script:Lab 'chroma') 'glow') 'glow.png'
        try {
            $first = chroma apply glow -Json | ConvertFrom-Json
            $first.ok | Should -BeTrue
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($copied)) | Should -Be ([Convert]::ToBase64String($oldAsset))
            # A stale cache record would keep this color. An asset-byte change has to miss.
            InModuleScope Chroma {
                $found = $false
                foreach ($record in @($script:ChromaThemeRecordCache)) {
                    if ($null -eq $record) { continue }
                    if ([string]$record.Slug -cne 'glow') { continue }
                    $record.Colors['background'] = '#ABABAB'
                    $found = $true
                }
                if (-not $found) { throw 'glow was not in the theme cache' }
            }
            [System.IO.File]::WriteAllBytes($assetPath, $newAsset)
            (Get-Item -LiteralPath $assetPath).LastWriteTimeUtc = $assetStamp
            (Get-Item -LiteralPath $assetPath).Length | Should -Be $oldAsset.Length
            $second = chroma apply glow -Json | ConvertFrom-Json
            $second.ok | Should -BeTrue
            $after = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
            $scheme = [regex]::Match($after, '"name": "Chroma - Glow",\s*"background": "([^"]+)"').Groups[1].Value
            $scheme | Should -Be '#111111'
            $after | Should -Not -Match '#ABABAB'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($copied)) | Should -Be ([Convert]::ToBase64String($newAsset))
            $listed = chroma list -Json | ConvertFrom-Json
            $glow = @($listed.themes | Where-Object { [string]$_.slug -ceq 'glow' })[0]
            [string]$glow.colors.background | Should -Be '#111111'
        }
        finally {
            if ([string]::IsNullOrEmpty($savedThemes)) {
                Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
            }
            else {
                $env:CHROMA_THEMES_PATH = $savedThemes
            }
        }
    }

    It 'skips an unreadable imported theme and still lists and applies the others' {
        if ($env:OS -eq 'Windows_NT') {
            Set-ItResult -Skipped -Because 'chmod 000 does not block the file owner on Windows.'
            return
        }
        $imported = chroma import (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        $themePath = Join-Path (Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'colors-only') 'colors-only.tctheme.json'
        try {
            & chmod 000 $themePath
            InModuleScope Chroma {
                $script:ChromaThemeRecordCache = $null
                $script:ChromaThemeRecordCacheKey = $null
            }
            $printed = @()
            $listVerbose = New-Object System.Collections.Generic.List[string]
            $listedText = @(chroma list -Json -Verbose -WarningVariable printed 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) {
                        $listVerbose.Add([string]$_.Message)
                    }
                    else { $_ }
                })
            $listed = $listedText | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Contain 'ember'
            $slugs | Should -Not -Contain 'colors-only'
            $expected = "Skipped theme file '${themePath}' because access was denied."
            $readDetail = "Exception calling `"ReadAllBytes`" with `"1`" argument(s): `"Access to the path '${themePath}' is denied.`""
            $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($skips).Count | Should -Be 1
            [string]$skips[0] | Should -Be $expected
            [string]$skips[0] | Should -Not -Match 'ReadAllBytes'
            @($listVerbose | Where-Object { $_ -ceq $readDetail }).Count | Should -Be 1
            InModuleScope Chroma {
                $null -eq $script:ChromaThemeRecordCache | Should -BeTrue
                [string]$script:ChromaThemeRecordCacheKey | Should -Be ''
            }
            $listed.PSObject.Properties.Name | Should -Contain 'warnings'
            $listedSkips = @($listed.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($listedSkips).Count | Should -Be 1
            [string]$listedSkips[0] | Should -Be $expected
            $LASTEXITCODE | Should -Be 0
            $applyPrinted = @()
            $applyVerbose = New-Object System.Collections.Generic.List[string]
            $appliedText = @(chroma apply ember -Json -Verbose -WarningVariable applyPrinted 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) {
                        $applyVerbose.Add([string]$_.Message)
                    }
                    else { $_ }
                })
            $applied = $appliedText | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $applied.code | Should -Be 0
            $LASTEXITCODE | Should -Be 0
            $applySkips = @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($applySkips).Count | Should -Be 1
            [string]$applySkips[0] | Should -Be $expected
            $applyJsonSkips = @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($applyJsonSkips).Count | Should -Be 1
            [string]$applyJsonSkips[0] | Should -Be $expected
            [string]$applyJsonSkips[0] | Should -Not -Match 'chroma:'
            @($applyVerbose | Where-Object { $_ -ceq $readDetail }).Count | Should -Be 1
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match 'Chroma - Ember'
            $readError = "chroma: Can't read theme 'colors-only' because access was denied."
            $failed = chroma apply colors-only -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
            $failed.error | Should -Not -Match 'ReadAllBytes'
            $failed.error | Should -Not -Match 'Access to the path'
            $LASTEXITCODE | Should -Be 3
            $validateError = "chroma: Can't read '" + $themePath + "'."
            $validateVerbose = New-Object System.Collections.Generic.List[string]
            $validatedText = @(chroma validate $themePath -Json -Verbose 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) {
                        $validateVerbose.Add([string]$_.Message)
                    }
                    else { $_ }
                })
            $validated = $validatedText | ConvertFrom-Json
            $validated.ok | Should -BeFalse
            $validated.code | Should -Be 3
            $validated.error | Should -Be $validateError
            @([regex]::Matches([string]$validated.error, 'chroma:')).Count | Should -Be 1
            $validated.error | Should -Not -Match 'ReadAllBytes'
            $validated.error | Should -Not -Match 'Access to the path'
            @($validateVerbose | Where-Object { $_ -ceq $readDetail }).Count | Should -Be 1
            $checked = @(Get-ChromaLabValidateLines $themePath)
            $LASTEXITCODE | Should -Be 3
            @($checked).Count | Should -Be 1
            [string]$checked[0] | Should -Be $validateError
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $warned = @()
                $plain = @(chroma apply colors-only -WarningVariable warned 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $readError
                @($warned | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }).Count | Should -Be 0
            }
        }
        finally {
            & chmod 644 $themePath
        }
    }

    It 'skips an unreadable bundled theme and still lists and applies the others' {
        if ($env:OS -eq 'Windows_NT') {
            Set-ItResult -Skipped -Because 'chmod 000 does not block the file owner on Windows.'
            return
        }
        $themePath = Join-Path (Join-Path $script:Repo 'themes') (Join-Path 'tidepool' 'tidepool.tctheme.json')
        try {
            & chmod 000 $themePath
            $printed = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Contain 'ember'
            $slugs | Should -Not -Contain 'tidepool'
            $expected = "Skipped theme file '${themePath}' because access was denied."
            $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($skips).Count | Should -Be 1
            [string]$skips[0] | Should -Be $expected
            $listed.PSObject.Properties.Name | Should -Contain 'warnings'
            $listedSkips = @($listed.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($listedSkips).Count | Should -Be 1
            [string]$listedSkips[0] | Should -Be $expected
            $applyPrinted = @()
            $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $applied.code | Should -Be 0
            $LASTEXITCODE | Should -Be 0
            $applySkips = @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($applySkips).Count | Should -Be 1
            [string]$applySkips[0] | Should -Be $expected
            $applyJsonSkips = @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($applyJsonSkips).Count | Should -Be 1
            [string]$applyJsonSkips[0] | Should -Be $expected
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match 'Chroma - Ember'
            $readError = "chroma: Can't read theme 'tidepool' because access was denied."
            $failed = chroma apply tidepool -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
            $failed.error | Should -Not -Match 'ReadAllBytes'
            $failed.error | Should -Not -Match 'Access to the path'
            $LASTEXITCODE | Should -Be 3
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $warned = @()
                $plain = @(chroma apply tidepool -WarningVariable warned 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $readError
                @($warned | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }).Count | Should -Be 0
            }
        }
        finally {
            & chmod 644 $themePath
        }
    }

    It 'skips a theme whose nested asset cannot be read and still lists and applies the others' {
        if ($env:OS -eq 'Windows_NT') {
            Set-ItResult -Skipped -Because 'chmod 000 does not block the file owner on Windows.'
            return
        }
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'locked-asset'
        $nested = Join-Path (Join-Path $dir 'assets') 'nested'
        New-Item -ItemType Directory -Path $nested -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Locked Asset"').Replace('"colors-only"', '"locked-asset"')
        $themePath = Join-Path $dir 'locked-asset.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $assetPath = Join-Path $nested 'extra.png'
        [System.IO.File]::WriteAllBytes($assetPath, [byte[]](0x89, 0x50, 0x4E, 0x47))
        try {
            & chmod 000 $assetPath
            $printed = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Contain 'ember'
            $slugs | Should -Not -Contain 'locked-asset'
            $expected = "Skipped theme file '${themePath}' because its file '${assetPath}' couldn't be read."
            $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($skips).Count | Should -Be 1
            [string]$skips[0] | Should -Be $expected
            $listed.PSObject.Properties.Name | Should -Contain 'warnings'
            $listedSkips = @($listed.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($listedSkips).Count | Should -Be 1
            [string]$listedSkips[0] | Should -Be $expected
            $applyPrinted = @()
            $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $applied.code | Should -Be 0
            $LASTEXITCODE | Should -Be 0
            $applySkips = @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($applySkips).Count | Should -Be 1
            [string]$applySkips[0] | Should -Be $expected
            $applyJsonSkips = @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($applyJsonSkips).Count | Should -Be 1
            [string]$applyJsonSkips[0] | Should -Be $expected
            $readError = "chroma: Could not read '" + $assetPath + "' because access was denied. No changes were written."
            $failed = chroma apply locked-asset -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            $failed.error | Should -Not -Match 'ReadAllBytes'
            $LASTEXITCODE | Should -Be 3
            $validateError = "chroma: Can't read '" + $assetPath + "'."
            $assetDetail = "Exception calling `"ReadAllBytes`" with `"1`" argument(s): `"Access to the path '${assetPath}' is denied.`""
            $validateVerbose = New-Object System.Collections.Generic.List[string]
            $validatedText = @(chroma validate $themePath -Json -Verbose 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) {
                        $validateVerbose.Add([string]$_.Message)
                    }
                    else { $_ }
                })
            $validated = $validatedText | ConvertFrom-Json
            $validated.ok | Should -BeFalse
            $validated.code | Should -Be 3
            $validated.error | Should -Be $validateError
            @([regex]::Matches([string]$validated.error, 'chroma:')).Count | Should -Be 1
            $validated.error | Should -Not -Match 'ReadAllBytes'
            @($validateVerbose | Where-Object { $_ -ceq $assetDetail }).Count | Should -Be 1
            $checked = @(Get-ChromaLabValidateLines $themePath)
            $LASTEXITCODE | Should -Be 3
            @($checked).Count | Should -Be 1
            [string]$checked[0] | Should -Be $validateError
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $warned = @()
                $plain = @(chroma apply locked-asset -WarningVariable warned 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $readError
            }
        }
        finally {
            & chmod 644 $assetPath
        }
    }

    It 'reports an unreadable theme whose file name is not its slug' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'odd-slug'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $themePath = Join-Path $dir 'not-the-name.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        try {
            if ($env:OS -eq 'Windows_NT') { Disable-ChromaLabFileRead $themePath }
            else { & chmod 000 $themePath }
            $printed = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Contain 'ember'
            $slugs | Should -Not -Contain 'odd-slug'
            $expected = "Skipped theme file '${themePath}' because access was denied."
            $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($skips).Count | Should -Be 1
            [string]$skips[0] | Should -Be $expected
            @($listed.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            $readError = "chroma: Can't read theme 'odd-slug' because access was denied."
            $failed = chroma apply odd-slug -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            $missing = chroma apply missing-theme -Json | ConvertFrom-Json
            $missing.ok | Should -BeFalse
            $missing.code | Should -Be 1
            $missing.error | Should -Be "chroma: Theme 'missing-theme' was not found."
            $LASTEXITCODE | Should -Be 1
        }
        finally {
            if ($env:OS -eq 'Windows_NT') { Restore-ChromaLabFileAcl }
            elseif (Test-Path -LiteralPath $themePath) { & chmod 644 $themePath }
        }
    }

    It 'skips an imported theme the current user cannot read' {
        if ($env:OS -ne 'Windows_NT') {
            Set-ItResult -Skipped -Because 'an ACL deny rule is the Windows stand-in for chmod 000.'
            return
        }
        $imported = chroma import (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        $themePath = Join-Path (Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'colors-only') 'colors-only.tctheme.json'
        try {
            Disable-ChromaLabFileRead $themePath
            $printed = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Contain 'ember'
            $slugs | Should -Not -Contain 'colors-only'
            $expected = "Skipped theme file '${themePath}' because access was denied."
            $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' })
            @($skips).Count | Should -Be 1
            [string]$skips[0] | Should -Be $expected
            @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
            $applyPrinted = @()
            $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $applied.code | Should -Be 0
            @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            $readError = "chroma: Can't read theme 'colors-only' because access was denied."
            $failed = chroma apply colors-only -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
        }
        finally {
            Restore-ChromaLabFileAcl
        }
    }

    It 'skips a bundled theme the current user cannot read' {
        if ($env:OS -ne 'Windows_NT') {
            Set-ItResult -Skipped -Because 'an ACL deny rule is the Windows stand-in for chmod 000.'
            return
        }
        $themePath = Join-Path (Join-Path $script:Repo 'themes') (Join-Path 'tidepool' 'tidepool.tctheme.json')
        try {
            Disable-ChromaLabFileRead $themePath
            $printed = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Contain 'ember'
            $slugs | Should -Not -Contain 'tidepool'
            $expected = "Skipped theme file '${themePath}' because access was denied."
            @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
            $applyPrinted = @()
            $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            $readError = "chroma: Can't read theme 'tidepool' because access was denied."
            $failed = chroma apply tidepool -Json | ConvertFrom-Json
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            $LASTEXITCODE | Should -Be 3
        }
        finally {
            Restore-ChromaLabFileAcl
        }
    }

    It 'skips a theme whose nested asset the current user cannot read' {
        if ($env:OS -ne 'Windows_NT') {
            Set-ItResult -Skipped -Because 'an ACL deny rule is the Windows stand-in for chmod 000.'
            return
        }
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'locked-asset'
        $nested = Join-Path (Join-Path $dir 'assets') 'nested'
        New-Item -ItemType Directory -Path $nested -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Locked Asset"').Replace('"colors-only"', '"locked-asset"')
        $themePath = Join-Path $dir 'locked-asset.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $assetPath = Join-Path $nested 'extra.png'
        [System.IO.File]::WriteAllBytes($assetPath, [byte[]](0x89, 0x50, 0x4E, 0x47))
        try {
            Disable-ChromaLabFileRead $assetPath
            $printed = @()
            $applyPrinted = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $listed.ok | Should -BeTrue
            $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
            $slugs | Should -Not -Contain 'locked-asset'
            $expected = "Skipped theme file '${themePath}' because its file '${assetPath}' couldn't be read."
            @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
            $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            $readError = "chroma: Could not read '" + $assetPath + "' because access was denied. No changes were written."
            $failed = chroma apply locked-asset -Json | ConvertFrom-Json
            $failed.code | Should -Be 3
            $failed.error | Should -Be $readError
            $LASTEXITCODE | Should -Be 3
        }
        finally {
            Restore-ChromaLabFileAcl
        }
    }

    It 'skips a theme file that is not valid JSON' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'bad-json'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $themePath = Join-Path $dir 'bad-json.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, '{ not json', $script:Utf8)
        $expected = Get-ChromaLabInvalidThemeWarning $themePath
        $expectedHost = Get-ChromaLabInvalidThemeWarning $themePath -ForHost
        $detail = 'JSON object key must be a string.'
        $printed = @()
        $listVerbose = New-Object System.Collections.Generic.List[string]
        $listedText = @(chroma list -Json -Verbose -WarningVariable printed 4>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.VerboseRecord]) {
                    $listVerbose.Add([string]$_.Message)
                }
                else { $_ }
            })
        $listed = $listedText | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        $LASTEXITCODE | Should -Be 0
        $slugs = @($listed.themes | ForEach-Object { [string]$_.slug })
        $slugs | Should -Contain 'ember'
        $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' })
        @($skips) | Should -Be @($expectedHost)
        @($listVerbose | Where-Object { $_ -ceq $detail }).Count | Should -Be 1
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        [string]$listed.warnings[0] | Should -Not -Match 'chroma:'
        $applyPrinted = @()
        $applyVerbose = New-Object System.Collections.Generic.List[string]
        $appliedText = @(chroma apply ember -Json -Verbose -WarningVariable applyPrinted 4>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.VerboseRecord]) {
                    $applyVerbose.Add([string]$_.Message)
                }
                else { $_ }
            })
        $applied = $appliedText | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $applied.code | Should -Be 0
        $LASTEXITCODE | Should -Be 0
        @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
        @($applyVerbose | Where-Object { $_ -ceq $detail }).Count | Should -Be 1
        $checked = @(Get-ChromaLabValidateLines $themePath)
        $LASTEXITCODE | Should -Be 2
        @($checked).Count | Should -Be 1
        [string]$checked[0] | Should -Be ('chroma: ' + $detail)
    }

    It 'skips a theme file that fails the schema' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'bad-schema'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"colors":', '"notColors":')
        $themePath = Join-Path $dir 'bad-schema.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $expected = Get-ChromaLabInvalidThemeWarning $themePath
        $expectedHost = Get-ChromaLabInvalidThemeWarning $themePath -ForHost
        $detail = 'Theme is not valid.' + [Environment]::NewLine + "`$ additionalProperties: Unknown property 'notColors'." + [Environment]::NewLine + "`$ required: Missing required property 'colors'."
        $printed = @()
        $listVerbose = New-Object System.Collections.Generic.List[string]
        $listedText = @(chroma list -Json -Verbose -WarningVariable printed 4>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.VerboseRecord]) {
                    $listVerbose.Add([string]$_.Message)
                }
                else { $_ }
            })
        $listed = $listedText | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        $LASTEXITCODE | Should -Be 0
        $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' })
        @($skips) | Should -Be @($expectedHost)
        [string]$skips[0] | Should -Not -Match 'Theme is not valid'
        @($listVerbose | Where-Object { $_ -ceq $detail }).Count | Should -Be 1
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        $applyPrinted = @()
        $applyVerbose = New-Object System.Collections.Generic.List[string]
        $appliedText = @(chroma apply ember -Json -Verbose -WarningVariable applyPrinted 4>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.VerboseRecord]) {
                    $applyVerbose.Add([string]$_.Message)
                }
                else { $_ }
            })
        $applied = $appliedText | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
        @($applyVerbose | Where-Object { $_ -ceq $detail }).Count | Should -Be 1
        $checked = @(Get-ChromaLabValidateLines $themePath)
        $LASTEXITCODE | Should -Be 2
        [string]$checked[0] | Should -Be ('chroma: Theme is not valid. $ additionalProperties: Unknown property ''notColors''. $ required: Missing required property ''colors''.')
    }

    It 'adds no error records when one theme file is invalid' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'bad-count'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $dir 'bad-count.tctheme.json'), '{ not json', $script:Utf8)
        $global:Error.Clear()
        chroma list 2>$null | Out-Null
        $global:Error.Count | Should -Be 0
        $global:Error.Clear()
        Get-ChromaTheme -ErrorAction Continue 2>$null | Out-Null
        $global:Error.Count | Should -Be 0
    }

    It 'keeps the current skip text when a theme file starts with a UTF-8 BOM' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'has-bom'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Has Bom"').Replace('"colors-only"', '"has-bom"')
        $themePath = Join-Path $dir 'has-bom.tctheme.json'
        $bom = New-Object System.Text.UTF8Encoding $true
        [System.IO.File]::WriteAllText($themePath, $body, $bom)
        $expected = "Skipped theme file '${themePath}' because it isn't saved as UTF-8 without a BOM."
        $raw = "Theme file starts with a UTF-8 BOM: ${themePath}"
        $printed = @()
        $verbose = New-Object System.Collections.Generic.List[string]
        $listedText = @(chroma list -Json -Verbose -WarningVariable printed 4>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.VerboseRecord]) { $verbose.Add([string]$_.Message); return }
                $_
            })
        $listed = ($listedText -join "`n") | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        $LASTEXITCODE | Should -Be 0
        @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
        @($verbose | Where-Object { $_ -ceq $raw }).Count | Should -BeGreaterThan 0
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
    }

    It 'keeps the current skip text when a background image is missing' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'miss-asset'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Miss Asset"').Replace('"colors-only"', '"miss-asset"')
        $lastBrace = $body.LastIndexOf('}')
        $insert = ",`n  `"appearance`": { `"backgroundImage`": `"assets/nope.png`" }`n"
        $body = $body.Substring(0, $lastBrace) + $insert + $body.Substring($lastBrace)
        $themePath = Join-Path $dir 'miss-asset.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $expected = "Skipped theme file ${themePath}: backgroundImage file was not found: assets/nope.png"
        $printed = @()
        $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        $LASTEXITCODE | Should -Be 0
        @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Contain $expected
    }

    It 'treats Expected true as an invalid theme' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'expected-true'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $themePath = Join-Path $dir 'expected-true.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, '{ "metadata": tru }', $script:Utf8)
        $expected = Get-ChromaLabInvalidThemeWarning $themePath
        $expectedHost = Get-ChromaLabInvalidThemeWarning $themePath -ForHost
        $printed = @()
        $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        [string]$listed.warnings[0] | Should -Not -Match 'Expected true'
        $applyPrinted = @()
        $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
        $checked = @(Get-ChromaLabValidateLines $themePath)
        $LASTEXITCODE | Should -Be 2
        @($checked).Count | Should -Be 1
        [string]$checked[0] | Should -Be 'chroma: Expected true.'
    }

    It 'treats a missing colon as an invalid theme' {
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'expected-colon'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $themePath = Join-Path $dir 'expected-colon.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, '{ "metadata" true }', $script:Utf8)
        $expected = Get-ChromaLabInvalidThemeWarning $themePath
        $expectedHost = Get-ChromaLabInvalidThemeWarning $themePath -ForHost
        $printed = @()
        $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        $applyPrinted = @()
        $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
        $checked = @(Get-ChromaLabValidateLines $themePath)
        $LASTEXITCODE | Should -Be 2
        @($checked).Count | Should -Be 1
        [string]$checked[0] | Should -Be "chroma: Expected ':' after JSON key 'metadata'."
    }

    It 'escapes a validate hint whose path would break out of quotes' {
        $evil = "x'; Write-Host PWNED; '"
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') $evil
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $themePath = Join-Path $dir 'pwned.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, '{ "metadata": tru }', $script:Utf8)
        $shown = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($themePath)
        $expected = Get-ChromaLabInvalidThemeWarning $themePath
        $expectedHost = Get-ChromaLabInvalidThemeWarning $themePath -ForHost
        $printed = @()
        $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
        $listed.ok | Should -BeTrue
        $skips = @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' })
        @($skips).Count | Should -Be 1
        [string]$skips[0] | Should -Be $expectedHost
        [string]$skips[0] | Should -Match ([regex]::Escape("chroma validate '" + $shown + "'"))
        [string]$skips[0] | Should -Not -Match "validate 'x'; Write-Host PWNED;"
        @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        $applyPrinted = @()
        $applied = chroma apply ember -Json -WarningVariable applyPrinted | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        @($applyPrinted | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^Skipped theme file' }) | Should -Be @($expectedHost)
        @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
    }

    It 'refuses to write settings text that is not valid JSONC' {
        $path = Join-Path $script:Lab 'refused-settings.json'
        $bare = "Didn't change '" + $path + "', because the edit would have left Windows Terminal unable to read it."
        $expected = 'chroma: ' + $bare
        InModuleScope Chroma -Parameters @{ Path = $path } {
            param($Path)
            $script:Refused = $false
            try {
                Assert-ChromaSettingsJsonC -Path $Path -Text '{ "a": 1, } trailing'
            }
            catch {
                $script:RefusedMessage = $_.Exception.Message
                $script:RefusedCode = [int]$_.Exception.Data['ChromaExitCode']
                $script:Refused = $true
            }
            Assert-ChromaSettingsJsonC -Path $Path -Text '{ "a": 1, }'
        }
        InModuleScope Chroma -Parameters @{ Bare = $bare } {
            param($Bare)
            $script:Refused | Should -BeTrue
            $script:RefusedCode | Should -Be 3
            $script:RefusedMessage | Should -Be $Bare
        }
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $plain = @(InModuleScope Chroma -Parameters @{ Bare = $bare } {
                    param($Bare)
                    Write-ChromaCliError -Message $Bare -Action Continue
                } 2>&1)
            @($plain).Count | Should -Be 1
            [string]$plain[0] | Should -Be $expected
            @([regex]::Matches([string]$plain[0], 'chroma:')).Count | Should -Be 1
        }
    }

    It 'keeps restoring the other tabs when one undo entry throws' {
        Restore-ChromaEmberApplied
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            # One property of one tab. The other properties of that tab, and
            # every other tab and scheme, take the real path.
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $undoVerbose = New-Object System.Collections.Generic.List[string]
        $undoText = @(chroma undo -Json -Verbose 4>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.VerboseRecord]) {
                    $undoVerbose.Add([string]$_.Message)
                }
                else { $_ }
            })
        $undo = $undoText | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        $undo.code | Should -Be 3
        $undoRetry = "chroma: Couldn't restore the 'Windows PowerShell' tab, so it was left as it is." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.'
        $undo.error | Should -Be $undoRetry
        @([regex]::Matches([string]$undo.error, 'chroma:')).Count | Should -Be 2
        $undo.error | Should -Not -Match 'simulated undo failure'
        @($undoVerbose | Where-Object { $_ -ceq 'simulated undo failure' }).Count | Should -BeGreaterThan 0
        $LASTEXITCODE | Should -Be 3
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $wp = $text.IndexOf('"name": "Windows PowerShell"')
        $ps = $text.IndexOf('"name": "PowerShell"')
        $cmd = $text.IndexOf('"name": "Command Prompt"')
        $wp | Should -BeGreaterThan -1
        $ps | Should -BeGreaterThan $wp
        $cmd | Should -BeGreaterThan $ps
        $text.Substring($wp, $ps - $wp) | Should -Match 'Chroma - Ember'
        $text.Substring($ps, $cmd - $ps) | Should -Not -Match 'Chroma - Ember'
        $text | Should -Match '"name": "Chroma - Ember"'
        $global:Error.Clear()
        $ev = $null
        $expectedLine = "chroma: Couldn't restore the 'Windows PowerShell' tab, so it was left as it is."
        $retryLine = 'chroma: Run chroma undo again to retry it.'
        $expectedRecord = $expectedLine + [Environment]::NewLine + $retryLine
        $before = $global:Error.Count
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $plain = @(chroma undo -ErrorVariable ev -ErrorAction Continue 2>&1)
            @($plain).Count | Should -Be 1
            [string]$plain[0].Exception.Message | Should -Be $expectedRecord
        }
        else {
            chroma undo -ErrorVariable ev -ErrorAction Continue 2>$null | Out-Null
        }
        $LASTEXITCODE | Should -Be 3
        @($ev).Count | Should -Be 1
        [string]$ev[0].Exception.Message | Should -Be $expectedRecord
        ($global:Error.Count - $before) | Should -Be 0
        $raw = @($ev | Where-Object { $_.Exception -and [string]$_.Exception.Message -match 'simulated undo failure' })
        @($raw).Count | Should -Be 0
    }

    It 'leaves one error record when one undo entry fails, through the cmdlet too' {
        $settings = @'
{
    "profiles": {
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe"
            },
            {
                "guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}",
                "name": "Git Bash",
                "commandline": "C:\\Program Files\\Git\\bin\\bash.exe"
            }
        ]
    },
    "schemes": []
}
'@
        $settings = $settings.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settings, $script:Utf8)
        $applied = chroma apply ember -Profiles 'Windows PowerShell','Git Bash' -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                $prop = $Entry['profileName']
                if ($null -ne $prop) { $name = [string]$prop }
            }
            $name -eq 'Git Bash'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $global:Error.Clear()
        $before = $global:Error.Count
        $ev = $null
        $expected = "chroma: Couldn't restore the 'Git Bash' tab, so it was left as it is."
        $retry = 'Run chroma undo again to retry it.'
        Restore-ChromaTheme -Confirm:$false -ErrorVariable ev -ErrorAction Continue 2>$null
        $failed = -not $?
        $LASTEXITCODE | Should -Be 3
        $failed | Should -BeTrue
        @($ev).Count | Should -Be 1
        [string]$ev[0].Exception.Message | Should -Be $expected
        [string]$ev[0].ErrorDetails.RecommendedAction | Should -Be $retry
        [string]$ev[0].FullyQualifiedErrorId | Should -Match '^ChromaTabRestoreFailed,'
        [string]$ev[0].CategoryInfo.Category | Should -Be 'WriteError'
        [string]$ev[0].TargetObject | Should -Be $env:CHROMA_SETTINGS_PATH
        ($global:Error.Count - $before) | Should -Be 1
        [string]$global:Error[0].Exception.Message | Should -Be $expected
        [string]$global:Error[0].ErrorDetails.RecommendedAction | Should -Be $retry
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $wp = $text.IndexOf('"name": "Windows PowerShell"')
        $bash = $text.IndexOf('"name": "Git Bash"')
        $wp | Should -BeGreaterThan -1
        $bash | Should -BeGreaterThan $wp
        $text.Substring($wp, $bash - $wp) | Should -Not -Match 'Chroma - Ember'
        $text.Substring($bash) | Should -Match '"colorScheme": "Chroma - Ember"'
    }

    It 'lets a direct restore, apply, or uninstall catch a failed entry' {
        $expectedRestore = "chroma: Couldn't restore the 'Windows PowerShell' tab, so it was left as it is."
        $expectedUpdate = "chroma: Couldn't update the 'Windows PowerShell' tab, so it still has the previous theme."
        $script:ChromaFailDirect = $true
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            if (-not $script:ChromaFailDirect) { return $false }
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }

        Restore-ChromaEmberApplied
        $caughtRestore = $false
        $restoreMessage = ''
        $restoreAction = ''
        $restoreId = ''
        $restoreCategory = ''
        $restoreTarget = ''
        try {
            Restore-ChromaTheme -Confirm:$false -ErrorAction Stop
        }
        catch {
            $caughtRestore = $true
            $restoreMessage = [string]$_.Exception.Message
            if ($_.ErrorDetails) { $restoreAction = [string]$_.ErrorDetails.RecommendedAction }
            $restoreId = [string]$_.FullyQualifiedErrorId
            $restoreCategory = [string]$_.CategoryInfo.Category
            $restoreTarget = [string]$_.TargetObject
        }
        $caughtRestore | Should -BeTrue
        $restoreMessage | Should -Be $expectedRestore
        $restoreAction | Should -Be 'Run chroma undo again to retry it.'
        $restoreId | Should -Match '^ChromaTabRestoreFailed,'
        $restoreCategory | Should -Be 'WriteError'
        $restoreTarget | Should -Be $env:CHROMA_SETTINGS_PATH
        $LASTEXITCODE | Should -Be 3
        $restoredText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $ps = $restoredText.IndexOf('"name": "PowerShell"')
        $cmd = $restoredText.IndexOf('"name": "Command Prompt"')
        $wpAt = $restoredText.IndexOf('"name": "Windows PowerShell"')
        $wpAt | Should -BeGreaterThan -1
        $ps | Should -BeGreaterThan $wpAt
        $restoredText.Substring($ps, $cmd - $ps) | Should -Not -Match 'Chroma - Ember'
        $restoredText.Substring($wpAt, $ps - $wpAt) | Should -Match 'Chroma - Ember'
        $script:ChromaFailDirect = $false
        $cleared = chroma undo -Json | ConvertFrom-Json
        $cleared.ok | Should -BeTrue

        $script:ChromaFailDirect = $true
        Restore-ChromaEmberApplied
        $caughtApply = $false
        $applyMessage = ''
        $applyAction = ''
        $applyId = ''
        $applyCategory = ''
        $applyTarget = ''
        try {
            Set-ChromaTheme -Slug linen -NoWindowTheme -Confirm:$false -ErrorAction Stop
        }
        catch {
            $caughtApply = $true
            $applyMessage = [string]$_.Exception.Message
            if ($_.ErrorDetails) { $applyAction = [string]$_.ErrorDetails.RecommendedAction }
            $applyId = [string]$_.FullyQualifiedErrorId
            $applyCategory = [string]$_.CategoryInfo.Category
            $applyTarget = [string]$_.TargetObject
        }
        $caughtApply | Should -BeTrue
        $applyMessage | Should -Be $expectedUpdate
        $applyAction | Should -Be 'Run chroma apply linen again to retry it.'
        $applyId | Should -Match '^ChromaTabUpdateFailed,'
        $applyCategory | Should -Be 'WriteError'
        $applyTarget | Should -Be $env:CHROMA_SETTINGS_PATH
        $LASTEXITCODE | Should -Be 3
        $script:ChromaFailDirect = $false
        $cleared = chroma undo -Json | ConvertFrom-Json
        $cleared.ok | Should -BeTrue

        $savedDocs = $env:CHROMA_DOCUMENTS
        $docs = Join-Path $script:Lab 'direct-uninstall-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        try {
            $env:CHROMA_DOCUMENTS = $docs
            Restore-ChromaEmberApplied
            $script:ChromaFailDirect = $true
            $caughtUninstall = $false
            $uninstallMessage = ''
            $uninstallAction = ''
            $uninstallId = ''
            $uninstallCategory = ''
            $uninstallTarget = ''
            try {
                Uninstall-ChromaModule -ErrorAction Stop
            }
            catch {
                $caughtUninstall = $true
                $uninstallMessage = [string]$_.Exception.Message
                if ($_.ErrorDetails) { $uninstallAction = [string]$_.ErrorDetails.RecommendedAction }
                $uninstallId = [string]$_.FullyQualifiedErrorId
                $uninstallCategory = [string]$_.CategoryInfo.Category
                $uninstallTarget = [string]$_.TargetObject
            }
            $caughtUninstall | Should -BeTrue
            $uninstallMessage | Should -Be $expectedRestore
            $uninstallAction | Should -Be 'Run chroma uninstall again to retry it.'
            $uninstallId | Should -Match '^ChromaTabRestoreFailed,'
            $uninstallCategory | Should -Be 'WriteError'
            $uninstallTarget | Should -Be $env:CHROMA_SETTINGS_PATH
            $LASTEXITCODE | Should -Be 3
        }
        finally {
            $script:ChromaFailDirect = $false
            if ($null -eq $savedDocs) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
            if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        }
    }

    It 'finishes a direct uninstall on the first retry and reports one error' {
        $savedDocs = $env:CHROMA_DOCUMENTS
        $docs = Join-Path $script:Lab 'direct-retry-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        $script:ChromaFailDirect = $true
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            if (-not $script:ChromaFailDirect) { return $false }
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        try {
            $env:CHROMA_DOCUMENTS = $docs
            Restore-ChromaEmberApplied
            $beforeText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
            Write-Error 'prior-item' -ErrorVariable prior -ErrorAction Continue 2>$null
            $global:Error.Clear()
            $prior.Clear()
            Write-Error 'prior-item' -ErrorVariable prior -ErrorAction Continue 2>$null
            $before = $global:Error.Count
            Set-ChromaTheme -Slug linen -NoWindowTheme -Confirm:$false -ErrorVariable +prior -ErrorAction Continue 2>$null
            $applyFailed = -not $?
            $applyFailed | Should -BeTrue
            $LASTEXITCODE | Should -Be 3
            @($prior).Count | Should -Be 2
            [string]$prior[0].Exception.Message | Should -Be 'prior-item'
            [string]$prior[1].Exception.Message | Should -Be "chroma: Couldn't update the 'Windows PowerShell' tab, so it still has the previous theme."
            [string]$prior[1].ErrorDetails.RecommendedAction | Should -Be 'Run chroma apply linen again to retry it.'
            [string]$prior[1].FullyQualifiedErrorId | Should -Match '^ChromaTabUpdateFailed,'
            [string]$prior[1].CategoryInfo.Category | Should -Be 'WriteError'
            [string]$prior[1].TargetObject | Should -Be $env:CHROMA_SETTINGS_PATH
            [string]$prior[1].Exception.Message | Should -Not -Match 'simulated undo failure'
            ($global:Error.Count - $before) | Should -Be 1
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $beforeText
            $global:Error.Clear()
            $before = $global:Error.Count
            $uev = $null
            Uninstall-ChromaModule -ErrorVariable uev -ErrorAction Continue 2>$null
            $uninstallFailed = -not $?
            $uninstallFailed | Should -BeTrue
            $LASTEXITCODE | Should -Be 3
            @($uev).Count | Should -Be 1
            [string]$uev[0].Exception.Message | Should -Be "chroma: Couldn't restore the 'Windows PowerShell' tab, so it was left as it is."
            [string]$uev[0].ErrorDetails.RecommendedAction | Should -Be 'Run chroma uninstall again to retry it.'
            [string]$uev[0].FullyQualifiedErrorId | Should -Match '^ChromaTabRestoreFailed,'
            [string]$uev[0].CategoryInfo.Category | Should -Be 'WriteError'
            [string]$uev[0].TargetObject | Should -Be $env:CHROMA_SETTINGS_PATH
            [string]$uev[0].Exception.Message | Should -Not -Match 'simulated undo failure'
            ($global:Error.Count - $before) | Should -Be 1
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
            $script:ChromaFailDirect = $false
            $global:Error.Clear()
            $retry = @(Uninstall-ChromaModule -ErrorAction Continue)
            $retryOk = $?
            $retryOk | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            @($retry | ForEach-Object { [string]$_ }) | Should -Contain 'Chroma and its theme are gone. Your terminal is back to how it was.'
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Chroma - Ember'
            $global:Error.Count | Should -Be 0
        }
        finally {
            $script:ChromaFailDirect = $false
            if ($null -eq $savedDocs) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
            if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        }
    }

    It 'uses the no-name window theme and update lines' {
        $global:Error.Clear()
        $cases = @(
            @{
                EntryType     = 'windowTheme'
                Name          = ''
                Detail        = 'simulated undo failure'
                ExceptionType = 'System.IO.IOException'
                Retry         = 'undo'
                Slug      = ''
                Id        = 'ChromaWindowThemeRestoreFailed'
                Category  = 'WriteError'
                Message   = "chroma: Couldn't remove Chroma's window theme, so it was left in settings.json."
                Action    = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType     = 'windowTheme'
                Name          = 'window theme'
                Detail        = 'simulated undo failure'
                ExceptionType = 'System.IO.IOException'
                Retry         = 'undo'
                Slug      = ''
                Id        = 'ChromaWindowThemeRestoreFailed'
                Category  = 'WriteError'
                Message   = "chroma: Couldn't remove Chroma's window theme, so it was left in settings.json."
                Action    = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType     = 'profileProperty'
                Name          = 'profile'
                Detail        = 'simulated undo failure'
                ExceptionType = 'System.IO.IOException'
                Retry         = 'apply'
                Slug      = 'linen'
                Id        = 'ChromaTabUpdateFailed'
                Category  = 'WriteError'
                Message   = "chroma: Couldn't update a tab, so it still has the previous theme."
                Action    = 'Run chroma apply linen again to retry it.'
            },
            @{
                EntryType     = 'scheme'
                Name          = 'Chroma - Ember'
                Detail        = 'access was denied'
                ExceptionType = 'System.UnauthorizedAccessException'
                ChromaOp      = 'read'
                Retry         = 'undo'
                Slug      = ''
                Id        = 'ChromaSchemeRestoreFailed'
                Category  = 'PermissionDenied'
                Message   = "chroma: Couldn't remove the 'Chroma - Ember' color scheme, so it was left in settings.json."
                Action    = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType     = 'profileProperty'
                Name          = 'Git Bash'
                Detail        = 'qa denied'
                ExceptionType = 'System.UnauthorizedAccessException'
                Retry         = 'undo'
                Slug          = ''
                Id            = 'ChromaTabRestoreFailed'
                Category      = 'PermissionDenied'
                Message       = "chroma: Couldn't restore the 'Git Bash' tab, so it was left as it is."
                Action        = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType     = 'profileProperty'
                Name          = 'Git Bash'
                Detail        = 'Could not read file'
                ExceptionType = 'System.IO.IOException'
                ChromaOp      = 'read'
                Retry         = 'undo'
                Slug          = ''
                Id            = 'ChromaTabRestoreFailed'
                Category      = 'ReadError'
                Message       = "chroma: Couldn't restore the 'Git Bash' tab, so it was left as it is."
                Action        = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType     = 'profileProperty'
                Name          = 'Git Bash'
                Detail        = 'qa json'
                ExceptionType = 'System.Text.Json.JsonException'
                Retry         = 'undo'
                Slug          = ''
                Id            = 'ChromaTabRestoreFailed'
                Category      = 'InvalidData'
                Message       = "chroma: Couldn't restore the 'Git Bash' tab, so it was left as it is."
                Action        = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType     = 'profileProperty'
                Name          = 'Git Bash'
                Detail        = "'x' is an invalid start of a value."
                ExceptionType = 'System.Text.Json.JsonException'
                Retry         = 'undo'
                Slug          = ''
                Id            = 'ChromaTabRestoreFailed'
                Category      = 'InvalidData'
                Message       = "chroma: Couldn't restore the 'Git Bash' tab, so it was left as it is."
                Action        = 'Run chroma undo again to retry it.'
            },
            @{
                EntryType      = 'scheme'
                Name           = ''
                Detail         = 'settings.json could not be parsed'
                ExceptionKind  = 'StrictJson'
                Retry          = 'undo'
                Slug      = ''
                Id        = 'ChromaSchemeRestoreFailed'
                Category  = 'InvalidData'
                Message   = "chroma: Couldn't remove a color scheme, so it was left in settings.json."
                Action    = 'Run chroma undo again to retry it.'
            }
        )
        foreach ($case in $cases) {
            $global:Error.Clear()
            InModuleScope Chroma -Parameters @{ Case = $case; Settings = $env:CHROMA_SETTINGS_PATH } {
                param($Case, $Settings)
                $failure = [pscustomobject]@{
                    EntryType      = [string]$Case['EntryType']
                    ProfileName    = [string]$Case['Name']
                    Detail         = [string]$Case['Detail']
                    ExceptionType  = [string]$Case['ExceptionType']
                    ExceptionKind  = [string]$Case['ExceptionKind']
                    ChromaOp       = [string]$Case['ChromaOp']
                    SettingsPath   = [string]$Settings
                }
                Write-ChromaUndoEntryFailures -Failures @($failure) -RetryCommand ([string]$Case.Retry) -Slug ([string]$Case.Slug)
            } 2>$null
            $LASTEXITCODE | Should -Be 3
            [string]$global:Error[0].Exception.Message | Should -Be ([string]$case.Message)
            [string]$global:Error[0].ErrorDetails.RecommendedAction | Should -Be ([string]$case.Action)
            [string]$global:Error[0].FullyQualifiedErrorId | Should -Match ('^' + [regex]::Escape([string]$case.Id))
            [string]$global:Error[0].CategoryInfo.Category | Should -Be ([string]$case.Category)
            [string]$global:Error[0].TargetObject | Should -Be $env:CHROMA_SETTINGS_PATH
        }
        InModuleScope Chroma {
            $script:ChromaUndoEntryFailed = $false
            $script:ChromaDirectErrorLine = ''
            $script:ChromaDirectErrorAction = ''
        }
        $global:Error.Clear()
        $global:LASTEXITCODE = 0
    }

    It 'classifies undo failures from the operation flag' {
        InModuleScope Chroma {
            $readDenied = [pscustomobject]@{
                ExceptionType = 'System.UnauthorizedAccessException'
                ChromaOp      = 'read'
                Detail        = 'access was denied'
                SettingsPath  = 'C:\settings.json'
            }
            [string](Get-ChromaUndoFailureCategory $readDenied) | Should -Be 'PermissionDenied'
            $writeDenied = [pscustomobject]@{
                ExceptionType = 'System.UnauthorizedAccessException'
                ChromaOp      = 'write'
                Detail        = 'access was denied'
                SettingsPath  = 'C:\settings.json'
            }
            [string](Get-ChromaUndoFailureCategory $writeDenied) | Should -Be 'PermissionDenied'
            $readLocked = [pscustomobject]@{
                ExceptionType = 'System.IO.IOException'
                ChromaOp      = 'read'
                Detail        = 'The process cannot access the file because it is being used by another process.'
                SettingsPath  = 'C:\settings.json'
            }
            [string](Get-ChromaUndoFailureCategory $readLocked) | Should -Be 'ReadError'
            $writeLocked = [pscustomobject]@{
                ExceptionType = 'System.IO.IOException'
                ChromaOp      = 'write'
                Detail        = 'The process cannot access the file because it is being used by another process.'
                SettingsPath  = 'C:\settings.json'
            }
            [string](Get-ChromaUndoFailureCategory $writeLocked) | Should -Be 'WriteError'
            $parsed = [pscustomobject]@{
                ExceptionType = 'System.Text.Json.JsonException'
                Detail        = "'x' is an invalid start of a value."
                SettingsPath  = 'C:\not-settings.txt'
            }
            [string](Get-ChromaUndoFailureCategory $parsed) | Should -Be 'InvalidData'
            $argument = [pscustomobject]@{
                ExceptionType = 'System.ArgumentException'
                Detail        = 'Conversion from JSON failed with error: unexpected character'
            }
            [string](Get-ChromaUndoFailureCategory $argument) | Should -Be 'InvalidArgument'
            foreach ($ioName in @('System.IO.FileNotFoundException', 'System.IO.DirectoryNotFoundException', 'System.IO.PathTooLongException')) {
                $missingRead = [pscustomobject]@{ ExceptionType = $ioName; ChromaOp = 'read' }
                [string](Get-ChromaUndoFailureCategory $missingRead) | Should -Be 'ReadError'
                $missingWrite = [pscustomobject]@{ ExceptionType = $ioName; ChromaOp = 'write' }
                [string](Get-ChromaUndoFailureCategory $missingWrite) | Should -Be 'WriteError'
            }
            $secured = [pscustomobject]@{ ExceptionType = 'System.Security.SecurityException'; ChromaOp = 'read' }
            [string](Get-ChromaUndoFailureCategory $secured) | Should -Be 'PermissionDenied'
            $denied = New-Object System.UnauthorizedAccessException 'access was denied'
            Set-ChromaExceptionOp -Exception $denied -Op 'read'
            $caught = $null
            try { Stop-Chroma 3 'Could not read the file.' -Exception $denied }
            catch { $caught = $_ }
            (Get-ChromaExceptionDataValue -Exception $caught.Exception -Key 'ChromaOp') | Should -Be 'read'
            (Get-ChromaExceptionDataValue -Exception $caught.Exception -Key 'ChromaExceptionType') | Should -Be 'System.UnauthorizedAccessException'
            $saved = ${function:Undo-ChromaSettingsEntry}
            function Undo-ChromaSettingsEntry {
                $ex = New-Object System.IO.IOException 'locked'
                $null = $ex.Data.Add('ChromaOp', 'write')
                throw $ex
            }
            try {
                $entry = New-Object System.Collections.Specialized.OrderedDictionary
                $entry.Add('type', 'profileProperty')
                $entry.Add('property', 'colorScheme')
                $entry.Add('profileName', 'Git Bash')
                $undo = Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry)
                [string]$undo.Results[0].ChromaOp | Should -Be 'write'
                [string]$undo.Results[0].ExceptionType | Should -Be 'System.IO.IOException'
                [string](Get-ChromaUndoFailureCategory $undo.Results[0]) | Should -Be 'WriteError'
            }
            finally {
                ${function:Undo-ChromaSettingsEntry} = $saved
            }
            function Undo-ChromaSettingsEntry {
                # Undo parses with Read-ChromaStrictJson, not ConvertFrom-Json.
                # 5.1's ConvertFrom-Json throws a bare ArgumentException, which
                # the guard is supposed to let escape.
                Throw-ChromaStrictJson 'Unexpected end of JSON.'
            }
            try {
                $entry = New-Object System.Collections.Specialized.OrderedDictionary
                $entry.Add('type', 'profileProperty')
                $entry.Add('property', 'colorScheme')
                $entry.Add('profileName', 'Git Bash')
                $parsedUndo = Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry)
                [string]$parsedUndo.Results[0].Status | Should -Be 'failed'
                [string]$parsedUndo.Results[0].ExceptionType | Should -Be 'System.Exception'
                [string]$parsedUndo.Results[0].ExceptionKind | Should -Be 'StrictJson'
                [string](Get-ChromaUndoFailureCategory $parsedUndo.Results[0]) | Should -Be 'InvalidData'
            }
            finally {
                ${function:Undo-ChromaSettingsEntry} = $saved
            }
            function Undo-ChromaSettingsEntry {
                throw (New-Object System.ArgumentException 'The path is empty.', 'path')
            }
            try {
                $entry = New-Object System.Collections.Specialized.OrderedDictionary
                $entry.Add('type', 'profileProperty')
                $entry.Add('property', 'colorScheme')
                $entry.Add('profileName', 'Git Bash')
                $pathUndo = Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry)
                [string]$pathUndo.Results[0].Status | Should -Be 'failed'
                [string]$pathUndo.Results[0].ExceptionType | Should -Be 'System.ArgumentException'
            }
            finally {
                ${function:Undo-ChromaSettingsEntry} = $saved
            }
            function Undo-ChromaSettingsEntry {
                throw (New-Object System.ArgumentException 'Value cannot be null.')
            }
            $bugEscaped = $false
            try {
                $entry = New-Object System.Collections.Specialized.OrderedDictionary
                $entry.Add('type', 'profileProperty')
                $entry.Add('property', 'colorScheme')
                $entry.Add('profileName', 'Git Bash')
                try {
                    Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry) | Out-Null
                }
                catch {
                    if ($_.Exception -is [System.ArgumentException]) { $bugEscaped = $true }
                    else { throw }
                }
            }
            finally {
                ${function:Undo-ChromaSettingsEntry} = $saved
            }
            $bugEscaped | Should -BeTrue
            function Undo-ChromaSettingsEntry {
                throw (New-Object System.ArgumentNullException 'path')
            }
            $nullEscaped = $false
            try {
                $entry = New-Object System.Collections.Specialized.OrderedDictionary
                $entry.Add('type', 'profileProperty')
                $entry.Add('property', 'colorScheme')
                $entry.Add('profileName', 'Git Bash')
                try {
                    Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry) | Out-Null
                }
                catch {
                    if ($_.Exception -is [System.ArgumentNullException]) { $nullEscaped = $true }
                    else { throw }
                }
            }
            finally {
                ${function:Undo-ChromaSettingsEntry} = $saved
            }
            $nullEscaped | Should -BeTrue
            $savedJoin = ${function:Get-ChromaJoinedFullPath}
            function Undo-ChromaSettingsEntry {
                $null = Resolve-ChromaJoinedFullPath -Parent 'parent' -Child 'child'
            }
            function Get-ChromaJoinedFullPath {
                throw [System.ArgumentException]::new('Illegal characters in path.')
            }
            try {
                $global:Error.Clear()
                $global:LASTEXITCODE = 0
                $entry = New-Object System.Collections.Specialized.OrderedDictionary
                $entry.Add('type', 'profileProperty')
                $entry.Add('property', 'colorScheme')
                $entry.Add('profileName', 'Git Bash')
                $pathUndo = Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry)
                [string]$pathUndo.Results[0].Status | Should -Be 'failed'
                [string]$pathUndo.Results[0].ExceptionType | Should -Be 'System.ArgumentException'
                [string](Get-ChromaUndoFailureCategory $pathUndo.Results[0]) | Should -Be 'InvalidArgument'
                Write-ChromaUndoEntryFailures -Failures @($pathUndo.Results[0])
                $LASTEXITCODE | Should -Be 3
                [string]$global:Error[0].CategoryInfo.Category | Should -Be 'InvalidArgument'
                function Get-ChromaJoinedFullPath {
                    throw [System.NotSupportedException]::new('The given path''s format is not supported.')
                }
                $global:Error.Clear()
                $global:LASTEXITCODE = 0
                $unsupported = Invoke-ChromaSettingsEntryUndo -Text '{ "profiles": { "list": [] } }' -Entries @($entry)
                [string]$unsupported.Results[0].Status | Should -Be 'failed'
                [string]$unsupported.Results[0].ExceptionType | Should -Be 'System.ArgumentException'
                [string](Get-ChromaUndoFailureCategory $unsupported.Results[0]) | Should -Be 'InvalidArgument'
                Write-ChromaUndoEntryFailures -Failures @($unsupported.Results[0])
                $LASTEXITCODE | Should -Be 3
                [string]$global:Error[0].CategoryInfo.Category | Should -Be 'InvalidArgument'
            }
            finally {
                ${function:Get-ChromaJoinedFullPath} = $savedJoin
                ${function:Undo-ChromaSettingsEntry} = $saved
            }
        }
    }

    It 'classifies real file errors from the exception type' {
        $global:Error.Clear()
        $missing = Join-Path $script:Lab 'missing-settings.json'
        if (Test-Path -LiteralPath $missing) { Remove-Item -LiteralPath $missing -Force }
        $missingRecord = InModuleScope Chroma -Parameters @{ Path = $missing } {
            param($Path)
            $caught = $null
            try { Read-ChromaUtf8File $Path }
            catch { $caught = $_ }
            return $caught
        }
        $missingRecord | Should -Not -BeNullOrEmpty
        [string]$missingRecord.CategoryInfo.Category | Should -Be 'ReadError'
        $item = Get-Item -LiteralPath $env:CHROMA_SETTINGS_PATH
        $item.IsReadOnly = $true
        try {
            $caught = $null
            try { Set-ChromaTheme -Slug ember -NoWindowTheme }
            catch { $caught = $_ }
            $caught | Should -Not -BeNullOrEmpty
            [string]$caught.CategoryInfo.Category | Should -Be 'PermissionDenied'
        }
        finally {
            $item.IsReadOnly = $false
        }
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $item = Get-Item -LiteralPath $env:CHROMA_SETTINGS_PATH
        $item.IsReadOnly = $true
        try {
            $caught = $null
            try { Restore-ChromaTheme }
            catch { $caught = $_ }
            $caught | Should -Not -BeNullOrEmpty
            [string]$caught.CategoryInfo.Category | Should -Be 'PermissionDenied'
        }
        finally {
            $item.IsReadOnly = $false
        }
        $roDir = Join-Path $script:Lab 'readonly-settings-dir'
        if (Test-Path -LiteralPath $roDir) { Remove-Item -LiteralPath $roDir -Recurse -Force }
        New-Item -ItemType Directory -Path $roDir | Out-Null
        $roSettings = Join-Path $roDir 'settings.json'
        $roDesktop = Join-Path $roDir 'desktop.ps1'
        $roCore = Join-Path $roDir 'core.ps1'
        Copy-Item -LiteralPath $env:CHROMA_SETTINGS_PATH -Destination $roSettings
        [System.IO.File]::WriteAllText($roDesktop, "# user desktop`n")
        [System.IO.File]::WriteAllText($roCore, "# user core`n")
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $savedDesktop = $env:CHROMA_PROFILE_DESKTOP
        $savedCore = $env:CHROMA_PROFILE_CORE
        $env:CHROMA_SETTINGS_PATH = $roSettings
        $env:CHROMA_PROFILE_DESKTOP = $roDesktop
        $env:CHROMA_PROFILE_CORE = $roCore
        try {
            if ($env:OS -ne 'Windows_NT') { & chmod a-w $roDir }
            $beforeHash = (Get-FileHash -LiteralPath $roSettings).Hash
            $applyCaught = $null
            try { Set-ChromaTheme -Slug moss -NoWindowTheme }
            catch { $applyCaught = $_ }
            $afterHash = (Get-FileHash -LiteralPath $roSettings).Hash
            if ($afterHash -eq $beforeHash -and $applyCaught) {
                [string]$applyCaught.CategoryInfo.Category | Should -BeIn @('PermissionDenied', 'WriteError')
            }
            if ($env:OS -ne 'Windows_NT') { & chmod u+w $roDir }
            $applyOk = $null
            try { Set-ChromaTheme -Slug moss -NoWindowTheme }
            catch { $applyOk = $_ }
            if (-not $applyOk) {
                if ($env:OS -ne 'Windows_NT') { & chmod a-w $roDir }
                $restoreBefore = (Get-FileHash -LiteralPath $roSettings).Hash
                $restoreCaught = $null
                try { Restore-ChromaTheme }
                catch { $restoreCaught = $_ }
                $restoreAfter = (Get-FileHash -LiteralPath $roSettings).Hash
                if ($restoreAfter -eq $restoreBefore -and $restoreCaught) {
                    [string]$restoreCaught.CategoryInfo.Category | Should -BeIn @('PermissionDenied', 'WriteError')
                }
            }
        }
        finally {
            if ($env:OS -ne 'Windows_NT') { & chmod u+w $roDir }
            $env:CHROMA_SETTINGS_PATH = $savedSettings
            $env:CHROMA_PROFILE_DESKTOP = $savedDesktop
            $env:CHROMA_PROFILE_CORE = $savedCore
        }
        $blocked = Join-Path $script:Lab 'chmod-000-read.json'
        [System.IO.File]::WriteAllText($blocked, '{}')
        if ($env:OS -eq 'Windows_NT') { return }
        & chmod 000 $blocked
        try {
            $readRecord = InModuleScope Chroma -Parameters @{ Path = $blocked } {
                param($Path)
                try { Read-ChromaUtf8File $Path }
                catch { return $_ }
                return $null
            }
            if ($null -eq $readRecord) { return }
            $readCat = [string]$readRecord.CategoryInfo.Category
            $readCat | Should -Be 'PermissionDenied'
        }
        finally {
            & chmod u+w $blocked
        }
    }

    It 'classifies corrupt settings, a missing theme, and unreadable files' {
        $settingsBefore = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, '{', $script:Utf8)
        $parseCaught = $null
        try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
        catch { $parseCaught = $_ }
        $parseCaught | Should -Not -BeNullOrEmpty
        [string]$parseCaught.CategoryInfo.Category | Should -Be 'InvalidData'
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settingsBefore, $script:Utf8)
        $missingTheme = Join-Path $script:Lab 'missing-validate.tctheme.json'
        if (Test-Path -LiteralPath $missingTheme) { Remove-Item -LiteralPath $missingTheme -Force }
        $missingCaught = $null
        try { Test-ChromaTheme -Path $missingTheme }
        catch { $missingCaught = $_ }
        $missingCaught | Should -Not -BeNullOrEmpty
        [string]$missingCaught.CategoryInfo.Category | Should -Be 'ReadError'
        $lockedTheme = Join-Path $script:Lab 'locked-validate.tctheme.json'
        Copy-Item -LiteralPath (Join-Path $script:Repo 'themes/ember/ember.tctheme.json') -Destination $lockedTheme -Force
        $lockedState = Join-Path $script:Lab 'locked-state.json'
        [System.IO.File]::WriteAllText($lockedState, '{"activeSlug":"ember"}' + "`n", $script:Utf8)
        $savedState = $env:CHROMA_STATE_PATH
        try {
            if ($env:OS -eq 'Windows_NT') { return }
            & chmod 000 $lockedTheme
            & chmod 000 $lockedState
            $themeCaught = $null
            try { Test-ChromaTheme -Path $lockedTheme }
            catch { $themeCaught = $_ }
            if (-not $themeCaught) { return }
            [string]$themeCaught.CategoryInfo.Category | Should -Be 'PermissionDenied'
            $env:CHROMA_STATE_PATH = $lockedState
            $stateCaught = $null
            try { Get-ChromaCurrentTheme }
            catch { $stateCaught = $_ }
            if (-not $stateCaught) { return }
            [string]$stateCaught.CategoryInfo.Category | Should -Be 'PermissionDenied'
            $library = Join-Path $env:CHROMA_HOME 'themes'
            if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
            $slugDir = Join-Path $library 'ember'
            if (Test-Path -LiteralPath $slugDir) { Remove-Item -LiteralPath $slugDir -Recurse -Force }
            & chmod a-w $library
            $importSource = Join-Path $script:Repo 'themes/ember/ember.tctheme.json'
            $importCaught = $null
            try { Import-ChromaTheme -Path $importSource -Confirm:$false }
            catch { $importCaught = $_ }
            & chmod u+w $library
            $importCaught | Should -Not -BeNullOrEmpty
            [string]$importCaught.CategoryInfo.Category | Should -Be 'PermissionDenied'
        }
        finally {
            if ($env:OS -ne 'Windows_NT') {
                if (Test-Path -LiteralPath $lockedTheme) { & chmod 644 $lockedTheme }
                if (Test-Path -LiteralPath $lockedState) { & chmod 644 $lockedState }
                $library = Join-Path $env:CHROMA_HOME 'themes'
                if (Test-Path -LiteralPath $library) { & chmod u+w $library }
            }
            if ($null -eq $savedState) { Remove-Item Env:CHROMA_STATE_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_STATE_PATH = $savedState }
        }
    }

    It 'classifies folder reads, corrupt settings, and denied writes' {
        $settingsBefore = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        $stateBefore = $env:CHROMA_STATE_PATH
        try {
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, '{ "profiles": tru }', $script:Utf8)
            $literal = $null
            try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
            catch { $literal = $_ }
            $literal | Should -Not -BeNullOrEmpty
            [string]$literal.CategoryInfo.Category | Should -Be 'InvalidData'
            $enc = New-Object System.Text.UnicodeEncoding $false, $true
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settingsBefore, $enc)
            $utf16 = $null
            try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
            catch { $utf16 = $_ }
            $utf16 | Should -Not -BeNullOrEmpty
            [string]$utf16.CategoryInfo.Category | Should -Be 'InvalidData'
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settingsBefore, $script:Utf8)
            $themeFolder = Join-Path $script:Lab 'theme-is-folder'
            if (Test-Path -LiteralPath $themeFolder) { Remove-Item -LiteralPath $themeFolder -Recurse -Force }
            New-Item -ItemType Directory -Path $themeFolder | Out-Null
            $validateFolder = $null
            try { Test-ChromaTheme -Path $themeFolder }
            catch { $validateFolder = $_ }
            $validateFolder | Should -Not -BeNullOrEmpty
            [string]$validateFolder.CategoryInfo.Category | Should -Be 'ReadError'
            $importFolder = $null
            try { Import-ChromaTheme -Path $themeFolder -Confirm:$false }
            catch { $importFolder = $_ }
            $importFolder | Should -Not -BeNullOrEmpty
            [string]$importFolder.CategoryInfo.Category | Should -Be 'ReadError'
            if ($env:OS -eq 'Windows_NT') { return }
            $lockedState = Join-Path $script:Lab 'apply-locked-state.json'
            [System.IO.File]::WriteAllText($lockedState, '{"activeSlug":"ember"}' + "`n", $script:Utf8)
            & chmod 000 $lockedState
            $env:CHROMA_STATE_PATH = $lockedState
            $applyState = $null
            try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
            catch { $applyState = $_ }
            $applyState | Should -Not -BeNullOrEmpty
            [string]$applyState.CategoryInfo.Category | Should -Be 'PermissionDenied'
            $undoState = $null
            try { Restore-ChromaTheme -Confirm:$false }
            catch { $undoState = $_ }
            $undoState | Should -Not -BeNullOrEmpty
            [string]$undoState.CategoryInfo.Category | Should -Be 'PermissionDenied'
            & chmod 644 $lockedState
            [System.IO.File]::WriteAllText($lockedState, '{"activeSlug":""}' + "`n", $script:Utf8)
            & chmod 444 $lockedState
            $writeState = $null
            try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
            catch { $writeState = $_ }
            $writeState | Should -Not -BeNullOrEmpty
            [string]$writeState.CategoryInfo.Category | Should -Be 'PermissionDenied'
            & chmod 644 $lockedState
            $roHome = Join-Path $script:Lab 'ro-chroma-home'
            if (Test-Path -LiteralPath $roHome) { Remove-Item -LiteralPath $roHome -Recurse -Force }
            New-Item -ItemType Directory -Path $roHome | Out-Null
            $roState = Join-Path $roHome 'state.json'
            & chmod 555 $roHome
            $env:CHROMA_STATE_PATH = $roState
            $writeDir = $null
            try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
            catch { $writeDir = $_ }
            & chmod 755 $roHome
            $writeDir | Should -Not -BeNullOrEmpty
            [string]$writeDir.CategoryInfo.Category | Should -Be 'PermissionDenied'
            $modules = Join-Path $script:Lab 'ro-modules/WindowsPowerShell/Modules'
            New-Item -ItemType Directory -Path $modules -Force | Out-Null
            & chmod 555 $modules
            $installDocs = Join-Path $script:Lab 'ro-modules'
            $savedDocs = $env:CHROMA_DOCUMENTS
            $env:CHROMA_DOCUMENTS = $installDocs
            $installCaught = $null
            try { Install-ChromaModule -SourceRoot (Join-Path $script:Repo 'Chroma') -Confirm:$false }
            catch { $installCaught = $_ }
            if ($null -ne $savedDocs) { $env:CHROMA_DOCUMENTS = $savedDocs }
            else { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            & chmod 755 $modules
            $installCaught | Should -Not -BeNullOrEmpty
            [string]$installCaught.CategoryInfo.Category | Should -Be 'PermissionDenied'
            [string]$installCaught.Exception.Message | Should -Match "Could not write '.*' because access was denied\."
            [string]$installCaught.Exception.Message | Should -Not -Match 'Access to the path'
            $library = Join-Path $env:CHROMA_HOME 'themes'
            if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
            $importSource = Join-Path $script:Repo 'themes/ember/ember.tctheme.json'
            Import-ChromaTheme -Path $importSource -Confirm:$false | Out-Null
            $slugDir = Join-Path $library 'ember'
            $themeFile = Join-Path $slugDir 'ember.tctheme.json'
            & chmod 444 $themeFile
            & chmod 555 $slugDir
            $replaceWarnings = @()
            $replaced = Import-ChromaTheme -Path $importSource -Force -Confirm:$false -WarningVariable replaceWarnings
            $asideLeft = @(Get-ChildItem -LiteralPath $library -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.ember.aside-*' })
            foreach ($asideDir in @($asideLeft)) { & chmod -R u+w $asideDir.FullName }
            & chmod -R u+w $slugDir
            [string]$replaced | Should -Match 'Imported ember'
            (@($replaceWarnings) -join "`n") | Should -Match "couldn't delete the old copy"
            (@($replaceWarnings) -join "`n") | Should -Not -Match 'No changes were written'
            $LASTEXITCODE | Should -Be 0
            Test-Path -LiteralPath $themeFile | Should -BeTrue
        }
        finally {
            if ($env:OS -ne 'Windows_NT') {
                $lockedState = Join-Path $script:Lab 'apply-locked-state.json'
                if (Test-Path -LiteralPath $lockedState) { & chmod 644 $lockedState }
                $roHome = Join-Path $script:Lab 'ro-chroma-home'
                if (Test-Path -LiteralPath $roHome) { & chmod 755 $roHome }
                $modules = Join-Path $script:Lab 'ro-modules/WindowsPowerShell/Modules'
                if (Test-Path -LiteralPath $modules) { & chmod 755 $modules }
                $slugDir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'ember'
                $themeRoot = Join-Path $env:CHROMA_HOME 'themes'
                if (Test-Path -LiteralPath $themeRoot) {
                    foreach ($asideDir in @(Get-ChildItem -LiteralPath $themeRoot -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.aside-*' -or $_.Name -like '.*.staging-*' })) {
                        & chmod -R u+w $asideDir.FullName
                    }
                }
                if (Test-Path -LiteralPath $slugDir) {
                    & chmod -R u+w $slugDir
                }
            }
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settingsBefore, $script:Utf8)
            if ($null -eq $stateBefore) { Remove-Item Env:CHROMA_STATE_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_STATE_PATH = $stateBefore }
        }
    }

    It 'keeps an imported theme when the library parent cannot be written' {
        if ($env:OS -eq 'Windows_NT') { return }
        $library = Join-Path $env:CHROMA_HOME 'themes'
        if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
        $importSource = Join-Path $script:Repo 'themes/ember/ember.tctheme.json'
        Import-ChromaTheme -Path $importSource -Confirm:$false | Out-Null
        $slugDir = Join-Path $library 'ember'
        $themeFile = Join-Path $slugDir 'ember.tctheme.json'
        $before = (Get-FileHash -LiteralPath $themeFile -Algorithm SHA256).Hash
        & chmod 755 $slugDir
        & chmod 555 $library
        $caught = $null
        try { Import-ChromaTheme -Path $importSource -Force -Confirm:$false }
        catch { $caught = $_ }
        & chmod 755 $library
        $caught | Should -Not -BeNullOrEmpty
        [string]$caught.CategoryInfo.Category | Should -Be 'PermissionDenied'
        [string]$caught.Exception.Message | Should -Match 'No changes were written\.'
        Test-Path -LiteralPath $themeFile | Should -BeTrue
        (Get-FileHash -LiteralPath $themeFile -Algorithm SHA256).Hash | Should -Be $before
        $applied = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
    }

    It 'imports the shipped harbor-night example as a number' {
        $number = InModuleScope Chroma { ConvertTo-ChromaJsonText 0.2 }
        $number | Should -Be '0.2'
        $source = Join-Path $script:Repo 'examples/harbor-night.tctheme.json'
        $imported = chroma import $source -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        $imported.code | Should -Be 0
        $dest = Join-Path (Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'harbor-night') 'harbor-night.tctheme.json'
        $asset = Join-Path (Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'harbor-night') (Join-Path 'assets' 'harbor-glow.png')
        Test-Path -LiteralPath $asset | Should -BeTrue
        $text = [System.IO.File]::ReadAllText($dest)
        $text | Should -Match '"backgroundImageOpacity": 0\.2'
        $text | Should -Not -Match '"backgroundImageOpacity": "0\.2"'
        $validated = chroma validate $dest -Json | ConvertFrom-Json
        $validated.ok | Should -BeTrue
        $validated.valid | Should -BeTrue
        $listed = chroma list -Json | ConvertFrom-Json
        $harbor = @($listed.themes | Where-Object { [string]$_.slug -ceq 'harbor-night' -and [string]$_.source -ceq 'installed' })
        @($harbor).Count | Should -Be 1
        [string]$harbor[0].path | Should -Be $dest
        $applied = chroma apply harbor-night -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
    }

    It 'keeps the new theme when the old copy cannot be deleted' {
        if ($env:OS -eq 'Windows_NT') { return }
        $source = Join-Path $script:Repo 'examples/harbor-night.tctheme.json'
        chroma import $source -Json | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $slugDir = Join-Path $library 'harbor-night'
        $locked = Join-Path $slugDir 'locked'
        New-Item -ItemType Directory -Path $locked | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $locked 'keep.txt'), 'keep')
        & chmod 555 $locked
        try {
            $warnings = @()
            $result = Import-ChromaTheme -Path $source -Force -Confirm:$false -Json -WarningVariable warnings | ConvertFrom-Json
            $result.ok | Should -BeTrue
            $result.code | Should -Be 0
            $LASTEXITCODE | Should -Be 0
            $asset = Join-Path $slugDir (Join-Path 'assets' 'harbor-glow.png')
            Test-Path -LiteralPath $asset | Should -BeTrue
            $themeText = [System.IO.File]::ReadAllText((Join-Path $slugDir 'harbor-night.tctheme.json'))
            $themeText | Should -Match '"backgroundImageOpacity": 0\.2'
            $warningText = @($warnings) -join "`n"
            $warningText | Should -Match "Imported harbor-night, but couldn't delete the old copy in '"
            $warningText | Should -Match 'You can delete that folder\.'
            $warningText | Should -Not -Match 'No changes were written'
            $match = [regex]::Match($warningText, "couldn't delete the old copy in '([^']+)'")
            $match.Success | Should -BeTrue
            Test-Path -LiteralPath $match.Groups[1].Value | Should -BeTrue
            $match.Groups[1].Value | Should -Match '\.harbor-night\.aside-'
            (@($result.warnings) -join "`n") | Should -Be $warningText
        }
        finally {
            if (Test-Path -LiteralPath $library) {
                foreach ($asideDir in @(Get-ChildItem -LiteralPath $library -Force -Directory -ErrorAction SilentlyContinue)) {
                    & chmod -R u+w $asideDir.FullName
                }
            }
        }
    }

    It 'reports a failed swap when the old theme cannot be restored' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        chroma import $source -Json | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $slugDir = Join-Path $library 'moss'
        $themeFile = Join-Path $slugDir 'moss.tctheme.json'
        $before = (Get-FileHash -LiteralPath $themeFile -Algorithm SHA256).Hash
        InModuleScope Chroma {
            $script:ChromaSavedImportMove = ${function:Move-ChromaImportDirectory}
            $script:ChromaImportMoveCount = 0
            ${function:Move-ChromaImportDirectory} = {
                param($Path, $Destination)
                $script:ChromaImportMoveCount++
                if ($script:ChromaImportMoveCount -eq 1) {
                    [System.IO.Directory]::Move($Path, $Destination)
                    return
                }
                throw (New-Object System.IO.IOException 'rename blocked')
            }
        }
        $caught = $null
        try { Import-ChromaTheme -Path $source -Force -Confirm:$false }
        catch { $caught = $_ }
        finally {
            InModuleScope Chroma {
                ${function:Move-ChromaImportDirectory} = $script:ChromaSavedImportMove
                $script:ChromaImportMoveCount = 0
            }
        }
        $caught | Should -Not -BeNullOrEmpty
        [string]$caught.Exception.Message | Should -Match "Couldn't replace theme 'moss' or put the old copy back\."
        [string]$caught.Exception.Message | Should -Not -Match '^chroma:'
        [string]$caught.Exception.Message | Should -Match 'To get it back, rename that folder to ''moss''\.'
        [string]$caught.Exception.Message | Should -Not -Match 'No changes were written'
        $LASTEXITCODE | Should -Be 3
        Test-Path -LiteralPath $slugDir | Should -BeFalse
        $aside = @(Get-ChildItem -LiteralPath $library -Force -Directory | Where-Object { $_.Name -like '.moss.aside-*' })
        @($aside).Count | Should -Be 1
        $oldFile = Join-Path $aside[0].FullName 'moss.tctheme.json'
        Test-Path -LiteralPath $oldFile | Should -BeTrue
        (Get-FileHash -LiteralPath $oldFile -Algorithm SHA256).Hash | Should -Be $before
        [string]$caught.Exception.Message | Should -Match ([regex]::Escape($aside[0].FullName))
    }

    It 'says access was denied for an import exception that does not say denied' {
        $source = Join-Path $script:Repo 'themes/linen/linen.tctheme.json'
        InModuleScope Chroma {
            $script:ChromaSavedWriteUtf8 = ${function:Write-ChromaUtf8File}
            ${function:Write-ChromaUtf8File} = {
                throw (New-Object System.UnauthorizedAccessException 'blocked')
            }
        }
        try {
            $caught = $null
            try { Import-ChromaTheme -Path $source -Confirm:$false }
            catch { $caught = $_ }
            $caught | Should -Not -BeNullOrEmpty
            [string]$caught.Exception.Message | Should -Match 'access was denied'
            [string]$caught.Exception.Message | Should -Match 'No changes were written'
            [string]$caught.Exception.Message | Should -Not -Match 'blocked'
            [string]$caught.CategoryInfo.Category | Should -Be 'PermissionDenied'
            $LASTEXITCODE | Should -Be 3
        }
        finally {
            InModuleScope Chroma { ${function:Write-ChromaUtf8File} = $script:ChromaSavedWriteUtf8 }
        }
    }

    It 'refuses an import stage path that already exists' {
        $library = Join-Path $env:CHROMA_HOME 'themes'
        if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
        $occupied = Join-Path $library '.stage-occupied'
        New-Item -ItemType Directory -Path $occupied | Out-Null
        $caught = $null
        try {
            InModuleScope Chroma -Parameters @{ Path = $occupied } {
                param($Path)
                Assert-ChromaImportStageClear -Path $Path -Slug 'stage-occupied'
            }
        }
        catch { $caught = $_ }
        $caught | Should -Not -BeNullOrEmpty
        [string]$caught.Exception.Message | Should -Match 'already exists'
        [string]$caught.Exception.Message | Should -Match 'No changes were written'
        [string]$caught.Exception.Message | Should -Match ([regex]::Escape($occupied))
        [string]$caught.CategoryInfo.Category | Should -Be 'InvalidArgument'
        # A dangling link has no target, and Exists would report it missing.
        # GetAttributes still sees the link, so the stage stays refused.
        $link = Join-Path $library '.stage-dangling'
        $linked = $false
        try {
            New-Item -ItemType SymbolicLink -Path $link -Target (Join-Path $library 'missing-stage-target') -ErrorAction Stop | Out-Null
            $probe = Get-Item -LiteralPath $link -Force
            $linked = [bool]($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not [string]::IsNullOrWhiteSpace([string]$probe.LinkType)
        }
        catch { $linked = $false }
        if (-not $linked) { return }
        $linkCaught = $null
        try {
            InModuleScope Chroma -Parameters @{ Path = $link } {
                param($Path)
                Assert-ChromaImportStageClear -Path $Path -Slug 'stage-dangling'
            }
        }
        catch { $linkCaught = $_ }
        $linkCaught | Should -Not -BeNullOrEmpty
        [string]$linkCaught.Exception.Message | Should -Match 'already exists'
        [string]$linkCaught.Exception.Message | Should -Match ([regex]::Escape($link))
    }

    It 'leaves a pre-existing import stage file byte for byte' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        $library = Join-Path $env:CHROMA_HOME 'themes'
        if (-not [System.IO.Directory]::Exists($library)) { [System.IO.Directory]::CreateDirectory($library) | Out-Null }
        $token = 'fixedstage'
        $stage = Join-Path $library ('.moss.staging-' + $token)
        $payload = [System.Text.Encoding]::UTF8.GetBytes('pre-existing stage')
        [System.IO.File]::WriteAllBytes($stage, $payload)
        $before = (Get-FileHash -LiteralPath $stage -Algorithm SHA256).Hash
        InModuleScope Chroma -Parameters @{ Token = $token } {
            param($Token)
            $script:ChromaImportNameToken = $Token
        }
        try {
            $caught = $null
            try { Import-ChromaTheme -Path $source -Confirm:$false }
            catch { $caught = $_ }
            $caught | Should -Not -BeNullOrEmpty
            [string]$caught.CategoryInfo.Category | Should -Be 'InvalidArgument'
            [string]$caught.Exception.Message | Should -Match 'already exists'
            [string]$caught.Exception.Message | Should -Match 'No changes were written'
            [string]$caught.Exception.Message | Should -Not -Match '^chroma:'
            [string]$caught.Exception.Message | Should -Match ([regex]::Escape($stage))
            $LASTEXITCODE | Should -Be 3
            [System.IO.File]::Exists($stage) | Should -BeTrue
            (Get-FileHash -LiteralPath $stage -Algorithm SHA256).Hash | Should -Be $before
            Test-Path -LiteralPath (Join-Path $library 'moss') | Should -BeFalse
        }
        finally {
            InModuleScope Chroma { $script:ChromaImportNameToken = '' }
        }
    }

    It 'leaves a pre-existing aside path byte for byte' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        Import-ChromaTheme -Path $source -Confirm:$false | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $themeFile = Join-Path (Join-Path $library 'moss') 'moss.tctheme.json'
        $beforeTheme = (Get-FileHash -LiteralPath $themeFile -Algorithm SHA256).Hash
        $token = 'fixedaside'
        $aside = Join-Path $library ('.moss.aside-' + $token)
        $stage = Join-Path $library ('.moss.staging-' + $token)
        $payload = [System.Text.Encoding]::UTF8.GetBytes('pre-existing aside')
        [System.IO.File]::WriteAllBytes($aside, $payload)
        $beforeAside = (Get-FileHash -LiteralPath $aside -Algorithm SHA256).Hash
        InModuleScope Chroma -Parameters @{ Token = $token } {
            param($Token)
            $script:ChromaImportNameToken = $Token
        }
        try {
            $caught = $null
            try { Import-ChromaTheme -Path $source -Force -Confirm:$false }
            catch { $caught = $_ }
            $caught | Should -Not -BeNullOrEmpty
            $LASTEXITCODE | Should -Be 3
            [string]$caught.Exception.Message | Should -Match 'No changes were written'
            [string]$caught.Exception.Message | Should -Not -Match "Couldn't replace theme"
            [string]$caught.Exception.Message | Should -Not -Match '^chroma:'
            (Get-FileHash -LiteralPath $themeFile -Algorithm SHA256).Hash | Should -Be $beforeTheme
            [System.IO.File]::Exists($aside) | Should -BeTrue
            (Get-FileHash -LiteralPath $aside -Algorithm SHA256).Hash | Should -Be $beforeAside
            [System.IO.Directory]::Exists($stage) | Should -BeFalse
            $left = @([System.IO.Directory]::GetDirectories($library) | Where-Object {
                    [System.IO.Path]::GetFileName($_) -like '.moss.staging-*' -or [System.IO.Path]::GetFileName($_) -like '.moss.aside-*'
                })
            @($left).Count | Should -Be 0
        }
        finally {
            InModuleScope Chroma { $script:ChromaImportNameToken = '' }
        }
    }

    function script:Assert-ChromaWildcardLibraryImport {
        param(
            [Parameter(Mandatory = $true)][string]$HomeName,
            [Parameter(Mandatory = $true)][string[]]$Siblings,
            [Parameter(Mandatory = $true)][string]$LocationName
        )
        foreach ($part in @($HomeName) + @($Siblings)) {
            if ($env:OS -eq 'Windows_NT' -and ($part.Contains('*') -or $part.Contains('?'))) { return }
        }
        $savedHome = $env:CHROMA_HOME
        $savedLocation = Get-Location
        $base = Join-Path $script:Lab ('wild-' + $LocationName)
        $elsewhere = Join-Path $script:Lab ('cwd-' + $LocationName)
        try {
            if ([System.IO.Directory]::Exists($base)) { [System.IO.Directory]::Delete($base, $true) }
            $themeHome = Join-Path $base $HomeName
            $library = Join-Path $themeHome 'themes'
            [System.IO.Directory]::CreateDirectory($library) | Out-Null
            foreach ($sibling in @($Siblings)) {
                [System.IO.Directory]::CreateDirectory((Join-Path (Join-Path $base $sibling) 'themes')) | Out-Null
            }
            [System.IO.Directory]::CreateDirectory($elsewhere) | Out-Null
            $env:CHROMA_HOME = $themeHome
            Set-Location -LiteralPath $elsewhere
            $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
            $imported = chroma import $source -Json | ConvertFrom-Json
            $importError = ''
            if ($null -ne $imported) {
                $errorProp = $imported.PSObject.Properties['error']
                if ($errorProp) { $importError = [string]$errorProp.Value }
            }
            $imported.ok | Should -BeTrue -Because $importError
            $imported.code | Should -Be 0
            $dest = [System.IO.Path]::Combine($library, 'moss', 'moss.tctheme.json')
            [System.IO.File]::Exists($dest) | Should -BeTrue
            $validated = chroma validate $dest -Json | ConvertFrom-Json
            $validated.ok | Should -BeTrue
            $validated.valid | Should -BeTrue
            $listed = chroma list -Json | ConvertFrom-Json
            $installed = @($listed.themes | Where-Object { [string]$_.slug -ceq 'moss' -and [string]$_.source -ceq 'installed' })
            @($installed).Count | Should -Be 1
            [System.IO.Path]::GetFullPath([string]$installed[0].path) | Should -Be ([System.IO.Path]::GetFullPath($dest))
            $applied = chroma apply moss -NoWindowTheme -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $forced = chroma import $source -Force -Json | ConvertFrom-Json
            $forcedError = ''
            if ($null -ne $forced) {
                $forcedProp = $forced.PSObject.Properties['error']
                if ($forcedProp) { $forcedError = [string]$forcedProp.Value }
            }
            $forced.ok | Should -BeTrue -Because $forcedError
            $forced.code | Should -Be 0
            [System.IO.File]::Exists($dest) | Should -BeTrue
            $names = @([System.IO.Directory]::GetDirectories($library) | ForEach-Object { [System.IO.Path]::GetFileName($_) })
            @($names).Count | Should -Be 1
            [string]$names[0] | Should -Be 'moss'
            foreach ($sibling in @($Siblings)) {
                $siblingThemes = Join-Path (Join-Path $base $sibling) 'themes'
                @([System.IO.Directory]::GetFileSystemEntries($siblingThemes)).Count | Should -Be 0
            }
        }
        finally {
            Set-Location -LiteralPath $savedLocation.Path
            $env:CHROMA_HOME = $savedHome
            if ([System.IO.Directory]::Exists($base)) { [System.IO.Directory]::Delete($base, $true) }
            if ([System.IO.Directory]::Exists($elsewhere)) { [System.IO.Directory]::Delete($elsewhere, $true) }
        }
    }

    It 'imports into a library path that contains a star' {
        Assert-ChromaWildcardLibraryImport -HomeName 'st*r' -Siblings @('star') -LocationName 'star'
    }

    It 'imports into a library path that contains a question mark' {
        Assert-ChromaWildcardLibraryImport -HomeName 'q?z' -Siblings @('quz') -LocationName 'question'
    }

    It 'imports into a library path that contains a character class' {
        Assert-ChromaWildcardLibraryImport -HomeName '[ab]' -Siblings @('a', 'b') -LocationName 'class'
    }

    It 'imports into a library path named Sam [Work]' {
        Assert-ChromaWildcardLibraryImport -HomeName 'Sam [Work]' -Siblings @('Sam W') -LocationName 'work'
    }

    It 'imports into a library path with an unmatched bracket' {
        Assert-ChromaWildcardLibraryImport -HomeName 'Sam [Work' -Siblings @('Sam W') -LocationName 'unmatched'
    }

    It 'removes a directory link inside the old copy and leaves its target' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        Import-ChromaTheme -Path $source -Confirm:$false | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $slugDir = Join-Path $library 'moss'
        $target = Join-Path $script:Lab 'import-link-target'
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
        [System.IO.Directory]::CreateDirectory($target) | Out-Null
        $marker = Join-Path $target 'keep.txt'
        $payload = [System.Text.Encoding]::UTF8.GetBytes('junction-target')
        [System.IO.File]::WriteAllBytes($marker, $payload)
        $before = (Get-FileHash -LiteralPath $marker -Algorithm SHA256).Hash
        $link = Join-Path $slugDir 'linked'
        $linked = $false
        try {
            if ($env:OS -eq 'Windows_NT') {
                New-Item -ItemType Junction -Path $link -Target $target -ErrorAction Stop | Out-Null
            }
            else {
                New-Item -ItemType SymbolicLink -Path $link -Target $target -ErrorAction Stop | Out-Null
            }
            $probe = Get-Item -LiteralPath $link -Force
            $linked = [bool]($probe.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
        }
        catch { $linked = $false }
        if (-not $linked) {
            if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
            return
        }
        try {
            $forced = Import-ChromaTheme -Path $source -Force -Confirm:$false -Json | ConvertFrom-Json
            $forced.ok | Should -BeTrue
            [System.IO.File]::Exists($marker) | Should -BeTrue
            (Get-FileHash -LiteralPath $marker -Algorithm SHA256).Hash | Should -Be $before
            Test-Path -LiteralPath $link | Should -BeFalse
            $aside = @([System.IO.Directory]::GetDirectories($library) | Where-Object {
                    [System.IO.Path]::GetFileName($_) -like '.moss.aside-*'
                })
            @($aside).Count | Should -Be 0
        }
        finally {
            if (Test-Path -LiteralPath $link) {
                try { [System.IO.Directory]::Delete($link, $false) } catch { }
            }
            if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
        }
    }

    It 'replaces a dangling link at the theme folder' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        $library = Join-Path $env:CHROMA_HOME 'themes'
        if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
        $sentinel = Join-Path $env:CHROMA_HOME 'sentinel.txt'
        [System.IO.File]::WriteAllText($sentinel, 'outside-the-library')
        $before = (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash
        $missing = Join-Path $script:Lab 'missing-moss-target'
        if (Test-Path -LiteralPath $missing) { Remove-Item -LiteralPath $missing -Recurse -Force }
        $link = Join-Path $library 'moss'
        if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Recurse -Force }
        $linked = $false
        try {
            New-Item -ItemType SymbolicLink -Path $link -Target $missing -ErrorAction Stop | Out-Null
            $probe = Get-Item -LiteralPath $link -Force
            $linked = [bool]($probe.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -or -not [string]::IsNullOrWhiteSpace([string]$probe.LinkType)
        }
        catch { $linked = $false }
        if (-not $linked) {
            Set-ItResult -Skipped -Because 'this shell cannot create a symlink'
            return
        }
        try {
            $forced = Import-ChromaTheme -Path $source -Force -Confirm:$false -Json | ConvertFrom-Json
            $forced.ok | Should -BeTrue
            $installed = Join-Path $library 'moss'
            $themeFile = Join-Path $installed 'moss.tctheme.json'
            Test-Path -LiteralPath $themeFile | Should -BeTrue
            $installedAttributes = [System.IO.File]::GetAttributes($installed)
            ($installedAttributes -band [System.IO.FileAttributes]::ReparsePoint) | Should -Be 0
            ($installedAttributes -band [System.IO.FileAttributes]::Directory) | Should -Not -Be 0
            $aside = @([System.IO.Directory]::GetDirectories($library) | Where-Object {
                    [System.IO.Path]::GetFileName($_) -like '.moss.aside-*'
                })
            @($aside).Count | Should -Be 0
            Test-Path -LiteralPath $missing | Should -BeFalse
            (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash | Should -Be $before
        }
        finally {
            if (Test-Path -LiteralPath $missing) { Remove-Item -LiteralPath $missing -Recurse -Force }
        }
    }

    It 'removes a cloud-tagged aside and the files inside it' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        Import-ChromaTheme -Path $source -Confirm:$false | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $slugDir = Join-Path $library 'moss'
        $held = Join-Path $script:Lab 'cloud-aside-held'
        if (Test-Path -LiteralPath $held) { Remove-Item -LiteralPath $held -Recurse -Force }
        [System.IO.Directory]::CreateDirectory($held) | Out-Null
        $inside = Join-Path $held 'inside.txt'
        [System.IO.File]::WriteAllText($inside, 'cloud-body')
        if (Test-Path -LiteralPath $slugDir) { Remove-Item -LiteralPath $slugDir -Recurse -Force }
        $linked = $false
        try {
            if ($env:OS -eq 'Windows_NT') {
                New-Item -ItemType Junction -Path $slugDir -Target $held -ErrorAction Stop | Out-Null
            }
            else {
                New-Item -ItemType SymbolicLink -Path $slugDir -Target $held -ErrorAction Stop | Out-Null
            }
            $probe = Get-Item -LiteralPath $slugDir -Force
            $linked = [bool]($probe.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
        }
        catch { $linked = $false }
        if (-not $linked) {
            if (Test-Path -LiteralPath $held) { Remove-Item -LiteralPath $held -Recurse -Force }
            return
        }
        InModuleScope Chroma {
            $script:ChromaSavedReparseTag = ${function:Get-ChromaReparseTag}
            ${function:Get-ChromaReparseTag} = {
                param($Path)
                return [uint32]'0x9000001A'
            }
        }
        try {
            $forced = Import-ChromaTheme -Path $source -Force -Confirm:$false -Json | ConvertFrom-Json
            $forced.ok | Should -BeTrue
            [System.IO.File]::Exists($inside) | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $library 'moss/moss.tctheme.json') | Should -BeTrue
            $aside = @([System.IO.Directory]::GetDirectories($library) | Where-Object {
                    [System.IO.Path]::GetFileName($_) -like '.moss.aside-*'
                })
            @($aside).Count | Should -Be 0
        }
        finally {
            InModuleScope Chroma { ${function:Get-ChromaReparseTag} = $script:ChromaSavedReparseTag }
            if (Test-Path -LiteralPath $slugDir) {
                $left = Get-Item -LiteralPath $slugDir -Force -ErrorAction SilentlyContinue
                if ($left -and (($left.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
                    try { [System.IO.Directory]::Delete($slugDir, $false) } catch { }
                }
            }
            if (Test-Path -LiteralPath $held) { Remove-Item -LiteralPath $held -Recurse -Force }
        }
    }

    It 'deletes a read-only file in the old copy and the stage' {
        $source = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        Import-ChromaTheme -Path $source -Confirm:$false | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $oldFile = Join-Path (Join-Path $library 'moss') 'old-readonly.txt'
        [System.IO.File]::WriteAllText($oldFile, 'old')
        $oldAttrs = [System.IO.File]::GetAttributes($oldFile)
        [System.IO.File]::SetAttributes($oldFile, ($oldAttrs -bor [System.IO.FileAttributes]::ReadOnly))
        $stage = Join-Path $library '.moss.staging-readonly'
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
        [System.IO.Directory]::CreateDirectory($stage) | Out-Null
        $stageFile = Join-Path $stage 'staged-readonly.txt'
        [System.IO.File]::WriteAllText($stageFile, 'staged')
        $stageAttrs = [System.IO.File]::GetAttributes($stageFile)
        [System.IO.File]::SetAttributes($stageFile, ($stageAttrs -bor [System.IO.FileAttributes]::ReadOnly))
        InModuleScope Chroma -Parameters @{ Stage = $stage } {
            param($Stage)
            Remove-ChromaImportDirectory -Path $Stage
        }
        [System.IO.Directory]::Exists($stage) | Should -BeFalse
        [System.IO.File]::Exists($stageFile) | Should -BeFalse
        $forced = Import-ChromaTheme -Path $source -Force -Confirm:$false -Json | ConvertFrom-Json
        $forced.ok | Should -BeTrue
        [System.IO.File]::Exists($oldFile) | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $library 'moss/moss.tctheme.json') | Should -BeTrue
        $aside = @([System.IO.Directory]::GetDirectories($library) | Where-Object {
                [System.IO.Path]::GetFileName($_) -like '.moss.aside-*'
            })
        @($aside).Count | Should -Be 0
    }

    It 'ignores a stale import staging folder' {
        $library = Join-Path $env:CHROMA_HOME 'themes'
        if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
        $stale = Join-Path $library '.ghost.staging-stale'
        if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Recurse -Force }
        New-Item -ItemType Directory -Path $stale | Out-Null
        $ghost = Join-Path $stale 'ghost.tctheme.json'
        $emberText = [System.IO.File]::ReadAllText((Join-Path $script:Repo 'themes/ember/ember.tctheme.json'))
        $ghostText = $emberText.Replace('"slug": "ember"', '"slug": "ghost"').Replace('"name": "Ember"', '"name": "Ghost"')
        [System.IO.File]::WriteAllText($ghost, $ghostText, $script:Utf8)
        $listed = chroma list -Json | ConvertFrom-Json
        @($listed.themes | ForEach-Object { $_.slug }) | Should -Not -Contain 'ghost'
        $importSource = Join-Path $script:Repo 'themes/moss/moss.tctheme.json'
        $imported = Import-ChromaTheme -Path $importSource -Confirm:$false -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        $imported.slug | Should -Be 'moss'
        Test-Path -LiteralPath (Join-Path $library 'moss/moss.tctheme.json') | Should -BeTrue
    }

    It 'names the source edition in a copied Gallery update line' {
        $root = Join-Path $script:Lab 'copied-edition'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $marker = Join-Path $root '.chroma-copied-from.json'
        [System.IO.File]::WriteAllText($marker, '{"edition":"Desktop","kind":"psresourceget"}' + "`n", $utf8)
        $line = InModuleScope Chroma -Parameters @{ Root = $root } {
            param($Root)
            $saved = $script:ChromaModuleRoot
            try {
                $script:ChromaModuleRoot = $Root
                return (Get-ChromaInstallUpdateLine)
            }
            finally { $script:ChromaModuleRoot = $saved }
        }
        $line | Should -Be 'To update, open Windows PowerShell 5.1 and run Update-PSResource Chroma, then chroma install.'
        [System.IO.File]::WriteAllText($marker, '{"edition":"Desktop","kind":"gallery"}' + "`n", $utf8)
        $either = InModuleScope Chroma -Parameters @{ Root = $root } {
            param($Root)
            $saved = $script:ChromaModuleRoot
            try {
                $script:ChromaModuleRoot = $Root
                return (Get-ChromaInstallUpdateLine)
            }
            finally { $script:ChromaModuleRoot = $saved }
        }
        $either | Should -Be 'To update, open Windows PowerShell 5.1 and run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module, then chroma install.'
    }

    It 'reports an unreadable library theme as access denied' {
        if ($env:OS -eq 'Windows_NT') { return }
        $empty = Join-Path $script:Lab 'empty-catalog'
        if (Test-Path -LiteralPath $empty) { Remove-Item -LiteralPath $empty -Recurse -Force }
        New-Item -ItemType Directory -Path $empty | Out-Null
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        $library = Join-Path $env:CHROMA_HOME 'themes'
        if (-not (Test-Path -LiteralPath $library)) { New-Item -ItemType Directory -Path $library | Out-Null }
        $emberText = [System.IO.File]::ReadAllText((Join-Path $script:Repo 'themes/ember/ember.tctheme.json'))
        $tide = Join-Path $script:Lab 'tide-copy.tctheme.json'
        $kept = Join-Path $script:Lab 'kept-copy.tctheme.json'
        [System.IO.File]::WriteAllText($tide, ($emberText.Replace('"slug": "ember"', '"slug": "tide-lock"').Replace('"name": "Ember"', '"name": "Tide Lock"')), $script:Utf8)
        [System.IO.File]::WriteAllText($kept, ($emberText.Replace('"slug": "ember"', '"slug": "kept-theme"').Replace('"name": "Ember"', '"name": "Kept Theme"')), $script:Utf8)
        try {
            $env:CHROMA_THEMES_PATH = $empty
            $env:CHROMA_EXAMPLES_PATH = $empty
            Import-ChromaTheme -Path $tide -Confirm:$false | Out-Null
            Import-ChromaTheme -Path $kept -Confirm:$false | Out-Null
            $tideFile = Join-Path $library 'tide-lock/tide-lock.tctheme.json'
            & chmod 000 $tideFile
            $warnings = @()
            $listed = chroma list -Json -WarningVariable warnings 3>$null | ConvertFrom-Json
            @($listed.themes | ForEach-Object { $_.slug }) | Should -Contain 'kept-theme'
            @($listed.themes | ForEach-Object { $_.slug }) | Should -Not -Contain 'tide-lock'
            @($listed.warnings) | Should -Contain ("Skipped theme file '" + $tideFile + "' because access was denied.")
            (@($warnings) -join "`n") | Should -Match ([regex]::Escape("Skipped theme file '" + $tideFile + "' because access was denied."))
            $previewErr = $null
            chroma preview tide-lock -ErrorAction SilentlyContinue -ErrorVariable previewErr | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($previewErr | ForEach-Object { [string]$_ }) -join "`n" | Should -Match "Can't read theme 'tide-lock' because access was denied\."
            [string]$previewErr[0].CategoryInfo.Category | Should -Be 'PermissionDenied'
            $applyErr = $null
            chroma apply tide-lock -NoWindowTheme -ErrorAction SilentlyContinue -ErrorVariable applyErr | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($applyErr | ForEach-Object { [string]$_ }) -join "`n" | Should -Match "Can't read theme 'tide-lock' because access was denied\."
            [string]$applyErr[0].CategoryInfo.Category | Should -Be 'PermissionDenied'
            & chmod 644 $tideFile
            $tideDir = Join-Path $library 'tide-lock'
            & chmod 000 $tideDir
            $folderWarnings = @()
            $folderList = chroma list -Json -WarningVariable folderWarnings 3>$null | ConvertFrom-Json
            @($folderList.themes | ForEach-Object { $_.slug }) | Should -Contain 'kept-theme'
            @($folderList.warnings) | Should -Contain ("Skipped theme folder '" + $tideDir + "' because access was denied.")
            (@($folderWarnings) -join "`n") | Should -Match ([regex]::Escape("Skipped theme folder '" + $tideDir + "' because access was denied."))
            $folderErr = $null
            chroma preview tide-lock -ErrorAction SilentlyContinue -ErrorVariable folderErr | Out-Null
            $LASTEXITCODE | Should -Be 3
            [string]$folderErr[0].CategoryInfo.Category | Should -Be 'PermissionDenied'
            & chmod 755 $tideDir
        }
        finally {
            $tideDir = Join-Path $library 'tide-lock'
            if (Test-Path -LiteralPath $tideDir) { & chmod -R u+rwx $tideDir }
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }

    It 'uses PermissionDenied when uninstall cannot write a module or state folder' {
        if ($env:OS -eq 'Windows_NT') { return }
        $docs = Join-Path $script:Lab 'uninstall-ro-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        $modules = Join-Path $docs 'WindowsPowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path $modules -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $modules 'Chroma.psd1'), "@{ ModuleVersion = '1.0.0' }`n", $script:Utf8)
        & chmod 555 (Split-Path -Parent $modules)
        $savedDocs = $env:CHROMA_DOCUMENTS
        $env:CHROMA_DOCUMENTS = $docs
        $moduleCaught = $null
        try { Uninstall-ChromaModule -Confirm:$false }
        catch { $moduleCaught = $_ }
        & chmod -R u+rwx $docs
        if ($null -ne $savedDocs) { $env:CHROMA_DOCUMENTS = $savedDocs }
        else { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
        $moduleCaught | Should -Not -BeNullOrEmpty
        [string]$moduleCaught.CategoryInfo.Category | Should -Be 'PermissionDenied'
        $stateDir = Join-Path $script:Lab 'uninstall-ro-state'
        if (Test-Path -LiteralPath $stateDir) { Remove-Item -LiteralPath $stateDir -Recurse -Force }
        New-Item -ItemType Directory -Path $stateDir | Out-Null
        $stateFile = Join-Path $stateDir 'state.json'
        [System.IO.File]::WriteAllText($stateFile, "{`n}`n", $script:Utf8)
        $savedState = $env:CHROMA_STATE_PATH
        $env:CHROMA_STATE_PATH = $stateFile
        & chmod 555 $stateDir
        $stateCaught = $null
        try { Uninstall-ChromaModule -Confirm:$false }
        catch { $stateCaught = $_ }
        & chmod 755 $stateDir
        if ($null -eq $savedState) { Remove-Item Env:CHROMA_STATE_PATH -ErrorAction SilentlyContinue }
        else { $env:CHROMA_STATE_PATH = $savedState }
        $stateCaught | Should -Not -BeNullOrEmpty
        [string]$stateCaught.CategoryInfo.Category | Should -Be 'PermissionDenied'
    }

    It 'uses ReadError when settings.json is a folder' {
        $settingsBefore = $env:CHROMA_SETTINGS_PATH
        $folder = Join-Path $script:Lab 'settings-folder'
        if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
        New-Item -ItemType Directory -Path $folder | Out-Null
        $env:CHROMA_SETTINGS_PATH = $folder
        $applyCaught = $null
        try { Set-ChromaTheme -Slug ember -NoWindowTheme -Confirm:$false }
        catch { $applyCaught = $_ }
        $env:CHROMA_SETTINGS_PATH = $settingsBefore
        $applyCaught | Should -Not -BeNullOrEmpty
        [string]$applyCaught.CategoryInfo.Category | Should -Be 'ReadError'
        $statePath = Join-Path $script:Lab 'folder-state.json'
        $state = '{"activeSlug":"ember","files":[{"path":"' + ($folder.Replace('\', '\\')) + '","kind":"settings"}]}'
        [System.IO.File]::WriteAllText($statePath, $state, $script:Utf8)
        $savedState = $env:CHROMA_STATE_PATH
        $env:CHROMA_STATE_PATH = $statePath
        $uninstallCaught = $null
        try { Uninstall-ChromaModule -Confirm:$false }
        catch { $uninstallCaught = $_ }
        if ($null -eq $savedState) { Remove-Item Env:CHROMA_STATE_PATH -ErrorAction SilentlyContinue }
        else { $env:CHROMA_STATE_PATH = $savedState }
        $uninstallCaught | Should -Not -BeNullOrEmpty
        [string]$uninstallCaught.CategoryInfo.Category | Should -Be 'ReadError'
    }

    It 'keeps earlier errors when restore and apply are called directly' {
        $savedPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Stop'
        try {
        Restore-ChromaEmberApplied
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $global:Error.Clear()
        Write-Error 'user-one' -ErrorAction Continue 2>$null
        Write-Error 'user-two' -ErrorAction Continue 2>$null
        Write-Error 'user-three' -ErrorAction Continue 2>$null
        $first = $global:Error[2]
        $second = $global:Error[1]
        $third = $global:Error[0]
        [string]$first.Exception.Message | Should -Be 'user-one'
        [string]$second.Exception.Message | Should -Be 'user-two'
        [string]$third.Exception.Message | Should -Be 'user-three'
        Restore-ChromaTheme -Confirm:$false -ErrorAction Continue 2>$null | Out-Null
        Set-ChromaTheme -Slug linen -NoWindowTheme -Confirm:$false -ErrorAction Continue 2>$null | Out-Null
        $indexOf = {
            param($Record)
            for ($i = 0; $i -lt $global:Error.Count; $i++) {
                if ([object]::ReferenceEquals($global:Error[$i], $Record)) { return $i }
            }
            return -1
        }
        $firstAt = & $indexOf $first
        $secondAt = & $indexOf $second
        $thirdAt = & $indexOf $third
        $firstAt | Should -BeGreaterThan -1
        $secondAt | Should -BeGreaterThan -1
        $thirdAt | Should -BeGreaterThan -1
        $thirdAt | Should -BeLessThan $secondAt
        $secondAt | Should -BeLessThan $firstAt
        }
        finally {
            $ErrorActionPreference = $savedPreference
        }
    }

    It 'keeps a failed tab and the scheme it still uses so undo can retry' {
        $settings = @'
{
    "profiles": {
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe"
            },
            {
                "guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}",
                "name": "Git Bash",
                "commandline": "C:\\Program Files\\Git\\bin\\bash.exe"
            }
        ]
    },
    "schemes": []
}
'@
        $settings = $settings.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settings, $script:Utf8)
        $applied = chroma apply ember -Profiles 'Git Bash' -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $script:ChromaFailGitBash = $true
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            if (-not $script:ChromaFailGitBash) { return $false }
            $name = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                $prop = $Entry['profileName']
                if ($null -ne $prop) { $name = [string]$prop }
            }
            $name -eq 'Git Bash'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        $undo.code | Should -Be 3
        $undo.error | Should -Be ("chroma: Couldn't restore the 'Git Bash' tab, so it was left as it is." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.')
        $LASTEXITCODE | Should -Be 3
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Match '"name": "Chroma - Ember"'
        $bashAt = $text.IndexOf('"name": "Git Bash"')
        $bashAt | Should -BeGreaterThan -1
        $text.Substring($bashAt) | Should -Match '"colorScheme": "Chroma - Ember"'
        $wpAt = $text.IndexOf('"name": "Windows PowerShell"')
        if ($wpAt -ge 0 -and $bashAt -gt $wpAt) {
            $text.Substring($wpAt, $bashAt - $wpAt) | Should -Not -Match 'Chroma - Ember'
        }
        $shown = @(chroma current)
        [string]$shown[0] | Should -Be 'ember  Ember  dark'
        $LASTEXITCODE | Should -Be 0
        $current = chroma current -Json | ConvertFrom-Json
        $current.ok | Should -BeTrue
        [string]$current.slug | Should -Be 'ember'
        [string]$current.name | Should -Be 'Ember'
        [string]$current.tone | Should -Be 'dark'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $keptBash = $false
        $keptScheme = $false
        foreach ($file in @($state.files)) {
            foreach ($entry in @($file.entries)) {
                if ([string]$entry.profileName -eq 'Git Bash') { $keptBash = $true }
                if ([string]$entry.type -eq 'scheme' -and [string]$entry.name -eq 'Chroma - Ember') { $keptScheme = $true }
            }
        }
        $keptBash | Should -BeTrue
        $keptScheme | Should -BeTrue
        $script:ChromaFailGitBash = $false
        $again = chroma undo -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $again.code | Should -Be 0
        $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $restored | Should -Not -Match 'Chroma - Ember'
        $restored | Should -Match '"name": "Git Bash"'
        $done = chroma current
        [string]$done | Should -Be 'No Chroma theme is applied. Run chroma list to pick one.'
        $LASTEXITCODE | Should -Be 0
    }

    It 'keeps warnings beside the undo errors in JSON' {
        Restore-ChromaEmberApplied
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, ($text + "`n"), $script:Utf8)
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        $undo.code | Should -Be 3
        [string]$undo.error | Should -Be ("chroma: Couldn't restore the 'Windows PowerShell' tab, so it was left as it is." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.')
        @($undo.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -match 'was edited after apply' }).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 3
    }

    It 'names a failed color scheme instead of calling it a tab' {
        Restore-ChromaEmberApplied
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['name']) { $name = [string]$Entry['name'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'scheme' -and $name -eq 'Chroma - Ember'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        $undo.code | Should -Be 3
        [string]$undo.error | Should -Be ("chroma: Couldn't remove the 'Chroma - Ember' color scheme, so it was left in settings.json." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.')
        [string]$undo.error | Should -Not -Match 'tab'
        $LASTEXITCODE | Should -Be 3
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match '"name": "Chroma - Ember"'
    }

    It 'drops the quoted name when a failed color scheme has none' {
        Restore-ChromaEmberApplied
        InModuleScope Chroma {
            $state = Read-ChromaState
            foreach ($file in $state['files']) {
                foreach ($entry in $file['entries']) {
                    if ([string]$entry['type'] -eq 'scheme') { $entry['name'] = '' }
                }
            }
            Write-ChromaState $state
        }
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['name']) { $name = [string]$Entry['name'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'scheme' -and $name -eq ''
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $undo = chroma undo -Json | ConvertFrom-Json
        [string]$undo.error | Should -Be ("chroma: Couldn't remove a color scheme, so it was left in settings.json." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.')
        $LASTEXITCODE | Should -Be 3
    }

    It 'drops the quoted name when a failed color scheme uses a placeholder' {
        Restore-ChromaEmberApplied
        $placeholders = @('profile', 'color scheme', 'window theme', '  ')
        foreach ($placeholder in $placeholders) {
            InModuleScope Chroma -Parameters @{ Placeholder = $placeholder } {
                param($Placeholder)
                $state = Read-ChromaState
                foreach ($file in $state['files']) {
                    foreach ($entry in $file['entries']) {
                        if ([string]$entry['type'] -eq 'scheme') { $entry['name'] = $Placeholder }
                    }
                }
                Write-ChromaState $state
            }
            Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
                $type = ''
                if ($Entry -is [System.Collections.IDictionary]) {
                    if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
                }
                $type -eq 'scheme'
            } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
            $undo = chroma undo -Json | ConvertFrom-Json
            [string]$undo.error | Should -Be ("chroma: Couldn't remove a color scheme, so it was left in settings.json." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.')
            [string]$undo.error | Should -Not -Match 'profile'
            $LASTEXITCODE | Should -Be 3
        }
    }

    It 'drops the quoted name when a failed tab has none' {
        Restore-ChromaEmberApplied
        InModuleScope Chroma {
            $state = Read-ChromaState
            foreach ($file in $state['files']) {
                foreach ($entry in $file['entries']) {
                    if ([string]$entry['type'] -eq 'profileProperty' -and [string]$entry['profileName'] -eq 'Windows PowerShell') {
                        $entry['profileName'] = ''
                    }
                }
            }
            Write-ChromaState $state
        }
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq ''
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $undo = chroma undo -Json | ConvertFrom-Json
        [string]$undo.error | Should -Be ("chroma: Couldn't restore a tab, so it was left as it is." + [Environment]::NewLine + 'chroma: Run chroma undo again to retry it.')
        $LASTEXITCODE | Should -Be 3
    }

    It 'tells the user to retry apply when a theme switch cannot update a tab' {
        Restore-ChromaEmberApplied
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
        $switched = chroma apply linen -NoWindowTheme -Json | ConvertFrom-Json
        $switched.ok | Should -BeFalse
        $switched.code | Should -Be 3
        [string]$switched.error | Should -Be ("chroma: Couldn't update the 'Windows PowerShell' tab, so it still has the previous theme." + [Environment]::NewLine + 'chroma: Run chroma apply linen again to retry it.')
        $LASTEXITCODE | Should -Be 3
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $before
        $current = chroma current
        [string]$current | Should -Be 'ember  Ember  dark'
    }

    It 'prints the same per-entry errors when uninstall is run again' {
        $savedDocs = $env:CHROMA_DOCUMENTS
        $docs = Join-Path $script:Lab 'undo-uninstall-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        try {
            $env:CHROMA_DOCUMENTS = $docs
            Restore-ChromaEmberApplied
            Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
                $name = ''
                $property = ''
                $type = ''
                if ($Entry -is [System.Collections.IDictionary]) {
                    if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                    if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                    if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
                }
                $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
            } -MockWith { throw (New-Object System.IO.IOException 'simulated undo failure') }
            $expected = "chroma: Couldn't restore the 'Windows PowerShell' tab, so it was left as it is." + [Environment]::NewLine + 'chroma: Run chroma uninstall again to retry it.'
            $first = chroma uninstall -Json | ConvertFrom-Json
            $first.ok | Should -BeFalse
            $first.code | Should -Be 3
            [string]$first.error | Should -Be $expected
            ($first | ConvertTo-Json -Compress) | Should -Not -Match 'Chroma and its theme are gone'
            $LASTEXITCODE | Should -Be 3
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
            $second = chroma uninstall -Json | ConvertFrom-Json
            $second.ok | Should -BeFalse
            $second.code | Should -Be 3
            [string]$second.error | Should -Be $expected
            ($second | ConvertTo-Json -Compress) | Should -Not -Match 'Chroma and its theme are gone'
            $LASTEXITCODE | Should -Be 3
        }
        finally {
            if ($null -eq $savedDocs) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
            if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        }
    }

    It 'lets a programming error during undo surface' {
        Restore-ChromaEmberApplied
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        Mock Undo-ChromaSettingsEntry -ModuleName Chroma -ParameterFilter {
            $name = ''
            $property = ''
            $type = ''
            if ($Entry -is [System.Collections.IDictionary]) {
                if ($null -ne $Entry['profileName']) { $name = [string]$Entry['profileName'] }
                if ($null -ne $Entry['property']) { $property = [string]$Entry['property'] }
                if ($null -ne $Entry['type']) { $type = [string]$Entry['type'] }
            }
            $type -eq 'profileProperty' -and $property -eq 'colorScheme' -and $name -eq 'Windows PowerShell'
        } -MockWith { throw (New-Object System.InvalidOperationException 'programming bug') }
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        [string]$undo.error | Should -Match 'programming bug'
        [string]$undo.error | Should -Not -Match "Couldn't restore"
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $before
    }

    It 'does not leave a backup when the settings write is refused' {
        Restore-ChromaEmberApplied
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $backupRoot = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupRoot) { Remove-Item -LiteralPath $backupRoot -Recurse -Force }
        Mock Assert-ChromaSettingsJsonC -ModuleName Chroma -MockWith {
            $ex = New-Object System.Exception "Didn't change 'settings.json', because the edit would have left Windows Terminal unable to read it."
            $record = New-Object System.Management.Automation.ErrorRecord($ex, 'Chroma3', ([System.Management.Automation.ErrorCategory]::InvalidData), $null)
            throw $record
        }
        $failed = chroma apply linen -NoWindowTheme -Json | ConvertFrom-Json
        $failed.code | Should -Be 3
        [string]$failed.error | Should -Match 'unable to read it'
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $before
        $left = @()
        if (Test-Path -LiteralPath $backupRoot) {
            $left = @(Get-ChildItem -LiteralPath $backupRoot -Recurse -File)
        }
        @($left).Count | Should -Be 0
    }

    It 'reports a backup copy failure as a file-access error' {
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $profileBefore = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $backupRoot = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupRoot) { Remove-Item -LiteralPath $backupRoot -Recurse -Force }
        New-Item -ItemType Directory -Path $backupRoot | Out-Null
        $account = ''
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $backupRoot /deny "${account}:(WD,AD)" | Out-Null
        }
        else {
            & chmod a-w $backupRoot
        }
        try {
            $failed = chroma apply moss -NoWindowTheme -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            [string]$failed.error | Should -Match 'Could not write'
            [string]$failed.error | Should -Match 'access was denied'
            [string]$failed.error | Should -Match 'No changes were written'
            [string]$failed.error | Should -Match ([regex]::Escape($env:CHROMA_SETTINGS_PATH))
            $LASTEXITCODE | Should -Be 3
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $before
            (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be $profileBefore
        }
        finally {
            if ($env:OS -eq 'Windows_NT') {
                & icacls.exe $backupRoot /remove:d "${account}" | Out-Null
            }
            else {
                & chmod u+w $backupRoot
            }
        }
    }

    It 'reports a backup copy failure during uninstall as a file-access error' {
        $applied = chroma apply moss -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $profileBefore = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $backupRoot = Join-Path $env:CHROMA_HOME 'backups'
        $account = ''
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $backupRoot /deny "${account}:(WD,AD)" | Out-Null
        }
        else {
            & chmod a-w $backupRoot
        }
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            [string]$failed.error | Should -Match 'Could not write'
            [string]$failed.error | Should -Match 'access was denied'
            [string]$failed.error | Should -Match 'No changes were written'
            [string]$failed.error | Should -Match ([regex]::Escape($env:CHROMA_SETTINGS_PATH))
            $LASTEXITCODE | Should -Be 3
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $before
            (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be $profileBefore
        }
        finally {
            if ($env:OS -eq 'Windows_NT') {
                & icacls.exe $backupRoot /remove:d "${account}" | Out-Null
            }
            else {
                & chmod u+w $backupRoot
            }
        }
    }

    It 'picks up an added nested asset in the same session' {
        $root = Join-Path $script:Lab 'asset-add-cache'
        $themeDir = Join-Path $root 'glow'
        New-Item -ItemType Directory -Path $themeDir -Force | Out-Null
        $themePath = Join-Path $themeDir 'glow.tctheme.json'
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Glow"').Replace('"colors-only"', '"glow"')
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $savedThemes = $env:CHROMA_THEMES_PATH
        $env:CHROMA_THEMES_PATH = $root
        try {
            $listed = chroma list -Json | ConvertFrom-Json
            $glow = @($listed.themes | Where-Object { [string]$_.slug -ceq 'glow' })[0]
            [string]$glow.colors.background | Should -Be '#111111'
            InModuleScope Chroma {
                $found = $false
                foreach ($record in @($script:ChromaThemeRecordCache)) {
                    if ($null -eq $record) { continue }
                    if ([string]$record.Slug -cne 'glow') { continue }
                    $record.Colors['background'] = '#ABABAB'
                    $found = $true
                }
                if (-not $found) { throw 'glow was not in the theme cache' }
            }
            $nested = Join-Path (Join-Path $themeDir 'assets') 'nested'
            New-Item -ItemType Directory -Path $nested -Force | Out-Null
            [System.IO.File]::WriteAllBytes((Join-Path $nested 'extra.png'), [byte[]](0x89, 0x50, 0x4E, 0x47))
            $again = chroma list -Json | ConvertFrom-Json
            $glowAgain = @($again.themes | Where-Object { [string]$_.slug -ceq 'glow' })[0]
            [string]$glowAgain.colors.background | Should -Be '#111111'
        }
        finally {
            if ([string]::IsNullOrEmpty($savedThemes)) {
                Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
            }
            else {
                $env:CHROMA_THEMES_PATH = $savedThemes
            }
        }
    }

    It 'picks up a removed nested asset in the same session' {
        $root = Join-Path $script:Lab 'asset-remove-cache'
        $themeDir = Join-Path $root 'glow'
        $nested = Join-Path (Join-Path $themeDir 'assets') 'nested'
        New-Item -ItemType Directory -Path $nested -Force | Out-Null
        $themePath = Join-Path $themeDir 'glow.tctheme.json'
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Raw
        $body = $body.Replace('"Colors Only"', '"Glow"').Replace('"colors-only"', '"glow"')
        [System.IO.File]::WriteAllText($themePath, $body, $script:Utf8)
        $assetPath = Join-Path $nested 'extra.png'
        [System.IO.File]::WriteAllBytes($assetPath, [byte[]](0x89, 0x50, 0x4E, 0x47))
        $savedThemes = $env:CHROMA_THEMES_PATH
        $env:CHROMA_THEMES_PATH = $root
        try {
            $listed = chroma list -Json | ConvertFrom-Json
            $glow = @($listed.themes | Where-Object { [string]$_.slug -ceq 'glow' })[0]
            [string]$glow.colors.background | Should -Be '#111111'
            InModuleScope Chroma {
                $found = $false
                foreach ($record in @($script:ChromaThemeRecordCache)) {
                    if ($null -eq $record) { continue }
                    if ([string]$record.Slug -cne 'glow') { continue }
                    $record.Colors['background'] = '#ABABAB'
                    $found = $true
                }
                if (-not $found) { throw 'glow was not in the theme cache' }
            }
            Remove-Item -LiteralPath $assetPath -Force
            $again = chroma list -Json | ConvertFrom-Json
            $glowAgain = @($again.themes | Where-Object { [string]$_.slug -ceq 'glow' })[0]
            [string]$glowAgain.colors.background | Should -Be '#111111'
        }
        finally {
            if ([string]::IsNullOrEmpty($savedThemes)) {
                Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
            }
            else {
                $env:CHROMA_THEMES_PATH = $savedThemes
            }
        }
    }
}

Describe 'exit codes and completion' {
    BeforeAll {
        Reset-ChromaLab
    }

    It 'uses code 0 for help, 2 for usage errors, and 1 for an unknown slug' {
        $help = @(chroma help) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $help | Should -Match 'preview'
        chroma 2>&1 | Out-Null
        $LASTEXITCODE | Should -Be 2
        $unknown = chroma dance -Json | ConvertFrom-Json
        $unknown.code | Should -Be 2
        $slug = chroma apply missing-theme -Json | ConvertFrom-Json
        $slug.code | Should -Be 1
        $extra = chroma list extra -Json | ConvertFrom-Json
        $extra.code | Should -Be 2
        $needsSlug = chroma preview -Json | ConvertFrom-Json
        $needsSlug.code | Should -Be 2
    }

    It 'starts every -Json error with one chroma prefix' {
        $cases = @(
            @{ Name = 'theme'; Code = 1 },
            @{ Name = 'command'; Code = 2 },
            @{ Name = 'profile'; Code = 2 },
            @{ Name = 'both'; Code = 2 },
            @{ Name = 'blank'; Code = 2 },
            @{ Name = 'preview'; Code = 2 },
            @{ Name = 'extra'; Code = 2 }
        )
        foreach ($case in $cases) {
            $doc = $null
            switch ($case.Name) {
                'theme' { $doc = chroma apply missing-theme -Json | ConvertFrom-Json }
                'command' { $doc = chroma xyzzy -Json | ConvertFrom-Json }
                'profile' { $doc = chroma apply ember -Profiles 'Nope' -Json | ConvertFrom-Json }
                'both' { $doc = chroma apply ember -Profiles 'Command Prompt' -AllProfiles -Json | ConvertFrom-Json }
                'blank' { $doc = chroma apply ember -Profiles '' -Json | ConvertFrom-Json }
                'preview' { $doc = chroma preview -Json | ConvertFrom-Json }
                'extra' { $doc = chroma list extra -Json | ConvertFrom-Json }
            }
            $doc.ok | Should -BeFalse
            $doc.code | Should -Be $case.Code
            [string]$doc.error | Should -Match '^chroma: '
            [string]$doc.error | Should -Not -Match '^chroma: chroma:'
            @([regex]::Matches([string]$doc.error, 'chroma:')).Count | Should -Be 1
        }
    }

    It 'prefixes CLI errors so PowerShell 7 can redirect them' {
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $savedView = $ErrorView
            $savedAction = $ErrorActionPreference
            $captured = @(chroma dance 2>&1)
            @($captured).Count | Should -Be 1
            [string]$captured[0] | Should -Match 'chroma:'
            [string]$captured[0] | Should -Match 'Unknown command'
            [string]$captured[0] | Should -Not -Match 'CategoryInfo'
            [string]$captured[0] | Should -Not -Match 'FullyQualifiedErrorId'
            [string]$captured[0] | Should -Not -Match 'Line \|'
            $silent = & { chroma dance 2>$null } 2>&1
            $silent | Should -BeNullOrEmpty
            $LASTEXITCODE | Should -Be 2
            $ErrorView | Should -Be $savedView
            $ErrorActionPreference | Should -Be $savedAction
        }
        else {
            $runner = Join-Path $script:Lab 'cli-prefix.ps1'
            $manifest = Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')
            $runnerText = "Import-Module -Name '" + $manifest.Replace("'", "''") + "' -Force`r`nchroma dance`r`nexit `$LASTEXITCODE`r`n"
            [System.IO.File]::WriteAllText($runner, $runnerText)
            $start = New-Object System.Diagnostics.ProcessStartInfo
            $start.FileName = (Get-Process -Id $PID).Path
            $start.Arguments = '-NoProfile -File "' + $runner + '"'
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.CreateNoWindow = $true
            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $start
            [void]$proc.Start()
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()
            $proc.WaitForExit()
            [void]$outTask.Wait()
            [void]$errTask.Wait()
            $proc.ExitCode | Should -Be 2
            $raw = [string]$errTask.Result
            $lines = @($raw -split '\r?\n' | Where-Object { $_ -ne '' })
            $lines.Count | Should -Be 1
            $lines[0] | Should -Match 'chroma:'
            $lines[0] | Should -Match 'Unknown command'
            $raw | Should -Not -Match 'CategoryInfo'
            $raw | Should -Not -Match 'FullyQualifiedErrorId'
        }
    }

    It 'renders a missing theme as one line without changing ErrorView' {
        if ($PSVersionTable.PSVersion.Major -lt 6) { return }
        $savedView = $ErrorView
        $savedAction = $ErrorActionPreference
        chroma apply nope 2>$null | Out-Null
        $ErrorView | Should -Be $savedView
        $ErrorActionPreference | Should -Be $savedAction
        $LASTEXITCODE | Should -Be 1
        $manifest = Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')
        $runner = Join-Path $script:Lab 'missing-theme.ps1'
        $runnerText = "Import-Module -Name '" + $manifest.Replace("'", "''") + "' -Force`r`n`$before = `$ErrorView`r`nchroma apply nope`r`nWrite-Output ('VIEW=' + `$before + '|' + `$ErrorView)`r`nexit `$LASTEXITCODE`r`n"
        [System.IO.File]::WriteAllText($runner, $runnerText)
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = (Get-Process -Id $PID).Path
        $start.Arguments = '-NoProfile -File "' + $runner + '"'
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.CreateNoWindow = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $start
        [void]$proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        [void]$outTask.Wait()
        [void]$errTask.Wait()
        $proc.ExitCode | Should -Be 1
        $rendered = ([string]$errTask.Result) -replace "`r`n", "`n"
        $visible = $rendered -replace ([string]([char]27) + '\[[0-9;]*m'), ''
        $visible | Should -Be "chroma: Theme 'nope' was not found.`n"
        $rendered | Should -Not -Match 'Line \|'
        $rendered | Should -Not -Match 'CategoryInfo'
        ([string]$outTask.Result) | Should -Match 'VIEW=ConciseView\|ConciseView'
        $ErrorView | Should -Be $savedView
    }

    It 'records one chroma error and lets ErrorAction silence it' {
        if ($PSVersionTable.PSVersion.Major -lt 6) { return }
        $savedAction = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            # $Error keeps a fixed number of records. Earlier tests can fill it,
            # and then one new record does not change the count.
            $global:Error.Clear()
            $before = $global:Error.Count
            $ev = $null
            chroma dance -ErrorVariable ev -ErrorAction Continue 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 2
            @($ev).Count | Should -Be 1
            [string]$ev[0].FullyQualifiedErrorId | Should -Be 'NativeCommandError'
            $ev[0].Exception.GetType().FullName | Should -Be 'System.Exception'
            [string]$ev[0].Exception.Message | Should -Match '^chroma:'
            @($ev | Where-Object { $_.Exception -is [System.Management.Automation.RuntimeException] }).Count | Should -Be 0
            ($global:Error.Count - $before) | Should -Be 1

            $ev = @('kept')
            chroma dance -ErrorVariable +ev -ErrorAction Continue 2>$null | Out-Null
            @($ev).Count | Should -Be 2
            [string]$ev[0] | Should -Be 'kept'

            $ev = $null
            $silent = @(chroma dance -ErrorVariable ev -ErrorAction SilentlyContinue 2>&1)
            @($silent | Where-Object { "$_" -match 'chroma:' }).Count | Should -Be 0
            $LASTEXITCODE | Should -Be 2
            @($ev).Count | Should -Be 1
            [string]$ev[0].Exception.Message | Should -Match '^chroma:'
            $ev[0].Exception.GetType().FullName | Should -Be 'System.Exception'

            $beforeIgnore = $global:Error.Count
            $ev = $null
            $ignored = @(chroma dance -ErrorVariable ev -ErrorAction Ignore 2>&1)
            @($ignored | Where-Object { "$_" -match 'chroma:' }).Count | Should -Be 0
            $LASTEXITCODE | Should -Be 2
            @($ev).Count | Should -Be 0
            $global:Error.Count | Should -Be $beforeIgnore

            $ErrorActionPreference = 'SilentlyContinue'
            $ev = $null
            $pref = @(chroma dance -ErrorVariable ev 2>&1)
            @($pref | Where-Object { "$_" -match 'chroma:' }).Count | Should -Be 0
            $LASTEXITCODE | Should -Be 2
            @($ev).Count | Should -Be 1

            $ErrorActionPreference = 'Continue'
            $beforeJson = $global:Error.Count
            $ev = $null
            $json = chroma dance -Json -ErrorVariable ev 2>&1 | Out-String
            $json | Should -Match '"code":\s*2'
            @($ev).Count | Should -Be 0
            $global:Error.Count | Should -Be $beforeJson
        }
        finally {
            $ErrorActionPreference = $savedAction
        }
    }

    It 'prints the chroma line for ErrorAction Stop and does not throw' {
        $savedAction = $ErrorActionPreference
        try {
            $threw = $false
            $ev = $null
            $before = $global:Error.Count
            $caught = @()
            try {
                $caught = @(chroma dance -ErrorAction Stop -ErrorVariable ev 2>&1)
            }
            catch {
                $threw = $true
            }
            $threw | Should -BeFalse
            $LASTEXITCODE | Should -Be 2
            $shown = @($caught | Where-Object { "$_" -match '^chroma:' })
            $stored = @($ev | Where-Object { $_.Exception -and $_.Exception.Message -match '^chroma:' })
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                @($shown).Count | Should -BeGreaterOrEqual 1
                [string]$shown[0] | Should -Match '^chroma: Unknown command'
                [string]$shown[0] | Should -Not -Match 'CategoryInfo'
            }
            else {
                @($stored).Count | Should -BeGreaterOrEqual 1
                [string]$stored[0].Exception.Message | Should -Match '^chroma: Unknown command'
            }
            ($global:Error.Count - $before) | Should -BeGreaterOrEqual 0

            $ErrorActionPreference = 'Stop'
            $threw = $false
            $ev = $null
            $caught = @()
            try {
                $caught = @(chroma dance -ErrorVariable ev 2>&1)
            }
            catch {
                $threw = $true
            }
            $threw | Should -BeFalse
            $LASTEXITCODE | Should -Be 2
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                @($caught | Where-Object { "$_" -match '^chroma: Unknown command' }).Count | Should -BeGreaterOrEqual 1
            }
            else {
                @($ev | Where-Object { $_.Exception -and $_.Exception.Message -match '^chroma: Unknown command' }).Count | Should -BeGreaterOrEqual 1
            }
        }
        finally {
            $ErrorActionPreference = $savedAction
        }
    }

    It 'completes bundled slugs for apply and preview' {
        $set = TabExpansion2 -inputScript 'Set-ChromaTheme -Slug em' -cursorColumn 24
        @($set.CompletionMatches | ForEach-Object { $_.CompletionText }) | Should -Contain 'ember'
        $scriptText = 'chroma preview ne'
        $preview = TabExpansion2 -inputScript $scriptText -cursorColumn $scriptText.Length
        @($preview.CompletionMatches | ForEach-Object { $_.CompletionText }) | Should -Contain 'neon-arcade'
    }
}

Describe 'chroma current' {
    BeforeEach {
        Reset-ChromaLab
    }

    function script:Write-ChromaCurrentSlug {
        param([AllowEmptyString()][string]$Slug)
        $json = "{`n  `"activeSlug`": null`n}`n"
        if ($Slug) { $json = "{`n  `"activeSlug`": `"$Slug`"`n}`n" }
        [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, $json, $script:Utf8)
    }

    function script:Get-ChromaCurrentFileStamp {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
        return [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path))
    }

    It 'prints the no-theme line when nothing is applied' {
        $expected = 'No Chroma theme is applied. Run chroma list to pick one.'
        $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        $lines = @(chroma current)
        @($lines).Count | Should -Be 1
        [string]$lines[0] | Should -Be $expected
        [string]$lines[0] | Should -Not -Match ([char]27)
        $LASTEXITCODE | Should -Be 0
        (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) | Should -BeFalse
        (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
        $doc = chroma current -Json | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $doc.ok | Should -BeTrue
        $null -eq $doc.slug | Should -BeTrue
        $null -eq $doc.name | Should -BeTrue
        $null -eq $doc.tone | Should -BeTrue
        @($doc.PSObject.Properties.Name) | Should -Be @('ok', 'slug', 'name', 'tone')
        $direct = @(Get-ChromaCurrentTheme)
        [string]$direct[0] | Should -Be $expected
    }

    It 'prints the saved slug, name, and tone from that theme file' {
        Write-ChromaCurrentSlug 'linen'
        InModuleScope Chroma {
            $script:ChromaThemeRecordCacheKey = $null
            $script:ChromaThemeRecordCache = $null
            $script:ChromaCatalogCommandResult = $null
        }
        $stateBefore = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
        $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        $lines = @(chroma current)
        @($lines).Count | Should -Be 1
        [string]$lines[0] | Should -Be 'linen  Linen  light'
        [string]$lines[0] | Should -Not -Match ([char]27)
        $LASTEXITCODE | Should -Be 0
        (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateBefore
        (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
        $doc = chroma current -Json | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        [string]$doc.slug | Should -Be 'linen'
        [string]$doc.name | Should -Be 'Linen'
        [string]$doc.tone | Should -Be 'light'
        @($doc.PSObject.Properties.Name) | Should -Be @('ok', 'slug', 'name', 'tone')
        ($doc | ConvertTo-Json -Compress) | Should -Not -Match ([char]27)
        InModuleScope Chroma {
            $script:ChromaThemeRecordCacheKey | Should -BeNullOrEmpty
            $null -eq $script:ChromaCatalogCommandResult | Should -BeTrue
        }
        $previous = [Environment]::GetEnvironmentVariable('NO_COLOR')
        try {
            [Environment]::SetEnvironmentVariable('NO_COLOR', '1')
            $plain = @(chroma current)
            [string]$plain[0] | Should -Be 'linen  Linen  light'
            [string]$plain[0] | Should -Not -Match ([char]27)
            $piped = chroma current | Out-String
            $piped | Should -Match 'linen  Linen  light'
            $piped | Should -Not -Match ([char]27)
        }
        finally {
            if ($null -eq $previous) { [Environment]::SetEnvironmentVariable('NO_COLOR', $null) }
            else { [Environment]::SetEnvironmentVariable('NO_COLOR', $previous) }
        }
        $listed = @(chroma list)
        ($listed -join "`n") | Should -Match '\* linen'
    }

    It 'uses an installed theme name before the bundled file' {
        Write-ChromaCurrentSlug 'linen'
        $dir = Join-Path (Join-Path $env:CHROMA_HOME 'themes') 'linen'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'themes/linen/linen.tctheme.json') -Raw
        $body = $body.Replace('"name": "Linen"', '"name": "Linen Copy"')
        [System.IO.File]::WriteAllText((Join-Path $dir 'linen.tctheme.json'), $body, $script:Utf8)
        $lines = @(chroma current)
        [string]$lines[0] | Should -Be 'linen  Linen Copy  light'
        $LASTEXITCODE | Should -Be 0
    }

    It 'prints the slug when the theme file is gone' {
        Write-ChromaCurrentSlug 'retired'
        $expected = 'retired (its theme file is no longer installed)'
        $lines = @(chroma current)
        @($lines).Count | Should -Be 1
        [string]$lines[0] | Should -Be $expected
        $LASTEXITCODE | Should -Be 0
        $doc = chroma current -Json | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        [string]$doc.slug | Should -Be 'retired'
        $null -eq $doc.name | Should -BeTrue
        $null -eq $doc.tone | Should -BeTrue
        @($doc.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        $LASTEXITCODE | Should -Be 0
    }

    It 'says the theme file could not be read when that file is still there' {
        $themes = Join-Path $script:Lab 'unreadable-themes'
        $examples = Join-Path $script:Lab 'empty-examples'
        $dir = Join-Path $themes 'ember'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-Item -ItemType Directory -Path $examples -Force | Out-Null
        $themePath = Join-Path $dir 'ember.tctheme.json'
        [System.IO.File]::WriteAllText($themePath, '{ "schemaVersion": "1.0" }', $script:Utf8)
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        $plain = 'ember (its theme file couldn''t be read)'
        $warning = "Skipped theme file '" + $themePath + "' because it couldn't be read."
        try {
            $env:CHROMA_THEMES_PATH = $themes
            $env:CHROMA_EXAMPLES_PATH = $examples
            Write-ChromaCurrentSlug 'ember'
            if ($env:OS -eq 'Windows_NT') { Disable-ChromaLabFileRead $themePath }
            else { & chmod 000 $themePath }
            $verbose = New-Object System.Collections.Generic.List[string]
            $lines = @(chroma current -Verbose 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) {
                        $verbose.Add([string]$_.Message)
                    }
                    else { $_ }
                })
            @($lines).Count | Should -Be 1
            [string]$lines[0] | Should -Be $plain
            $LASTEXITCODE | Should -Be 0
            @($verbose).Count | Should -Be 1
            [string]$verbose[0] | Should -Match 'ReadAllBytes'
            [string]$verbose[0] | Should -Match 'denied'
            [string]$verbose[0] | Should -Not -Be $plain
            $jsonVerbose = New-Object System.Collections.Generic.List[string]
            $jsonText = @(chroma current -Json -Verbose 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) {
                        $jsonVerbose.Add([string]$_.Message)
                    }
                    else { $_ }
                })
            $doc = $jsonText | ConvertFrom-Json
            $doc.ok | Should -BeTrue
            [string]$doc.slug | Should -Be 'ember'
            $null -eq $doc.name | Should -BeTrue
            $null -eq $doc.tone | Should -BeTrue
            @($doc.warnings | ForEach-Object { [string]$_ }) | Should -Be @($warning)
            [string]$doc.warnings[0] | Should -Not -Match 'ReadAllBytes'
            $LASTEXITCODE | Should -Be 0
            @($jsonVerbose).Count | Should -Be 1
            [string]$jsonVerbose[0] | Should -Be ([string]$verbose[0])
        }
        finally {
            if ($env:OS -eq 'Windows_NT') { Restore-ChromaLabFileAcl }
            elseif (Test-Path -LiteralPath $themePath) { & chmod 644 $themePath }
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }

    It 'says the theme file is not valid when it does not parse or fails the schema' {
        $themes = Join-Path $script:Lab 'invalid-themes'
        $examples = Join-Path $script:Lab 'empty-examples-invalid'
        $dir = Join-Path $themes 'ember'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-Item -ItemType Directory -Path $examples -Force | Out-Null
        $themePath = Join-Path $dir 'ember.tctheme.json'
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        $plain = "ember (its theme file isn't a valid theme)"
        $warning = Get-ChromaLabInvalidThemeWarning $themePath
        $cases = @(
            @{ Body = '{ not json'; Detail = 'JSON object key must be a string.' },
            @{
                Body   = '{}'
                Detail = ('Theme is not valid.' + [Environment]::NewLine + '$ required: Missing required property ''schemaVersion''.' + [Environment]::NewLine + '$ required: Missing required property ''metadata''.' + [Environment]::NewLine + '$ required: Missing required property ''colors''.')
            }
        )
        try {
            $env:CHROMA_THEMES_PATH = $themes
            $env:CHROMA_EXAMPLES_PATH = $examples
            foreach ($case in $cases) {
                [System.IO.File]::WriteAllText($themePath, [string]$case.Body, $script:Utf8)
                Write-ChromaCurrentSlug 'ember'
                $verbose = New-Object System.Collections.Generic.List[string]
                $lines = @(chroma current -Verbose 4>&1 | ForEach-Object {
                        if ($_ -is [System.Management.Automation.VerboseRecord]) {
                            $verbose.Add([string]$_.Message)
                        }
                        else { $_ }
                    })
                @($lines).Count | Should -Be 1
                [string]$lines[0] | Should -Be $plain
                $LASTEXITCODE | Should -Be 0
                @($verbose).Count | Should -Be 1
                [string]$verbose[0] | Should -Be ([string]$case.Detail)
                [string]$verbose[0] | Should -Not -Be $plain
                $jsonVerbose = New-Object System.Collections.Generic.List[string]
                $jsonText = @(chroma current -Json -Verbose 4>&1 | ForEach-Object {
                        if ($_ -is [System.Management.Automation.VerboseRecord]) {
                            $jsonVerbose.Add([string]$_.Message)
                        }
                        else { $_ }
                    })
                $doc = $jsonText | ConvertFrom-Json
                $doc.ok | Should -BeTrue
                [string]$doc.slug | Should -Be 'ember'
                $null -eq $doc.name | Should -BeTrue
                $null -eq $doc.tone | Should -BeTrue
                @($doc.warnings | ForEach-Object { [string]$_ }) | Should -Be @($warning)
                [string]$doc.warnings[0] | Should -Not -Match 'JSON object key'
                [string]$doc.warnings[0] | Should -Not -Match 'schemaVersion'
                $LASTEXITCODE | Should -Be 0
                @($jsonVerbose).Count | Should -Be 1
                [string]$jsonVerbose[0] | Should -Be ([string]$case.Detail)
            }
        }
        finally {
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }

    It 'quotes an encoding skip without the raw detail' {
        $themes = Join-Path $script:Lab 'encoding-themes'
        $examples = Join-Path $script:Lab 'encoding-examples'
        $dir = Join-Path $themes 'linen'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-Item -ItemType Directory -Path $examples -Force | Out-Null
        $themePath = Join-Path $dir 'linen.tctheme.json'
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'themes/linen/linen.tctheme.json') -Raw
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        $plain = "linen (its theme file couldn't be read)"
        $warning = "Skipped theme file '" + $themePath + "' because it isn't saved as UTF-8 without a BOM."
        $cases = @(
            @{
                Name   = 'bom'
                Write  = {
                    $bom = New-Object System.Text.UTF8Encoding $true
                    [System.IO.File]::WriteAllText($themePath, $body, $bom)
                }
                Detail = 'UTF-8 BOM'
            },
            @{
                Name   = 'utf16'
                Write  = {
                    $utf16 = New-Object System.Text.UnicodeEncoding $false, $true
                    [System.IO.File]::WriteAllText($themePath, $body, $utf16)
                }
                Detail = 'UTF-8 without a BOM'
            },
            @{
                Name   = 'bytes'
                Write  = {
                    [System.IO.File]::WriteAllBytes($themePath, [byte[]]@(0x7B, 0xC3, 0x28, 0x7D))
                }
                Detail = 'not valid UTF-8'
            },
            @{
                Name   = 'utf16-nobom'
                Write  = {
                    $utf16 = New-Object System.Text.UnicodeEncoding $false, $false
                    [System.IO.File]::WriteAllBytes($themePath, $utf16.GetBytes($body))
                }
                Detail = 'UTF-8 without a BOM'
            }
        )
        try {
            $env:CHROMA_THEMES_PATH = $themes
            $env:CHROMA_EXAMPLES_PATH = $examples
            foreach ($case in $cases) {
                & $case.Write
                Write-ChromaCurrentSlug 'linen'
                $verbose = New-Object System.Collections.Generic.List[string]
                $lines = @(chroma current -Verbose 4>&1 | ForEach-Object {
                        if ($_ -is [System.Management.Automation.VerboseRecord]) { $verbose.Add([string]$_.Message) }
                        else { $_ }
                    })
                @($lines).Count | Should -Be 1
                [string]$lines[0] | Should -Be $plain
                $LASTEXITCODE | Should -Be 0
                @($verbose | Where-Object { $_ -match [regex]::Escape([string]$case.Detail) }).Count | Should -BeGreaterThan 0
                $doc = chroma current -Json | ConvertFrom-Json
                $doc.ok | Should -BeTrue
                [string]$doc.slug | Should -Be 'linen'
                $null -eq $doc.name | Should -BeTrue
                $null -eq $doc.tone | Should -BeTrue
                @($doc.warnings | ForEach-Object { [string]$_ }) | Should -Be @($warning)
                [string]$doc.warnings[0] | Should -Not -Match 'UTF-8 BOM'
                [string]$doc.warnings[0] | Should -Not -Match 'UTF-16'
                [string]$doc.warnings[0] | Should -Not -Match 'not valid UTF-8'
                $LASTEXITCODE | Should -Be 0
            }
        }
        finally {
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }

    It 'treats a null active slug as no theme' {
        Write-ChromaCurrentSlug ''
        $lines = @(chroma current)
        [string]$lines[0] | Should -Be 'No Chroma theme is applied. Run chroma list to pick one.'
        $LASTEXITCODE | Should -Be 0
        [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, "{`n}`n", $script:Utf8)
        $lines = @(chroma current)
        [string]$lines[0] | Should -Be 'No Chroma theme is applied. Run chroma list to pick one.'
        $LASTEXITCODE | Should -Be 0
    }

    It 'treats an empty or non-string active slug as unreadable state' {
        $expected = "chroma: Can't read Chroma's saved state in '" + $env:CHROMA_STATE_PATH + "', so the current theme is unknown."
        $cases = @(
            '{ "activeSlug": "" }',
            '{ "activeSlug": "   " }',
            '{ "activeSlug": 12 }',
            '{ "activeSlug": true }',
            '{ "activeSlug": ["ember"] }'
        )
        foreach ($body in $cases) {
            [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, $body, $script:Utf8)
            $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
            $stateBefore = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
            $failed = chroma current -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            [string]$failed.error | Should -Be $expected
            [string]$failed.error | Should -Not -Match 'ember'
            $LASTEXITCODE | Should -Be 3
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma current 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
            }
            (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
            (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateBefore
        }
    }

    It 'reports a corrupt state file with one chroma line and exit 3' {
        [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, "{`n", $script:Utf8)
        $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        $stateBefore = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
        $expected = "chroma: Can't read Chroma's saved state in '" + $env:CHROMA_STATE_PATH + "', so the current theme is unknown."
        $failed = chroma current -Json | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        [string]$failed.error | Should -Be $expected
        @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 3
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $plain = @(chroma current 2>&1)
            $LASTEXITCODE | Should -Be 3
            @($plain).Count | Should -Be 1
            [string]$plain[0] | Should -Be $expected
        }
        (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
        (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateBefore
    }

    It 'treats an escape sequence or a path in the saved slug as unreadable state' {
        $expected = "chroma: Can't read Chroma's saved state in '" + $env:CHROMA_STATE_PATH + "', so the current theme is unknown."
        $cases = @(
            '{ "activeSlug": "\u001b[31mhack" }',
            '{ "activeSlug": "../evil" }',
            '{ "activeSlug": "..\\..\\evil" }'
        )
        foreach ($body in $cases) {
            [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, $body, $script:Utf8)
            $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
            $stateBefore = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
            $failed = chroma current -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            [string]$failed.error | Should -Be $expected
            [string]$failed.error | Should -Not -Match 'hack'
            [string]$failed.error | Should -Not -Match 'evil'
            [string]$failed.error | Should -Not -Match ([regex]::Escape([string]([char]27)))
            $LASTEXITCODE | Should -Be 3
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma current 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
                [string]$plain[0] | Should -Not -Match 'hack'
                [string]$plain[0] | Should -Not -Match 'evil'
            }
            (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
            (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateBefore
        }
    }

    It 'reports a state file whose JSON has the wrong shape' {
        [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, '[1,2]', $script:Utf8)
        $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        $stateBefore = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
        $expected = "chroma: Can't read Chroma's saved state in '" + $env:CHROMA_STATE_PATH + "', so the current theme is unknown."
        $failed = chroma current -Json | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        [string]$failed.error | Should -Be $expected
        @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 3
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $plain = @(chroma current 2>&1)
            $LASTEXITCODE | Should -Be 3
            @($plain).Count | Should -Be 1
            [string]$plain[0] | Should -Be $expected
        }
        (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
        (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateBefore
    }

    It 'reports an unreadable state file with one chroma line and exit 3' {
        [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, "{`n  `"activeSlug`": `"linen`"`n}`n", $script:Utf8)
        $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        try {
            if ($env:OS -eq 'Windows_NT') { Disable-ChromaLabFileRead $env:CHROMA_STATE_PATH }
            else { & chmod 000 $env:CHROMA_STATE_PATH }
            $expected = "chroma: Can't read Chroma's saved state in '" + $env:CHROMA_STATE_PATH + "', so the current theme is unknown."
            $failed = chroma current -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            [string]$failed.error | Should -Be $expected
            @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma current 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
            }
            (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
        }
        finally {
            if ($env:OS -eq 'Windows_NT') { Restore-ChromaLabFileAcl }
            elseif (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) { & chmod 644 $env:CHROMA_STATE_PATH }
        }
    }

    It 'names the theme list marks, including after a switch and undo' {
        $env:CHROMA_WT_VERSION = '1.21.3231.0'
        $applied = chroma apply ember -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $stateBefore = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
        $settingsBefore = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        $desktopBefore = Get-ChromaCurrentFileStamp $env:CHROMA_PROFILE_DESKTOP
        $coreBefore = Get-ChromaCurrentFileStamp $env:CHROMA_PROFILE_CORE
        $lines = @(chroma current)
        [string]$lines[0] | Should -Be 'ember  Ember  dark'
        $LASTEXITCODE | Should -Be 0
        $listed = @(chroma list) -join "`n"
        $listed | Should -Match '(?m)^\* ember'
        (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateBefore
        (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsBefore
        (Get-ChromaCurrentFileStamp $env:CHROMA_PROFILE_DESKTOP) | Should -Be $desktopBefore
        (Get-ChromaCurrentFileStamp $env:CHROMA_PROFILE_CORE) | Should -Be $coreBefore
        $switched = chroma apply linen -Json | ConvertFrom-Json
        $switched.ok | Should -BeTrue
        $lines = @(chroma current)
        [string]$lines[0] | Should -Be 'linen  Linen  light'
        $listed = @(chroma list) -join "`n"
        $listed | Should -Match '(?m)^\* linen'
        $listed | Should -Not -Match '(?m)^\* ember'
        chroma undo -Json | Out-Null
        $LASTEXITCODE | Should -Be 0
        $stateAfterUndo = Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH
        $settingsAfterUndo = Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH
        $lines = @(chroma current)
        [string]$lines[0] | Should -Be 'No Chroma theme is applied. Run chroma list to pick one.'
        $LASTEXITCODE | Should -Be 0
        $listed = @(chroma list) -join "`n"
        $listed | Should -Not -Match '(?m)^\*'
        (Get-ChromaCurrentFileStamp $env:CHROMA_STATE_PATH) | Should -Be $stateAfterUndo
        (Get-ChromaCurrentFileStamp $env:CHROMA_SETTINGS_PATH) | Should -Be $settingsAfterUndo
    }

    It 'rejects an extra argument' {
        $extra = chroma current extra -Json | ConvertFrom-Json
        $extra.ok | Should -BeFalse
        $extra.code | Should -Be 2
        $extra.error | Should -Be "chroma: Unexpected argument 'extra'."
        $LASTEXITCODE | Should -Be 2
        if ($PSVersionTable.PSVersion.Major -ge 6) {
            $plain = @(chroma current extra 2>&1)
            $LASTEXITCODE | Should -Be 2
            @($plain).Count | Should -Be 1
            [string]$plain[0] | Should -Be "chroma: Unexpected argument 'extra'."
        }
    }

    It 'lists current in help and completes the command name' {
        $help = @(chroma help) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $help | Should -Match 'current'
        $help | Should -Match 'Show the applied theme slug, name, and tone'
        $scriptText = 'chroma cu'
        $completed = TabExpansion2 -inputScript $scriptText -cursorColumn $scriptText.Length
        @($completed.CompletionMatches | ForEach-Object { $_.CompletionText }) | Should -Contain 'current'
    }

    It 'suggests chroma current when the command is one edit away' {
        $miss = chroma curent -Json | ConvertFrom-Json
        $miss.ok | Should -BeFalse
        $miss.code | Should -Be 2
        [string]$miss.error | Should -Match "Unknown command 'curent'"
        [string]$miss.error | Should -Match 'Did you mean chroma current\?'
        @([regex]::Matches([string]$miss.error, 'chroma:')).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 2
    }
}

Describe 'list and preview presentation' {
    BeforeAll {
        Reset-ChromaLab
    }

    It 'prints a grouped listing with an indented description and no object dump' {
        $lines = @(chroma list)
        $text = $lines -join "`n"
        $text | Should -Not -Match 'System\.Collections'
        $text | Should -Not -Match 'Document'
        $text.IndexOf('ember') | Should -BeLessThan $text.IndexOf('linen')
        $text.IndexOf('cyberpunk') | Should -BeLessThan $text.IndexOf('glacier')
        $emberAt = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match 'ember' -and $lines[$i] -match 'Ember') { $emberAt = $i; break }
        }
        $emberAt | Should -BeGreaterThan -1
        $lines[$emberAt + 1] | Should -BeLike '  Warm charcoal*'
        $view = Get-ChromaTheme | Out-String
        $view | Should -Not -Match 'System\.Collections'
        $view | Should -Not -Match 'Document'
        $view | Should -Match 'ember'
    }

    It 'keeps escape sequences out of theme objects and JSON' {
        foreach ($record in @(Get-ChromaTheme)) {
            foreach ($prop in @($record.PSObject.Properties)) {
                if ($prop.Name -eq 'Document' -or $prop.Name -eq 'Colors') { continue }
                [string]$prop.Value | Should -Not -Match ([char]27)
            }
            foreach ($key in @($record.Colors.Keys)) {
                [string]$record.Colors[$key] | Should -Not -Match ([char]27)
            }
        }
        (chroma list -Json) | Should -Not -Match ([char]27)
        (chroma preview ember -Json) | Should -Not -Match ([char]27)
    }

    It 'prints plain text when output is piped, redirected, or NO_COLOR is set' {
        $piped = chroma list | Out-String
        $piped | Should -Not -Match ([char]27)
        $piped | Should -Match 'ember'
        $selected = chroma list | Select-String -Pattern 'ember' -SimpleMatch
        @($selected).Count | Should -BeGreaterThan 0
        "$selected" | Should -Not -Match ([char]27)

        $previous = [Environment]::GetEnvironmentVariable('NO_COLOR')
        try {
            [Environment]::SetEnvironmentVariable('NO_COLOR', '1')
            $quiet = @(chroma preview ember) -join "`n"
            $quiet | Should -Not -Match ([char]27)
            $quiet | Should -Match 'chroma apply ember'
            $quiet | Should -Match 'Get-Nope : The term'
        }
        finally {
            if ($null -eq $previous) { [Environment]::SetEnvironmentVariable('NO_COLOR', $null) }
            else { [Environment]::SetEnvironmentVariable('NO_COLOR', $previous) }
        }

        $exe = (Get-Process -Id $PID).Path
        $out = Join-Path $script:Lab 'redirected-list.txt'
        $module = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $commandText = "Import-Module -Name '" + ($module.Replace("'", "''")) + "' -Force; chroma list"
        & $exe -NoProfile -Command $commandText > $out
        $redirected = [System.IO.File]::ReadAllText($out)
        $redirected | Should -Not -Match ([char]27)
        $redirected | Should -Match 'ember'
    }

    It 'paints a tokenized preview that ends with labeled chips and the swatch' {
        $shown = @(chroma preview ember)
        $shownText = $shown -join "`n"
        $shownText | Should -Match 'chroma apply ember'
        $shownText | Should -Match '#1A1311'
        $shownText | Should -Match '#F1E3D3'
        $shownText | Should -Match 'C:\\dev\\terminus-chroma'
        $shownText | Should -Match '\[main\] >'
        foreach ($key in @('black', 'red', 'green', 'yellow', 'blue', 'purple', 'cyan', 'white', 'brightBlack', 'brightRed', 'brightGreen', 'brightYellow', 'brightBlue', 'brightPurple', 'brightCyan', 'brightWhite')) {
            ($shownText -cmatch ('(?<![A-Za-z])' + [regex]::Escape($key) + ' #')) | Should -BeTrue
        }
        $errorLine = @($shown | Where-Object { $_ -like '*Get-Nope*' })[0]
        $visible = [regex]::Replace([string]$errorLine, ([string][char]27 + '\[[0-9;]*[A-Za-z]'), '')
        $visible.Length | Should -BeLessOrEqual 80
        foreach ($shownLine in $shown) {
            $shownVisible = [regex]::Replace([string]$shownLine, ([string][char]27 + '\[[0-9;]*[A-Za-z]'), '')
            $shownVisible.Trim() | Should -Not -Be 'True'
            $shownVisible.Trim() | Should -Not -Be 'False'
        }
        $last = [string]$shown[-1]
        $tail = (@($shown | Select-Object -Last 2) -join "`n")
        $tailVisible = [regex]::Replace($tail, ([string][char]27 + '\[[0-9;]*[A-Za-z]'), '')
        $coloredStrip = $last.Contains([string][char]0x258C)
        $plainStrip = ($tailVisible -match '#2A201C') -and ($tailVisible -match '#8F7A6A')
        ($coloredStrip -or $plainStrip) | Should -BeTrue
        $shownText.IndexOf('chroma apply ember') | Should -BeLessThan ($shownText.Length - $last.Length)

        InModuleScope Chroma {
            $ember = Resolve-ChromaThemeRecord -Slug 'ember'
            $esc = [string][char]27
            $lines = Get-ChromaPreviewLines -Record $ember -Plain:$false -Width 80
            $text = $lines -join "`n"
            $text | Should -Not -Match '\[39m'
            $visibleFirst = [regex]::Replace([string]$lines[0], ($esc + '\[[0-9;]*[A-Za-z]'), '')
            $visibleFirst | Should -Be 'PS C:\dev\terminus-chroma [main] >'
            $lines[0] | Should -Match '38;2;111;199;184'
            $lines[0] | Should -Match '38;2;241;227;211'
            $lines[0] | Should -Match '48;2;26;19;17'
            $lines[0].EndsWith($esc + '[48;2;26;19;17m' + $esc + '[K' + $esc + '[0m') | Should -BeTrue
            $text | Should -Match '38;2;134;170;224'
            $text | Should -Match '38;2;143;122;106'
            $text | Should -Match 'd----'
            ([regex]::Matches([string]$lines[-1], [string][char]0x258C)).Count | Should -Be 16
            $text.IndexOf('chroma apply ember') | Should -BeLessThan $text.LastIndexOf([string][char]0x258C)
            $visiblePreview = [regex]::Replace($text, ($esc + '\[[0-9;]*[A-Za-z]'), '')
            $visiblePreview | Should -Match 'preview ember'
            $visiblePreview | Should -Match '> chroma preview ember \[History\]'
            $visiblePreview | Should -Not -Match 'cyberpunk'
            $visiblePreview | Should -Not -Match '(?m)^True$'
            $visiblePreview | Should -Not -Match '(?m)^False$'
            $selectionLine = @($lines | Where-Object { ([regex]::Replace([string]$_, ($esc + '\[[0-9;]*[A-Za-z]'), '')).TrimEnd() -eq 'preview ember' })[0]
            $selectionLine | Should -Not -BeNullOrEmpty
            $selectionLine | Should -Match '48;2;63;42;30'
            $selectionLine | Should -Not -Match ([regex]::Escape('48;2;63;42;30m' + $esc + '[K'))
            $selectionLine.EndsWith($esc + '[48;2;26;19;17m' + $esc + '[K' + $esc + '[0m') | Should -BeTrue

            $lantern = Resolve-ChromaThemeRecord -Slug 'paper-lantern'
            $promptNode = Get-ChromaDictValue $lantern.Document 'prompt'
            $psNode = Get-ChromaDictValue $promptNode 'psReadLine'
            $tokens = Get-ChromaDictValue $psNode 'colors'
            (Get-ChromaPreviewTokenHex -TokenColors $tokens -Palette $lantern.Colors -Token 'InlinePrediction') | Should -Be '#6B5E4E'
            (Get-ChromaPreviewTokenHex -TokenColors $tokens -Palette $lantern.Colors -Token 'Command') | Should -Be '#1D4E89'

            $swatch = Format-ChromaSwatch -Colors $ember.Colors
            ([regex]::Matches($swatch, [string][char]0x258C)).Count | Should -Be 16
            $swatch | Should -Match '38;2;245;245;245'
            $swatch | Should -Match '38;2;20;20;20'
            $plainSwatch = Format-ChromaSwatch -Colors $ember.Colors -Plain
            $plainSwatch | Should -Not -Match ([char]27)
            $plainRows = @($plainSwatch -split "`n")
            $plainRows.Count | Should -Be 2
            @($plainRows[0].Split(' ')).Count | Should -Be 8
            @($plainRows[1].Split(' ')).Count | Should -Be 8
            $plainRows[0].Length | Should -BeLessOrEqual 80
            $plainRows[1].Length | Should -BeLessOrEqual 80
            $plainRows[0] | Should -Match '^#2A201C '
            $plainRows[1] | Should -Match '^#8F7A6A '
            $plainPreview = Get-ChromaPreviewLines -Record $ember -Plain
            foreach ($previewLine in $plainPreview) {
                $previewLine.Trim() | Should -Not -Be 'True'
                $previewLine.Trim() | Should -Not -Be 'False'
            }

            $coloredLine = Format-ChromaThemeLine -Record $ember -Color
            $coloredLine.IndexOf([char]27) | Should -BeGreaterThan $coloredLine.IndexOf('Ember')
            ([regex]::Matches($coloredLine, [string][char]0x258C)).Count | Should -Be 16

            $segments = New-Object System.Collections.Generic.List[psobject]
            Add-ChromaTextSegment $segments 'hi' '#FFFFFF' ''
            $ending = (Format-ChromaBackground '#112233') + $esc + '[K' + $esc + '[0m'
            $narrow = Format-ChromaPaintedLine -Segments $segments.ToArray() -BackgroundHex '#112233' -DefaultForeground '#FFFFFF' -Plain:$false -Width 40
            $wide = Format-ChromaPaintedLine -Segments $segments.ToArray() -BackgroundHex '#112233' -DefaultForeground '#FFFFFF' -Plain:$false -Width 120
            $narrow.EndsWith($ending) | Should -BeTrue
            $wide.EndsWith($ending) | Should -BeTrue
            $narrow | Should -Not -Match '\[39m'
            $longSegments = New-Object System.Collections.Generic.List[psobject]
            Add-ChromaTextSegment $longSegments ('x' * 100) '#FFFFFF' ''
            $wrapped = Format-ChromaPaintedLine -Segments $longSegments.ToArray() -BackgroundHex '#112233' -DefaultForeground '#FFFFFF' -Width 80
            $wrappedParts = @($wrapped -split "`n")
            $wrappedParts.Count | Should -BeGreaterThan 1
            foreach ($wrappedPart in $wrappedParts) {
                $wrappedPart.EndsWith($ending) | Should -BeTrue
                ([regex]::Replace($wrappedPart, ($esc + '\[[0-9;]*[A-Za-z]'), '')).Length | Should -BeLessThan 80
            }
            $text | Should -Not -Match 'PSStyle'

            foreach ($hex in @('#000000', '#FFFFFF', '#808080', '#2A201C', '#FFF6EA', '#8F7A6A', '#F1E3D3')) {
                $tick = Get-ChromaTickHex $hex
                @('#141414', '#F5F5F5') | Should -Contain $tick
                $chosen = Get-ChromaContrastRatio -Foreground $tick -Background $hex
                $otherHex = '#141414'
                if ($tick -ceq '#141414') { $otherHex = '#F5F5F5' }
                $other = Get-ChromaContrastRatio -Foreground $otherHex -Background $hex
                $chosen | Should -BeGreaterOrEqual $other
            }
        }
    }

    It 'keeps preview and list lines inside 80 and 120 columns' {
        InModuleScope Chroma {
            $esc = [string][char]27
            $problems = New-Object System.Collections.Generic.List[string]
            $slugs = @('ember', 'tidepool', 'moss', 'neon-arcade', 'cyberpunk', 'machine-cult', 'linen', 'glacier', 'harbor-night', 'paper-lantern')
            foreach ($width in @(80, 120)) {
                foreach ($slug in $slugs) {
                    $record = Resolve-ChromaThemeRecord -Slug $slug
                    if ($null -eq $record) {
                        $problems.Add('missing record ' + $slug)
                        continue
                    }
                    foreach ($plainFlag in @($false, $true)) {
                        $preview = Get-ChromaPreviewLines -Record $record -Plain:$plainFlag -Width $width
                        $blob = @($preview) -join "`n"
                        if ((-not $plainFlag) -and ($blob -match '\[39m')) {
                            $problems.Add($slug + ' width ' + $width + ' colored preview resets with [39m')
                        }
                        foreach ($line in @($preview)) {
                            foreach ($part in @([string]$line -split "`n")) {
                                $visible = [regex]::Replace($part, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                                if ($visible.Length -gt $width) {
                                    $problems.Add($slug + ' preview width ' + $width + ' is ' + $visible.Length)
                                }
                                $trimmed = $visible.Trim()
                                if ($trimmed -eq 'True' -or $trimmed -eq 'False') {
                                    $problems.Add($slug + ' preview leaked ' + $trimmed)
                                }
                            }
                        }
                        $visibleBlob = [regex]::Replace($blob, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                        if ($visibleBlob.IndexOf('preview ' + $slug) -lt 0) {
                            $problems.Add($slug + ' width ' + $width + ' missing preview label')
                        }
                        if ($visibleBlob.IndexOf('chroma preview ' + $slug + ' [History]') -lt 0) {
                            $problems.Add($slug + ' width ' + $width + ' missing history footer')
                        }
                    }
                    foreach ($colorFlag in @($false, $true)) {
                        $wantPlain = [bool]$colorFlag
                        $listed = Format-ChromaThemeLine -Record $record -Plain:$wantPlain -Color:(-not $wantPlain) -Width $width
                        foreach ($part in @($listed -split "`n")) {
                            $visible = [regex]::Replace([string]$part, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                            if ($visible.Length -gt $width) {
                                $problems.Add($slug + ' list width ' + $width + ' is ' + $visible.Length)
                            }
                        }
                        $described = Format-ChromaThemeDescription -Record $record -Width $width
                        $describedParts = @($described -split "`n")
                        $rejoined = [string]::Join(' ', @($describedParts | ForEach-Object { $_.Trim() }))
                        if ($rejoined -ne [string]$record.Description) {
                            $problems.Add($slug + ' width ' + $width + ' description words changed')
                        }
                        foreach ($part in $describedParts) {
                            if (([string]$part).Length -gt $width) {
                                $problems.Add($slug + ' description width ' + $width + ' is ' + ([string]$part).Length)
                            }
                        }
                    }
                }
            }
            @($problems.ToArray()) -join "`n" | Should -Be ''
            $ember = Resolve-ChromaThemeRecord -Slug 'ember'
            $narrowList = @((Format-ChromaThemeLine -Record $ember -Color -Width 80) -split "`n")
            $narrowList.Count | Should -BeGreaterThan 1
            ([regex]::Replace($narrowList[0], ($esc + '\[[0-9;]*[A-Za-z]'), '')) | Should -Not -Match ([string][char]0x258C)
            ([regex]::Replace($narrowList[1], ($esc + '\[[0-9;]*[A-Za-z]'), '')) | Should -Match ([string][char]0x258C)
            $wideList = @((Format-ChromaThemeLine -Record $ember -Color -Width 120) -split "`n")
            $wideList.Count | Should -Be 1
            $cyber = Resolve-ChromaThemeRecord -Slug 'cyberpunk'
            @((Format-ChromaThemeDescription -Record $cyber -Width 80) -split "`n").Count | Should -BeGreaterThan 1
            @((Format-ChromaThemeDescription -Record $cyber -Width 120) -split "`n").Count | Should -Be 1
        }
    }

    It 'does not split a hex color or a slug across preview lines' {
        InModuleScope Chroma {
            $esc = [string][char]27
            function Test-ChromaTokenCrossesBreak {
                param([string]$Left, [string]$Right, [string]$Token)
                if (-not $Token) { return $false }
                $joined = $Left + $Right
                $breakAt = $Left.Length
                $index = $joined.IndexOf($Token)
                while ($index -ge 0) {
                    $end = $index + $Token.Length
                    if ($index -lt $breakAt -and $end -gt $breakAt) { return $true }
                    $index = $joined.IndexOf($Token, $index + 1)
                }
                return $false
            }
            $problems = New-Object System.Collections.Generic.List[string]
            foreach ($width in @(80, 60)) {
                foreach ($record in @(Get-ChromaThemeRecords)) {
                    $tokens = New-Object System.Collections.Generic.List[string]
                    [void]$tokens.Add([string]$record.Slug)
                    foreach ($key in @($record.Colors.Keys)) {
                        $hex = [string]$record.Colors[$key]
                        if ($hex -match '^#[0-9A-Fa-f]{6}$') { [void]$tokens.Add($hex) }
                    }
                    foreach ($plainFlag in @($false, $true)) {
                        $preview = Get-ChromaPreviewLines -Record $record -Plain:$plainFlag -Width $width
                        $visibleLines = New-Object System.Collections.Generic.List[string]
                        foreach ($line in @($preview)) {
                            foreach ($part in @([string]$line -split "`n")) {
                                $visible = [regex]::Replace($part, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                                [void]$visibleLines.Add($visible)
                            }
                        }
                        for ($i = 0; $i -lt ($visibleLines.Count - 1); $i++) {
                            foreach ($token in $tokens) {
                                $split = Test-ChromaTokenCrossesBreak -Left $visibleLines[$i] -Right $visibleLines[$i + 1] -Token $token
                                if ($split) {
                                    $problems.Add([string]$record.Slug + ' width ' + $width + ' splits ' + $token)
                                }
                            }
                        }
                        $footerHit = $false
                        $applyText = 'chroma apply ' + [string]$record.Slug
                        foreach ($visible in $visibleLines) {
                            if ($visible.Contains($applyText)) { $footerHit = $true }
                        }
                        if (-not $footerHit) {
                            $problems.Add([string]$record.Slug + ' width ' + $width + ' missing apply footer')
                        }
                    }
                }
            }
            @($problems.ToArray()) -join "`n" | Should -Be ''
            $lantern = Resolve-ChromaThemeRecord -Slug 'paper-lantern'
            $lanternLines = Get-ChromaPreviewLines -Record $lantern -Plain -Width 80
            $lanternVisible = @($lanternLines) -join "`n"
            $lanternVisible | Should -Match '#2C2416'
            $lanternVisible | Should -Not -Match '#2C241[^0-9A-Fa-f]'
        }
    }

    It 'keeps every footer word whole and inside the window' {
        InModuleScope Chroma {
            $esc = [string][char]27
            $tick = [string][char]0x258C
            $problems = New-Object System.Collections.Generic.List[string]
            foreach ($width in @(80, 60)) {
                foreach ($record in @(Get-ChromaThemeRecords)) {
                    $background = [string](Get-ChromaDictValue $record.Colors 'background')
                    $foreground = [string](Get-ChromaDictValue $record.Colors 'foreground')
                    $contrast = Get-ChromaContrastRatioText -Foreground $foreground -Background $background
                    $footerText = $record.Name + '  -  chroma apply ' + $record.Slug + '  -  ' + $record.Tone + '  -  bg ' + $background + ' fg ' + $foreground + '  (contrast:' + $contrast + ')'
                    $expected = New-Object System.Collections.Generic.List[string]
                    foreach ($word in @($footerText -split ' ')) {
                        if ($word -ne '') { [void]$expected.Add($word) }
                    }
                    foreach ($plainFlag in @($false, $true)) {
                        $preview = Get-ChromaPreviewLines -Record $record -Plain:$plainFlag -Width $width
                        $visibleLines = New-Object System.Collections.Generic.List[string]
                        foreach ($line in @($preview)) {
                            foreach ($part in @([string]$line -split "`n")) {
                                $visible = [regex]::Replace($part, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                                [void]$visibleLines.Add($visible)
                            }
                        }
                        $applyText = 'chroma apply ' + [string]$record.Slug
                        $start = -1
                        for ($i = 0; $i -lt $visibleLines.Count; $i++) {
                            if ($visibleLines[$i].Contains($applyText)) { $start = $i; break }
                        }
                        if ($start -lt 0) {
                            $problems.Add([string]$record.Slug + ' width ' + $width + ' missing apply footer')
                            continue
                        }
                        $footerLines = New-Object System.Collections.Generic.List[string]
                        for ($i = $start; $i -lt $visibleLines.Count; $i++) {
                            $candidate = $visibleLines[$i].TrimStart()
                            if ($candidate.StartsWith($tick)) { $candidate = $candidate.Substring(1).TrimStart() }
                            if ($candidate -match '^black #') { break }
                            [void]$footerLines.Add($visibleLines[$i])
                        }
                        if ($footerLines.Count -lt 1) {
                            $problems.Add([string]$record.Slug + ' width ' + $width + ' empty footer')
                            continue
                        }
                        $actual = New-Object System.Collections.Generic.List[string]
                        foreach ($footerLine in $footerLines) {
                            if ($footerLine.TrimEnd().Length -gt $width) {
                                $problems.Add([string]$record.Slug + ' footer width ' + $width + ' is ' + $footerLine.TrimEnd().Length)
                            }
                            foreach ($word in @($footerLine.TrimEnd() -split ' ')) {
                                if ($word -ne '') { [void]$actual.Add($word) }
                            }
                        }
                        if ($actual.Count -ne $expected.Count) {
                            $problems.Add([string]$record.Slug + ' width ' + $width + ' footer words ' + $actual.Count + ' expected ' + $expected.Count)
                            continue
                        }
                        for ($i = 0; $i -lt $expected.Count; $i++) {
                            if ($actual[$i] -ne $expected[$i]) {
                                $problems.Add([string]$record.Slug + ' width ' + $width + ' word ' + $i + ' is [' + $actual[$i] + '] expected [' + $expected[$i] + ']')
                            }
                        }
                    }
                }
            }
            @($problems.ToArray()) -join "`n" | Should -Be ''
        }
    }

    It 'keeps every bundled preview line inside 80, 60, 40, and 30 columns' {
        InModuleScope Chroma {
            $esc = [string][char]27
            $tick = [string][char]0x258C
            $bundled = @(Get-ChromaThemeRecords | Where-Object { $_.Source -ceq 'bundled' })
            $themeFiles = @(Get-ChildItem -LiteralPath (Get-ChromaBundledThemesRoot) -Recurse -Filter '*.tctheme.json' -File)
            $bundled.Count | Should -Be $themeFiles.Count
            $problems = New-Object System.Collections.Generic.List[string]
            foreach ($width in @(80, 60, 40, 30)) {
                foreach ($record in $bundled) {
                    foreach ($plainFlag in @($false, $true)) {
                        $preview = Get-ChromaPreviewLines -Record $record -Plain:$plainFlag -Width $width
                        foreach ($line in @($preview)) {
                            foreach ($part in @([string]$line -split "`n")) {
                                $visible = [regex]::Replace($part, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                                if ($visible.TrimEnd().Length -gt $width) {
                                    $problems.Add([string]$record.Slug + ' width ' + $width + ' is ' + $visible.TrimEnd().Length)
                                }
                            }
                        }
                    }
                }
            }
            @($problems.ToArray()) -join "`n" | Should -Be ''

            $ember = Resolve-ChromaThemeRecord -Slug 'ember'
            $background = [string](Get-ChromaDictValue $ember.Colors 'background')
            $hexes = New-Object System.Collections.Generic.List[string]
            foreach ($key in $script:ChromaAnsiKeys) {
                [void]$hexes.Add([string](Get-ChromaDictValue $ember.Colors $key))
            }

            $wide = Format-ChromaPreviewSwatchLine -Colors $ember.Colors -Background $background -Width 80
            @($wide -split "`n").Count | Should -Be 1
            ([regex]::Matches($wide, $tick)).Count | Should -Be 16
            ([regex]::Replace($wide, ($esc + '\[[0-9;]*[A-Za-z]'), '')).TrimEnd().Length | Should -BeLessOrEqual 80

            foreach ($splitWidth in @(60, 40)) {
                $split = Format-ChromaPreviewSwatchLine -Colors $ember.Colors -Background $background -Width $splitWidth
                $splitRows = @($split -split "`n")
                $splitRows.Count | Should -Be 2
                foreach ($splitRow in $splitRows) {
                    ([regex]::Matches($splitRow, $tick)).Count | Should -Be 8
                    ([regex]::Replace($splitRow, ($esc + '\[[0-9;]*[A-Za-z]'), '')).Length | Should -Be 32
                }
            }

            $tight = Format-ChromaPreviewSwatchLine -Colors $ember.Colors -Background $background -Width 30
            $tightRows = @($tight -split "`n")
            $tightRows.Count | Should -Be 2
            foreach ($tightRow in $tightRows) {
                $tightVisible = [regex]::Replace($tightRow, ($esc + '\[[0-9;]*[A-Za-z]'), '')
                $tightVisible.TrimEnd().Length | Should -BeLessOrEqual 30
                $tightVisible.Length | Should -BeLessOrEqual 30
            }

            $plainWide = @((Format-ChromaPreviewSwatchLine -Colors $ember.Colors -Background $background -Plain -Width 80) -split "`n")
            $plainWide.Count | Should -Be 2
            $plainWide[0] | Should -Be ([string]::Join(' ', @($hexes[0], $hexes[1], $hexes[2], $hexes[3], $hexes[4], $hexes[5], $hexes[6], $hexes[7])))
            $plainWide[1] | Should -Be ([string]::Join(' ', @($hexes[8], $hexes[9], $hexes[10], $hexes[11], $hexes[12], $hexes[13], $hexes[14], $hexes[15])))
            $plainWide[0].Length | Should -BeLessOrEqual 80
            $plainWide[1].Length | Should -BeLessOrEqual 80

            foreach ($plainWidth in @(60, 40)) {
                $plainRows = @((Format-ChromaPreviewSwatchLine -Colors $ember.Colors -Background $background -Plain -Width $plainWidth) -split "`n")
                $plainRows.Count | Should -Be 4
                $plainRows[0] | Should -Be ([string]::Join(' ', @($hexes[0], $hexes[1], $hexes[2], $hexes[3])))
                $plainRows[1] | Should -Be ([string]::Join(' ', @($hexes[4], $hexes[5], $hexes[6], $hexes[7])))
                $plainRows[2] | Should -Be ([string]::Join(' ', @($hexes[8], $hexes[9], $hexes[10], $hexes[11])))
                $plainRows[3] | Should -Be ([string]::Join(' ', @($hexes[12], $hexes[13], $hexes[14], $hexes[15])))
                foreach ($plainRow in $plainRows) {
                    $plainRow.Length | Should -BeLessOrEqual $plainWidth
                    @($plainRow.Split(' ')).Count | Should -Be 4
                }
            }

            $plainTight = @((Format-ChromaPreviewSwatchLine -Colors $ember.Colors -Background $background -Plain -Width 30) -split "`n")
            $plainTight.Count | Should -Be 4
            $expectedTight = @(
                ([string]::Join(' ', @($hexes[0], $hexes[1], $hexes[2], $hexes[3]))),
                ([string]::Join(' ', @($hexes[4], $hexes[5], $hexes[6], $hexes[7]))),
                ([string]::Join(' ', @($hexes[8], $hexes[9], $hexes[10], $hexes[11]))),
                ([string]::Join(' ', @($hexes[12], $hexes[13], $hexes[14], $hexes[15])))
            )
            for ($i = 0; $i -lt 4; $i++) {
                $cut = $expectedTight[$i]
                if ($cut.Length -gt 30) { $cut = $cut.Substring(0, 30) }
                $plainTight[$i] | Should -Be $cut
                $plainTight[$i].Length | Should -BeLessOrEqual 30
            }
        }
    }
}

Describe 'apply restores the original setup' {
    BeforeEach {
        Reset-ChromaLab
    }

    It 'restores settings, the profile, and PSReadLine after switching themes' {
        $settingsBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $profileBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        $colorBefore = (Get-PSReadLineOption).PSObject.Properties['CommandColor'].Value
        chroma apply harbor-night -Json | Out-Null
        $firstState = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $firstSnap = $firstState.psReadLinePrevious | ConvertTo-Json -Compress
        chroma apply cyberpunk -Json | Out-Null
        $secondState = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $secondSnap = $secondState.psReadLinePrevious | ConvertTo-Json -Compress
        "$firstSnap" | Should -Be "$secondSnap"
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $settingsAfter = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $profileAfter = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        [Convert]::ToBase64String($settingsBefore) | Should -Be ([Convert]::ToBase64String($settingsAfter))
        [Convert]::ToBase64String($profileBefore) | Should -Be ([Convert]::ToBase64String($profileAfter))
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Not -Match 'Harbor Night'
        $text | Should -Not -Match 'backgroundImage'
        $text | Should -Not -Match 'useAcrylic'
        $text | Should -Not -Match 'Cascadia'
        $colorAfter = (Get-PSReadLineOption).PSObject.Properties['CommandColor'].Value
        "$colorAfter" | Should -Be "$colorBefore"
        $again = chroma undo -Json | ConvertFrom-Json
        $again.code | Should -Be 1
    }

    It 'restores the original setup when the same theme is applied twice' {
        $before = (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash
        chroma apply ember -Json | Out-Null
        chroma apply ember -Json | Out-Null
        chroma undo -Json | Out-Null
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be "# user core`n"
    }

    It 'keeps a UTF-8 BOM and non-ASCII profile text' {
        $utf8Bom = New-Object System.Text.UTF8Encoding $true
        $original = "# Profil de Jos$([char]0x00E9) $([char]0x2014) caf$([char]0x00E9)`nSet-Alias ll Get-ChildItem`n"
        [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, $original, $utf8Bom)
        $before = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        $before.Length | Should -BeGreaterThan 55
        $before[0] | Should -Be 0xEF
        chroma apply ember -Json | Out-Null
        $mid = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        $mid[0] | Should -Be 0xEF
        $mid[1] | Should -Be 0xBB
        $mid[2] | Should -Be 0xBF
        chroma undo -Json | Out-Null
        $after = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        [Convert]::ToBase64String($before) | Should -Be ([Convert]::ToBase64String($after))
    }

    It 'creates a new Windows PowerShell profile with a UTF-8 BOM' {
        Remove-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP -Force
        chroma apply moss -Json | Out-Null
        $desktop = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
        $desktop[0] | Should -Be 0xEF
        $desktop[1] | Should -Be 0xBB
        $desktop[2] | Should -Be 0xBF
        $core = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        $core[0] | Should -Be 0x23
    }

    It 'writes files by replacing a temp file in the same directory' {
        InModuleScope Chroma {
            $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('chroma-atomic-' + [guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $dir | Out-Null
            try {
                $path = Join-Path $dir 'note.txt'
                Write-ChromaUtf8File -Path $path -Text "one`n" -Bom $true
                Write-ChromaUtf8File -Path $path -Text "two`n" -Bom $true
                $bytes = [System.IO.File]::ReadAllBytes($path)
                $bytes[0] | Should -Be 0xEF
                $bytes[1] | Should -Be 0xBB
                $bytes[2] | Should -Be 0xBF
                ([System.IO.File]::ReadAllText($path)).Trim() | Should -Be 'two'
                @(Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.Name -like '.chroma-*' }).Count | Should -Be 0
            }
            finally {
                Remove-Item -LiteralPath $dir -Recurse -Force
            }
        }
    }

    It 'exits 1 when settings.json has no PowerShell profile unless -Force' {
        $onlyCmd = @'
{
    "profiles": { "defaults": {}, "list": [ { "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "name": "Command Prompt", "commandline": "cmd.exe" } ] },
    "schemes": []
}
'@
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $onlyCmd, $script:Utf8)
        $before = (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash
        $blocked = chroma apply glacier -Json | ConvertFrom-Json
        $blocked.code | Should -Be 1
        $blocked.error | Should -Match 'No Windows PowerShell'
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
        $forced = chroma apply glacier -Force -Json | ConvertFrom-Json
        $forced.ok | Should -BeTrue
        (@($forced.warnings) -join ' ') | Should -Match 'Force'
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match 'Chroma - Glacier'
    }

    It 'exits 3 on a read-only settings file and leaves no image or state' {
        Get-ChildItem -LiteralPath $script:Lab -Recurse -Filter 'harbor-glow.png' -ErrorAction SilentlyContinue | Remove-Item -Force
        $item = Get-Item -LiteralPath $env:CHROMA_SETTINGS_PATH
        $item.IsReadOnly = $true
        try {
            $doc = chroma apply harbor-night -Json | ConvertFrom-Json
            $doc.code | Should -Be 3
            $doc.error | Should -Match 'No changes were written'
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
            (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Be "# user core`n"
            @(Get-ChildItem -LiteralPath $script:Lab -Recurse -Filter 'harbor-glow.png' -ErrorAction SilentlyContinue).Count | Should -Be 0
        }
        finally {
            $item.IsReadOnly = $false
        }
    }

    It 'joins lines only when the source ended with a newline' {
        InModuleScope Chroma {
            (Join-ChromaLines -Lines @('a', 'b') -Newline "`n" -EndsWithNewline $false) | Should -Be "a`nb"
            (Join-ChromaLines -Lines @('a', 'b') -Newline "`n" -EndsWithNewline $true) | Should -Be "a`nb`n"
            (Join-ChromaLines -Lines @() -Newline "`n" -EndsWithNewline $true) | Should -Be ''
        }
    }

    It 'uses the module name on PSModulePath and SilentlyContinue either way' {
        $saved = $env:PSModulePath
        try {
            InModuleScope Chroma {
                $line = Get-ChromaProfileLine
                $line | Should -Match 'SilentlyContinue'
                $line | Should -Match 'Import-ChromaSession \} # chroma:active'
                $line | Should -Match 'Import-Module -Name'
            }
            $root = Join-Path $script:Lab 'module-path'
            $folder = Join-Path $root 'Chroma'
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            New-Item -ItemType File -Path (Join-Path $folder 'Chroma.psd1') -Force | Out-Null
            $env:PSModulePath = $root + [System.IO.Path]::PathSeparator + $saved
            InModuleScope Chroma {
                $line = Get-ChromaProfileLine
                $line | Should -Be 'if (Import-Module Chroma -PassThru -ErrorAction SilentlyContinue) { Import-ChromaSession } # chroma:active'
                $line | Should -Match '-PassThru'
            }
        }
        finally {
            $env:PSModulePath = $saved
        }
    }

    It 'migrates an old profile line and undo still removes it' {
        $original = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        chroma apply ember -Json | Out-Null
        $oldLine = 'Import-Module Chroma -ErrorAction SilentlyContinue; Import-ChromaSession # chroma:active'
        InModuleScope Chroma -Parameters @{ OldLine = $oldLine } {
            $path = $env:CHROMA_PROFILE_CORE
            $current = Get-ChromaProfileLine
            $file = Read-ChromaUtf8File $path
            $text = $file.Text.Replace($current, $OldLine)
            Write-ChromaUtf8File -Path $path -Text $text -Bom $file.Bom
            $state = Read-ChromaState
            foreach ($entry in @(Get-ChromaDictValue $state 'files')) {
                $kind = [string](Get-ChromaDictValue $entry 'kind')
                $entryPath = [string](Get-ChromaDictValue $entry 'path')
                if ($kind -cne 'profile' -or $entryPath -cne $path) { continue }
                $entry['line'] = $OldLine
                $entry['hash'] = Get-ChromaSha256Text -Text $text -Bom $file.Bom
            }
            Write-ChromaState $state
        }
        chroma apply ember -Json | Out-Null
        $migrated = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $migrated | Should -Match 'if \(Import-Module'
        $migrated | Should -Match '-PassThru'
        $migrated | Should -Not -Match ([regex]::Escape($oldLine))
        InModuleScope Chroma {
            $path = $env:CHROMA_PROFILE_CORE
            $state = Read-ChromaState
            $record = Find-ChromaStateFile -State $state -Path $path -Kind 'profile'
            $line = [string](Get-ChromaDictValue $record 'line')
            $line | Should -Match '-PassThru'
            $file = Read-ChromaUtf8File $path
            $hash = Get-ChromaSha256Text -Text $file.Text -Bom $file.Bom
            [string](Get-ChromaDictValue $record 'hash') | Should -Be $hash
            $file.Text | Should -Match ([regex]::Escape($line))
        }
        chroma undo -Json | Out-Null
        $after = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        [Convert]::ToBase64String($original) | Should -Be ([Convert]::ToBase64String($after))
    }

    It 'writes through a symlink without replacing the link' {
        $realSettings = Join-Path $script:Lab 'real-settings.json'
        $linkSettings = Join-Path $script:Lab 'link-settings.json'
        $realProfile = Join-Path $script:Lab 'real-core.ps1'
        $linkProfile = Join-Path $script:Lab 'link-core.ps1'
        [System.IO.File]::Copy($env:CHROMA_SETTINGS_PATH, $realSettings, $true)
        [System.IO.File]::Copy($env:CHROMA_PROFILE_CORE, $realProfile, $true)
        try {
            New-Item -ItemType SymbolicLink -Path $linkSettings -Target $realSettings -ErrorAction Stop | Out-Null
            New-Item -ItemType SymbolicLink -Path $linkProfile -Target $realProfile -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'This environment cannot create symbolic links.'
            return
        }
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $savedProfile = $env:CHROMA_PROFILE_CORE
        try {
            $env:CHROMA_SETTINGS_PATH = $linkSettings
            $env:CHROMA_PROFILE_CORE = $linkProfile
            $applied = chroma apply moss -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $settingsItem = Get-Item -LiteralPath $linkSettings -Force
            $profileItem = Get-Item -LiteralPath $linkProfile -Force
            $settingsItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint | Should -Not -Be 0
            $profileItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint | Should -Not -Be 0
            (Read-ChromaLabText $realSettings) | Should -Match 'Chroma - Moss'
            (Read-ChromaLabText $linkSettings) | Should -Match 'Chroma - Moss'
            (Read-ChromaLabText $realProfile) | Should -Match '-PassThru'
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
            $env:CHROMA_PROFILE_CORE = $savedProfile
        }
    }

    It 'stays quiet on import when prediction colors are skipped' {
        chroma apply ember -Json | Out-Null
        Import-Module PSReadLine -ErrorAction Stop
        InModuleScope Chroma {
            $savedPrediction = $script:ChromaPsReadLinePrediction
            $savedOverride = $script:ChromaInteractiveOverride
            $script:ChromaPsReadLinePrediction = [version]'99.0.0'
            $script:ChromaInteractiveOverride = $true
            $record = Resolve-ChromaThemeRecord -Slug 'ember'
            try {
                $imported = @(Import-ChromaSession 3>&1 | ForEach-Object { "$_" })
                ($imported -join "`n") | Should -Be ''
                $applied = @(Set-ChromaPsReadLineColors -Document $record.Document 3>&1 | ForEach-Object { "$_" })
                $text = $applied -join "`n"
                $text | Should -Match 'PSReadLine 2.2.0'
                $text | Should -Match 'Install-Module PSReadLine -Scope CurrentUser -Force'
            }
            finally {
                $script:ChromaPsReadLinePrediction = $savedPrediction
                $script:ChromaInteractiveOverride = $savedOverride
            }
        }
    }

    It 'skips PSReadLine warnings when the host is not interactive' {
        chroma apply ember -Json | Out-Null
        InModuleScope Chroma {
            (Test-ChromaSkipSessionColors -ModuleLoaded $false -Interactive $true) | Should -BeTrue
            (Test-ChromaSkipSessionColors -ModuleLoaded $true -Interactive $false) | Should -BeTrue
            (Test-ChromaSkipSessionColors -ModuleLoaded $true -Interactive $true) | Should -BeFalse
            $savedMinimum = $script:ChromaPsReadLineMinimum
            $savedOverride = $script:ChromaInteractiveOverride
            $script:ChromaPsReadLineMinimum = [version]'99.0.0'
            $script:ChromaInteractiveOverride = $false
            $record = Resolve-ChromaThemeRecord -Slug 'ember'
            try {
                $quiet = @(Update-ChromaSessionColors -Document $record.Document 3>&1 | ForEach-Object { "$_" })
                ($quiet -join "`n") | Should -Not -Match 'PSReadLine'
                $script:ChromaInteractiveOverride = $true
                $loud = @(Update-ChromaSessionColors -Document $record.Document 3>&1 | ForEach-Object { "$_" })
                ($loud -join "`n") | Should -Match 'PSReadLine 2.0.0'
            }
            finally {
                $script:ChromaPsReadLineMinimum = $savedMinimum
                $script:ChromaInteractiveOverride = $savedOverride
            }
        }
    }

    It 'ignores an unreadable PSModulePath entry' {
        $saved = $env:PSModulePath
        $locked = Join-Path $script:Lab 'locked-modules'
        New-Item -ItemType Directory -Path $locked -Force | Out-Null
        try {
            & chmod 000 $locked
            $env:PSModulePath = $locked
            InModuleScope Chroma {
                { Test-ChromaModuleOnPath } | Should -Not -Throw
                Test-ChromaModuleOnPath | Should -BeFalse
            }
        }
        finally {
            & chmod 755 $locked
            $env:PSModulePath = $saved
        }
    }

    It 'marks the active theme in the listing' {
        chroma apply ember -Json | Out-Null
        $text = @(chroma list) -join "`n"
        $text | Should -Match '(?m)^\* ember'
        chroma undo -Json | Out-Null
    }
}

Describe 'QA scenarios' {
    It 'passes every messy-settings scenario in the current host' {
        $exe = (Get-Process -Id $PID).Path
        $qa = Join-Path $script:Repo 'tests/qa/qa.ps1'
        $output = @(& $exe -NoProfile -File $qa)
        $fails = @($output | Where-Object { "$_" -match '^FAIL' })
        $fails | Should -BeNullOrEmpty
        @($output | Where-Object { "$_" -match '^PASS' }).Count | Should -Be 25
    }

    It 'passes the extra QA cases in the current host' {
        $exe = (Get-Process -Id $PID).Path
        $extra = Join-Path $script:Repo 'tests/qa/extra.ps1'
        $output = @(& $exe -NoProfile -File $extra)
        $fails = @($output | Where-Object { "$_" -match '^FAIL' })
        $fails | Should -BeNullOrEmpty
        @($output | Where-Object { "$_" -match '^PASS' }).Count | Should -BeGreaterOrEqual 10
    }
}

Describe 'module sources' {
    It 'builds escape sequences without PSStyle' {
        $files = @(Get-ChildItem -Path (Join-Path $script:Repo 'Chroma') -Recurse -Include '*.ps1', '*.psd1', '*.psm1', '*.ps1xml')
        $blob = (($files | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n")
        $blob | Should -Not -Match '\$PSStyle'
        $blob | Should -Match '\[char\]27'
    }
}

Describe 'PSStyle formatting colors' {
    BeforeAll {
        function script:Reset-ChromaPsStyle {
            if ($PSVersionTable.PSVersion -lt [version]'7.2') { return }
            $style = Get-Variable -Name 'PSStyle' -ValueOnly -ErrorAction SilentlyContinue
            if (-not $style) { return }
            $esc = [string][char]27
            $style.FileInfo.Directory = $esc + '[44;1m'
            $style.FileInfo.SymbolicLink = $esc + '[36;1m'
            $style.FileInfo.Executable = $esc + '[32;1m'
            $style.Formatting.FormatAccent = $esc + '[32;1m'
            $style.Formatting.TableHeader = $esc + '[32;1m'
            $style.Formatting.ErrorAccent = $esc + '[36;1m'
            $style.Formatting.Error = $esc + '[31;1m'
            $style.Formatting.Warning = $esc + '[33;1m'
            $style.Formatting.Verbose = $esc + '[33;1m'
            $style.Formatting.Debug = $esc + '[33;1m'
        }
        function script:Get-ChromaLabStyle {
            param([string]$Group, [string]$Name)
            $style = Get-Variable -Name 'PSStyle' -ValueOnly
            return [string]$style.$Group.$Name
        }
        function script:Get-ChromaLabExtension {
            param([string]$Extension)
            $style = Get-Variable -Name 'PSStyle' -ValueOnly
            return [string]$style.FileInfo.Extension[$Extension]
        }
        function script:Get-ChromaPsStyleSgr {
            param($Doc, [string]$Name)
            foreach ($item in @($Doc.psStyle.set)) {
                if ($item -and [string]$item.name -eq $Name) { return [string]$item.sgr }
            }
            return $null
        }
    }

    BeforeEach {
        Reset-ChromaLab
        Reset-ChromaPsStyle
    }

    AfterAll {
        if (Get-Command Reset-ChromaPsStyle -ErrorAction SilentlyContinue) {
            Reset-ChromaPsStyle
        }
    }

    It 'sets indexed formatting colors after apply on pwsh 7.2+' {
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            Set-ItResult -Skipped -Because 'PSStyle requires PowerShell 7.2 or newer.'
            return
        }
        $esc = [string][char]27
        $zipBefore = Get-ChromaLabExtension '.zip'
        $ps1Before = Get-ChromaLabExtension '.ps1'
        $raw = @(chroma apply ember -Json) -join "`n"
        $raw | Should -Not -Match ([string][char]27)
        $doc = $raw | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        $doc.psStyle.supported | Should -BeTrue
        @(
            'FileInfo.Directory',
            'FileInfo.SymbolicLink',
            'FileInfo.Executable',
            'Formatting.TableHeader',
            'Formatting.FormatAccent',
            'Formatting.Warning',
            'Formatting.Error',
            'Formatting.ErrorAccent',
            'Formatting.Verbose',
            'Formatting.Debug'
        ) | ForEach-Object {
            @($doc.psStyle.set | ForEach-Object { $_.name }) | Should -Contain $_
        }
        (Get-ChromaPsStyleSgr $doc 'FileInfo.Directory') | Should -Be '1;34'
        (Get-ChromaPsStyleSgr $doc 'Formatting.TableHeader') | Should -Be '1;39'
        (Get-ChromaPsStyleSgr $doc 'Formatting.Error') | Should -Be '91'
        (Get-ChromaPsStyleSgr $doc 'Formatting.ErrorAccent') | Should -Be '91'
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[1;34m')
        (Get-ChromaLabStyle 'FileInfo' 'SymbolicLink') | Should -Be ($esc + '[36m')
        (Get-ChromaLabStyle 'FileInfo' 'Executable') | Should -Be ($esc + '[32m')
        (Get-ChromaLabStyle 'Formatting' 'TableHeader') | Should -Be ($esc + '[1;39m')
        (Get-ChromaLabStyle 'Formatting' 'FormatAccent') | Should -Be ($esc + '[1;34m')
        (Get-ChromaLabStyle 'Formatting' 'Warning') | Should -Be ($esc + '[33m')
        (Get-ChromaLabStyle 'Formatting' 'Verbose') | Should -Be ($esc + '[36m')
        (Get-ChromaLabStyle 'Formatting' 'Debug') | Should -Be ($esc + '[90m')
        (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be ($esc + '[91m')
        (Get-ChromaLabStyle 'Formatting' 'ErrorAccent') | Should -Be ($esc + '[91m')
        (Get-ChromaLabExtension '.zip') | Should -Be $zipBefore
        (Get-ChromaLabExtension '.ps1') | Should -Be $ps1Before
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Not -Match 'PSStyle'
    }

    It 'leaves user-customized PSStyle keys alone' {
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            Set-ItResult -Skipped -Because 'PSStyle requires PowerShell 7.2 or newer.'
            return
        }
        $esc = [string][char]27
        $custom = $esc + '[35m'
        $style = Get-Variable -Name 'PSStyle' -ValueOnly
        $style.FileInfo.Directory = $custom
        $json = chroma apply ember -Json | ConvertFrom-Json
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $custom
        @($json.psStyle.unchanged) | Should -Contain 'FileInfo.Directory'
        @($json.psStyle.set | ForEach-Object { $_.name }) | Should -Not -Contain 'FileInfo.Directory'
        (Get-ChromaLabStyle 'Formatting' 'TableHeader') | Should -Be ($esc + '[1;39m')
        chroma apply cyberpunk -Json | Out-Null
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $custom
        chroma undo -Json | Out-Null
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $custom
        (Get-ChromaLabStyle 'Formatting' 'TableHeader') | Should -Be ($esc + '[32;1m')
    }

    It 'restores PowerShell defaults on undo' {
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            Set-ItResult -Skipped -Because 'PSStyle requires PowerShell 7.2 or newer.'
            return
        }
        $esc = [string][char]27
        chroma apply ember -Json | Out-Null
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.psStyle.supported | Should -BeTrue
        @($undo.psStyle.restored) | Should -Contain 'FileInfo.Directory'
        @($undo.psStyle.restored) | Should -Contain 'Formatting.Error'
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[44;1m')
        (Get-ChromaLabStyle 'FileInfo' 'SymbolicLink') | Should -Be ($esc + '[36;1m')
        (Get-ChromaLabStyle 'FileInfo' 'Executable') | Should -Be ($esc + '[32;1m')
        (Get-ChromaLabStyle 'Formatting' 'TableHeader') | Should -Be ($esc + '[32;1m')
        (Get-ChromaLabStyle 'Formatting' 'FormatAccent') | Should -Be ($esc + '[32;1m')
        (Get-ChromaLabStyle 'Formatting' 'Warning') | Should -Be ($esc + '[33;1m')
        (Get-ChromaLabStyle 'Formatting' 'Verbose') | Should -Be ($esc + '[33;1m')
        (Get-ChromaLabStyle 'Formatting' 'Debug') | Should -Be ($esc + '[33;1m')
        (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be ($esc + '[31;1m')
        (Get-ChromaLabStyle 'Formatting' 'ErrorAccent') | Should -Be ($esc + '[36;1m')
    }

    It 'restores the original PSStyle values after switching themes' {
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            Set-ItResult -Skipped -Because 'PSStyle requires PowerShell 7.2 or newer.'
            return
        }
        $esc = [string][char]27
        $dirBefore = Get-ChromaLabStyle 'FileInfo' 'Directory'
        $errBefore = Get-ChromaLabStyle 'Formatting' 'Error'
        $headerBefore = Get-ChromaLabStyle 'Formatting' 'TableHeader'
        chroma apply ember -Json | Out-Null
        (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be ($esc + '[91m')
        chroma apply cyberpunk -Json | Out-Null
        (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be ($esc + '[91m')
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[1;34m')
        $saved = InModuleScope Chroma {
            $previous = Get-ChromaDictValue (Read-ChromaState) 'psStylePrevious'
            [pscustomobject]@{
                Directory = [string](Get-ChromaDictValue $previous 'FileInfo.Directory')
                Error     = [string](Get-ChromaDictValue $previous 'Formatting.Error')
            }
        }
        $saved.Directory | Should -Be $dirBefore
        $saved.Error | Should -Be $errBefore
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $dirBefore
        (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be $errBefore
        (Get-ChromaLabStyle 'Formatting' 'TableHeader') | Should -Be $headerBefore
        (Get-ChromaLabStyle 'Formatting' 'ErrorAccent') | Should -Be ($esc + '[36;1m')
    }

    It 'includes PSStyle in WhatIf output and writes nothing' {
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            Set-ItResult -Skipped -Because 'PSStyle requires PowerShell 7.2 or newer.'
            return
        }
        $dir = Get-ChromaLabStyle 'FileInfo' 'Directory'
        $raw = @(chroma apply ember -WhatIf -Json) -join "`n"
        $raw | Should -Not -Match ([string][char]27)
        $doc = $raw | ConvertFrom-Json
        $doc.whatIf | Should -BeTrue
        $doc.psStyle.supported | Should -BeTrue
        (Get-ChromaPsStyleSgr $doc 'FileInfo.Directory') | Should -Be '1;34'
        (Get-ChromaPsStyleSgr $doc 'Formatting.TableHeader') | Should -Be '1;39'
        (Get-ChromaPsStyleSgr $doc 'Formatting.Error') | Should -Be '91'
        (@($doc.plan) -join "`n") | Should -Match 'PSStyle FileInfo.Directory -> 1;34'
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $dir
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
        chroma apply ember -Json | Out-Null
        $live = Get-ChromaLabStyle 'FileInfo' 'Directory'
        $undoRaw = @(chroma undo -WhatIf -Json) -join "`n"
        $undoRaw | Should -Not -Match ([string][char]27)
        $undoDoc = $undoRaw | ConvertFrom-Json
        $undoDoc.whatIf | Should -BeTrue
        @($undoDoc.psStyle.restored) | Should -Contain 'FileInfo.Directory'
        (@($undoDoc.plan) -join "`n") | Should -Match 'Restore PSStyle FileInfo.Directory'
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $live
    }

    It 'applies PSStyle again from Import-ChromaSession' {
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            Set-ItResult -Skipped -Because 'PSStyle requires PowerShell 7.2 or newer.'
            return
        }
        $esc = [string][char]27
        chroma apply ember -Json | Out-Null
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Match 'Import-ChromaSession'
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Not -Match 'PSStyle'
        Reset-ChromaPsStyle
        Import-ChromaSession
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[1;34m')
        (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be ($esc + '[91m')
        InModuleScope Chroma {
            $state = Read-ChromaState
            $state['psStylePrevious'] = $null
            $state['psStyleApplied'] = $null
            Write-ChromaState $state
        }
        Reset-ChromaPsStyle
        Import-ChromaSession
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[1;34m')
        $recorded = InModuleScope Chroma {
            $previous = Get-ChromaDictValue (Read-ChromaState) 'psStylePrevious'
            [string](Get-ChromaDictValue $previous 'FileInfo.Directory')
        }
        $recorded | Should -Be ($esc + '[44;1m')
        Reset-ChromaPsStyle
        $style = Get-Variable -Name 'PSStyle' -ValueOnly
        $style.Formatting.Warning = $esc + '[35m'
        Import-ChromaSession
        (Get-ChromaLabStyle 'Formatting' 'Warning') | Should -Be ($esc + '[35m')
        (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[1;34m')
    }

    It 'falls back to bright red when the theme has no Error color' {
        InModuleScope Chroma {
            $esc = [string][char]27
            $empty = New-Object System.Collections.Specialized.OrderedDictionary
            $missing = @(Get-ChromaPsStyleEntries -Document $empty | Where-Object { $_.Id -eq 'Formatting.Error' -or $_.Id -eq 'Formatting.ErrorAccent' })
            @($missing).Count | Should -Be 2
            foreach ($entry in $missing) {
                $entry.Sgr | Should -Be '91'
                $entry.Target | Should -Be ($esc + '[91m')
                $entry.Target | Should -Not -Match '#'
            }
            $colors = New-Object System.Collections.Specialized.OrderedDictionary
            $colors.Add('Error', '#00FF80')
            $ps = New-Object System.Collections.Specialized.OrderedDictionary
            $ps.Add('colors', $colors)
            $prompt = New-Object System.Collections.Specialized.OrderedDictionary
            $prompt.Add('psReadLine', $ps)
            $doc = New-Object System.Collections.Specialized.OrderedDictionary
            $doc.Add('prompt', $prompt)
            $errorEntry = @(Get-ChromaPsStyleEntries -Document $doc | Where-Object { $_.Id -eq 'Formatting.Error' })[0]
            $errorEntry.Sgr | Should -Be '38;2;0;255;128'
            $errorEntry.Target | Should -Be ($esc + '[38;2;0;255;128m')
            $errorEntry.Target | Should -Not -Match '#'
            $colors['Error'] = '#ABC'
            $short = @(Get-ChromaPsStyleEntries -Document $doc | Where-Object { $_.Id -eq 'Formatting.Error' })[0]
            $short.Sgr | Should -Be '38;2;170;187;204'
            $colors['Error'] = 'not-a-color'
            $invalid = @(Get-ChromaPsStyleEntries -Document $doc | Where-Object { $_.Id -eq 'Formatting.Error' })[0]
            $invalid.Sgr | Should -Be '91'
            $ember = Resolve-ChromaThemeRecord -Slug 'ember'
            $emberError = @(Get-ChromaPsStyleEntries -Document $ember.Document | Where-Object { $_.Id -eq 'Formatting.Error' })[0]
            $emberError.Sgr | Should -Be '91'
            $palette = New-Object System.Collections.Specialized.OrderedDictionary
            $palette.Add('foreground', '#00FF80')
            $palette.Add('background', '#010203')
            $doc.Add('colors', $palette)
            $colors['Error'] = '#00ff80'
            $matchedFg = @(Get-ChromaPsStyleEntries -Document $doc | Where-Object { $_.Id -eq 'Formatting.Error' })[0]
            $matchedFg.Sgr | Should -Be '39'
            $colors['Error'] = '#010203'
            $matchedBg = @(Get-ChromaPsStyleEntries -Document $doc | Where-Object { $_.Id -eq 'Formatting.Error' })[0]
            $matchedBg.Sgr | Should -Be '38;2;1;2;3'
        }
        if ($PSVersionTable.PSVersion -ge [version]'7.2') {
            $esc = [string][char]27
            $source = Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json'
            chroma import $source -Json | Out-Null
            $applied = chroma apply colors-only -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaPsStyleSgr $applied 'Formatting.Error') | Should -Be '91'
            (Get-ChromaPsStyleSgr $applied 'Formatting.ErrorAccent') | Should -Be '91'
            (Get-ChromaLabStyle 'Formatting' 'Error') | Should -Be ($esc + '[91m')
            (Get-ChromaLabStyle 'Formatting' 'ErrorAccent') | Should -Be ($esc + '[91m')
            (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be ($esc + '[1;34m')
        }
    }

    It 'does not touch or reference PSStyle on Windows PowerShell 5.1' {
        $files = @(Get-ChildItem -Path (Join-Path $script:Repo 'Chroma') -Recurse -Include '*.ps1', '*.psd1', '*.psm1', '*.ps1xml')
        $blob = (($files | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n")
        $blob | Should -Not -Match '\$PSStyle'
        $directoryBefore = $null
        if ($PSVersionTable.PSVersion -ge [version]'7.2') {
            $directoryBefore = Get-ChromaLabStyle 'FileInfo' 'Directory'
        }
        InModuleScope Chroma {
            Test-ChromaPsStyleVersion -Version ([version]'5.1') | Should -BeFalse
            Test-ChromaPsStyleVersion -Version ([version]'7.0') | Should -BeFalse
            Test-ChromaPsStyleVersion -Version ([version]'7.1') | Should -BeFalse
            Test-ChromaPsStyleVersion -Version ([version]'7.2') | Should -BeTrue
            $ember = Resolve-ChromaThemeRecord -Slug 'ember'
            $plan = Invoke-ChromaPsStyleApply -Document $ember.Document -State $null -Version ([version]'5.1') -Apply
            $plan.Supported | Should -BeFalse
            @($plan.Set | Where-Object { $_ }).Count | Should -Be 0
            @($plan.PlanLines) -join "`n" | Should -Match 'PSStyle formatting colors skipped'
        }
        if ($null -ne $directoryBefore) {
            (Get-ChromaLabStyle 'FileInfo' 'Directory') | Should -Be $directoryBefore
        }
        if ($PSVersionTable.PSVersion -lt [version]'7.2') {
            $raw = @(chroma apply ember -Json) -join "`n"
            $raw | Should -Not -Match '\$PSStyle'
            $doc = $raw | ConvertFrom-Json
            $doc.ok | Should -BeTrue
            $doc.psStyle.supported | Should -BeFalse
            @($doc.psStyle.set | Where-Object { $_ }).Count | Should -Be 0
            $whatIf = @(chroma apply cyberpunk -WhatIf -Json) -join "`n"
            $whatIf | Should -Not -Match ([string][char]27)
            $dry = $whatIf | ConvertFrom-Json
            $dry.psStyle.supported | Should -BeFalse
            (@($dry.plan) -join "`n") | Should -Match 'PSStyle formatting colors skipped'
        }
    }
}

Describe 'window theme' {
    BeforeAll {
        $script:WindowScope = 'The tab row color applies to every Windows Terminal profile. Use -NoWindowTheme to leave it unchanged.'
        $script:WindowVersion = '1.21.3231.0'
    }

    BeforeEach {
        Reset-ChromaLab
    }

    AfterEach {
        Remove-Item Env:CHROMA_WT_VERSION -ErrorAction SilentlyContinue
    }

    It 'parses versions, package folders, and install kind without guessing' {
        $root = Join-Path $script:Lab 'pkg-versions'
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $stable64 = Join-Path $root 'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe'
        $stableArm = Join-Path $root 'Microsoft.WindowsTerminal_1.21.3231.0_arm64__8wekyb3d8bbwe'
        $preview = Join-Path $root 'Microsoft.WindowsTerminalPreview_1.22.2702.0_x64__8wekyb3d8bbwe'
        New-Item -ItemType Directory -Path $stable64, $stableArm, $preview -Force | Out-Null
        $alias = Join-Path $script:Lab 'WindowsApps\wt.exe'
        New-Item -ItemType Directory -Path (Split-Path $alias) -Force | Out-Null
        [System.IO.File]::WriteAllText($alias, 'not-empty')
        $empty = Join-Path $script:Lab 'empty-wt.exe'
        [System.IO.File]::WriteAllBytes($empty, [byte[]]@())
        $env:CHROMA_TEST_PKG = $root
        $env:CHROMA_TEST_ALIAS = $alias
        $env:CHROMA_TEST_EMPTY = $empty
        $parsed = InModuleScope Chroma {
            $short = ConvertTo-ChromaTerminalVersion '1.16'
            $three = ConvertTo-ChromaTerminalVersion '1.16.0'
            $four = ConvertTo-ChromaTerminalVersion '1.15.0.0'
            $previewText = ConvertTo-ChromaTerminalVersion '1.21.3231.0-preview'
            $stable = Get-ChromaPackagedVersionFromRoot -Root $env:CHROMA_TEST_PKG -Kind 'stable'
            $previewKind = Get-ChromaPackagedVersionFromRoot -Root $env:CHROMA_TEST_PKG -Kind 'preview'
            $mixed = ConvertTo-ChromaTerminalVersion 'nope'
            [pscustomobject]@{
                Short          = ($null -eq $short)
                Three          = $(if ($three) { $three.ToString() } else { '' })
                ThreeSupported = (Test-ChromaWindowThemeSupported $three)
                OldSupported   = (Test-ChromaWindowThemeSupported $four)
                Preview        = $(if ($previewText) { $previewText.ToString() } else { '' })
                Stable         = $(if ($stable) { $stable.ToString() } else { '' })
                PreviewPackage = $(if ($previewKind) { $previewKind.ToString() } else { '' })
                Mixed          = ($null -eq $mixed)
                StableKind     = (Get-ChromaTerminalInstallKind 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json')
                PreviewPath    = (Get-ChromaTerminalInstallKind 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json')
                Unpackaged     = (Get-ChromaTerminalInstallKind 'C:\Users\me\AppData\Local\Microsoft\Windows Terminal\settings.json')
                Other          = (Get-ChromaTerminalInstallKind 'C:\temp\settings.json')
                Alias          = (Test-ChromaStoreAliasPath $env:CHROMA_TEST_ALIAS)
                ExeAlias       = $null -eq (Get-ChromaExecutableVersion $env:CHROMA_TEST_ALIAS)
                ExeEmpty       = $null -eq (Get-ChromaExecutableVersion $env:CHROMA_TEST_EMPTY)
                EmberRow       = (Get-ChromaMixedHex -Background '#1A1311' -Foreground '#F1E3D3' -Percent 8)
                EmberDim       = (Get-ChromaMixedHex -Background '#1A1311' -Foreground '#F1E3D3' -Percent 3)
            }
        }
        $parsed.Short | Should -BeTrue
        $parsed.Three | Should -Be '1.16.0.0'
        $parsed.ThreeSupported | Should -BeTrue
        $parsed.OldSupported | Should -BeFalse
        $parsed.Preview | Should -Be '1.21.3231.0'
        $parsed.Stable | Should -Be '1.21.3231.0'
        $parsed.PreviewPackage | Should -Be '1.22.2702.0'
        $parsed.Mixed | Should -BeTrue
        $parsed.StableKind | Should -Be 'stable'
        $parsed.PreviewPath | Should -Be 'preview'
        $parsed.Unpackaged | Should -Be 'unpackaged'
        $parsed.Other | Should -BeNullOrEmpty
        $parsed.Alias | Should -BeTrue
        $parsed.ExeAlias | Should -BeTrue
        $parsed.ExeEmpty | Should -BeTrue
        $parsed.EmberRow | Should -Be '#2B2421'
        $parsed.EmberDim | Should -Be '#201917'

        $other = Join-Path $root 'Microsoft.WindowsTerminal_1.20.0.0_x64__8wekyb3d8bbwe'
        New-Item -ItemType Directory -Path $other -Force | Out-Null
        $disagree = InModuleScope Chroma {
            $none = Get-ChromaPackagedVersionFromRoot -Root $env:CHROMA_TEST_PKG -Kind 'stable'
            $null -eq $none
        }
        $disagree | Should -BeTrue
        Remove-Item -LiteralPath $other -Recurse -Force

        $manifest64 = Join-Path $stable64 'AppxManifest.xml'
        $manifestArm = Join-Path $stableArm 'AppxManifest.xml'
        $badManifest = '<Package><Identity Name="Microsoft.WindowsTerminal" Version="9.9.9.9" /></Package>'
        [System.IO.File]::WriteAllText($manifest64, $badManifest)
        [System.IO.File]::WriteAllText($manifestArm, $badManifest)
        $rejected = InModuleScope Chroma {
            $null -eq (Get-ChromaPackagedVersionFromRoot -Root $env:CHROMA_TEST_PKG -Kind 'stable')
        }
        $rejected | Should -BeTrue
        $goodManifest = '<Package><Identity Name="Microsoft.WindowsTerminal" Version="1.21.3231.0" /></Package>'
        [System.IO.File]::WriteAllText($manifest64, $goodManifest)
        [System.IO.File]::WriteAllText($manifestArm, $goodManifest)
        $agreed = InModuleScope Chroma {
            (Get-ChromaPackagedVersionFromRoot -Root $env:CHROMA_TEST_PKG -Kind 'stable').ToString()
        }
        $agreed | Should -Be '1.21.3231.0'

        # An unreadable manifest does not contradict the folder name.
        $locked = Join-Path $stableArm 'AppxManifest.xml'
        [System.IO.File]::WriteAllText($locked, 'not xml')
        try { [System.IO.File]::SetAttributes($locked, [System.IO.FileAttributes]::Normal) } catch { }
        $unix = ($PSVersionTable.Platform -eq 'Unix')
        try {
            if ($unix) { & chmod 000 $locked }
            $trusted = InModuleScope Chroma {
                (Get-ChromaPackagedVersionFromRoot -Root $env:CHROMA_TEST_PKG -Kind 'stable').ToString()
            }
            $trusted | Should -Be '1.21.3231.0'
        }
        finally {
            if ($unix) { & chmod 644 $locked }
        }
    }

    It 'skips when the version is unknown, too old, or not a version' {
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $unknown = chroma apply ember -Json | ConvertFrom-Json
        $unknown.ok | Should -BeTrue
        $unknown.windowTheme.scope | Should -Be $script:WindowScope
        $unknown.windowTheme.results.written | Should -BeFalse
        $unknown.windowTheme.results.reason | Should -Be 'Skipped the window theme because the Windows Terminal version could not be confirmed. Themes were not written. Windows Terminal 1.16 or newer is required. Pass -NoWindowTheme to skip this check without a warning.'
        $unknown.windowTheme.results.version | Should -BeNullOrEmpty
        $unknown.windowTheme.results.source | Should -BeNullOrEmpty
        (@($unknown.warnings) -join "`n") | Should -Be $unknown.windowTheme.results.reason
        $unknownText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $unknownText | Should -Not -Match '"themes"'
        $unknownText | Should -Not -Match '"theme"'
        $unknownText | Should -Match '"colorScheme": "Chroma - Ember"'

        Reset-ChromaLab
        $env:CHROMA_WT_VERSION = '1.15.0'
        $old = chroma apply ember -Json | ConvertFrom-Json
        $old.windowTheme.results.written | Should -BeFalse
        $old.windowTheme.results.reason | Should -Be 'Skipped the window theme because Windows Terminal 1.15.0.0 is older than 1.16. Themes were not written.'
        $old.windowTheme.results.version | Should -Be '1.15.0.0'
        $old.windowTheme.results.source | Should -Be 'environment'
        (@($old.warnings) -join "`n") | Should -Be $old.windowTheme.results.reason
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match '"theme"'

        Reset-ChromaLab
        $env:CHROMA_WT_VERSION = '1.16'
        $bad = chroma apply ember -Json | ConvertFrom-Json
        $bad.windowTheme.results.written | Should -BeFalse
        $bad.windowTheme.results.reason | Should -Be "Skipped the window theme because CHROMA_WT_VERSION '1.16' is not a Major.Minor.Build[.Revision] version. The version was not guessed, and themes were not written."
        (@($bad.warnings) -join "`n") | Should -Be $bad.windowTheme.results.reason
        $badText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $badText | Should -Not -Match '"theme"'
        $badText | Should -Match '"colorScheme": "Chroma - Ember"'
        $badText | Should -Not -Be $before
    }

    It 'writes the derived window theme and keeps -Json to one document' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $items = @(chroma apply ember -Json)
        $items.Count | Should -Be 1
        $doc = $items[0] | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        $doc.windowTheme.scope | Should -Be $script:WindowScope
        $doc.windowTheme.results.written | Should -BeTrue
        $doc.windowTheme.results.name | Should -Be 'Chroma - Ember'
        $doc.windowTheme.results.settings | Should -Be $env:CHROMA_SETTINGS_PATH
        $doc.windowTheme.results.version | Should -Be '1.21.3231.0'
        $doc.windowTheme.results.source | Should -Be 'environment'
        @($doc.warnings | Where-Object { $_ }).Count | Should -Be 0
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Match '// user comment'
        $text | Should -Match '"theme": "Chroma - Ember"'
        $text | Should -Match '"name": "Chroma - Ember"'
        $text | Should -Match '"background": "terminalBackground"'
        $text | Should -Match '"background": "#2B2421"'
        $tabColor = [regex]::Match($text, '(?s)"tab": \{\s*"background": "terminalBackground",\s*"unfocusedBackground": "([^"]+)"').Groups[1].Value
        $tabColor | Should -Be '#2B2421'
        $rowColors = [regex]::Match($text, '(?s)"tabRow": \{\s*"background": "([^"]+)",\s*"unfocusedBackground": "([^"]+)"')
        $rowColors.Groups[1].Value | Should -Be '#2B2421'
        $rowColors.Groups[2].Value | Should -Be '#201917'
        $text | Should -Match '"applicationTheme": "dark"'
        $text | Should -Match '"useMica": false'
        $cmd = [regex]::Match($text, '(?s)"name": "Command Prompt".{0,120}')
        $cmd.Value | Should -Not -Match 'colorScheme'
        $text | Should -Match '"opacity": 100'

        $lines = @(chroma apply linen)
        $flat = ((@($lines) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        $flat | Should -Match ([regex]::Escape($script:WindowScope))
        $linen = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $linen | Should -Match '"applicationTheme": "light"'
        $linen | Should -Match '"theme": "Chroma - Linen"'
        $linen | Should -Not -Match 'Chroma - Ember'
    }

    It 'overrides a built-in theme and restores it on undo' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $text = $script:SettingsTemplate.Replace("    ]`n}", "    ],`n    `"theme`": `"dark`"`n}")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $original = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        chroma apply ember -Json | Out-Null
        $applied = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $applied | Should -Match '"theme": "Chroma - Ember"'
        $applied | Should -Not -Match '"theme": "dark"'
        chroma undo -Json | Out-Null
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'removes a theme key that was missing and restores the original bytes' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $original = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $original | Should -Not -Match '"theme"'
        chroma apply ember -Json | Out-Null
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match '"themes"'
        chroma undo -Json | Out-Null
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'leaves a user theme and a colliding themes entry unchanged' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $user = $script:SettingsTemplate.Replace("    ]`n}", "    ],`n    `"theme`": `"My Night`"`n}")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $user, $script:Utf8)
        $doc = chroma apply ember -Json | ConvertFrom-Json
        $doc.ok | Should -BeTrue
        $doc.windowTheme.results.written | Should -BeFalse
        $doc.windowTheme.results.reason | Should -Be "Skipped the window theme because settings.json theme is 'My Night', which is not a built-in Windows Terminal theme or a Chroma theme."
        (@($doc.warnings) -join "`n") | Should -Be $doc.windowTheme.results.reason
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Match '"theme": "My Night"'
        $text | Should -Not -Match '"themes"'
        $text | Should -Match '"colorScheme": "Chroma - Ember"'

        Reset-ChromaLab
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $pair = $script:SettingsTemplate.Replace("    ]`n}", "    ],`n    `"theme`": { `"light`": `"light`", `"dark`": `"dark`" }`n}")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $pair, $script:Utf8)
        $pairDoc = chroma apply ember -Json | ConvertFrom-Json
        $pairDoc.windowTheme.results.written | Should -BeFalse
        $pairDoc.windowTheme.results.reason | Should -Be 'Skipped the window theme because settings.json theme is not a theme name. A custom theme value was left unchanged.'
        $pairText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $pairText | Should -Match '"light": "light"'
        $pairText | Should -Match '"dark": "dark"'
        $pairText | Should -Not -Match 'terminalBackground'

        Reset-ChromaLab
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $owned = @'
{
    // user comment
    "profiles": {
        "defaults": {},
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe"
            }
        ]
    },
    "schemes": [],
    "theme": "dark",
    "themes": [
        { "name": "Chroma - Ember", "tab": { "background": "#111111" } }
    ]
}
'@
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $owned, $script:Utf8)
        $collision = chroma apply ember -Json | ConvertFrom-Json
        $collision.ok | Should -BeTrue
        $collision.windowTheme.results.reason | Should -Be "Skipped the window theme because 'Chroma - Ember' already exists in themes and was not created by Chroma."
        $after = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $after | Should -Match '"theme": "dark"'
        $after | Should -Match '"background": "#111111"'
        $after | Should -Not -Match 'terminalBackground'
        $after | Should -Match '"colorScheme": "Chroma - Ember"'
    }

    It 'restores the original file after a theme switch and drops the orphaned window theme' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $original = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        chroma apply ember -Json | Out-Null
        chroma apply tidepool -Json | Out-Null
        $switched = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $switched | Should -Match '"theme": "Chroma - Tidepool"'
        $switched | Should -Match '"name": "Chroma - Tidepool"'
        $switched | Should -Not -Match 'Chroma - Ember'
        chroma undo -Json | Out-Null
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'round-trips a file that had no schemes property' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $bare = @'
{
    // keep me
    "profiles": {
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell"
            }
        ]
    }
}
'@
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $bare, $script:Utf8)
        chroma apply moss -Json | Out-Null
        $applied = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $applied | Should -Match '"schemes"'
        $applied | Should -Match '"themes"'
        $applied | Should -Match '"theme": "Chroma - Moss"'
        $applied | Should -Match '// keep me'
        chroma undo -Json | Out-Null
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $bare
    }

    It 'restores trailing commas and a trailing comment on undo' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $original = @'
{
    "profiles": {
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe",
            },
        ]
    },
    "schemes": [
        {
            "name": "Campbell",
            "background": "#0C0C0C",
            "foreground": "#CCCCCC",
        },
    ],
    // trailing note
}
'@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        chroma apply ember -Json | Out-Null
        $themed = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $themed | Should -Match 'Chroma - Ember'
        $themed | Should -Match '// trailing note'
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original

        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) { Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force }
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $plain = chroma undo -Json | ConvertFrom-Json
        $plain.ok | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'supports -WhatIf, -NoWindowTheme, and -CurrentOnly' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $before = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $dry = chroma apply ember -WhatIf -Json | ConvertFrom-Json
        $dry.whatIf | Should -BeTrue
        $dry.windowTheme.scope | Should -Be $script:WindowScope
        $dry.windowTheme.results.written | Should -BeTrue
        $dry.windowTheme.results.name | Should -Be 'Chroma - Ember'
        $dry.windowTheme.results.version | Should -Be '1.21.3231.0'
        $dry.windowTheme.results.source | Should -Be 'environment'
        ((@($dry.plan) -join "`n")) | Should -Match ([regex]::Escape($script:WindowScope))
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $before
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse

        $optOut = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
        $optOut.ok | Should -BeTrue
        $optOut.windowTheme.scope | Should -Be $script:WindowScope
        $optOut.windowTheme.results.written | Should -BeFalse
        $optOut.windowTheme.results.reason | Should -Be 'Skipped the window theme because -NoWindowTheme was specified.'
        @($optOut.warnings | Where-Object { $_ -match 'NoWindowTheme' }).Count | Should -Be 0
        $optText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $optText | Should -Not -Match '"themes"'
        $optText | Should -Not -Match '"theme"'
        $optText | Should -Match '"colorScheme": "Chroma - Ember"'

        Reset-ChromaLab
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $current = chroma apply moss -CurrentOnly -Json | ConvertFrom-Json
        $current.ok | Should -BeTrue
        $current.windowTheme.results.written | Should -BeTrue
        $currentText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $currentText | Should -Match '"theme": "Chroma - Moss"'
        $desktop = $currentText.Substring($currentText.IndexOf('61c54bbd'), 220)
        $desktop | Should -Not -Match 'colorScheme'
        (Read-ChromaLabText $env:CHROMA_PROFILE_DESKTOP) | Should -Be "# user desktop`n"
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Match '# chroma:active'
    }

    It 'refuses a themes value that is not an array' {
        $env:CHROMA_WT_VERSION = $script:WindowVersion
        $text = $script:SettingsTemplate.Replace("    ]`n}", "    ],`n    `"themes`": { `"name`": `"nope`" }`n}")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $before = (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash
        $doc = chroma apply ember -Json | ConvertFrom-Json
        $doc.code | Should -Be 3
        $doc.error | Should -Match 'themes must be an array'
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before
    }

    It 'restores seeded opacity and useAcrylic after harbor-night' {
        $seeded = $script:SettingsTemplate.Replace(
            '"commandline": "powershell.exe",',
            '"commandline": "powershell.exe",' + "`n                `"opacity`": 75,`n                `"useAcrylic`": false,"
        ).Replace(
            '"source": "Windows.Terminal.PowershellCore"',
            '"source": "Windows.Terminal.PowershellCore",' + "`n                `"opacity`": 75,`n                `"useAcrylic`": false"
        )
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $seeded, $script:Utf8)
        $original = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        ([regex]::Matches($original, '"opacity": 75')).Count | Should -Be 2
        chroma apply harbor-night -Json | Out-Null
        $applied = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        ([regex]::Matches($applied, '"opacity": 90')).Count | Should -Be 2
        ([regex]::Matches($applied, '"useAcrylic": true')).Count | Should -Be 2
        $applied | Should -Not -Match '"opacity": 75'
        $applied | Should -Not -Match '"themes"'
        $cmd = [regex]::Match($applied, '(?s)"name": "Command Prompt".{0,80}')
        $cmd.Value | Should -Not -Match 'opacity'
        chroma undo -Json | Out-Null
        $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $restored | Should -Be $original
        ([regex]::Matches($restored, '"opacity": 75')).Count | Should -Be 2
        ([regex]::Matches($restored, '"useAcrylic": false')).Count | Should -Be 2
        $restored | Should -Not -Match '"opacity": 90'
        $restored | Should -Not -Match '"useAcrylic": true'
    }

    It 'reads each package from the registry without mixing stable and preview' {
        InModuleScope Chroma {
            $names = @(
                'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.21.3231.0_arm64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminalPreview_1.23.10732.0_x64__8wekyb3d8bbwe'
            )
            (Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames $names).ToString() | Should -Be '1.21.3231.0'
            (Get-ChromaRegistryTerminalVersion -Kind 'preview' -PackageNames $names).ToString() | Should -Be '1.23.10732.0'
            Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames @('Microsoft.WindowsTerminalPreview_1.23.10732.0_x64__8wekyb3d8bbwe') | Should -BeNullOrEmpty
            (Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames @(
                'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.22.0.0_x64__8wekyb3d8bbwe'
            )).ToString() | Should -Be '1.22.0.0'

            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return $names }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }
            $stable = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
            $preview = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'
            $stable.Status | Should -Be 'supported'
            $stable.Source | Should -Be 'registry'
            $stable.Version.ToString() | Should -Be '1.21.3231.0'
            $preview.Status | Should -Be 'supported'
            $preview.Source | Should -Be 'registry'
            $preview.Version.ToString() | Should -Be '1.23.10732.0'
            Assert-MockCalled Get-ChromaRunningTerminalVersion -Times 0
            Assert-MockCalled Get-ChromaAppxPackageVersion -Times 0
        }
    }

    It 'uses the highest registry version when every listed version is 1.16 or newer' {
        InModuleScope Chroma {
            (Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames @(
                'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.23.10732.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.22.0.0_arm64__8wekyb3d8bbwe'
            )).ToString() | Should -Be '1.23.10732.0'
            Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames @(
                'Microsoft.WindowsTerminal_1.15.0.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe'
            ) | Should -BeNullOrEmpty
            Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames @(
                'Microsoft.WindowsTerminal_1.14.0.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.15.3465.0_x64__8wekyb3d8bbwe'
            ) | Should -BeNullOrEmpty
            (Get-ChromaRegistryTerminalVersion -Kind 'stable' -PackageNames @(
                'Microsoft.WindowsTerminal_1.15.3465.0_x64__8wekyb3d8bbwe'
            )).ToString() | Should -Be '1.15.3465.0'

            $duringUpdate = @(
                'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.23.10732.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminal_1.22.0.0_x64__8wekyb3d8bbwe'
            )
            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return $duringUpdate }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }
            $stable = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
            $stable.Status | Should -Be 'supported'
            $stable.Source | Should -Be 'registry'
            $stable.Version.ToString() | Should -Be '1.23.10732.0'
            Assert-MockCalled Get-ChromaRunningTerminalVersion -Times 0
        }
    }

    It 'uses the running process only when it belongs to the settings install' {
        InModuleScope Chroma {
            $stablePath = 'C:\Program Files\WindowsApps\Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe\WindowsTerminal.exe'
            $previewPath = 'C:\Program Files\WindowsApps\Microsoft.WindowsTerminalPreview_1.22.2702.0_x64__8wekyb3d8bbwe\WindowsTerminal.exe'
            $denied = New-Object PSObject
            $denied | Add-Member -MemberType ScriptProperty -Name Path -Value { throw 'Access is denied' }
            (Get-ChromaProcessExecutablePath $denied) | Should -BeNullOrEmpty
            (Test-ChromaPackageExecutablePath -Path $stablePath -Kind 'stable') | Should -BeTrue
            (Test-ChromaPackageExecutablePath -Path $previewPath -Kind 'stable') | Should -BeFalse
            (Test-ChromaPackageExecutablePath -Path $previewPath -Kind 'preview') | Should -BeTrue
            (Test-ChromaPackageExecutablePath -Path $stablePath -Kind 'preview') | Should -BeFalse
            Mock Get-ChromaFileVersion {
                param($Path)
                if ($Path -match 'Preview') { return [version]'1.22.2702.0' }
                return [version]'1.21.3231.0'
            }
            $procs = @(
                [pscustomobject]@{ Path = $stablePath },
                [pscustomobject]@{ Path = $previewPath },
                $denied
            )
            (Get-ChromaRunningTerminalVersion -Kind 'stable' -Processes $procs).ToString() | Should -Be '1.21.3231.0'
            (Get-ChromaRunningTerminalVersion -Kind 'preview' -Processes $procs).ToString() | Should -Be '1.22.2702.0'

            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return @() }
            Mock Get-ChromaWindowsTerminalProcesses { return @([pscustomobject]@{ Path = $previewPath }) }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }
            $fromProcess = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'
            $fromProcess.Source | Should -Be 'process'
            $fromProcess.Version.ToString() | Should -Be '1.22.2702.0'
            $other = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
            $other.Status | Should -Be 'unknown'
            Assert-MockCalled Get-ChromaAppxPackageVersion -Times 1
        }
    }

    It 'falls back to Get-AppxPackage and keeps the unpackaged executable source' {
        InModuleScope Chroma {
            (Get-ChromaAppxProbeMode -Edition 'Core' -Version ([version]'7.4.12')) | Should -Be 'process'
            (Get-ChromaAppxProbeMode -Edition 'Desktop' -Version ([version]'5.1.20348.0')) | Should -Be 'inproc'
            $script:ChromaAppxTimeoutMs | Should -Be 8000

            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return @() }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return [version]'1.21.3231.0' }
            $appx = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
            $appx.Source | Should -Be 'appx'
            $appx.Version.ToString() | Should -Be '1.21.3231.0'
            Assert-MockCalled Get-ChromaAppxPackageVersion -Times 1 -ParameterFilter { $PackageName -eq 'Microsoft.WindowsTerminal' }

            Mock Get-ChromaPackagedVersionFromRoot { return [version]'1.20.0.0' }
            $folder = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'
            $folder.Source | Should -Be 'packageFolder'
            $folder.Version.ToString() | Should -Be '1.20.0.0'

            Mock Get-ChromaUnpackagedTerminalVersion { return [version]'1.21.3231.0' }
            $loose = Get-ChromaWindowsTerminalVersion -SettingsPath 'C:\Users\me\AppData\Local\Microsoft\Windows Terminal\settings.json'
            $loose.Source | Should -Be 'unpackaged'
            $loose.Version.ToString() | Should -Be '1.21.3231.0'
        }
    }

    It 'caches only a confirmed 1.16 or newer version for that install' {
        $stableDir = Join-Path $script:Lab 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
        New-Item -ItemType Directory -Force -Path $stableDir | Out-Null
        $stableSettings = Join-Path $stableDir 'settings.json'
        [System.IO.File]::WriteAllText($stableSettings, $script:SettingsTemplate, $script:Utf8)
        $env:CHROMA_SETTINGS_PATH = $stableSettings
        InModuleScope Chroma {
            $script:ChromaTestPackageNames = @()
            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return @($script:ChromaTestPackageNames) }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }

            $unknown = chroma apply ember -Json | ConvertFrom-Json
            $unknown.windowTheme.results.written | Should -BeFalse
            $unknown.windowTheme.results.reason | Should -Match '-NoWindowTheme'
            $raw = Get-ChromaDictValue (Read-ChromaState) 'terminalVersions'
            $cached = @()
            if ($raw) { $cached = Get-ChromaCacheEntries $raw }
            @($cached).Count | Should -Be 0
            ([System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)) | Should -Not -Match 'terminalBackground'

            $script:ChromaTestPackageNames = @('Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe')
            $found = chroma apply ember -Json | ConvertFrom-Json
            $found.windowTheme.results.written | Should -BeTrue
            $found.windowTheme.results.version | Should -Be '1.21.3231.0'
            $found.windowTheme.results.source | Should -Be 'registry'
            ([System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)) | Should -Match 'terminalBackground'
            $saved = Get-ChromaCacheEntries (Get-ChromaDictValue (Read-ChromaState) 'terminalVersions')
            @($saved).Count | Should -Be 1
            (Get-ChromaDictValue $saved[0] 'version') | Should -Be '1.21.3231.0'
            (Get-ChromaDictValue $saved[0] 'kind') | Should -Be 'stable'
            (Get-ChromaDictValue $saved[0] 'source') | Should -Be 'registry'
            (Get-ChromaDictValue $saved[0] 'settingsPath') | Should -Be $env:CHROMA_SETTINGS_PATH
        }
    }

    It 'does not cache 1.15 and writes the theme after the install is 1.21' {
        $stableDir = Join-Path $script:Lab 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
        New-Item -ItemType Directory -Force -Path $stableDir | Out-Null
        $env:CHROMA_SETTINGS_PATH = Join-Path $stableDir 'settings.json'
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:SettingsTemplate, $script:Utf8)
        InModuleScope Chroma {
            $script:ChromaTestPackageNames = @('Microsoft.WindowsTerminal_1.15.0.0_x64__8wekyb3d8bbwe')
            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return @($script:ChromaTestPackageNames) }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }

            $old = chroma apply ember -Json | ConvertFrom-Json
            $old.windowTheme.results.written | Should -BeFalse
            $old.windowTheme.results.version | Should -Be '1.15.0.0'
            $old.windowTheme.results.source | Should -Be 'registry'
            $raw = Get-ChromaDictValue (Read-ChromaState) 'terminalVersions'
            $cached = @()
            if ($raw) { $cached = Get-ChromaCacheEntries $raw }
            @($cached).Count | Should -Be 0
            ([System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)) | Should -Not -Match 'terminalBackground'

            $script:ChromaTestPackageNames = @('Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe')
            $upgraded = chroma apply ember -Json | ConvertFrom-Json
            $upgraded.windowTheme.results.written | Should -BeTrue
            $upgraded.windowTheme.results.version | Should -Be '1.21.3231.0'
            ([System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)) | Should -Match 'terminalBackground'
            $saved = Get-ChromaCacheEntries (Get-ChromaDictValue (Read-ChromaState) 'terminalVersions')
            (Get-ChromaDictValue $saved[0] 'version') | Should -Be '1.21.3231.0'
        }
    }

    It 'replaces a stale cache when detection returns a different version and reuses a fresh one' {
        $stableDir = Join-Path $script:Lab 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
        New-Item -ItemType Directory -Force -Path $stableDir | Out-Null
        $env:CHROMA_SETTINGS_PATH = Join-Path $stableDir 'settings.json'
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:SettingsTemplate, $script:Utf8)
        InModuleScope Chroma {
            $script:ChromaTestPackageNames = @('Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe')
            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return @($script:ChromaTestPackageNames) }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }

            $stale = New-ChromaTerminalVersionCacheEntry -SettingsPath $env:CHROMA_SETTINGS_PATH -Kind 'stable' -Version ([version]'1.18.0.0') -Source 'registry' -DetectedAt (Get-ChromaUtcNow).AddDays(-8)
            $state = New-Object System.Collections.Specialized.OrderedDictionary
            $state.Add('version', 1)
            $state.Add('terminalVersions', @($stale))
            Write-ChromaState $state
            $updated = chroma apply ember -Json | ConvertFrom-Json
            $updated.windowTheme.results.written | Should -BeTrue
            $updated.windowTheme.results.version | Should -Be '1.21.3231.0'
            $saved = Get-ChromaCacheEntries (Get-ChromaDictValue (Read-ChromaState) 'terminalVersions')
            (Get-ChromaDictValue $saved[0] 'version') | Should -Be '1.21.3231.0'

            $fresh = New-ChromaTerminalVersionCacheEntry -SettingsPath $env:CHROMA_SETTINGS_PATH -Kind 'stable' -Version ([version]'1.21.3231.0') -Source 'registry' -DetectedAt (Get-ChromaUtcNow)
            $kept = Read-ChromaState
            $kept['terminalVersions'] = (Get-ChromaCacheEntries $fresh)
            Write-ChromaState $kept
            $script:ChromaTestPackageNames = @('Microsoft.WindowsTerminal_1.22.2702.0_x64__8wekyb3d8bbwe')
            $reused = chroma apply ember -Json | ConvertFrom-Json
            $reused.windowTheme.results.version | Should -Be '1.21.3231.0'
            $reused.windowTheme.results.source | Should -Be 'registry'
            Assert-MockCalled Get-ChromaAppxRepositoryPackageNames -Times 1
        }
    }

    It 'stores stable and preview versions separately and does not cache the environment override' {
        $stableDir = Join-Path $script:Lab 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
        $previewDir = Join-Path $script:Lab 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState'
        New-Item -ItemType Directory -Force -Path $stableDir | Out-Null
        New-Item -ItemType Directory -Force -Path $previewDir | Out-Null
        $stableSettings = Join-Path $stableDir 'settings.json'
        $previewSettings = Join-Path $previewDir 'settings.json'
        [System.IO.File]::WriteAllText($stableSettings, $script:SettingsTemplate, $script:Utf8)
        [System.IO.File]::WriteAllText($previewSettings, $script:SettingsTemplate, $script:Utf8)
        $env:CHROMA_SETTINGS_PATH = $stableSettings
        $env:CHROMA_LAB_STABLE = $stableSettings
        $env:CHROMA_LAB_PREVIEW = $previewSettings
        $env:CHROMA_WT_VERSION = '1.19.0.0'
        chroma apply ember -Json | Out-Null
        InModuleScope Chroma {
            $raw = Get-ChromaDictValue (Read-ChromaState) 'terminalVersions'
            $cached = @()
            if ($raw) { $cached = Get-ChromaCacheEntries $raw }
            @($cached).Count | Should -Be 0
        }
        Remove-Item Env:CHROMA_WT_VERSION
        InModuleScope Chroma {
            $script:ChromaTestPackageNames = @(
                'Microsoft.WindowsTerminal_1.21.3231.0_x64__8wekyb3d8bbwe',
                'Microsoft.WindowsTerminalPreview_1.23.10732.0_x64__8wekyb3d8bbwe'
            )
            Mock Test-ChromaWindows { return $true }
            Mock Get-ChromaAppxRepositoryPackageNames { return @($script:ChromaTestPackageNames) }
            Mock Get-ChromaRunningTerminalVersion { return $null }
            Mock Get-ChromaPackagedVersionFromRoot { return $null }
            Mock Get-ChromaAppxPackageVersion { return $null }
            $stable = chroma apply ember -Json | ConvertFrom-Json
            $stable.windowTheme.results.version | Should -Be '1.21.3231.0'
            $stable.windowTheme.results.source | Should -Be 'registry'
            $env:CHROMA_SETTINGS_PATH = $env:CHROMA_LAB_PREVIEW
            $preview = chroma apply ember -Json | ConvertFrom-Json
            $preview.windowTheme.results.version | Should -Be '1.23.10732.0'
            $preview.windowTheme.results.source | Should -Be 'registry'
            $saved = Get-ChromaCacheEntries (Get-ChromaDictValue (Read-ChromaState) 'terminalVersions')
            @($saved).Count | Should -Be 2
            $stableEntry = @($saved | Where-Object { (Get-ChromaDictValue $_ 'kind') -eq 'stable' })
            $previewEntry = @($saved | Where-Object { (Get-ChromaDictValue $_ 'kind') -eq 'preview' })
            (Get-ChromaDictValue $stableEntry[0] 'version') | Should -Be '1.21.3231.0'
            (Get-ChromaDictValue $stableEntry[0] 'settingsPath') | Should -Be $env:CHROMA_LAB_STABLE
            (Get-ChromaDictValue $previewEntry[0] 'version') | Should -Be '1.23.10732.0'
            (Get-ChromaDictValue $previewEntry[0] 'settingsPath') | Should -Be $env:CHROMA_LAB_PREVIEW
        }
        Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
        Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        (Read-ChromaLabText $stableSettings) | Should -Match 'terminalBackground'
        (Read-ChromaLabText $previewSettings) | Should -Match 'terminalBackground'
    }
}

Describe 'user module install' {
    BeforeAll {
        $script:InstallDocs = Join-Path $script:Lab 'documents'
        if (Test-Path -LiteralPath $script:InstallDocs) {
            Remove-Item -LiteralPath $script:InstallDocs -Recurse -Force
        }
        New-Item -ItemType Directory -Path $script:InstallDocs | Out-Null
        $script:SavedModulePath = $env:PSModulePath
        $script:DesktopModules = Join-Path $script:InstallDocs (Join-Path 'WindowsPowerShell' 'Modules')
        $script:CoreModules = Join-Path $script:InstallDocs (Join-Path 'PowerShell' 'Modules')
        $script:InstallShell = (Get-Process -Id $PID).Path
        $script:InstallScript = Join-Path $script:Repo 'install.ps1'
    }

    AfterAll {
        if ($null -ne $script:SavedModulePath) { $env:PSModulePath = $script:SavedModulePath }
        if ($script:LabDocuments) { $env:CHROMA_DOCUMENTS = $script:LabDocuments }
        Remove-Item Env:CHROMA_INSTALL_FAULT -ErrorAction SilentlyContinue
        if ($script:InstallDocs -and (Test-Path -LiteralPath $script:InstallDocs)) {
            Remove-Item -LiteralPath $script:InstallDocs -Recurse -Force
        }
    }

    BeforeEach {
        Reset-ChromaLab
        $env:PSModulePath = $script:SavedModulePath
        $env:CHROMA_DOCUMENTS = $script:InstallDocs
        InModuleScope Chroma { $script:ChromaInstallFault = '' }
        Remove-Item Env:CHROMA_INSTALL_FAULT -ErrorAction SilentlyContinue
        foreach ($modules in @($script:DesktopModules, $script:CoreModules)) {
            $installed = Join-Path $modules 'Chroma'
            if (Test-Path -LiteralPath $installed) {
                Remove-Item -LiteralPath $installed -Recurse -Force
            }
        }
    }

    function script:Get-ChromaInstalledManifest {
        param([string]$ModulesRoot)
        $root = Join-Path $ModulesRoot 'Chroma'
        if (-not (Test-Path -LiteralPath $root)) { return $null }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $parsed = [version]'0.0'
            if (-not [version]::TryParse($dir.Name, [ref]$parsed)) { continue }
            $manifest = Join-Path $dir.FullName 'Chroma.psd1'
            if (Test-Path -LiteralPath $manifest) { return $manifest }
        }
        return $null
    }

    function script:Assert-ChromaUninstallHasNoFinishLine {
        param([string]$Text)
        $Text | Should -Not -Match 'Run \.\\install\.ps1 -Uninstall from the Chroma folder to finish\.'
        $Text | Should -Not -Match 'Close every PowerShell window, then run \.\\install\.ps1 -Uninstall again to finish\.'
    }

    function script:Get-ChromaUninstallSnapshot {
        $files = New-Object System.Collections.Generic.List[string]
        foreach ($path in @($env:CHROMA_SETTINGS_PATH, $env:CHROMA_STATE_PATH, $env:CHROMA_PROFILE_DESKTOP, $env:CHROMA_PROFILE_CORE)) {
            if ($path) { $files.Add($path) }
        }
        foreach ($modules in @($script:DesktopModules, $script:CoreModules)) {
            $root = Join-Path $modules 'Chroma'
            if (-not (Test-Path -LiteralPath $root)) { continue }
            foreach ($file in @(Get-ChildItem -LiteralPath $root -Recurse -Force -File -ErrorAction SilentlyContinue)) {
                $files.Add($file.FullName)
            }
        }
        if ($env:CHROMA_HOME -and (Test-Path -LiteralPath $env:CHROMA_HOME)) {
            foreach ($file in @(Get-ChildItem -LiteralPath $env:CHROMA_HOME -Recurse -Force -File -ErrorAction SilentlyContinue)) {
                $files.Add($file.FullName)
            }
        }
        $snap = @{}
        foreach ($path in @($files)) {
            if (-not $path) { continue }
            if (Test-Path -LiteralPath $path) {
                $snap[$path] = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($path))
            }
            else {
                $snap[$path] = '<missing>'
            }
        }
        return $snap
    }

    function script:Assert-ChromaSnapshotUnchanged {
        param($Before, $After)
        $beforeKeys = @($Before.Keys | Sort-Object)
        $afterKeys = @($After.Keys | Sort-Object)
        ($afterKeys -join "`n") | Should -Be ($beforeKeys -join "`n")
        foreach ($key in $beforeKeys) {
            $After[$key] | Should -Be $Before[$key]
        }
    }

    function script:Lock-ChromaLabDirectory {
        param([string]$Path)
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $Path /deny "${account}:(WD,AD,DC)" | Out-Null
        }
        else {
            & chmod a-w $Path
        }
    }

    function script:Unlock-ChromaLabDirectory {
        param([string]$Path)
        if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $Path /remove:d $account | Out-Null
            & icacls.exe $Path /grant "${account}:(OI)(CI)M" | Out-Null
        }
        else {
            & chmod u+w $Path
        }
    }

    It 'does not change the module folders when install is -WhatIf' {
        $before = @(Get-ChildItem -LiteralPath $script:InstallDocs -Recurse -Force -ErrorAction SilentlyContinue)
        $planned = chroma install -WhatIf -Json | ConvertFrom-Json
        $planned.ok | Should -BeTrue
        $planned.whatIf | Should -BeTrue
        @($planned.installed).Count | Should -Be 0
        $after = @(Get-ChildItem -LiteralPath $script:InstallDocs -Recurse -Force -ErrorAction SilentlyContinue)
        @($after).Count | Should -Be @($before).Count
        & $script:InstallShell -NoProfile -File $script:InstallScript -WhatIf
        $LASTEXITCODE | Should -Be 0
        $afterScript = @(Get-ChildItem -LiteralPath $script:InstallDocs -Recurse -Force -ErrorAction SilentlyContinue)
        @($afterScript).Count | Should -Be @($before).Count
    }

    It 'installs for both editions, survives undo, and lists themes in a fresh session' {
        $installed = chroma install -Json | ConvertFrom-Json
        $installed.ok | Should -BeTrue
        $installed.whatIf | Should -BeFalse
        $installed.next | Should -Be 'Open a new tab, then run chroma list to pick a theme.'
        $installed.version | Should -Be '1.0.0'
        (@($installed.messages) -join "`n") | Should -Match 'Installed for Windows PowerShell 5\.1 and PowerShell 7\.'
        @($installed.installed).Count | Should -Be 2
        @($installed.skipped).Count | Should -Be 0
        ([regex]::Matches((@($installed.messages) -join "`n"), 'already has version')).Count | Should -Be 0
        $desktop = Get-ChromaInstalledManifest $script:DesktopModules
        $core = Get-ChromaInstalledManifest $script:CoreModules
        $desktop | Should -Not -BeNullOrEmpty
        $core | Should -Not -BeNullOrEmpty
        (Split-Path -Leaf (Split-Path -Parent $desktop)) | Should -Be '1.0.0'
        (Split-Path -Leaf (Split-Path -Parent $core)) | Should -Be '1.0.0'
        Test-Path -LiteralPath (Join-Path (Split-Path -Parent $core) (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))) | Should -BeTrue

        $repoManifest = (Resolve-Path (Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1'))).Path
        $isolated = Join-Path $script:Lab 'isolated-modules'
        if (-not (Test-Path -LiteralPath $isolated)) { New-Item -ItemType Directory -Path $isolated | Out-Null }
        $env:PSModulePath = $isolated
        $applied = chroma apply ember -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $applied.tip | Should -Match 'install\.ps1'
        $applied.tip | Should -Match 'chroma install'
        $profile = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $profile | Should -Match 'Import-Module -Name'

        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        ($undo.warnings -join "`n") | Should -Match 'new tabs'
        ($undo.warnings -join "`n") | Should -Match 'chroma install'
        ($undo.warnings -join "`n") | Should -Match ([regex]::Escape($repoManifest))
        $undo.PSObject.Properties.Name | Should -Not -Contain 'notice'

        $editionFolder = 'PowerShell'
        if ($PSVersionTable.PSVersion.Major -lt 6) { $editionFolder = 'WindowsPowerShell' }
        $modules = Join-Path $script:InstallDocs (Join-Path $editionFolder 'Modules')
        $env:PSModulePath = $modules + [System.IO.Path]::PathSeparator + $script:SavedModulePath
        $appliedAgain = chroma apply ember -Json | ConvertFrom-Json
        $appliedAgain.ok | Should -BeTrue
        $appliedAgain.PSObject.Properties.Name | Should -Not -Contain 'tip'
        $named = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $named | Should -Match 'Import-Module Chroma '
        $named | Should -Not -Match 'Chroma\.psd1'

        $undoInstalled = chroma undo -Json | ConvertFrom-Json
        ($undoInstalled.warnings -join "`n") | Should -Not -Match 'new tabs'
        $undoInstalled.notice | Should -Match 'still available'
        chroma apply ember -Json | Out-Null
        $textUndo = (@(chroma undo) | ForEach-Object { [string]$_ }) -join ' '
        ($textUndo -replace '\s+', ' ') | Should -Match 'The theme is removed and chroma is still available in new tabs.'

        $freshHome = Join-Path $script:Lab 'fresh-home'
        $command = "`$env:PSModulePath = '" + $modules.Replace("'", "''") + "'; `$env:CHROMA_HOME = '" + $freshHome.Replace("'", "''") + "'; Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue; Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue; Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue; chroma list; exit `$LASTEXITCODE"
        $listed = @(& $script:InstallShell -NoProfile -Command $command)
        $LASTEXITCODE | Should -Be 0
        ($listed -join "`n") | Should -Match 'ember'
    }

    It 'updates an existing install in place' {
        chroma install -Json | Out-Null
        $manifest = Get-ChromaInstalledManifest $script:CoreModules
        $before = (Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash
        $removed = Join-Path (Split-Path -Parent $manifest) 'Chroma.psm1'
        Remove-Item -LiteralPath $removed -Force
        Test-Path -LiteralPath $removed | Should -BeFalse
        $again = chroma install -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        Test-Path -LiteralPath $removed | Should -BeTrue
        (Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash | Should -Be $before
        $env:CHROMA_DOCUMENTS = $script:InstallDocs
        & $script:InstallShell -NoProfile -File $script:InstallScript
        $LASTEXITCODE | Should -Be 0
        (Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash | Should -Be $before
        $planned = chroma install -Uninstall -WhatIf -Json | ConvertFrom-Json
        $planned.whatIf | Should -BeTrue
        Test-Path -LiteralPath $manifest | Should -BeTrue
    }

    It 'uninstall removes both module copies' {
        chroma install -Json | Out-Null
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        $removed = chroma install -Uninstall -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        @($removed.uninstalled).Count | Should -Be 2
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
        & $script:InstallShell -NoProfile -File $script:InstallScript
        $LASTEXITCODE | Should -Be 0
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        & $script:InstallShell -NoProfile -File $script:InstallScript -Uninstall
        $LASTEXITCODE | Should -Be 0
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
    }

    It 'compares install paths without case and through a symlink' {
        InModuleScope Chroma {
            (Test-ChromaPathIsInside -Inner '/TMP/Chroma/1.0.0' -Outer '/tmp/chroma/1.0.0') | Should -BeTrue
            (Test-ChromaPathIsInside -Inner '/tmp/chroma/1.0.0/Public' -Outer '/tmp/Chroma/1.0.0') | Should -BeTrue
            (Test-ChromaPathIsInside -Inner '/tmp/other/1.0.0' -Outer '/tmp/chroma/1.0.0') | Should -BeFalse
        }
        $linkTarget = Join-Path $script:Lab 'install-link-target'
        $linkPath = Join-Path $script:Lab 'install-link'
        if (Test-Path -LiteralPath $linkTarget) { Remove-Item -LiteralPath $linkTarget -Recurse -Force }
        if (Test-Path -LiteralPath $linkPath) { Remove-Item -LiteralPath $linkPath -Force }
        New-Item -ItemType Directory -Path $linkTarget | Out-Null
        $linked = $false
        try {
            New-Item -ItemType SymbolicLink -Path $linkPath -Target $linkTarget -ErrorAction Stop | Out-Null
            $probe = Get-Item -LiteralPath $linkPath -Force
            $linked = [bool]($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not [string]::IsNullOrWhiteSpace([string]$probe.LinkType)
        }
        catch { $linked = $false }
        if (-not $linked) { return }
        InModuleScope Chroma -Parameters @{ Link = $linkPath; Target = $linkTarget } {
            (Test-ChromaPathIsInside -Inner $Link -Outer $Target) | Should -BeTrue
            (Test-ChromaPathIsInside -Inner (Join-Path $Link 'Chroma.psd1') -Outer $Target) | Should -BeTrue
        }
    }

    It 'keeps themes when chroma install runs from the installed copy' {
        chroma install -Json | Out-Null
        $editionFolder = 'PowerShell'
        if ($PSVersionTable.PSVersion.Major -lt 6) { $editionFolder = 'WindowsPowerShell' }
        $modules = Join-Path $script:InstallDocs (Join-Path $editionFolder 'Modules')
        $manifest = Get-ChromaInstalledManifest $modules
        $versionDir = Split-Path -Parent $manifest
        $ember = Join-Path $versionDir (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
        $before = (Get-FileHash -LiteralPath $ember -Algorithm SHA256).Hash
        $runner = Join-Path $script:Lab 'reinstall-from-installed.ps1'
        @'
param(
    [string]$Manifest,
    [string]$Documents,
    [string]$Modules
)
$ErrorActionPreference = 'Stop'
$env:CHROMA_DOCUMENTS = $Documents
$env:PSModulePath = $Modules
Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue
Import-Module -Name $Manifest -Force
$module = Get-Module Chroma
$root = & $module { Get-ChromaRepoRoot }
$theme = Join-Path $root (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
if (-not (Test-Path -LiteralPath $theme)) { throw "Get-ChromaRepoRoot '$root' has no bundled themes." }
$result = @(chroma install -Json) -join "`n" | ConvertFrom-Json
if (-not $result.ok) { throw $result.error }
$blob = @($result.messages) -join "`n"
$runningEdition = 'PowerShell 7'
$writtenEdition = 'Windows PowerShell 5.1'
if ($PSVersionTable.PSVersion.Major -lt 6) {
    $runningEdition = 'Windows PowerShell 5.1'
    $writtenEdition = 'PowerShell 7'
}
$expectedSummary = 'Installed for ' + $writtenEdition + '. ' + $runningEdition + ' already has version 1.0.0 (running copy).'
if ($blob.IndexOf($expectedSummary) -lt 0) { throw "missing install summary: $blob" }
if ($blob -match 'Windows PowerShell 5.1 and PowerShell 7') { throw "summary named an edition that was not written: $blob" }
$markerPath = Join-Path (Split-Path -Parent $Manifest) '.chroma-copied-from.json'
$markerKind = ''
if (Test-Path -LiteralPath $markerPath) {
    $markerKind = [string](Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json).kind
}
if ($markerKind -eq 'git') {
    if ($blob -notmatch 'git pull in your Terminus-Chroma folder') { throw "missing update line: $blob" }
}
elseif ($blob -notmatch 'the same way you got this copy') { throw "missing same-way line: $blob" }
if (-not (Test-Path -LiteralPath $theme)) { throw 'themes were removed from the running install' }
exit 0
'@ | Set-Content -LiteralPath $runner -Encoding utf8
        & $script:InstallShell -NoProfile -File $runner -Manifest $manifest -Documents $script:InstallDocs -Modules $modules
        $LASTEXITCODE | Should -Be 0
        Test-Path -LiteralPath $ember | Should -BeTrue
        (Get-FileHash -LiteralPath $ember -Algorithm SHA256).Hash | Should -Be $before
        $otherFolder = 'WindowsPowerShell'
        if ($editionFolder -eq 'WindowsPowerShell') { $otherFolder = 'PowerShell' }
        $other = Get-ChromaInstalledManifest (Join-Path $script:InstallDocs (Join-Path $otherFolder 'Modules'))
        $other | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path (Split-Path -Parent $other) (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))) | Should -BeTrue
        $freshHome = Join-Path $script:Lab 'fresh-home-installed'
        $listCommand = "`$env:PSModulePath = '" + $modules.Replace("'", "''") + "'; `$env:CHROMA_HOME = '" + $freshHome.Replace("'", "''") + "'; Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue; Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue; Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue; chroma list; exit `$LASTEXITCODE"
        $listed = @(& $script:InstallShell -NoProfile -Command $listCommand)
        $LASTEXITCODE | Should -Be 0
        $listing = $listed -join "`n"
        foreach ($slug in @('ember', 'moss', 'linen', 'glacier', 'cyberpunk', 'tidepool', 'neon-arcade', 'machine-cult')) {
            $listing | Should -Match $slug
        }
    }

    It 'does not treat a leftover backup, temp, or old folder as an installed module' {
        $saved = $env:PSModulePath
        $repoManifest = (Resolve-Path (Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1'))).Path
        $manifestText = "@{ ModuleVersion = '1.0.0' }`n"
        try {
            foreach ($folderName in @('.1.0.0.bak-x', '.1.0.0.tmp-x', 'old')) {
                Reset-ChromaLab
                $root = Join-Path $script:Lab ('not-installed-' + ($folderName.TrimStart('.')))
                $folder = Join-Path (Join-Path $root 'Chroma') $folderName
                New-Item -ItemType Directory -Path $folder -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $folder 'Chroma.psd1'), $manifestText)
                $env:PSModulePath = $root
                InModuleScope Chroma {
                    Test-ChromaModuleOnPath | Should -BeFalse
                }
                $applied = chroma apply ember -Json | ConvertFrom-Json
                $applied.ok | Should -BeTrue
                $profile = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
                $profile | Should -Match 'Import-Module -Name'
                $profile | Should -Not -Match 'Import-Module Chroma '
                $profile | Should -Match ([regex]::Escape($repoManifest))
                $undo = chroma undo -Json | ConvertFrom-Json
                $undo.ok | Should -BeTrue
                $undoText = @($undo.warnings) -join "`n"
                $undoText | Should -Match 'new tabs'
                $undoText | Should -Match ([regex]::Escape($repoManifest))
            }
            $root = Join-Path $script:Lab 'version-modules'
            $moduleRoot = Join-Path $root 'Chroma'
            $bare = Join-Path $moduleRoot '1.0.0'
            New-Item -ItemType Directory -Path $bare -Force | Out-Null
            $env:PSModulePath = $root
            InModuleScope Chroma { Test-ChromaModuleOnPath | Should -BeFalse }
            [System.IO.File]::WriteAllText((Join-Path $bare 'Chroma.psd1'), $manifestText)
            InModuleScope Chroma { Test-ChromaModuleOnPath | Should -BeTrue }
            Remove-Item -LiteralPath $bare -Recurse -Force
            [System.IO.File]::WriteAllText((Join-Path $moduleRoot 'Chroma.psd1'), $manifestText)
            InModuleScope Chroma { Test-ChromaModuleOnPath | Should -BeTrue }
        }
        finally {
            $env:PSModulePath = $saved
        }
    }

    It 'names only the edition that was written when the other is the running copy' {
        chroma install -Json | Out-Null
        $editionFolder = 'PowerShell'
        $runningName = 'PowerShell 7'
        $writtenName = 'Windows PowerShell 5.1'
        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $editionFolder = 'WindowsPowerShell'
            $runningName = 'Windows PowerShell 5.1'
            $writtenName = 'PowerShell 7'
        }
        $modules = Join-Path $script:InstallDocs (Join-Path $editionFolder 'Modules')
        $manifest = Get-ChromaInstalledManifest $modules
        $versionDir = Split-Path -Parent $manifest
        $ember = Join-Path $versionDir (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
        $before = (Get-FileHash -LiteralPath $ember -Algorithm SHA256).Hash
        $result = InModuleScope Chroma -Parameters @{ Root = $versionDir; Docs = $script:InstallDocs } {
            $savedRoot = $script:ChromaModuleRoot
            try {
                $script:ChromaModuleRoot = $Root
                $json = @(Install-ChromaModule -Json -Documents $Docs) -join "`n"
                $json | ConvertFrom-Json
            }
            finally {
                $script:ChromaModuleRoot = $savedRoot
            }
        }
        $result.ok | Should -BeTrue
        $blob = @($result.messages) -join "`n"
        $expected = 'Installed for ' + $writtenName + '. ' + $runningName + ' already has version 1.0.0 (running copy).'
        $blob | Should -Match ([regex]::Escape($expected))
        $blob | Should -Not -Match 'Windows PowerShell 5.1 and PowerShell 7'
        $blob.StartsWith('Installed for ' + $writtenName + '.') | Should -BeTrue
        ([regex]::Matches($blob, 'already has version')).Count | Should -Be @($result.skipped).Count
        $skippedPath = [string]@($result.skipped)[0]
        $installedPath = [string]@($result.installed)[0]
        $compared = InModuleScope Chroma -Parameters @{ Skipped = $skippedPath; Running = $versionDir } {
            [pscustomobject]@{
                Skipped = ConvertTo-ChromaInstallComparePath $Skipped
                Running = ConvertTo-ChromaInstallComparePath $Running
            }
        }
        $compared.Skipped | Should -Be $compared.Running
        $installedPath | Should -Not -Be $skippedPath
        $result.next | Should -Be 'Open a new tab, then run chroma list to pick a theme.'
        $runningMarker = Get-Content -LiteralPath (Join-Path $versionDir '.chroma-copied-from.json') -Raw | ConvertFrom-Json
        if ([string]$runningMarker.kind -eq 'git') {
            $result.update | Should -Match 'git pull in your Terminus-Chroma folder'
        }
        else {
            $result.update | Should -Match 'the same way you got this copy'
        }
        Test-Path -LiteralPath $ember | Should -BeTrue
        (Get-FileHash -LiteralPath $ember -Algorithm SHA256).Hash | Should -Be $before
        @($result.installed).Count | Should -Be 1
        @($result.skipped).Count | Should -Be 1
    }

    It 'treats a symlinked Modules folder as the real module path' {
        $root = Join-Path $script:Lab 'link-install'
        $real = Join-Path $root 'real'
        $mid = Join-Path $root 'mid'
        $docs = Join-Path $root 'docs'
        $version = Join-Path $real (Join-Path 'Chroma' '1.0.0')
        New-Item -ItemType Directory -Path $version -Force | Out-Null
        New-Item -ItemType Directory -Path $mid -Force | Out-Null
        New-Item -ItemType Directory -Path $docs -Force | Out-Null
        $marker = Join-Path $version 'marker.txt'
        [System.IO.File]::WriteAllText($marker, 'keep')
        $modulesLink = Join-Path $mid 'Modules'
        $editionLink = Join-Path $docs 'PowerShell'
        $linked = $false
        try {
            New-Item -ItemType SymbolicLink -Path $modulesLink -Target $real -ErrorAction Stop | Out-Null
            New-Item -ItemType SymbolicLink -Path $editionLink -Target $mid -ErrorAction Stop | Out-Null
            $probe = Get-Item -LiteralPath $editionLink -Force
            $linked = [bool]($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not [string]::IsNullOrWhiteSpace([string]$probe.LinkType)
        }
        catch { $linked = $false }
        if (-not $linked) { return }
        $through = Join-Path $editionLink (Join-Path 'Modules' (Join-Path 'Chroma' '1.0.0'))
        InModuleScope Chroma -Parameters @{ Real = $version; Through = $through } {
            (Test-ChromaPathIsInside -Inner $Real -Outer $Through) | Should -BeTrue
            (Test-ChromaPathIsInside -Inner $Through -Outer $Real) | Should -BeTrue
        }
        $repoSource = Join-Path $script:Repo 'Chroma'
        $result = InModuleScope Chroma -Parameters @{ Root = $version; Docs = $docs; Source = $repoSource } {
            $savedRoot = $script:ChromaModuleRoot
            try {
                $script:ChromaModuleRoot = $Root
                $json = @(Install-ChromaModule -Json -Documents $Docs -SourceRoot $Source -ContentRoot (Split-Path -Parent $Source)) -join "`n"
                $json | ConvertFrom-Json
            }
            finally {
                $script:ChromaModuleRoot = $savedRoot
            }
        }
        $result.ok | Should -BeTrue
        @($result.skipped).Count | Should -Be 1
        [System.IO.File]::ReadAllText($marker) | Should -Be 'keep'
        $skippedSame = InModuleScope Chroma -Parameters @{ Skipped = [string]@($result.skipped)[0]; Real = $version } {
            (ConvertTo-ChromaInstallComparePath $Skipped) -eq (ConvertTo-ChromaInstallComparePath $Real)
        }
        $skippedSame | Should -BeTrue
    }

    It 'stops at the first read-only install error and leaves the previous copy' {
        chroma install -Json | Out-Null
        $locked = Join-Path $script:DesktopModules 'Chroma'
        $hashes = @{}
        foreach ($modulesRoot in @($script:DesktopModules, $script:CoreModules)) {
            $manifest = Get-ChromaInstalledManifest $modulesRoot
            $ember = Join-Path (Split-Path -Parent $manifest) (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
            $hashes[$ember] = (Get-FileHash -LiteralPath $ember -Algorithm SHA256).Hash
        }
        $lockedOk = $false
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $locked /deny "${account}:(OI)(CI)W" | Out-Null
            $lockedOk = ($LASTEXITCODE -eq 0)
        }
        else {
            & chmod a-w $locked
            $lockedOk = ($LASTEXITCODE -eq 0)
        }
        try {
            $probe = Join-Path $locked ('probe-' + [guid]::NewGuid().ToString('n'))
            $blocked = $false
            try {
                New-Item -ItemType Directory -Path $probe -ErrorAction Stop | Out-Null
                Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            }
            catch { $blocked = $true }
            $blocked | Should -BeTrue
            $failed = chroma install -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match ([regex]::Escape($locked))
            $env:CHROMA_DOCUMENTS = $script:InstallDocs
            # Windows PowerShell turns `powershell.exe ... 2>&1` stderr into a terminating
            # RemoteException when ErrorActionPreference is Stop. Capture the streams
            # outside that redirection.
            $stdoutFile = Join-Path $script:Lab ('install-out-' + [guid]::NewGuid().ToString('n') + '.txt')
            $stderrFile = Join-Path $script:Lab ('install-err-' + [guid]::NewGuid().ToString('n') + '.txt')
            $start = New-Object System.Diagnostics.ProcessStartInfo
            $start.FileName = $script:InstallShell
            $start.Arguments = '-NoProfile -File "' + $script:InstallScript + '"'
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.CreateNoWindow = $true
            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $start
            [void]$proc.Start()
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()
            $proc.WaitForExit()
            [void]$outTask.Wait()
            [void]$errTask.Wait()
            $global:LASTEXITCODE = $proc.ExitCode
            [System.IO.File]::WriteAllText($stderrFile, [string]$errTask.Result)
            $LASTEXITCODE | Should -Be 3
            # Windows PowerShell 5.1 wraps error text at the console width, so a
            # temp path can be split across lines. Join them before matching.
            $errText = ([string]$errTask.Result) -replace '\r?\n', ''
            $errText | Should -Match ([regex]::Escape($locked))
            ([regex]::Matches($errText, [regex]::Escape($locked))).Count | Should -Be 1
            $errText | Should -Not -Match 'CategoryInfo'
            $errText | Should -Not -Match 'FullyQualifiedErrorId'
        }
        finally {
            if ($env:OS -eq 'Windows_NT') {
                $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
                & icacls.exe $locked /remove:d $account | Out-Null
                & icacls.exe $locked /grant "${account}:(OI)(CI)M" | Out-Null
            }
            else {
                & chmod u+w $locked
            }
        }
        foreach ($emberPath in @($hashes.Keys)) {
            (Get-FileHash -LiteralPath $emberPath -Algorithm SHA256).Hash | Should -Be $hashes[$emberPath]
        }
        $lockedOk | Should -BeTrue
    }

    It 'uninstalls the theme and the module, and a fresh tab does not find chroma' {
        $before = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        chroma install -Json | Out-Null
        $env:PSModulePath = $script:DesktopModules + [System.IO.Path]::PathSeparator + $script:CoreModules
        chroma apply ember -Json | Out-Null
        $profileBeforeUndo = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $profileBeforeUndo | Should -Match 'Import-Module Chroma '
        $uninstallWarnings = @()
        $removed = chroma uninstall -Json -WarningVariable uninstallWarnings | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        (@($uninstallWarnings) -join "`n") | Should -Not -Match 'Run chroma install first'
        $removed.whatIf | Should -BeFalse
        $removed.undone | Should -BeTrue
        @($removed.uninstalled).Count | Should -Be 2
        (@($removed.messages) -join "`n") | Should -Match 'Chroma and its theme are gone\. Your terminal is back to how it was\.'
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
        $profile = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $profile | Should -Not -Match 'chroma'
        $profile | Should -Not -Match 'Import-ChromaSession'
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)) | Should -Be ([Convert]::ToBase64String($before))
        Test-Path -LiteralPath (Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')) | Should -BeTrue
        $freshHome = Join-Path $script:Lab 'fresh-home-uninstall'
        $modulePath = $script:DesktopModules + [System.IO.Path]::PathSeparator + $script:CoreModules
        $profilePath = $env:CHROMA_PROFILE_CORE
        $command = @"
`$ErrorActionPreference = 'Stop'
`$env:PSModulePath = '$($modulePath.Replace("'", "''"))'
`$env:CHROMA_HOME = '$($freshHome.Replace("'", "''"))'
Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue
Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue
Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue
Remove-Item Env:CHROMA_STATE_PATH -ErrorAction SilentlyContinue
. '$($profilePath.Replace("'", "''"))'
`$found = Get-Command chroma -ErrorAction SilentlyContinue
if (`$found) { throw 'chroma is still installed' }
exit 0
"@
        $opened = & $script:InstallShell -NoProfile -Command $command 2>&1
        $LASTEXITCODE | Should -Be 0
        ($opened | Out-String) | Should -Not -Match 'chroma is still installed'
        ($opened | Out-String) | Should -Not -Match 'Exception'
    }

    It 'uninstalls quietly when nothing was applied' {
        chroma install -Json | Out-Null
        $profileBefore = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $removed = chroma uninstall -Json 3>&1 | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        $removed.undone | Should -BeFalse
        @($removed.uninstalled).Count | Should -Be 2
        (@($removed.messages) -join "`n") | Should -Be "Chroma is uninstalled. Your terminal was already back to how it was, so its settings weren't changed."
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        Read-ChromaLabText $env:CHROMA_PROFILE_CORE | Should -Be $profileBefore
    }

    It 'does not change an applied theme when uninstall is -WhatIf' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $settings = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $profile = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
        $planned = chroma uninstall -WhatIf -Json | ConvertFrom-Json
        $planned.ok | Should -BeTrue
        $planned.whatIf | Should -BeTrue
        @($planned.uninstalled).Count | Should -Be 0
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)) | Should -Be ([Convert]::ToBase64String($settings))
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)) | Should -Be ([Convert]::ToBase64String($profile))
        $warned = chroma install -Uninstall -Json 3>&1
        $warningText = @($warned | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }) -join "`n"
        $jsonText = @($warned | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] }) -join "`n"
        $warningText | Should -Match 'deprecated'
        $warningText | Should -Match 'chroma uninstall'
        $done = $jsonText | ConvertFrom-Json
        $done.ok | Should -BeTrue
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
    }

    It 'says the session still has Chroma when uninstall removes the running copy' {
        chroma install -Json | Out-Null
        $editionFolder = 'PowerShell'
        if ($PSVersionTable.PSVersion.Major -lt 6) { $editionFolder = 'WindowsPowerShell' }
        $modules = Join-Path $script:InstallDocs (Join-Path $editionFolder 'Modules')
        $versionDir = Split-Path -Parent (Get-ChromaInstalledManifest $modules)
        $repoManifest = Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')
        $result = InModuleScope Chroma -Parameters @{ Root = $versionDir; Docs = $script:InstallDocs } {
            $savedRoot = $script:ChromaModuleRoot
            try {
                $script:ChromaModuleRoot = $Root
                $json = @(Uninstall-ChromaModule -Json -Documents $Docs) -join "`n"
                $json | ConvertFrom-Json
            }
            finally {
                $script:ChromaModuleRoot = $savedRoot
            }
        }
        $result.ok | Should -BeTrue
        $blob = @($result.messages) -join "`n"
        $blob | Should -Match 'This session still has Chroma loaded in memory\.'
        $blob.TrimEnd() | Should -Match "Chroma is uninstalled\. Your terminal was already back to how it was, so its settings weren't changed\.$"
        Test-Path -LiteralPath $repoManifest | Should -BeTrue
    }

    It 'leaves the previous install intact when the copy fails, and clears leftover temp folders' {
        chroma install -Json | Out-Null
        $hashes = @{}
        foreach ($modulesRoot in @($script:DesktopModules, $script:CoreModules)) {
            $manifest = Get-ChromaInstalledManifest $modulesRoot
            $versionDir = Split-Path -Parent $manifest
            $ember = Join-Path $versionDir (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
            $hashes[$ember] = (Get-FileHash -LiteralPath $ember -Algorithm SHA256).Hash
            $parent = Split-Path -Parent $versionDir
            $leftover = Join-Path $parent '.1.0.0.tmp-leftover'
            New-Item -ItemType Directory -Path $leftover -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $leftover 'marker.txt'), 'stale')
        }
        InModuleScope Chroma { $script:ChromaInstallFault = 'copy' }
        try {
            $failed = chroma install -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'Simulated install failure during copy'
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        foreach ($emberPath in @($hashes.Keys)) {
            Test-Path -LiteralPath $emberPath | Should -BeTrue
            (Get-FileHash -LiteralPath $emberPath -Algorithm SHA256).Hash | Should -Be $hashes[$emberPath]
            $versionDir = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $emberPath))
            Test-Path -LiteralPath (Join-Path $versionDir 'Chroma.psd1') | Should -BeTrue
        }
        $unexpected = @(Get-ChildItem -LiteralPath $script:InstallDocs -Recurse -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.tmp-*' -and $_.Name -cne '.1.0.0.tmp-leftover' })
        @($unexpected).Count | Should -Be 0
        $again = chroma install -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $temps = @(Get-ChildItem -LiteralPath $script:InstallDocs -Recurse -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.tmp-*' })
        @($temps).Count | Should -Be 0
        foreach ($emberPath in @($hashes.Keys)) {
            (Get-FileHash -LiteralPath $emberPath -Algorithm SHA256).Hash | Should -Be $hashes[$emberPath]
        }
    }

    It 'names both editions when the Modules folder is a symlink' {
        $root = Join-Path $script:Lab 'edition-link'
        $docs = Join-Path $root 'docs'
        $linkedModules = Join-Path $root 'linked-modules'
        $psDir = Join-Path $docs 'PowerShell'
        New-Item -ItemType Directory -Path (Join-Path $docs 'WindowsPowerShell') -Force | Out-Null
        New-Item -ItemType Directory -Path $psDir -Force | Out-Null
        New-Item -ItemType Directory -Path $linkedModules -Force | Out-Null
        $modulesLink = Join-Path $psDir 'Modules'
        $linked = $false
        try {
            New-Item -ItemType SymbolicLink -Path $modulesLink -Target $linkedModules -ErrorAction Stop | Out-Null
            $probe = Get-Item -LiteralPath $modulesLink -Force
            $linked = [bool]($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not [string]::IsNullOrWhiteSpace([string]$probe.LinkType)
        }
        catch { $linked = $false }
        if (-not $linked) { return }
        $through = Join-Path $modulesLink (Join-Path 'Chroma' '1.0.0')
        $edition = InModuleScope Chroma -Parameters @{ Target = $through } { Get-ChromaInstallEditionName $Target }
        $edition | Should -Be 'PowerShell 7'
        $env:CHROMA_DOCUMENTS = $docs
        $result = chroma install -Json | ConvertFrom-Json
        $result.ok | Should -BeTrue
        @($result.installed).Count | Should -Be 2
        $blob = @($result.messages) -join "`n"
        $blob | Should -Match 'Installed for Windows PowerShell 5\.1 and PowerShell 7\.'
        Test-Path -LiteralPath (Join-Path $linkedModules (Join-Path 'Chroma' (Join-Path '1.0.0' 'Chroma.psd1'))) | Should -BeTrue
    }

    It 'stops uninstall when settings.json cannot be parsed and deletes nothing' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $bad = "{ not json`n"
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $bad)
        $stateBefore = [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH)
        $profileBefore = Read-ChromaLabText $env:CHROMA_PROFILE_CORE
        $profileBefore | Should -Match '# chroma:active'
        $undoWarnings = @()
        $undo = chroma undo -Json -WarningVariable undoWarnings | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        $undo.code | Should -Be 3
        $undo.error | Should -Match "couldn't read it as JSON"
        $undo.error | Should -Not -Match 'could not be parsed'
        $undo.error | Should -Not -Match 'installed module was left in place'
        $undo.error | Should -Match ([regex]::Escape($env:CHROMA_SETTINGS_PATH))
        @($undo.warnings) | Should -Contain "Left settings.json unchanged because Chroma couldn't read it as JSON."
        @($undoWarnings | Where-Object { "$_" -eq "Left settings.json unchanged because Chroma couldn't read it as JSON." }).Count | Should -Be 1
        $mixed = @(chroma uninstall -Json 3>&1)
        $uninstallWarnings = @($mixed | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $failed = (@($mixed | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] }) -join "`n") | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        $LASTEXITCODE | Should -Be 3
        $failed.error | Should -Match "couldn't read it as JSON"
        $failed.error | Should -Not -Match 'could not be parsed'
        $failed.error | Should -Match ([regex]::Escape($env:CHROMA_SETTINGS_PATH))
        $failed.error | Should -Match 'left in place'
        @($failed.warnings) | Should -Contain "Left settings.json unchanged because Chroma couldn't read it as JSON."
        Assert-ChromaUninstallHasNoFinishLine $failed.error
        @($uninstallWarnings | Where-Object { "$_" -eq "Left settings.json unchanged because Chroma couldn't read it as JSON." }).Count | Should -Be 1
        (@($uninstallWarnings) -join "`n") | Should -Not -Match 'Run chroma install first'
        [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH) | Should -Be $bad
        [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH) | Should -Be $stateBefore
        Read-ChromaLabText $env:CHROMA_PROFILE_CORE | Should -Be $profileBefore
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
    }

    It 'stops uninstall when settings.json cannot be read and deletes nothing' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $settings = $env:CHROMA_SETTINGS_PATH
        $before = [System.IO.File]::ReadAllBytes($settings)
        $stateBefore = [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH)
        $locked = $false
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $settings /deny "${account}:R" | Out-Null
            $locked = ($LASTEXITCODE -eq 0)
        }
        else {
            & chmod a-r $settings
            $locked = ($LASTEXITCODE -eq 0)
        }
        try {
            $blocked = $false
            try { [void][System.IO.File]::ReadAllBytes($settings) }
            catch { $blocked = $true }
            $blocked | Should -BeTrue
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeFalse
            $undo.code | Should -Be 3
            $undo.error | Should -Match 'Could not restore'
            $undo.error | Should -Match ([regex]::Escape($settings))
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'left in place'
            Assert-ChromaUninstallHasNoFinishLine $failed.error
            $failed.error | Should -Match ([regex]::Escape($settings))
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        }
        finally {
            if ($env:OS -eq 'Windows_NT') {
                $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
                & icacls.exe $settings /remove:d $account | Out-Null
                & icacls.exe $settings /grant "${account}:R" | Out-Null
            }
            else {
                & chmod u+r $settings
            }
        }
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($settings)) | Should -Be ([Convert]::ToBase64String($before))
        [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH) | Should -Be $stateBefore
        $locked | Should -BeTrue
    }

    It 'returns code 3 when uninstall finds settings.json is a folder' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $path = $env:CHROMA_SETTINGS_PATH
        $stateBefore = [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH)
        Remove-Item -LiteralPath $path -Force
        New-Item -ItemType Directory -Path $path | Out-Null
        $expected = "chroma: Can't read '" + $path + "' because it's a folder, not a file."
        try {
            $whatIf = chroma uninstall -WhatIf -Json | ConvertFrom-Json
            $whatIf.ok | Should -BeFalse
            $whatIf.code | Should -Be 3
            $whatIf.error | Should -Be $expected
            $whatIf.error | Should -Not -Match 'installed module was left in place'
            $whatIf.error | Should -Not -Match 'cannot be written'
            @([regex]::Matches([string]$whatIf.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
            [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH) | Should -Be $stateBefore
            $whatIfError = $null
            chroma uninstall -WhatIf -ErrorVariable whatIfError -ErrorAction Continue 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($whatIfError).Count | Should -Be 1
            [string]$whatIfError[0].Exception.Message | Should -Be $expected
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Be $expected
            $failed.error | Should -Not -Match 'installed module was left in place'
            $failed.error | Should -Not -Match 'cannot be written'
            @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
            [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH) | Should -Be $stateBefore
            $ev = $null
            chroma uninstall -ErrorVariable ev -ErrorAction Continue 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 3
            @($ev).Count | Should -Be 1
            [string]$ev[0].Exception.Message | Should -Be $expected
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma uninstall 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
            }
        }
        finally {
            if (Test-Path -LiteralPath $path -PathType Container) {
                Remove-Item -LiteralPath $path -Recurse -Force
            }
        }
    }

    It 'keeps imported themes by default and a reinstall lists them' {
        $source = Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json'
        chroma import $source -Json | Out-Null
        $secondText = [System.IO.File]::ReadAllText($source).Replace('"colors-only"', '"kept-two"').Replace('"Colors Only"', '"Kept Two"')
        $second = Join-Path $script:Lab 'kept-two.tctheme.json'
        [System.IO.File]::WriteAllText($second, $secondText)
        chroma import $second -Json | Out-Null
        chroma install -Json | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $kept = chroma uninstall -Json | ConvertFrom-Json
        $kept.ok | Should -BeTrue
        $kept.keptThemes | Should -Be 2
        $kept.removedThemes | Should -BeFalse
        $kept.themesPath | Should -Be $library
        $lines = @($kept.messages)
        $lines[$lines.Count - 2] | Should -Be "Chroma is uninstalled. Your terminal was already back to how it was, so its settings weren't changed."
        $lines[$lines.Count - 1] | Should -Be ('Your 2 imported themes are still in ' + $library + '. Reinstall anytime to use them, or run chroma uninstall -RemoveThemes to delete them too.')
        Test-Path -LiteralPath (Join-Path $library (Join-Path 'colors-only' 'colors-only.tctheme.json')) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $library (Join-Path 'kept-two' 'kept-two.tctheme.json')) | Should -BeTrue
        $again = chroma install -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $listed = chroma list -Json | ConvertFrom-Json
        @($listed.themes | Where-Object { $_.source -eq 'installed' -and $_.slug -eq 'colors-only' }).Count | Should -Be 1
        @($listed.themes | Where-Object { $_.source -eq 'installed' -and $_.slug -eq 'kept-two' }).Count | Should -Be 1
    }

    It 'uses the singular line when one imported theme is kept' {
        chroma import (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Json | Out-Null
        chroma install -Json | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $kept = chroma uninstall -Json | ConvertFrom-Json
        $kept.keptThemes | Should -Be 1
        @($kept.messages)[-1] | Should -Be ('Your 1 imported theme is still in ' + $library + '. Reinstall anytime to use it, or run chroma uninstall -RemoveThemes to delete it too.')
        Test-Path -LiteralPath (Join-Path $library (Join-Path 'colors-only' 'colors-only.tctheme.json')) | Should -BeTrue
    }

    It 'deletes imported themes when uninstall is passed -RemoveThemes' {
        chroma import (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Json | Out-Null
        chroma install -Json | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        $removed = chroma uninstall -RemoveThemes -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        $removed.keptThemes | Should -Be 0
        $removed.removedThemes | Should -BeTrue
        (@($removed.messages) -join "`n") | Should -Be "Chroma is uninstalled. Your terminal was already back to how it was, so its settings weren't changed."
        Test-Path -LiteralPath $library | Should -BeFalse
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
    }

    It 'reports the Chroma state path when state removal fails' {
        $savedState = $env:CHROMA_STATE_PATH
        $savedHome = $env:CHROMA_HOME
        chroma install -Json | Out-Null
        $stateDir = Join-Path $script:Lab 'state-lock'
        $chromaHome = Join-Path $script:Lab 'chroma-home-lock'
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        New-Item -ItemType Directory -Path $chromaHome -Force | Out-Null
        $stateFile = Join-Path $stateDir 'state.json'
        [System.IO.File]::WriteAllText($stateFile, '{"version":1,"files":[]}' + "`n")
        $env:CHROMA_STATE_PATH = $stateFile
        $env:CHROMA_HOME = $chromaHome
        $stateLock = $null
        try {
            if ($env:OS -eq 'Windows_NT') {
                # Hold the file open so delete fails and read still works. A generic
                # icacls deny also blocks the read uninstall needs.
                $stateLock = [System.IO.File]::Open($stateFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
            }
            else {
                & chmod a-w $stateDir
            }
            $readable = $false
            try {
                [void][System.IO.File]::ReadAllText($stateFile)
                $readable = $true
            }
            catch { $readable = $false }
            $readable | Should -BeTrue
            $blocked = $false
            try { Remove-Item -LiteralPath $stateFile -Force -ErrorAction Stop }
            catch { $blocked = $true }
            $blocked | Should -BeTrue
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            # A locked file is named directly. A read-only parent folder is named
            # instead, because that is what the create probe could not use.
            $namesState = ($failed.error.IndexOf($stateFile) -ge 0) -or ($failed.error.IndexOf($stateDir) -ge 0)
            $namesState | Should -BeTrue
            $failed.error | Should -Not -Match 'No changes were written'
            # $home is $HOME. The message has to name Chroma's state file, not the profile folder.
            $profile = [Environment]::GetFolderPath('UserProfile')
            if (-not $profile) { $profile = $HOME }
            if ($profile -and ($stateFile.IndexOf($profile) -lt 0) -and ($chromaHome.IndexOf($profile) -lt 0)) {
                $failed.error | Should -Not -Match ([regex]::Escape($profile))
            }
            Test-Path -LiteralPath $stateFile | Should -BeTrue
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        }
        finally {
            if ($stateLock) { $stateLock.Dispose() }
            if ($env:OS -ne 'Windows_NT' -and $stateDir -and (Test-Path -LiteralPath $stateDir)) {
                & chmod u+w $stateDir
            }
            if ($null -ne $savedState) { $env:CHROMA_STATE_PATH = $savedState }
            if ($null -ne $savedHome) { $env:CHROMA_HOME = $savedHome }
        }
    }

    It 'stops uninstall before writing when the profile cannot be written' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $settingsBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $profileBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
        $profile = $env:CHROMA_PROFILE_DESKTOP
        $profileItem = Get-Item -LiteralPath $profile -Force
        $profileItem.IsReadOnly = $true
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'cannot be written'
            $failed.error | Should -Match ([regex]::Escape($profile))
            $failed.error | Should -Not -Match 'No changes were written'
            $failed.error | Should -Not -Match 'Uninstall stopped'
            Assert-ChromaUninstallHasNoFinishLine $failed.error
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)) | Should -Be ([Convert]::ToBase64String($settingsBefore))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($profile)) | Should -Be ([Convert]::ToBase64String($profileBefore))
            (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Match 'chroma:active'
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
        }
        finally {
            $profileItem = Get-Item -LiteralPath $profile -Force
            $profileItem.IsReadOnly = $false
            if ($env:OS -ne 'Windows_NT') { & chmod u+w $profile }
        }
    }

    It 'says uninstall stopped and what is left when state removal fails after undo' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        InModuleScope Chroma { $script:ChromaInstallFault = 'state' }
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'Uninstall stopped'
            $failed.error | Should -Match 'Already changed: restored settings\.json, removed the profile line\.'
            $failed.error | Should -Not -Match 'restored the theme'
            $failed.error | Should -Not -Match 'removed Chroma state'
            $failed.error | Should -Match 'Still in place:'
            $failed.error | Should -Match ([regex]::Escape($env:CHROMA_STATE_PATH))
            $failed.error | Should -Match ([regex]::Escape((Join-Path $script:DesktopModules 'Chroma')))
            $failed.error | Should -Not -Match 'No changes were written'
            $failed.error.EndsWith('Run .\install.ps1 -Uninstall from the Chroma folder to finish.') | Should -BeTrue
            $failed.error | Should -Not -Match 'Close every PowerShell window'
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Chroma - Ember'
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        $warnings = @()
        $again = chroma uninstall -Json -WarningVariable warnings | ConvertFrom-Json
        $again.ok | Should -BeTrue
        (@($warnings) -join "`n") | Should -Not -Match 'edited after apply'
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
    }

    It 'prints uninstall failures as one line without Windows PowerShell error metadata' {
        chroma install -Json | Out-Null
        $locked = Join-Path $script:DesktopModules 'Chroma'
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            # WD/AD/DC block create and delete without denying the read used to list the folder.
            & icacls.exe $locked /deny "${account}:(WD,AD,DC)" | Out-Null
        }
        else {
            & chmod a-w $locked
        }
        try {
            $runner = Join-Path $script:Lab 'cli-uninstall.ps1'
            $manifest = Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')
            $runnerText = "Import-Module -Name '" + $manifest.Replace("'", "''") + "' -Force`r`nchroma uninstall`r`nexit `$LASTEXITCODE`r`n"
            [System.IO.File]::WriteAllText($runner, $runnerText)
            foreach ($arguments in @(
                ('-NoProfile -File "' + $script:InstallScript + '" -Uninstall'),
                ('-NoProfile -File "' + $runner + '"')
            )) {
                $start = New-Object System.Diagnostics.ProcessStartInfo
                $start.FileName = $script:InstallShell
                $start.Arguments = $arguments
                $start.UseShellExecute = $false
                $start.RedirectStandardOutput = $true
                $start.RedirectStandardError = $true
                $start.CreateNoWindow = $true
                $proc = New-Object System.Diagnostics.Process
                $proc.StartInfo = $start
                [void]$proc.Start()
                $outTask = $proc.StandardOutput.ReadToEndAsync()
                $errTask = $proc.StandardError.ReadToEndAsync()
                $proc.WaitForExit()
                [void]$outTask.Wait()
                [void]$errTask.Wait()
                $proc.ExitCode | Should -Be 3
                $errText = ([string]$errTask.Result) -replace '\r?\n', ''
                $errText | Should -Match 'chroma:'
                $errText | Should -Match 'cannot be written'
                Assert-ChromaUninstallHasNoFinishLine $errText
                $errText | Should -Match ([regex]::Escape($locked))
                $errText | Should -Not -Match 'CategoryInfo'
                $errText | Should -Not -Match 'FullyQualifiedErrorId'
                $errText | Should -Not -Match 'No changes were written'
            }
        }
        finally {
            if ($env:OS -eq 'Windows_NT') {
                $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
                & icacls.exe $locked /remove:d $account | Out-Null
                & icacls.exe $locked /grant "${account}:(OI)(CI)M" | Out-Null
            }
            else {
                & chmod u+w $locked
            }
        }
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
    }

    It 'stops uninstall before restoring when the state file cannot be written' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $settingsBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $stateBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match 'Chroma - Ember'
        $stateItem = Get-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
        $stateItem.IsReadOnly = $true
        try {
            $blocked = $false
            try {
                $probe = [System.IO.File]::Open($env:CHROMA_STATE_PATH, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
                $probe.Dispose()
            }
            catch { $blocked = $true }
            $blocked | Should -BeTrue
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'cannot be written'
            $failed.error | Should -Match ([regex]::Escape($env:CHROMA_STATE_PATH))
            Assert-ChromaUninstallHasNoFinishLine $failed.error
            $failed.error | Should -Not -Match 'Uninstall stopped'
            $failed.error | Should -Not -Match 'edited after apply'
            $failed.error | Should -Not -Match 'No changes were written'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)) | Should -Be ([Convert]::ToBase64String($settingsBefore))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)) | Should -Be ([Convert]::ToBase64String($stateBefore))
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        }
        finally {
            $stateItem = Get-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
            $stateItem.IsReadOnly = $false
            if ($env:OS -ne 'Windows_NT') { & chmod u+w $env:CHROMA_STATE_PATH }
        }
        $warnings = @()
        $again = chroma uninstall -Json -WarningVariable warnings | ConvertFrom-Json
        $again.ok | Should -BeTrue
        (@($warnings) -join "`n") | Should -Not -Match 'edited after apply'
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Chroma - Ember'
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
    }

    It 'leaves both module copies intact when a theme folder cannot be removed' {
        chroma install -Json | Out-Null
        $desktopManifest = Get-ChromaInstalledManifest $script:DesktopModules
        $coreManifest = Get-ChromaInstalledManifest $script:CoreModules
        $desktopRoot = Split-Path -Parent $desktopManifest
        $coreRoot = Split-Path -Parent $coreManifest
        $ember = Join-Path $coreRoot (Join-Path 'themes' 'ember')
        Test-Path -LiteralPath $ember | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $desktopRoot 'Chroma.psd1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $coreRoot 'Chroma.psd1') | Should -BeTrue
        $beforeDesktop = @((Get-ChildItem -LiteralPath $desktopRoot -Recurse -Force -File | ForEach-Object { $_.FullName }) | Sort-Object)
        $beforeCore = @((Get-ChildItem -LiteralPath $coreRoot -Recurse -Force -File | ForEach-Object { $_.FullName }) | Sort-Object)
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            # Directory IsReadOnly does not block deletion on Windows. Deny create
            # and delete-child without denying the read used to list the folder.
            & icacls.exe $ember /deny "${account}:(WD,AD,DC)" | Out-Null
        }
        else {
            & chmod a-w $ember
        }
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'cannot be written'
            $failed.error | Should -Match ([regex]::Escape($ember))
            Assert-ChromaUninstallHasNoFinishLine $failed.error
            $failed.error | Should -Not -Match 'No changes were written'
            $failed.error | Should -Not -Match 'Uninstall stopped'
        }
        finally {
            if ($env:OS -eq 'Windows_NT') {
                $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
                & icacls.exe $ember /remove:d $account | Out-Null
                & icacls.exe $ember /grant "${account}:(OI)(CI)M" | Out-Null
            }
            else {
                & chmod u+w $ember
            }
        }
        $afterDesktop = @((Get-ChildItem -LiteralPath $desktopRoot -Recurse -Force -File | ForEach-Object { $_.FullName }) | Sort-Object)
        $afterCore = @((Get-ChildItem -LiteralPath $coreRoot -Recurse -Force -File | ForEach-Object { $_.FullName }) | Sort-Object)
        ($afterDesktop -join "`n") | Should -Be ($beforeDesktop -join "`n")
        ($afterCore -join "`n") | Should -Be ($beforeCore -join "`n")
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Be $desktopManifest
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Be $coreManifest
        $command = "Import-Module -Name '" + $coreManifest.Replace("'", "''") + "' -Force; if (-not (Get-Command chroma -ErrorAction SilentlyContinue)) { exit 1 }; exit 0"
        & $script:InstallShell -NoProfile -Command $command
        $LASTEXITCODE | Should -Be 0
    }

    It 'stops uninstall before writing when a file in the module tree cannot be removed' {
        chroma install -Json | Out-Null
        $desktopManifest = Get-ChromaInstalledManifest $script:DesktopModules
        $coreManifest = Get-ChromaInstalledManifest $script:CoreModules
        $themeFile = Join-Path (Split-Path -Parent $coreManifest) (Join-Path 'themes' (Join-Path 'ember' 'ember.tctheme.json'))
        $item = Get-Item -LiteralPath $themeFile -Force
        $item.IsReadOnly = $true
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'cannot be written'
            $failed.error | Should -Match ([regex]::Escape($themeFile))
            $failed.error | Should -Match 'left in place'
            Assert-ChromaUninstallHasNoFinishLine $failed.error
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Be $desktopManifest
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -Be $coreManifest
            Test-Path -LiteralPath $themeFile | Should -BeTrue
        }
        finally {
            $item = Get-Item -LiteralPath $themeFile -Force
            $item.IsReadOnly = $false
        }
    }

    It 'stops before writing when a parent folder cannot accept a new file' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $savedState = $env:CHROMA_STATE_PATH
        $savedDesktop = $env:CHROMA_PROFILE_DESKTOP
        $savedCore = $env:CHROMA_PROFILE_CORE
        $locked = New-Object System.Collections.Generic.List[string]
        try {
            foreach ($case in @('profile', 'state', 'settings', 'desktop-module', 'core-module')) {
                foreach ($dir in @($locked)) { Unlock-ChromaLabDirectory $dir }
                $locked.Clear()
                $env:CHROMA_SETTINGS_PATH = $savedSettings
                $env:CHROMA_STATE_PATH = $savedState
                $env:CHROMA_PROFILE_DESKTOP = $savedDesktop
                $env:CHROMA_PROFILE_CORE = $savedCore
                Reset-ChromaLab
                foreach ($modules in @($script:DesktopModules, $script:CoreModules)) {
                    $installed = Join-Path $modules 'Chroma'
                    if (Test-Path -LiteralPath $installed) {
                        Remove-Item -LiteralPath $installed -Recurse -Force
                    }
                }
                $lockDir = $null
                $openFile = $null
                if ($case -eq 'profile') {
                    $profileDir = Join-Path $script:Lab 'profile-parent'
                    New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
                    $env:CHROMA_PROFILE_DESKTOP = Join-Path $profileDir 'desktop.ps1'
                    $env:CHROMA_PROFILE_CORE = Join-Path $profileDir 'core.ps1'
                    [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_DESKTOP, "# user desktop`n", $script:Utf8)
                    [System.IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, "# user core`n", $script:Utf8)
                    $lockDir = $profileDir
                    $openFile = $env:CHROMA_PROFILE_DESKTOP
                }
                elseif ($case -eq 'state') {
                    $stateDir = Join-Path $script:Lab 'state-parent'
                    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
                    $env:CHROMA_STATE_PATH = Join-Path $stateDir 'state.json'
                    $lockDir = $stateDir
                    $openFile = $env:CHROMA_STATE_PATH
                }
                elseif ($case -eq 'settings') {
                    $settingsDir = Join-Path $script:Lab 'settings-parent'
                    New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
                    $env:CHROMA_SETTINGS_PATH = Join-Path $settingsDir 'settings.json'
                    [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:SettingsTemplate, $script:Utf8)
                    $lockDir = $settingsDir
                    $openFile = $env:CHROMA_SETTINGS_PATH
                }
                chroma install -Json | Out-Null
                chroma apply ember -Json | Out-Null
                if ($case -eq 'desktop-module') { $lockDir = Join-Path $script:DesktopModules 'Chroma' }
                if ($case -eq 'core-module') { $lockDir = Join-Path $script:CoreModules 'Chroma' }
                $before = Get-ChromaUninstallSnapshot
                Lock-ChromaLabDirectory $lockDir
                $locked.Add($lockDir)
                if ($openFile) {
                    $writable = $true
                    try {
                        $stream = [System.IO.File]::Open($openFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
                        $stream.Dispose()
                    }
                    catch { $writable = $false }
                    $writable | Should -BeTrue
                }
                $createBlocked = $false
                try {
                    $sample = Join-Path $lockDir ('.expect-block-' + [guid]::NewGuid().ToString('n'))
                    [System.IO.File]::WriteAllText($sample, 'x')
                    Remove-Item -LiteralPath $sample -Force -ErrorAction SilentlyContinue
                }
                catch { $createBlocked = $true }
                $createBlocked | Should -BeTrue
                $failed = chroma uninstall -Json | ConvertFrom-Json
                $failed.ok | Should -BeFalse
                $failed.code | Should -Be 3
                $failed.error | Should -Match 'cannot be written'
                $failed.error | Should -Match ([regex]::Escape($lockDir))
                $failed.error | Should -Not -Match 'Uninstall stopped'
                Assert-ChromaUninstallHasNoFinishLine $failed.error
                $after = Get-ChromaUninstallSnapshot
                Assert-ChromaSnapshotUnchanged -Before $before -After $after
                Unlock-ChromaLabDirectory $lockDir
                $locked.Clear()
            }
        }
        finally {
            foreach ($dir in @($locked)) { Unlock-ChromaLabDirectory $dir }
            $env:CHROMA_SETTINGS_PATH = $savedSettings
            $env:CHROMA_STATE_PATH = $savedState
            $env:CHROMA_PROFILE_DESKTOP = $savedDesktop
            $env:CHROMA_PROFILE_CORE = $savedCore
        }
    }

    It 'reports the leftover path when a parent probe file cannot be deleted' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $before = Get-ChromaUninstallSnapshot
        InModuleScope Chroma { $script:ChromaInstallFault = 'probe-delete' }
        $failed = $null
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        $probes = @(Get-ChildItem -LiteralPath $script:Lab -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.chroma-probe-*' })
        try {
            $failed.ok | Should -BeFalse
            $failed.code | Should -Be 3
            $failed.error | Should -Match 'cannot be written'
            $failed.error | Should -Not -Match 'Uninstall stopped'
            Assert-ChromaUninstallHasNoFinishLine $failed.error
            @($probes).Count | Should -Be 1
            $failed.error | Should -Match ([regex]::Escape($probes[0].FullName))
            Test-Path -LiteralPath $probes[0].FullName | Should -BeTrue
            $after = Get-ChromaUninstallSnapshot
            Assert-ChromaSnapshotUnchanged -Before $before -After $after
        }
        finally {
            foreach ($probe in @($probes)) {
                if ($probe -and (Test-Path -LiteralPath $probe.FullName)) {
                    Remove-Item -LiteralPath $probe.FullName -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    It 'prints no closing line when undo fails and nothing changed' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $before = Get-ChromaUninstallSnapshot
        Mock Restore-ChromaTheme -ModuleName Chroma { $global:LASTEXITCODE = 3 }
        $failed = chroma uninstall -Json | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        $failed.error | Should -Match 'Could not undo the theme, so the installed module was left in place\.'
        $failed.error | Should -Not -Match 'Already changed'
        Assert-ChromaUninstallHasNoFinishLine $failed.error
        $after = Get-ChromaUninstallSnapshot
        Assert-ChromaSnapshotUnchanged -Before $before -After $after
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
    }

    It 'ignores CHROMA_INSTALL_FAULT on a normal install' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $env:CHROMA_INSTALL_FAULT = 'state'
        try {
            $result = chroma uninstall -Json | ConvertFrom-Json
            $result.ok | Should -BeTrue
            $result.code | Should -Be 0
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
            chroma install -Json | Out-Null
            chroma apply ember -Json | Out-Null
            $start = New-Object System.Diagnostics.ProcessStartInfo
            $start.FileName = $script:InstallShell
            $start.Arguments = '-NoProfile -File "' + $script:InstallScript + '" -Uninstall'
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.CreateNoWindow = $true
            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $start
            [void]$proc.Start()
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()
            $proc.WaitForExit()
            [void]$outTask.Wait()
            [void]$errTask.Wait()
            $proc.ExitCode | Should -Be 0
            ([string]$errTask.Result) | Should -Not -Match 'Simulated state removal'
            (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Chroma - Ember'
            (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
            (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
        }
        finally {
            Remove-Item Env:CHROMA_INSTALL_FAULT -ErrorAction SilentlyContinue
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
    }

    It 'lists completed steps when leftover cleanup fails during uninstall' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $desktopModule = Join-Path $script:DesktopModules 'Chroma'
        $versionDir = @(Get-ChildItem -LiteralPath $desktopModule -Force -Directory | Where-Object { $_.Name -notlike '.*.removing-*' })[0]
        $leftover = Join-Path $desktopModule ('.' + $versionDir.Name + '.removing-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $leftover | Out-Null
        Set-Content -LiteralPath (Join-Path $leftover 'note.txt') -Value 'left' -Encoding utf8
        [System.IO.File]::WriteAllText((Join-Path $leftover '.chroma-partial'), '')
        InModuleScope Chroma { $script:ChromaInstallFault = 'cleanup' }
        $errorBefore = $global:Error.Count
        $ev = $null
        try {
            $caught = @(chroma uninstall -ErrorVariable ev 2>&1)
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        # PowerShell 7 puts the record on the error stream. Windows PowerShell 5.1
        # writes the same text to the host, so 2>&1 has no record, and the stored
        # record is the one to read.
        $records = @($caught | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        if (@($records).Count -eq 0) {
            $records = @($ev | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] -and $_.FullyQualifiedErrorId -eq 'NativeCommandError' })
        }
        if (@($records).Count -eq 0 -and $global:Error.Count -gt $errorBefore) {
            $added = $global:Error.Count - $errorBefore
            $records = @($global:Error | Select-Object -First $added | Where-Object { $_.FullyQualifiedErrorId -eq 'NativeCommandError' })
        }
        @($records).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 3
        $shown = $records[0].Exception.Message
        $lines = @($shown -split "`r?`n")
        $lines[0] | Should -Be ("chroma: A partly removed copy is left at $leftover. It's safe to delete.")
        $lines[1] | Should -Be 'Already done:'
        $lines | Should -Contain 'restored settings.json'
        $lines | Should -Contain 'removed the profile line'
        $lines | Should -Contain 'removed saved state'
        $lines[$lines.Count - 1] | Should -Be 'Run .\install.ps1 -Uninstall from the Chroma folder to finish.'
        $shown | Should -Not -Match 'Close every PowerShell window'
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $leftover | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Chroma - Ember'
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Not -Match '# chroma:active'
    }

    It 'removes leftover .removing folders from Install-ChromaModule -Uninstall' {
        chroma install -Json | Out-Null
        $desktopModule = Join-Path $script:DesktopModules 'Chroma'
        $coreModule = Join-Path $script:CoreModules 'Chroma'
        $desktopLeft = Join-Path $desktopModule ('.1.0.0.removing-' + [guid]::NewGuid().ToString('n'))
        $coreLeft = Join-Path $coreModule ('.1.0.0.removing-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $desktopLeft | Out-Null
        New-Item -ItemType Directory -Path $coreLeft | Out-Null
        Set-Content -LiteralPath (Join-Path $desktopLeft 'note.txt') -Value 'left' -Encoding utf8
        [System.IO.File]::WriteAllText((Join-Path $desktopLeft '.chroma-partial'), '')
        [System.IO.File]::WriteAllText((Join-Path $coreLeft '.chroma-partial'), '')
        Install-ChromaModule -Uninstall | Out-Null
        Test-Path -LiteralPath $desktopLeft | Should -BeFalse
        Test-Path -LiteralPath $coreLeft | Should -BeFalse
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
    }

    It 'names removed Chroma versions when cleanup fails after Install-ChromaModule -Uninstall' {
        chroma install -Json | Out-Null
        $desktopModule = Join-Path $script:DesktopModules 'Chroma'
        $leftover = Join-Path $desktopModule ('.1.0.0.removing-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $leftover | Out-Null
        Set-Content -LiteralPath (Join-Path $leftover 'note.txt') -Value 'left' -Encoding utf8
        [System.IO.File]::WriteAllText((Join-Path $leftover '.chroma-partial'), '')
        InModuleScope Chroma { $script:ChromaInstallFault = 'cleanup' }
        $failed = $null
        try {
            Install-ChromaModule -Uninstall -Json | Out-Null
        }
        catch {
            $failed = $_
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        $failed | Should -Not -BeNullOrEmpty
        [int]$failed.Exception.Data['ChromaExitCode'] | Should -Be 3
        $lines = @($failed.Exception.Message -split "`r?`n")
        $lines[0] | Should -Be ("A partly removed copy is left at $leftover. It's safe to delete.")
        $lines[1] | Should -Be 'Already done:'
        $desktopLabel = 'removed Chroma 1.0.0 (Windows PowerShell)'
        $coreLabel = 'removed Chroma 1.0.0 (PowerShell 7)'
        $lines | Should -Contain $desktopLabel
        $lines | Should -Contain $coreLabel
        @($lines | Where-Object { $_ -eq $desktopLabel }).Count | Should -Be 1
        @($lines | Where-Object { $_ -eq $coreLabel }).Count | Should -Be 1
        $lines[$lines.Count - 1] | Should -Be 'Run .\install.ps1 -Uninstall from the Chroma folder to finish.'
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
        Test-Path -LiteralPath $leftover | Should -BeTrue
    }

    It 'tells install.ps1 to close PowerShell windows and run uninstall again' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        $installText = [System.IO.File]::ReadAllText($script:InstallScript)
        $installText | Should -Match 'Uninstall-ChromaModule -RemoveThemes:\$RemoveThemes -FromInstallScript'
        # install.ps1 reloads the module, which clears a script-scoped hook.
        # The child sets that hook after import, then makes the same call.
        $manifest = Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')
        $runner = Join-Path $script:Lab 'install-close.ps1'
        $runnerLines = @(
            "Import-Module -Name '" + $manifest.Replace("'", "''") + "' -Force"
            "& (Get-Module Chroma) { `$script:ChromaInstallFault = 'state' }"
            'try {'
            '    Uninstall-ChromaModule -FromInstallScript'
            '}'
            'catch {'
            '    $code = 1'
            '    $loaded = Get-Module Chroma'
            '    if ($loaded) {'
            '        $code = & $loaded { param($Record) Get-ChromaErrorCode $Record } $_'
            '    }'
            '    if ($code -le 0) { $code = 3 }'
            '    $message = $_.Exception.Message'
            '    if (-not $message) { $message = [string]$_ }'
            '    if ($loaded) {'
            '        & $loaded { param($Text) Write-ChromaCliError -Message $Text } $message'
            '    }'
            '    exit $code'
            '}'
            'exit 0'
        )
        [System.IO.File]::WriteAllText($runner, (($runnerLines -join "`r`n") + "`r`n"))
        try {
            $start = New-Object System.Diagnostics.ProcessStartInfo
            $start.FileName = $script:InstallShell
            $start.Arguments = '-NoProfile -File "' + $runner + '"'
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.CreateNoWindow = $true
            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $start
            [void]$proc.Start()
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()
            $proc.WaitForExit()
            [void]$outTask.Wait()
            [void]$errTask.Wait()
            $proc.ExitCode | Should -Be 3
            $errText = ([string]$errTask.Result) -replace '\r?\n', ''
            $errText = $errText -replace ([string]([char]27) + '\[[0-9;]*m'), ''
            $errText | Should -Match 'Uninstall stopped'
            $errText | Should -Match 'Already changed: restored settings\.json, removed the profile line\.'
            $errText | Should -Not -Match 'restored the theme'
            $errText | Should -Not -Match 'removed Chroma state'
            $errText.EndsWith('Close every PowerShell window, then run .\install.ps1 -Uninstall again to finish.') | Should -BeTrue
            $errText | Should -Not -Match 'from the Chroma folder'
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
    }

    It 'names each half-deleted copy and keeps the other edition loadable' {
        chroma install -Json | Out-Null
        InModuleScope Chroma { $script:ChromaInstallFault = 'partial-delete' }
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        $desktopModule = Join-Path $script:DesktopModules 'Chroma'
        $leftovers = @(Get-ChildItem -LiteralPath $desktopModule -Force -Directory | Where-Object { $_.Name -like '.*.removing-*' })
        @($leftovers).Count | Should -Be 1
        $backup = $leftovers[0].FullName
        $note = "A partly removed copy is left at $backup. It's safe to delete."
        $closing = 'Run .\install.ps1 -Uninstall from the Chroma folder to finish.'
        $failed.error.EndsWith($note + ' ' + $closing) | Should -BeTrue
        $failed.error | Should -Not -Match 'Already changed'
        $failed.error | Should -Not -Match 'A complete copy is at'
        $failed.error | Should -Match ([regex]::Escape('module ' + (Join-Path $script:CoreModules 'Chroma')))
        $failed.error | Should -Not -Match ([regex]::Escape('module ' + $desktopModule))
        $failed.error | Should -Not -Match 'Close every PowerShell window'
        Test-Path -LiteralPath (Join-Path $backup '.chroma-partial') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $backup 'Chroma.psd1') | Should -BeFalse
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        $coreManifest = Get-ChromaInstalledManifest $script:CoreModules
        $coreManifest | Should -Not -BeNullOrEmpty
        $import = "Import-Module -Name '" + $coreManifest.Replace("'", "''") + "' -Force; if (-not (Get-Command chroma -ErrorAction SilentlyContinue)) { exit 1 }; exit 0"
        & $script:InstallShell -NoProfile -Command $import
        $LASTEXITCODE | Should -Be 0
        chroma install -Json | Out-Null
        $still = @(Get-ChildItem -LiteralPath $desktopModule -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.removing-*' })
        @($still).Count | Should -Be 0
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -Not -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -Not -BeNullOrEmpty
    }

    It 'reports a failed rename-back and leaves that copy under .removing-' {
        chroma install -Json | Out-Null
        InModuleScope Chroma { $script:ChromaInstallFault = 'partial-then-rename-back' }
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        $desktopModule = Join-Path $script:DesktopModules 'Chroma'
        $coreModule = Join-Path $script:CoreModules 'Chroma'
        $desktopLeft = @(Get-ChildItem -LiteralPath $desktopModule -Force -Directory | Where-Object { $_.Name -like '.*.removing-*' })
        $coreLeft = @(Get-ChildItem -LiteralPath $coreModule -Force -Directory | Where-Object { $_.Name -like '.*.removing-*' })
        @($desktopLeft).Count | Should -Be 1
        @($coreLeft).Count | Should -Be 1
        $half = $desktopLeft[0].FullName
        $stuck = $coreLeft[0].FullName
        Test-Path -LiteralPath (Join-Path $half 'Chroma.psd1') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $stuck 'Chroma.psd1') | Should -BeTrue
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
        $stuckLeaf = Split-Path -Leaf $stuck
        $stuckVersion = ''
        if ($stuckLeaf -match '^\.(.+)\.removing-') { $stuckVersion = $Matches[1] }
        $failed.error | Should -Match ([regex]::Escape("A partly removed copy is left at $half. It's safe to delete."))
        $failed.error | Should -Match ([regex]::Escape("A complete copy is at $stuck. Rename it to $stuckVersion to use it again."))
        $failed.error | Should -Not -Match ([regex]::Escape("A partly removed copy is left at $stuck"))
        $failed.error | Should -Not -Match ([regex]::Escape("A complete copy is at $half"))
        $failed.error | Should -Not -Match 'Already changed'
        $failed.error | Should -Not -Match 'Still in place: nothing'
        $failed.error | Should -Not -Match ('Still in place:.*' + [regex]::Escape($stuck))
        ([regex]::Matches($failed.error, [regex]::Escape($stuck))).Count | Should -Be 1
        $failed.error | Should -Not -Match ([regex]::Escape('module ' + $desktopModule))
        $failed.error.EndsWith('Run .\install.ps1 -Uninstall from the Chroma folder to finish.') | Should -BeTrue
        $failed.error | Should -Not -Match 'Close every PowerShell window'
        Test-Path -LiteralPath (Join-Path $half '.chroma-partial') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $stuck '.chroma-partial') | Should -BeFalse
        chroma install -Json | Out-Null
        Test-Path -LiteralPath $half | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $stuck 'Chroma.psd1') | Should -BeTrue
        $desktopGone = @(Get-ChildItem -LiteralPath $desktopModule -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.removing-*' })
        $coreKept = @(Get-ChildItem -LiteralPath $coreModule -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.removing-*' })
        @($desktopGone).Count | Should -Be 0
        @($coreKept).Count | Should -Be 1
        $coreKept[0].FullName | Should -Be $stuck
        $cleaned = chroma uninstall -Json | ConvertFrom-Json
        $cleaned.ok | Should -BeTrue
        $earlier = "A complete copy from an earlier uninstall is still at $stuck. Delete it, or rename it to $stuckVersion to use it again."
        $messages = @($cleaned.messages)
        $goneAt = [array]::IndexOf($messages, "Chroma is uninstalled. Your terminal was already back to how it was, so its settings weren't changed.")
        $earlierAt = [array]::IndexOf($messages, $earlier)
        $goneAt | Should -BeGreaterOrEqual 0
        $earlierAt | Should -BeGreaterThan $goneAt
        Test-Path -LiteralPath $half | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $stuck 'Chroma.psd1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $stuck '.chroma-partial') | Should -BeFalse
    }

    It 'names each edition in the Already changed sentence' {
        $desktop = Join-Path (Join-Path $script:DesktopModules 'Chroma') '1.0.0'
        $core = Join-Path (Join-Path $script:CoreModules 'Chroma') '1.0.0'
        $partial = Join-Path (Join-Path $script:DesktopModules 'Chroma') '.1.0.0.removing-abc'
        $text = InModuleScope Chroma -Parameters @{ DesktopPath = $desktop; CorePath = $core; PartialPath = $partial } {
            $changed = @(Get-ChromaUninstallDoneLines -RemovedVersions @($DesktopPath, $CorePath))
            Format-ChromaUninstallStopped -Changed $changed -Left @() -Partial @($PartialPath) -Complete @() -FromInstallScript $false
        }
        $text | Should -Match 'Already changed: removed Chroma 1\.0\.0 \(Windows PowerShell\), removed Chroma 1\.0\.0 \(PowerShell 7\)\.'
        $text | Should -Not -Match 'removed module '
        $text | Should -Not -Match 'removed Chroma state'
        $text | Should -Not -Match 'restored the theme'
    }

    It 'matches Still in place to the copy version folder, not the module root' {
        $module = Join-Path (Join-Path $script:Lab 'still-place') 'Chroma'
        $partial = Join-Path $module '.1.0.0.removing-abc'
        $version = Join-Path $module '1.0.0'
        $named = InModuleScope Chroma -Parameters @{ VersionPath = $version; CopyPath = $partial } {
            $versionText = Format-ChromaUninstallStopped -Changed @() -Left @($VersionPath, ('module ' + $VersionPath)) -Partial @($CopyPath) -Complete @() -FromInstallScript $false
            $versionText
        }
        $named | Should -Not -Match 'Still in place'
        $named | Should -Match 'A partly removed copy is left at'
        # The module root can still hold another version, so it stays in the sentence.
        $root = InModuleScope Chroma -Parameters @{ ModulePath = $module; CopyPath = $partial } {
            Format-ChromaUninstallStopped -Changed @() -Left @('module ' + $ModulePath) -Partial @() -Complete @($CopyPath) -FromInstallScript $false
        }
        $root | Should -Match ('Still in place: ' + [regex]::Escape('module ' + $module) + '\.')
        $root | Should -Match ([regex]::Escape('A complete copy is at ' + $partial + '. Rename it to 1.0.0 to use it again.'))
        ([regex]::Matches($root, [regex]::Escape($partial))).Count | Should -Be 1
        $checks = @(InModuleScope Chroma -Parameters @{ ModulePath = $module; VersionPath = $version; CopyPath = $partial } {
            (Test-ChromaLeftNamesCopy -Item ('module ' + $ModulePath) -CopyPath $CopyPath)
            (Test-ChromaLeftNamesCopy -Item $VersionPath -CopyPath $CopyPath)
            (Test-ChromaLeftNamesCopy -Item ('module ' + $VersionPath) -CopyPath $CopyPath)
        })
        $checks[0] | Should -BeFalse
        $checks[1] | Should -BeTrue
        $checks[2] | Should -BeTrue
    }

    It 'deletes a leftover removing folder on the next uninstall' {
        chroma install -Json | Out-Null
        InModuleScope Chroma { $script:ChromaInstallFault = 'partial-delete' }
        try { chroma uninstall -Json | Out-Null }
        finally { InModuleScope Chroma { $script:ChromaInstallFault = '' } }
        $again = chroma uninstall -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        foreach ($modules in @($script:DesktopModules, $script:CoreModules)) {
            $root = Join-Path $modules 'Chroma'
            if (-not (Test-Path -LiteralPath $root)) { continue }
            $left = @(Get-ChildItem -LiteralPath $root -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '.*.removing-*' })
            @($left).Count | Should -Be 0
        }
        (Get-ChromaInstalledManifest $script:DesktopModules) | Should -BeNullOrEmpty
        (Get-ChromaInstalledManifest $script:CoreModules) | Should -BeNullOrEmpty
    }

    It 'says imported themes were removed when state deletion fails afterward' {
        chroma import (Join-Path $script:Repo 'tests/fixtures/valid/colors-only.json') -Json | Out-Null
        chroma install -Json | Out-Null
        $library = Join-Path $env:CHROMA_HOME 'themes'
        Test-Path -LiteralPath $library | Should -BeTrue
        InModuleScope Chroma { $script:ChromaInstallFault = 'state' }
        try {
            $failed = chroma uninstall -RemoveThemes -Json | ConvertFrom-Json
            $failed.ok | Should -BeFalse
            $failed.error | Should -Match 'Already changed: removed imported themes'
            $failed.error.EndsWith('Run .\install.ps1 -Uninstall from the Chroma folder to finish.') | Should -BeTrue
            Test-Path -LiteralPath $library | Should -BeFalse
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
    }

    It 'uses step labels when undo throws partway through uninstall' {
        chroma install -Json | Out-Null
        chroma apply ember -Json | Out-Null
        Mock Restore-ChromaTheme -ModuleName Chroma -MockWith {
            $path = $env:CHROMA_SETTINGS_PATH
            $text = [System.IO.File]::ReadAllText($path)
            [System.IO.File]::WriteAllText($path, ($text + ' '))
            throw 'undo stopped halfway'
        }
        $failed = chroma uninstall -Json | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        $failed.error | Should -Match 'Uninstall stopped'
        $failed.error | Should -Match 'Already changed: restored settings\.json\.'
        $failed.error | Should -Not -Match ('Already changed:.*' + [regex]::Escape($env:CHROMA_SETTINGS_PATH))
    }

    It 'prints an earlier complete copy after Install-ChromaModule -Uninstall' {
        chroma install -Json | Out-Null
        $coreModule = Join-Path $script:CoreModules 'Chroma'
        $stuckVersion = '1.0.0'
        $stuck = Join-Path $coreModule ('.' + $stuckVersion + '.removing-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $stuck | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $stuck 'Chroma.psd1'), 'kept')
        $text = @(Install-ChromaModule -Uninstall) -join "`n"
        $expected = "A complete copy from an earlier uninstall is still at $stuck. Delete it, or rename it to $stuckVersion to use it again."
        # Host output wraps the sentence. The words stay in order.
        ($text -replace '\s+', ' ') | Should -Match ([regex]::Escape($expected))
        Test-Path -LiteralPath (Join-Path $stuck 'Chroma.psd1') | Should -BeTrue
        $again = Install-ChromaModule -Uninstall -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        @($again.messages) | Should -Contain $expected
        Test-Path -LiteralPath (Join-Path $stuck 'Chroma.psd1') | Should -BeTrue
    }

    It 'keeps Still in place when PowerShell 7 still has a loadable version' {
        chroma install -Json | Out-Null
        $coreModule = Join-Path $script:CoreModules 'Chroma'
        $desktopModule = Join-Path $script:DesktopModules 'Chroma'
        Copy-Item -LiteralPath (Join-Path $coreModule '1.0.0') -Destination (Join-Path $coreModule '0.9.0') -Recurse
        InModuleScope Chroma { $script:ChromaInstallFault = 'partial-then-rename-back' }
        try {
            $failed = chroma uninstall -Json | ConvertFrom-Json
        }
        finally {
            InModuleScope Chroma { $script:ChromaInstallFault = '' }
        }
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 3
        $failed.error | Should -Match 'Still in place:'
        $failed.error | Should -Match ([regex]::Escape('module ' + $coreModule))
        $failed.error | Should -Not -Match ([regex]::Escape('module ' + $desktopModule))
        $failed.error | Should -Match 'A complete copy is at'
        $failed.error | Should -Match 'A partly removed copy is left at'
        $manifest = Get-ChromaInstalledManifest $script:CoreModules
        $manifest | Should -Not -BeNullOrEmpty
        $import = "Import-Module -Name '" + $manifest.Replace("'", "''") + "' -Force; if (-not (Get-Command chroma -ErrorAction SilentlyContinue)) { exit 1 }; exit 0"
        & $script:InstallShell -NoProfile -Command $import
        $LASTEXITCODE | Should -Be 0
    }

    It 'picks the update line from PSGetModuleInfo.xml' {
        $fixture = Join-Path $script:Repo (Join-Path 'tests' (Join-Path 'fixtures' 'psgetmoduleinfo'))
        $root = Join-Path $script:Lab 'update-hint'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $lines = InModuleScope Chroma -Parameters @{ Root = $root; Fixture = $fixture } {
            param($Root, $Fixture)
            $saved = $script:ChromaModuleRoot
            $found = New-Object System.Collections.Generic.List[string]
            try {
                $script:ChromaModuleRoot = $Root
                $found.Add((Get-ChromaInstallUpdateLine))
                Copy-Item -LiteralPath (Join-Path $Fixture 'psresourceget.xml') -Destination (Join-Path $Root 'PSGetModuleInfo.xml') -Force
                $found.Add((Get-ChromaInstallUpdateLine))
                Copy-Item -LiteralPath (Join-Path $Fixture 'powershellget2.xml') -Destination (Join-Path $Root 'PSGetModuleInfo.xml') -Force
                $found.Add((Get-ChromaInstallUpdateLine))
                $utf8 = New-Object System.Text.UTF8Encoding $false
                [System.IO.File]::WriteAllText((Join-Path $Root 'PSGetModuleInfo.xml'), '<Objs><S>PowerShellGet 1.0.0.1</S></Objs>', $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                $big = Join-Path $Root 'PSGetModuleInfo.xml'
                $payload = 'PSResourceGet ' + ('x' * 70000)
                [System.IO.File]::WriteAllText($big, $payload, $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                $prefix = 'PSResourceGet.UtilClasses '
                $exact = $prefix + ('y' * (65536 - $prefix.Length))
                if ($exact.Length -ne 65536) { throw 'boundary length was not 65536' }
                [System.IO.File]::WriteAllText($big, $exact, $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                $over = New-Object 'byte[]' 65537
                for ($i = 0; $i -lt $prefix.Length; $i++) { $over[$i] = [byte][char]$prefix[$i] }
                [System.IO.File]::WriteAllBytes($big, $over)
                $found.Add((Get-ChromaInstallUpdateLine))
                Remove-Item -LiteralPath $big -Force
                New-Item -ItemType Directory -Path $big | Out-Null
                $found.Add((Get-ChromaInstallUpdateLine))
                Remove-Item -LiteralPath $big -Recurse -Force
                New-Item -ItemType Directory -Path (Join-Path $Root '.git') | Out-Null
                $found.Add((Get-ChromaInstallUpdateLine))
                $parentGit = Join-Path (Split-Path -Parent $Root) '.git'
                $madeParent = $false
                if (-not (Test-Path -LiteralPath $parentGit)) {
                    New-Item -ItemType Directory -Path $parentGit | Out-Null
                    $madeParent = $true
                }
                $found.Add((Get-ChromaInstallUpdateLine))
                if ($madeParent) { Remove-Item -LiteralPath $parentGit -Recurse -Force }
                $mini = Join-Path $Root 'mini-repo'
                New-Item -ItemType Directory -Path (Join-Path $mini '.git') -Force | Out-Null
                New-Item -ItemType Directory -Path (Join-Path $mini 'Chroma') -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $mini 'install.ps1'), "# install`n", $utf8)
                $script:ChromaModuleRoot = Join-Path $mini 'Chroma'
                $found.Add((Get-ChromaInstallUpdateLine))
            }
            finally {
                $script:ChromaModuleRoot = $saved
            }
            return @($found.ToArray())
        }
        $lines[0] | Should -Be 'To update, get the latest Chroma the same way you got this copy, then run chroma install.'
        $lines[1] | Should -Be 'To update, run Update-PSResource Chroma.'
        $lines[2] | Should -Be 'To update, run Update-Module Chroma.'
        $lines[3] | Should -Be 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
        $lines[4] | Should -Be 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
        $lines[5] | Should -Be 'To update, run Update-PSResource Chroma.'
        $lines[6] | Should -Be 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
        $lines[7] | Should -Be 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
        $lines[8] | Should -Be 'To update, get the latest Chroma the same way you got this copy, then run chroma install.'
        $lines[9] | Should -Be 'To update, get the latest Chroma the same way you got this copy, then run chroma install.'
        $lines[10] | Should -Be 'To update, run git pull in your Terminus-Chroma folder, then .\install.ps1'
    }

    It 'does not read a linked or special PSGetModuleInfo.xml' {
        $root = Join-Path $script:Lab 'update-hint-link'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $small = Join-Path $root 'small.xml'
        $large = Join-Path $root 'large.xml'
        [System.IO.File]::WriteAllText($small, '<Objs>PSResourceGet</Objs>', $utf8)
        [System.IO.File]::WriteAllText($large, ('PSResourceGet ' + ('x' * 70000)), $utf8)
        $either = 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
        $linked = InModuleScope Chroma -Parameters @{ Root = $root; Small = $small; Large = $large } {
            param($Root, $Small, $Large)
            $saved = $script:ChromaModuleRoot
            $result = New-Object System.Collections.Generic.List[string]
            $script:ChromaModuleRoot = $Root
            try {
                $smallLink = Join-Path $Root 'PSGetModuleInfo.xml'
                try {
                    New-Item -ItemType SymbolicLink -Path $smallLink -Target $Small -ErrorAction Stop | Out-Null
                }
                catch {
                    return @('skip')
                }
                $result.Add((Get-ChromaInstallUpdateLine))
                Remove-Item -LiteralPath $smallLink -Force
                New-Item -ItemType SymbolicLink -Path $smallLink -Target $Large -ErrorAction Stop | Out-Null
                $result.Add((Get-ChromaInstallUpdateLine))
                Remove-Item -LiteralPath $smallLink -Force
            }
            finally {
                $script:ChromaModuleRoot = $saved
            }
            return @($result.ToArray())
        }
        if ($linked.Count -eq 1 -and $linked[0] -eq 'skip') {
            Set-ItResult -Skipped -Because 'this shell cannot create a symlink'
            return
        }
        $linked[0] | Should -Be $either
        $linked[1] | Should -Be $either
        if ($env:OS -eq 'Windows_NT') { return }
        $fifo = Join-Path $root 'PSGetModuleInfo.xml'
        & mkfifo $fifo
        $timed = InModuleScope Chroma -Parameters @{ Root = $root } {
            param($Root)
            $saved = $script:ChromaModuleRoot
            $script:ChromaModuleRoot = $Root
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $line = Get-ChromaInstallUpdateLine
            }
            finally {
                $script:ChromaModuleRoot = $saved
                $sw.Stop()
            }
            return @($line, [string]$sw.ElapsedMilliseconds)
        }
        $timed[0] | Should -Be $either
        [int]$timed[1] | Should -BeLessThan 2000
    }

    It 'keeps settings backups unless -RemoveBackups is set' {
        chroma install -Json | Out-Null
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        $backups = @(Get-ChildItem -LiteralPath $backupDir -File)
        $backups.Count | Should -BeGreaterThan 0
        $planned = chroma uninstall -RemoveBackups -WhatIf -Json | ConvertFrom-Json
        $planned.whatIf | Should -BeTrue
        $planText = @($planned.plan) -join "`n"
        foreach ($backup in $backups) {
            $planText | Should -Match ([regex]::Escape($backup.FullName))
        }
        @(Get-ChildItem -LiteralPath $backupDir -File).Count | Should -Be $backups.Count
        $kept = chroma uninstall -Json | ConvertFrom-Json
        $kept.ok | Should -BeTrue
        (@($kept.messages) -join "`n") | Should -Match ([regex]::Escape("Kept Chroma's backups of settings.json and your PowerShell profiles in '" + $backupDir + "'. Delete that folder if you don't need them."))
        @(Get-ChildItem -LiteralPath $backupDir -File).Count | Should -BeGreaterThan 0
        chroma install -Json | Out-Null
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $again = @(Get-ChildItem -LiteralPath $backupDir -File)
        $again.Count | Should -BeGreaterThan 0
        $removed = chroma uninstall -RemoveBackups -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        (@($removed.messages) -join "`n") | Should -Not -Match 'Kept Chroma''s backups'
        (@($removed.messages) -join "`n") | Should -Match 'Deleted \d+ backups?\.'
        $removed.removedBackups.count | Should -BeGreaterThan 0
        @($removed.removedBackups.paths).Count | Should -Be $removed.removedBackups.count
        @(Get-ChildItem -LiteralPath $backupDir -Force -ErrorAction SilentlyContinue).Count | Should -BeGreaterThan 0
        (@($removed.messages) -join "`n") | Should -Match "Kept the \d+ backups? this uninstall just made, in '"
    }

    It 'leaves non-backup files in place when -RemoveBackups is set' {
        chroma install -Json | Out-Null
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        $stray = Join-Path $backupDir 'notes.txt'
        [System.IO.File]::WriteAllText($stray, 'keep', $script:Utf8)
        $planned = chroma uninstall -RemoveBackups -WhatIf -Json | ConvertFrom-Json
        $planText = @($planned.plan) -join "`n"
        $planText | Should -Not -Match 'notes\.txt'
        $planText | Should -Match 'Delete backup'
        $removed = chroma uninstall -RemoveBackups -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        (@($removed.messages) -join "`n") | Should -Match 'Deleted \d+ backups?\.'
        (@($removed.messages) -join "`n") | Should -Not -Match 'Kept Chroma''s backups'
        Test-Path -LiteralPath $stray | Should -BeTrue
        $left = @(Get-ChildItem -LiteralPath $backupDir -Force -File)
        $left.Count | Should -BeGreaterThan 1
        @($left | ForEach-Object { $_.Name }) | Should -Contain 'notes.txt'
        (@($removed.messages) -join "`n") | Should -Match "Kept the \d+ backups? this uninstall just made, in '"
    }

    It 'prints only the empty count line when -RemoveBackups has nothing to delete' {
        $removed = chroma uninstall -RemoveBackups -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        @($removed.messages) | Should -Contain 'There were no backups to delete.'
        (@($removed.messages) -join "`n") | Should -Not -Match 'Kept Chroma''s backups'
        $removed.removedBackups.count | Should -Be 0
        @($removed.removedBackups.paths).Count | Should -Be 0
    }

    It 'does not follow a linked backups folder when -RemoveBackups is set' {
        chroma install -Json | Out-Null
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        $target = Join-Path $script:Lab 'backup-target'
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
        Move-Item -LiteralPath $backupDir -Destination $target
        try {
            New-Item -ItemType SymbolicLink -Path $backupDir -Target $target -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this shell cannot create a symlink'
            return
        }
        $marker = Join-Path $target 'leave-me.txt'
        [System.IO.File]::WriteAllText($marker, 'keep', $script:Utf8)
        $before = @{}
        foreach ($file in @(Get-ChildItem -LiteralPath $target -Force -File)) {
            $before[$file.Name] = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file.FullName))
        }
        $line = "Didn't delete the backups in '" + $backupDir + "', because that folder is a link to another location."
        $plannedText = @(chroma uninstall -RemoveBackups -WhatIf)
        $LASTEXITCODE | Should -Be 0
        (@($plannedText) -join "`n") | Should -Match ([regex]::Escape($line))
        (@($plannedText) -join "`n") | Should -Not -Match 'Delete backup'
        $planned = chroma uninstall -RemoveBackups -WhatIf -Json | ConvertFrom-Json
        $planned.whatIf | Should -BeTrue
        $planned.code | Should -Be 0
        (@($planned.plan) -join "`n") | Should -Not -Match 'Delete backup'
        @($planned.warnings | ForEach-Object { [string]$_ }) | Should -Contain $line
        $removed = chroma uninstall -RemoveBackups -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        $removed.code | Should -Be 0
        @($removed.warnings | ForEach-Object { [string]$_ }) | Should -Contain $line
        @($removed.messages | ForEach-Object { [string]$_ }) | Should -Contain $line
        (@($removed.messages) -join "`n") | Should -Not -Match 'Deleted '
        (@($removed.messages) -join "`n") | Should -Not -Match 'chroma:'
        foreach ($name in @($before.Keys)) {
            $path = Join-Path $target $name
            Test-Path -LiteralPath $path | Should -BeTrue
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($path)) | Should -Be $before[$name]
        }
    }

    It 'keeps a linked backups folder on a plain uninstall' {
        chroma install -Json | Out-Null
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        $target = Join-Path $script:Lab 'plain-backup-target'
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
        Move-Item -LiteralPath $backupDir -Destination $target
        try {
            New-Item -ItemType SymbolicLink -Path $backupDir -Target $target -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this shell cannot create a symlink'
            return
        }
        $line = "Kept Chroma's backups of settings.json and your PowerShell profiles in '" + $backupDir + "', which is a link to another location."
        $kept = chroma uninstall -Json | ConvertFrom-Json
        $kept.ok | Should -BeTrue
        @($kept.messages | ForEach-Object { [string]$_ }) | Should -Contain $line
        Test-Path -LiteralPath (Join-Path $target 'leave-me.txt') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $target -Force -File).Count | Should -BeGreaterThan 0
    }

    It 'names the Chroma home when that directory is the link' {
        $real = Join-Path $script:Lab 'real-chroma-home'
        $linked = Join-Path $script:Lab 'linked-chroma-home'
        if (Test-Path -LiteralPath $real) { Remove-Item -LiteralPath $real -Recurse -Force }
        New-Item -ItemType Directory -Path (Join-Path $real 'backups') -Force | Out-Null
        $backup = Join-Path $real 'backups/20240101T000000000Z-keep.json'
        [System.IO.File]::WriteAllText($backup, 'keep', $script:Utf8)
        try {
            New-Item -ItemType SymbolicLink -Path $linked -Target $real -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this shell cannot create a symlink'
            return
        }
        $savedHome = $env:CHROMA_HOME
        try {
            $env:CHROMA_HOME = $linked
            $backups = Join-Path $linked 'backups'
            $line = "Didn't delete the backups in '" + $backups + "', because '" + $linked + "' is a link to another location."
            $removed = chroma uninstall -RemoveBackups -Json | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            @($removed.warnings | ForEach-Object { [string]$_ }) | Should -Contain $line
            @($removed.messages | ForEach-Object { [string]$_ }) | Should -Contain $line
            Test-Path -LiteralPath $backup | Should -BeTrue
        }
        finally {
            $env:CHROMA_HOME = $savedHome
        }
    }

    It 'reads a hard-linked PSGetModuleInfo.xml as a regular file' {
        $root = Join-Path $script:Lab 'hardlink-xml'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $real = Join-Path $root 'source.xml'
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($real, '<Objs>PSResourceGet.UtilClasses</Objs>', $utf8)
        $link = Join-Path $root 'PSGetModuleInfo.xml'
        try {
            New-Item -ItemType HardLink -Path $link -Target $real -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this shell cannot create a hard link'
            return
        }
        $line = InModuleScope Chroma -Parameters @{ Root = $root } {
            param($Root)
            $saved = $script:ChromaModuleRoot
            try {
                $script:ChromaModuleRoot = $Root
                $item = Get-Item -LiteralPath (Join-Path $Root 'PSGetModuleInfo.xml') -Force
                if (Test-ChromaItemIsLink $item) { return 'linked' }
                return (Get-ChromaInstallUpdateLine)
            }
            finally { $script:ChromaModuleRoot = $saved }
        }
        $line | Should -Be 'To update, run Update-PSResource Chroma.'
    }

    It 'reads a cloud reparse tag and refuses other reparse tags' {
        $root = Join-Path $script:Lab 'reparse-tag'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText((Join-Path $root 'PSGetModuleInfo.xml'), '<Objs>PSResourceGet.UtilClasses</Objs>', $utf8)
        $file = Join-Path $root 'PSGetModuleInfo.xml'
        $read = 'To update, run Update-PSResource Chroma.'
        # A refused reparse point is not opened. The file is still present, so
        # the hint is the two-tool line, the same as a symlink or a FIFO.
        $either = 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
        foreach ($case in @(
                @{ Tag = [uint32]'0x9000001A'; Link = $false; Line = $read },
                @{ Tag = [uint32]'0x9000101A'; Link = $false; Line = $read },
                @{ Tag = [uint32]'0x9000F01A'; Link = $false; Line = $read },
                @{ Tag = [uint32]'0xA000000C'; Link = $true; Line = $either },
                @{ Tag = [uint32]'0xA0000003'; Link = $true; Line = $either },
                @{ Tag = [uint32]'0x80000017'; Link = $true; Line = $either }
            )) {
            $seen = InModuleScope Chroma -Parameters @{ Root = $root; File = $file; Tag = [int64]$case.Tag } {
                param($Root, $File, $Tag)
                $saved = $script:ChromaModuleRoot
                $script:ChromaReparseCase = [uint32]$Tag
                Mock Get-ChromaReparseTag { return [uint32]$script:ChromaReparseCase }
                try {
                    $script:ChromaModuleRoot = $Root
                    $item = Get-Item -LiteralPath $File -Force
                    return [pscustomobject]@{
                        Link = [bool](Test-ChromaItemIsLink $item)
                        Line = [string](Get-ChromaInstallUpdateLine)
                    }
                }
                finally { $script:ChromaModuleRoot = $saved }
            }
            $seen.Link | Should -Be $case.Link
            $seen.Line | Should -Be $case.Line
        }
    }

    It 'does not copy Gallery metadata into the other edition' {
        $source = Join-Path $script:Lab 'gallery-source'
        if (Test-Path -LiteralPath $source) { Remove-Item -LiteralPath $source -Recurse -Force }
        Copy-Item -LiteralPath (Join-Path $script:Repo 'Chroma') -Destination $source -Recurse
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $info = Join-Path $source 'PSGetModuleInfo.xml'
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/psresourceget.xml') -Destination $info
        $scriptInfos = Join-Path $source 'InstalledScriptInfos'
        New-Item -ItemType Directory -Path $scriptInfos | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $scriptInfos 'Chroma.xml'), '<script/>', $utf8)
        $docs = Join-Path $script:Lab 'gallery-copy-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $env:CHROMA_DOCUMENTS = $docs
            Install-ChromaModule -SourceRoot $source -Json | Out-Null
            $desktop = Join-Path $docs 'WindowsPowerShell/Modules/Chroma/1.0.0'
            Test-Path -LiteralPath (Join-Path $desktop 'PSGetModuleInfo.xml') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $desktop 'InstalledScriptInfos') | Should -BeFalse
            $markerPath = Join-Path $desktop '.chroma-copied-from.json'
            Test-Path -LiteralPath $markerPath | Should -BeTrue
            $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
            $marker.kind | Should -Be 'psresourceget'
            $hint = InModuleScope Chroma -Parameters @{ Root = $desktop } {
                param($Root)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $hint | Should -Be 'To update, open PowerShell 7 and run Update-PSResource Chroma, then chroma install.'
            $sourceHint = InModuleScope Chroma -Parameters @{ Root = $source } {
                param($Root)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $sourceHint | Should -Be 'To update, run Update-PSResource Chroma.'
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
    }

    It 'keeps a running PSResourceGet copy on the Update-PSResource line' {
        $running = Join-Path $script:Lab 'switch-psr-running'
        $docs = Join-Path $script:Lab 'switch-psr-docs'
        if (Test-Path -LiteralPath $running) { Remove-Item -LiteralPath $running -Recurse -Force }
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        Copy-Item -LiteralPath (Join-Path $script:Repo 'Chroma') -Destination $running -Recurse
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/psresourceget.xml') -Destination (Join-Path $running 'PSGetModuleInfo.xml')
        $core = Join-Path $docs 'PowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path (Split-Path -Parent $core) -Force | Out-Null
        Copy-Item -LiteralPath $running -Destination $core -Recurse
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $result = InModuleScope Chroma -Parameters @{ Root = $core; Docs = $docs; Content = $script:Repo } {
                param($Root, $Docs, $Content)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    $env:CHROMA_DOCUMENTS = $Docs
                    return (Install-ChromaModule -SourceRoot $Root -ContentRoot $Content -Json | ConvertFrom-Json)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $result.ok | Should -BeTrue
            $blob = @($result.messages) -join "`n"
            $blob | Should -Match 'PowerShell 7 already has version 1\.0\.0 \(running copy\)\.'
            $blob | Should -Match 'To update, run Update-PSResource Chroma\.'
            $blob | Should -Not -Match 'Left PowerShell 7'
            $result.update | Should -Be 'To update, run Update-PSResource Chroma.'
            $result.PSObject.Properties.Name | Should -Not -Contain 'warnings'
            $desktop = Join-Path $docs 'WindowsPowerShell/Modules/Chroma/1.0.0'
            $marker = Get-Content -LiteralPath (Join-Path $desktop '.chroma-copied-from.json') -Raw | ConvertFrom-Json
            $marker.kind | Should -Be 'psresourceget'
            $copyLine = InModuleScope Chroma -Parameters @{ Root = $desktop } {
                param($Root)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $copyLine | Should -Be 'To update, open PowerShell 7 and run Update-PSResource Chroma, then chroma install.'
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
    }

    It 'keeps a running PowerShellGet copy on the Update-Module line' {
        $running = Join-Path $script:Lab 'switch-psget2-running'
        $docs = Join-Path $script:Lab 'switch-psget2-docs'
        if (Test-Path -LiteralPath $running) { Remove-Item -LiteralPath $running -Recurse -Force }
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        Copy-Item -LiteralPath (Join-Path $script:Repo 'Chroma') -Destination $running -Recurse
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/powershellget2.xml') -Destination (Join-Path $running 'PSGetModuleInfo.xml')
        $core = Join-Path $docs 'PowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path (Split-Path -Parent $core) -Force | Out-Null
        Copy-Item -LiteralPath $running -Destination $core -Recurse
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $result = InModuleScope Chroma -Parameters @{ Root = $core; Docs = $docs; Content = $script:Repo } {
                param($Root, $Docs, $Content)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    $env:CHROMA_DOCUMENTS = $Docs
                    return (Install-ChromaModule -SourceRoot $Root -ContentRoot $Content -Json | ConvertFrom-Json)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $result.ok | Should -BeTrue
            $blob = @($result.messages) -join "`n"
            $blob | Should -Match 'PowerShell 7 already has version 1\.0\.0 \(running copy\)\.'
            $blob | Should -Match 'To update, run Update-Module Chroma\.'
            $blob | Should -Not -Match 'Left '
            $result.update | Should -Be 'To update, run Update-Module Chroma.'
            $result.PSObject.Properties.Name | Should -Not -Contain 'warnings'
            $desktop = Join-Path $docs 'WindowsPowerShell/Modules/Chroma/1.0.0'
            $marker = Get-Content -LiteralPath (Join-Path $desktop '.chroma-copied-from.json') -Raw | ConvertFrom-Json
            $marker.kind | Should -Be 'powershellget'
            $copyLine = InModuleScope Chroma -Parameters @{ Root = $desktop } {
                param($Root)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $copyLine | Should -Be 'To update, open PowerShell 7 and run Update-Module Chroma, then chroma install.'
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
    }

    It 'does not write a version beside another Gallery version' {
        $source = Join-Path $script:Lab 'gallery-sibling-source'
        $docs = Join-Path $script:Lab 'gallery-sibling-docs'
        if (Test-Path -LiteralPath $source) { Remove-Item -LiteralPath $source -Recurse -Force }
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        Copy-Item -LiteralPath (Join-Path $script:Repo 'Chroma') -Destination $source -Recurse
        $manifest = Join-Path $source 'Chroma.psd1'
        $manifestText = [System.IO.File]::ReadAllText($manifest)
        $manifestText = $manifestText.Replace("ModuleVersion     = '1.0.0'", "ModuleVersion     = '1.0.1'")
        [System.IO.File]::WriteAllText($manifest, $manifestText, $script:Utf8)
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/psresourceget.xml') -Destination (Join-Path $source 'PSGetModuleInfo.xml')
        $older = Join-Path $docs 'PowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path $older -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $older 'sentinel.txt'), 'ps7-gallery-1.0.0', $script:Utf8)
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/psresourceget.xml') -Destination (Join-Path $older 'PSGetModuleInfo.xml')
        $before = (Get-FileHash -LiteralPath (Join-Path $older 'sentinel.txt') -Algorithm SHA256).Hash
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $result = Install-ChromaModule -SourceRoot $source -Json | ConvertFrom-Json
            $result.ok | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $docs 'PowerShell/Modules/Chroma/1.0.1') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $older 'sentinel.txt') | Should -BeTrue
            (Get-FileHash -LiteralPath (Join-Path $older 'sentinel.txt') -Algorithm SHA256).Hash | Should -Be $before
            $desktop = Join-Path $docs 'WindowsPowerShell/Modules/Chroma/1.0.1'
            Test-Path -LiteralPath (Join-Path $desktop 'Chroma.psd1') | Should -BeTrue
            $marker = Get-Content -LiteralPath (Join-Path $desktop '.chroma-copied-from.json') -Raw | ConvertFrom-Json
            $marker.kind | Should -Be 'psresourceget'
            $left = "Left PowerShell 7's copy of Chroma as it is, because it was installed from the PowerShell Gallery. To update it, open PowerShell 7 and run Update-PSResource Chroma."
            @($result.messages) | Should -Contain $left
            @($result.warnings) | Should -Contain $left
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
    }

    It 'leaves a Gallery edition folder byte-identical' {
        function Get-ChromaTreeHash {
            param([string]$Folder)
            if (-not (Test-Path -LiteralPath $Folder)) { return '' }
            $rows = New-Object System.Collections.Generic.List[string]
            foreach ($file in @(Get-ChildItem -LiteralPath $Folder -Recurse -Force -File | Sort-Object FullName)) {
                $rows.Add($file.FullName.Substring($Folder.Length) + ':' + (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)
            }
            return ([string]::Join("`n", $rows.ToArray()))
        }
        $source = Join-Path $script:Lab 'gallery-skip-source'
        if (Test-Path -LiteralPath $source) { Remove-Item -LiteralPath $source -Recurse -Force }
        Copy-Item -LiteralPath (Join-Path $script:Repo 'Chroma') -Destination $source -Recurse
        $docs = Join-Path $script:Lab 'gallery-skip-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $core = Join-Path $docs 'PowerShell/Modules/Chroma/1.0.0'
        $desktop = Join-Path $docs 'WindowsPowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path $core -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $core 'sentinel.txt'), 'ps7-gallery', $utf8)
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/psresourceget.xml') -Destination (Join-Path $core 'PSGetModuleInfo.xml')
        $before = Get-ChromaTreeHash $core
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $planned = Install-ChromaModule -SourceRoot $source -Json -WhatIf | ConvertFrom-Json
            $planned.whatIf | Should -BeTrue
            (Get-ChromaTreeHash $core) | Should -Be $before
            Test-Path -LiteralPath (Join-Path $desktop 'Chroma.psd1') | Should -BeFalse
            $result = Install-ChromaModule -SourceRoot $source -Json | ConvertFrom-Json
            $result.ok | Should -BeTrue
            $result.code | Should -Be 0
            $LASTEXITCODE | Should -Be 0
            (Get-ChromaTreeHash $core) | Should -Be $before
            Test-Path -LiteralPath (Join-Path $desktop 'Chroma.psd1') | Should -BeTrue
            $left = "Left PowerShell 7's copy of Chroma as it is, because it was installed from the PowerShell Gallery. To update it, open PowerShell 7 and run Update-PSResource Chroma."
            @($result.messages) | Should -Contain $left
            @($result.warnings) | Should -Contain $left
            @($result.installed) | Should -Not -Contain $core
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $desktop -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $desktop 'sentinel.txt'), 'ps51-gallery', $utf8)
        Copy-Item -LiteralPath (Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/powershellget2.xml') -Destination (Join-Path $desktop 'PSGetModuleInfo.xml')
        $beforeDesktop = Get-ChromaTreeHash $desktop
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $reverse = Install-ChromaModule -SourceRoot $source -Json | ConvertFrom-Json
            $reverse.ok | Should -BeTrue
            (Get-ChromaTreeHash $desktop) | Should -Be $beforeDesktop
            Test-Path -LiteralPath (Join-Path $core 'Chroma.psd1') | Should -BeTrue
            $left51 = "Left Windows PowerShell 5.1's copy of Chroma as it is, because it was installed from the PowerShell Gallery. To update it, open Windows PowerShell 5.1 and run Update-Module Chroma."
            @($reverse.messages) | Should -Contain $left51
            @($reverse.warnings) | Should -Contain $left51
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        $unknown = Join-Path $docs 'PowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path $unknown -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $unknown 'PSGetModuleInfo.xml'), '<Objs><S>not a gallery type</S></Objs>', $utf8)
        [System.IO.File]::WriteAllText((Join-Path $unknown 'sentinel.txt'), 'replace-me', $utf8)
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $updated = Install-ChromaModule -SourceRoot $source -Json | ConvertFrom-Json
            $updated.ok | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $unknown 'sentinel.txt') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $unknown 'Chroma.psd1') | Should -BeTrue
            (@($updated.messages) -join "`n") | Should -Not -Match 'Left PowerShell 7'
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
        $either = InModuleScope Chroma { Get-ChromaGalleryUpdateCommand -Kind 'unknown' }
        $either | Should -Be 'Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module'
    }

    It 'writes a git marker for a checkout and the same-way line otherwise' {
        $repo = Join-Path $script:Lab 'git-source'
        if (Test-Path -LiteralPath $repo) { Remove-Item -LiteralPath $repo -Recurse -Force }
        New-Item -ItemType Directory -Path (Join-Path $repo '.git') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $repo 'install.ps1'), "# install`n", (New-Object System.Text.UTF8Encoding $false))
        Copy-Item -LiteralPath (Join-Path $script:Repo 'Chroma') -Destination (Join-Path $repo 'Chroma') -Recurse
        $docs = Join-Path $script:Lab 'git-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $env:CHROMA_DOCUMENTS = $docs
            Install-ChromaModule -SourceRoot (Join-Path $repo 'Chroma') -ContentRoot $script:Repo -Json | Out-Null
            foreach ($edition in @('WindowsPowerShell', 'PowerShell')) {
                $markerPath = Join-Path $docs ($edition + '/Modules/Chroma/1.0.0/.chroma-copied-from.json')
                Test-Path -LiteralPath $markerPath | Should -BeTrue
                $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
                $marker.kind | Should -Be 'git'
                [string]$marker.source | Should -Be $repo
            }
            $installed = Join-Path $docs 'PowerShell/Modules/Chroma/1.0.0'
            $hint = InModuleScope Chroma -Parameters @{ Root = $installed } {
                param($Root)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $hint | Should -Be 'To update, run git pull in your Terminus-Chroma folder, then .\install.ps1'
            $sentinel = Join-Path $installed 'sentinel.txt'
            [System.IO.File]::WriteAllText($sentinel, 'keep', $script:Utf8)
            $utf8 = New-Object System.Text.UTF8Encoding $false
            $escapedRepo = ($repo -replace '\\', '\\') -replace '"', '\"'
            [System.IO.File]::WriteAllText((Join-Path $installed '.chroma-copied-from.json'), ('{"edition":"Core","kind":"git","source":"' + $escapedRepo + '","stale":true}' + "`n"), $utf8)
            InModuleScope Chroma -Parameters @{ Root = $installed; Docs = $docs; Content = $script:Repo } {
                param($Root, $Docs, $Content)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    $env:CHROMA_DOCUMENTS = $Docs
                    Install-ChromaModule -SourceRoot $Root -ContentRoot $Content -Json | Out-Null
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            Test-Path -LiteralPath $sentinel | Should -BeTrue
            $current = Get-Content -LiteralPath (Join-Path $installed '.chroma-copied-from.json') -Raw | ConvertFrom-Json
            $current.kind | Should -Be 'git'
            [string]$current.source | Should -Be $repo
            $current.PSObject.Properties.Name | Should -Not -Contain 'stale'
            $loose = Join-Path $script:Lab 'loose-copy'
            if (Test-Path -LiteralPath $loose) { Remove-Item -LiteralPath $loose -Recurse -Force }
            Copy-Item -LiteralPath (Join-Path $repo 'Chroma') -Destination $loose -Recurse
            $looseDocs = Join-Path $script:Lab 'loose-docs'
            if (Test-Path -LiteralPath $looseDocs) { Remove-Item -LiteralPath $looseDocs -Recurse -Force }
            New-Item -ItemType Directory -Path $looseDocs | Out-Null
            $env:CHROMA_DOCUMENTS = $looseDocs
            Install-ChromaModule -SourceRoot $loose -ContentRoot $script:Repo -Json | Out-Null
            $looseMarker = Get-Content -LiteralPath (Join-Path $looseDocs 'PowerShell/Modules/Chroma/1.0.0/.chroma-copied-from.json') -Raw | ConvertFrom-Json
            $looseMarker.kind | Should -Be 'other'
            $same = InModuleScope Chroma -Parameters @{ Root = (Join-Path $looseDocs 'PowerShell/Modules/Chroma/1.0.0') } {
                param($Root)
                $savedRoot = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $savedRoot }
            }
            $same | Should -Be 'To update, get the latest Chroma the same way you got this copy, then run chroma install.'
        }
        finally {
            if ($null -eq $saved) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $saved }
        }
    }

    It 'reads a copied-from marker only as capped plain JSON' {
        $root = Join-Path $script:Lab 'copied-from'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $either = 'To update, open PowerShell 7 and run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module, then chroma install.'
        $sameWay = 'To update, get the latest Chroma the same way you got this copy, then run chroma install.'
        $moduleHint = 'To update, open PowerShell 7 and run Update-Module Chroma, then chroma install.'
        $lines = InModuleScope Chroma -Parameters @{ Root = $root } {
            param($Root)
            $saved = $script:ChromaModuleRoot
            $found = New-Object System.Collections.Generic.List[string]
            $utf8 = New-Object System.Text.UTF8Encoding $false
            $marker = Join-Path $Root '.chroma-copied-from.json'
            try {
                $script:ChromaModuleRoot = $Root
                [System.IO.File]::WriteAllText($marker, '{"edition":"Core","kind":"powershellget"}' + "`n", $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                [System.IO.File]::WriteAllText($marker, '{"edition":"Desktop","kind":"git"}' + "`n", $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                [System.IO.File]::WriteAllText($marker, '{"edition":"Core","kind":"nuget"}' + "`n", $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                [System.IO.File]::WriteAllText($marker, '{', $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                $big = '{"edition":"Core","kind":"psresourceget","pad":"' + ('z' * 5000) + '"}'
                [System.IO.File]::WriteAllText($marker, $big, $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                [System.IO.File]::WriteAllText($marker, '{"edition":"Core","kind":"gallery"}' + "`n", $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                [System.IO.File]::WriteAllText($marker, '{"edition":"Core","kind":"other"}' + "`n", $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
                [System.IO.File]::WriteAllText($marker, '{"edition":"Core","kind":["git"]}' + "`n", $utf8)
                $found.Add((Get-ChromaInstallUpdateLine))
            }
            finally { $script:ChromaModuleRoot = $saved }
            return @($found.ToArray())
        }
        $lines[0] | Should -Be $moduleHint
        $lines[1] | Should -Be 'To update, run git pull in your Terminus-Chroma folder, then .\install.ps1'
        $lines[2] | Should -Be $sameWay
        $lines[3] | Should -Be $sameWay
        $lines[4] | Should -Be $sameWay
        $lines[5] | Should -Be $either
        $lines[6] | Should -Be $sameWay
        $lines[7] | Should -Be $sameWay
        $target = Join-Path $root 'real-marker.json'
        [System.IO.File]::WriteAllText($target, '{"edition":"Core","kind":"psresourceget"}' + "`n", $utf8)
        $link = Join-Path $root '.chroma-copied-from.json'
        if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }
        $linked = $false
        try {
            New-Item -ItemType SymbolicLink -Path $link -Target $target -ErrorAction Stop | Out-Null
            $linked = $true
        }
        catch { $linked = $false }
        if ($linked) {
            $linkedLine = InModuleScope Chroma -Parameters @{ Root = $root } {
                param($Root)
                $saved = $script:ChromaModuleRoot
                try {
                    $script:ChromaModuleRoot = $Root
                    return (Get-ChromaInstallUpdateLine)
                }
                finally { $script:ChromaModuleRoot = $saved }
            }
            $linkedLine | Should -Be $sameWay
        }
    }

    It 'asks once per backup and keeps the file that was declined' {
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-one.json'
        $two = Join-Path $backupDir '20240101T000000001Z-two.json'
        [System.IO.File]::WriteAllText($one, 'one', $script:Utf8)
        [System.IO.File]::WriteAllText($two, 'two', $script:Utf8)
        $runner = Join-Path $script:Lab 'confirm-backups.ps1'
        $runnerText = @'
param([string]$Module, [string]$ChromaHome, [string]$Documents, [string]$State, [string]$Settings, [string]$Desktop, [string]$Core)
$ErrorActionPreference = "Stop"
Import-Module $Module -Force
$env:CHROMA_HOME = $ChromaHome
$env:CHROMA_DOCUMENTS = $Documents
$env:CHROMA_STATE_PATH = $State
$env:CHROMA_SETTINGS_PATH = $Settings
$env:CHROMA_PROFILE_DESKTOP = $Desktop
$env:CHROMA_PROFILE_CORE = $Core
$env:CHROMA_EDITION = "Core"
chroma uninstall -RemoveBackups -Confirm
exit $LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, $runnerText, $script:Utf8)
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $output = 'Y' + "`n" + 'N' + "`n" + 'Y' + "`n" | & pwsh -NoProfile -File $runner $manifest $env:CHROMA_HOME $env:CHROMA_DOCUMENTS $env:CHROMA_STATE_PATH $env:CHROMA_SETTINGS_PATH $env:CHROMA_PROFILE_DESKTOP $env:CHROMA_PROFILE_CORE 2>&1
        $text = @($output | ForEach-Object { [string]$_ }) -join "`n"
        $text | Should -Match 'Deleted 1 backup\.'
        $text | Should -Match 'Kept 1 backup in '''
        $text | Should -Not -Match 'Remove File'
        ($text -replace '\s+', ' ') | Should -Match "Chroma is uninstalled\. Your terminal was already back to how it was, so its settings weren't changed\."
        $left = @(Get-ChildItem -LiteralPath $backupDir -Force -File -ErrorAction SilentlyContinue)
        $left.Count | Should -Be 1
    }

    It 'keeps every backup when each one is declined' {
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-one.json'
        [System.IO.File]::WriteAllText($one, 'one', $script:Utf8)
        $runner = Join-Path $script:Lab 'confirm-decline-all.ps1'
        $jsonOut = Join-Path $script:Lab 'confirm-decline-all.json'
        $runnerText = @'
param([string]$Module, [string]$ChromaHome, [string]$Documents, [string]$State, [string]$Settings, [string]$Desktop, [string]$Core, [string]$JsonOut)
$ErrorActionPreference = "Stop"
Import-Module $Module -Force
$env:CHROMA_HOME = $ChromaHome
$env:CHROMA_DOCUMENTS = $Documents
$env:CHROMA_STATE_PATH = $State
$env:CHROMA_SETTINGS_PATH = $Settings
$env:CHROMA_PROFILE_DESKTOP = $Desktop
$env:CHROMA_PROFILE_CORE = $Core
$env:CHROMA_EDITION = "Core"
chroma uninstall -RemoveBackups -Confirm -Json | Set-Content -LiteralPath $JsonOut
exit $LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, $runnerText, $script:Utf8)
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $output = 'Y' + "`n" + 'N' + "`n" | & pwsh -NoProfile -File $runner $manifest $env:CHROMA_HOME $env:CHROMA_DOCUMENTS $env:CHROMA_STATE_PATH $env:CHROMA_SETTINGS_PATH $env:CHROMA_PROFILE_DESKTOP $env:CHROMA_PROFILE_CORE $jsonOut 2>&1
        $text = @($output | ForEach-Object { [string]$_ }) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $text | Should -Not -Match 'NullReference'
        $doc = Get-Content -LiteralPath $jsonOut -Raw | ConvertFrom-Json
        @($doc.messages) | Should -Contain ("Kept 1 backup in '" + $backupDir + "'.")
        (@($doc.messages) -join "`n") | Should -Not -Match 'There were no backups to delete'
        (@($doc.messages) -join "`n") | Should -Not -Match 'Deleted '
        $doc.removedBackups.count | Should -Be 0
        Test-Path -LiteralPath $one | Should -BeTrue
    }

    It 'prints Deleted 1 backup and removedBackups for a single file' {
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-only.json'
        [System.IO.File]::WriteAllText($one, 'only', $script:Utf8)
        $removed = chroma uninstall -RemoveBackups -Json | ConvertFrom-Json
        $removed.ok | Should -BeTrue
        @($removed.messages) | Should -Contain 'Deleted 1 backup.'
        (@($removed.messages) -join "`n") | Should -Not -Match 'There were no backups to delete'
        $removed.removedBackups.count | Should -Be 1
        @($removed.removedBackups.paths) | Should -Be @($one)
        Test-Path -LiteralPath $backupDir | Should -BeFalse
    }

    It 'changes nothing when the uninstall prompt is declined' {
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-stay.json'
        [System.IO.File]::WriteAllText($one, 'stay', $script:Utf8)
        $runner = Join-Path $script:Lab 'confirm-decline-uninstall.ps1'
        $runnerText = @'
param([string]$Module, [string]$ChromaHome, [string]$Documents, [string]$State, [string]$Settings, [string]$Desktop, [string]$Core)
$ErrorActionPreference = "Stop"
Import-Module $Module -Force
$env:CHROMA_HOME = $ChromaHome
$env:CHROMA_DOCUMENTS = $Documents
$env:CHROMA_STATE_PATH = $State
$env:CHROMA_SETTINGS_PATH = $Settings
$env:CHROMA_PROFILE_DESKTOP = $Desktop
$env:CHROMA_PROFILE_CORE = $Core
$env:CHROMA_EDITION = "Core"
chroma uninstall -RemoveBackups -Confirm
exit $LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, $runnerText, $script:Utf8)
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $output = 'N' + "`n" | & pwsh -NoProfile -File $runner $manifest $env:CHROMA_HOME $env:CHROMA_DOCUMENTS $env:CHROMA_STATE_PATH $env:CHROMA_SETTINGS_PATH $env:CHROMA_PROFILE_DESKTOP $env:CHROMA_PROFILE_CORE 2>&1
        $text = @($output | ForEach-Object { [string]$_ }) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $text | Should -Match "Didn't uninstall Chroma\. Nothing was changed\."
        $text | Should -Not -Match 'Chroma and its theme are gone'
        $text | Should -Not -Match 'Deleted '
        Test-Path -LiteralPath $one | Should -BeTrue
    }

    It 'lets uninstall go ahead and the backup prompt see end of input' {
        # The child is pwsh. The pwsh jobs cover stdin end-of-input, and
        # un-skipping this test on Desktop is tracked post-Gallery.
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            Set-ItResult -Skipped -Because 'child is pwsh; pwsh CI covers stdin EOF and Desktop un-skip is tracked post-Gallery'
            return
        }
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-stay.json'
        [System.IO.File]::WriteAllText($one, 'stay', $script:Utf8)
        $runner = Join-Path $script:Lab 'confirm-empty.ps1'
        $runnerText = @'
param([string]$Module, [string]$ChromaHome, [string]$Documents, [string]$State, [string]$Settings, [string]$Desktop, [string]$Core)
$ErrorActionPreference = "Stop"
Import-Module $Module -Force
$env:CHROMA_HOME = $ChromaHome
$env:CHROMA_DOCUMENTS = $Documents
$env:CHROMA_STATE_PATH = $State
$env:CHROMA_SETTINGS_PATH = $Settings
$env:CHROMA_PROFILE_DESKTOP = $Desktop
$env:CHROMA_PROFILE_CORE = $Core
$env:CHROMA_EDITION = "Core"
chroma uninstall -RemoveBackups -Confirm
exit $LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, $runnerText, $script:Utf8)
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        # A 5.1 parent piping '' into pwsh closes stdin before the first
        # prompt. Write one blank line, then close, so the uninstall prompt
        # takes its default and the backup prompt sees end of input.
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = (Get-Command pwsh).Source
        $start.Arguments = "-NoProfile -File `"$runner`" `"$manifest`" `"$env:CHROMA_HOME`" `"$env:CHROMA_DOCUMENTS`" `"$env:CHROMA_STATE_PATH`" `"$env:CHROMA_SETTINGS_PATH`" `"$env:CHROMA_PROFILE_DESKTOP`" `"$env:CHROMA_PROFILE_CORE`""
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.UseShellExecute = $false
        $proc = [System.Diagnostics.Process]::Start($start)
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        # .NET Framework's StandardInput StreamWriter writes a UTF-8 BOM
        # before the first line. Write the blank line as raw bytes instead.
        $stdin = $proc.StandardInput.BaseStream
        $stdin.Write([byte[]](13, 10), 0, 2)
        $stdin.Flush()
        $stdin.Close()
        if (-not $proc.WaitForExit(60000)) {
            try { $proc.Kill() } catch { }
            throw 'uninstall prompt did not exit within 60 seconds'
        }
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        $text = $stdout + "`n" + $stderr
        $proc.ExitCode | Should -Be 0
        $text | Should -Not -Match 'NullReference'
        $text | Should -Not -Match 'Chroma and its theme are gone'
        ($text -replace '\s+', ' ') | Should -Match "Chroma is uninstalled\. Your terminal was already back to how it was, so its settings weren't changed\."
        $text | Should -Match 'Kept 1 backup in '''
        Test-Path -LiteralPath $one | Should -BeTrue
    }

    It 'declines the uninstall when the top prompt runs out of input' {
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-stay.json'
        [System.IO.File]::WriteAllText($one, 'stay', $script:Utf8)
        $runner = Join-Path $script:Lab 'confirm-closed.ps1'
        $runnerText = @'
param([string]$Module, [string]$ChromaHome, [string]$Documents, [string]$State, [string]$Settings, [string]$Desktop, [string]$Core)
$ErrorActionPreference = "Stop"
Import-Module $Module -Force
$env:CHROMA_HOME = $ChromaHome
$env:CHROMA_DOCUMENTS = $Documents
$env:CHROMA_STATE_PATH = $State
$env:CHROMA_SETTINGS_PATH = $Settings
$env:CHROMA_PROFILE_DESKTOP = $Desktop
$env:CHROMA_PROFILE_CORE = $Core
$env:CHROMA_EDITION = "Core"
chroma uninstall -RemoveBackups -Confirm
exit $LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, $runnerText, $script:Utf8)
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = (Get-Command pwsh).Source
        $start.Arguments = "-NoProfile -File `"$runner`" `"$manifest`" `"$env:CHROMA_HOME`" `"$env:CHROMA_DOCUMENTS`" `"$env:CHROMA_STATE_PATH`" `"$env:CHROMA_SETTINGS_PATH`" `"$env:CHROMA_PROFILE_DESKTOP`" `"$env:CHROMA_PROFILE_CORE`""
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.UseShellExecute = $false
        $proc = [System.Diagnostics.Process]::Start($start)
        $proc.StandardInput.Close()
        $stdout = $proc.StandardOutput.ReadToEnd()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        $text = $stdout + "`n" + $stderr
        $proc.ExitCode | Should -Be 0
        $text | Should -Not -Match 'NullReference'
        ($text -replace '\s+', ' ') | Should -Match "Didn't uninstall Chroma\. Nothing was changed\."
        $text | Should -Not -Match 'Deleted '
        Test-Path -LiteralPath $one | Should -BeTrue
    }

    It 'declines the remaining backups when input ends after uninstall is approved' {
        $backupDir = Join-Path $env:CHROMA_HOME 'backups'
        if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
        New-Item -ItemType Directory -Path $backupDir | Out-Null
        $one = Join-Path $backupDir '20240101T000000000Z-one.json'
        $two = Join-Path $backupDir '20240101T000000001Z-two.json'
        [System.IO.File]::WriteAllText($one, 'one', $script:Utf8)
        [System.IO.File]::WriteAllText($two, 'two', $script:Utf8)
        $runner = Join-Path $script:Lab 'confirm-eof-rest.ps1'
        $runnerText = @'
param([string]$Module, [string]$ChromaHome, [string]$Documents, [string]$State, [string]$Settings, [string]$Desktop, [string]$Core)
$ErrorActionPreference = "Stop"
Import-Module $Module -Force
$env:CHROMA_HOME = $ChromaHome
$env:CHROMA_DOCUMENTS = $Documents
$env:CHROMA_STATE_PATH = $State
$env:CHROMA_SETTINGS_PATH = $Settings
$env:CHROMA_PROFILE_DESKTOP = $Desktop
$env:CHROMA_PROFILE_CORE = $Core
$env:CHROMA_EDITION = "Core"
chroma uninstall -RemoveBackups -Confirm
exit $LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, $runnerText, $script:Utf8)
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = (Get-Command pwsh).Source
        $start.Arguments = "-NoProfile -File `"$runner`" `"$manifest`" `"$env:CHROMA_HOME`" `"$env:CHROMA_DOCUMENTS`" `"$env:CHROMA_STATE_PATH`" `"$env:CHROMA_SETTINGS_PATH`" `"$env:CHROMA_PROFILE_DESKTOP`" `"$env:CHROMA_PROFILE_CORE`""
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.UseShellExecute = $false
        $proc = [System.Diagnostics.Process]::Start($start)
        $proc.StandardInput.Write("Y`nY")
        $proc.StandardInput.Close()
        $stdout = $proc.StandardOutput.ReadToEnd()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        $text = $stdout + "`n" + $stderr
        $proc.ExitCode | Should -Be 0
        $text | Should -Not -Match 'NullReference'
        $text | Should -Match 'Deleted 1 backup\.'
        $text | Should -Match 'Kept 1 backup in '''
        $text | Should -Not -Match 'end of input'
        ($text -replace '\s+', ' ') | Should -Match "Chroma is uninstalled\. Your terminal was already back to how it was, so its settings weren't changed\."
        @(Get-ChildItem -LiteralPath $backupDir -Force -File).Count | Should -Be 1
    }
}

Describe 'indexed session colors and apply output' {
    BeforeEach {
        Reset-ChromaLab
    }

    It 'emits indexed session colors on Windows PowerShell 5.1 and on pwsh' {
        # Both CI shells run this test. The sequences are built in the module
        # with [char]27, so 5.1 and pwsh emit the same codes.
        $PSVersionTable.PSVersion.Major | Should -BeGreaterOrEqual 5
        $esc = [string][char]27
        InModuleScope Chroma {
            $esc = [string][char]27
            $palette = New-Object System.Collections.Specialized.OrderedDictionary
            $palette.Add('black', '#112233')
            $palette.Add('red', '#ABC')
            $palette.Add('blue', '#1F4B8E')
            $palette.Add('brightBlack', '#796c5d')
            (ConvertTo-ChromaCanonicalHex '#abc') | Should -Be '#AABBCC'
            (ConvertTo-ChromaCanonicalHex '#AbC') | Should -Be '#AABBCC'
            (Format-ChromaPaletteColor -Palette $palette -Hex '#aabbcc') | Should -Be ($esc + '[31m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#1f4b8e' -Background) | Should -Be ($esc + '[44m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#796C5D' -Background) | Should -Be ($esc + '[100m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#010203') | Should -Be ($esc + '[38;2;1;2;3m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#010203' -Background) | Should -Be ($esc + '[48;2;1;2;3m')
            $palette.Add('foreground', '#F1E3D3')
            $palette.Add('background', '#1a1311')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#f1e3d3') | Should -Be ($esc + '[39m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#1A1311' -Background) | Should -Be ($esc + '[49m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#1A1311') | Should -Be ($esc + '[38;2;26;19;17m')
            (Format-ChromaPaletteColor -Palette $palette -Hex '#f1e3d3' -Background) | Should -Be ($esc + '[48;2;241;227;211m')

            $ember = Resolve-ChromaThemeRecord -Slug 'ember'
            $applied = Get-ChromaPsReadLineAppliedColors -Document $ember.Document
            $applied.Map['Command'] | Should -Be ($esc + '[34m')
            $applied.Map['Error'] | Should -Be ($esc + '[91m')
            $applied.Map['Default'] | Should -Be ($esc + '[39m')
            $applied.Map['Selection'] | Should -Be ($esc + '[48;2;63;42;30m')
            $applied.Map['ListPredictionSelected'] | Should -Be ($esc + '[48;2;56;48;44m')

            $linen = Resolve-ChromaThemeRecord -Slug 'linen'
            Set-ChromaPromptFromDocument $linen.Document
            $script:ChromaPromptState.Fg | Should -Be ($esc + '[30m')
            $script:ChromaPromptState.Branch | Should -Be ($esc + '[36m')
            $linenPrompt = Get-ChromaThemedPromptText
            $linenPrompt | Should -Match "`n> "
            $linenPrompt | Should -Match ([regex]::Escape($esc + '[30m') + '[^\x1b]*' + [regex]::Escape("`n> "))
            $emberPrompt = Resolve-ChromaThemeRecord -Slug 'ember'
            Set-ChromaPromptFromDocument $emberPrompt.Document
            $script:ChromaPromptState.Fg | Should -Be ($esc + '[39m')
            $script:ChromaPromptState.Branch | Should -Be ($esc + '[36m')
            $emberText = Get-ChromaThemedPromptText
            $emberText | Should -Match ' > '
            $emberText | Should -Match ([regex]::Escape($esc + '[39m') + '[^\x1b]* > ')
            $emberText | Should -Not -Match '38;2;241;227;211'
        }
        $session = Get-Content -LiteralPath (Join-Path $script:Repo 'Chroma/Private/Session.ps1') -Raw
        $session | Should -Match 'Get-ChromaPsReadLineAppliedColors'
        $session | Should -Match 'Format-ChromaPaletteColor'
        $session | Should -Match 'selection washes'
        $display = Get-Content -LiteralPath (Join-Path $script:Repo 'Chroma/Private/Display.ps1') -Raw
        $display | Should -Match 'Previews stay 24-bit on purpose'
        $common = Get-Content -LiteralPath (Join-Path $script:Repo 'Chroma/Private/Common.ps1') -Raw
        $common | Should -Match 'Swatches stay 24-bit on purpose'
        $esc | Should -Not -BeNullOrEmpty
    }

    It 'keeps truecolor for an imported theme whose tokens miss the palette' {
        $path = Join-Path $script:Lab 'arbitrary.tctheme.json'
        $json = @'
{
  "schemaVersion": "1.0",
  "metadata": {
    "name": "Arbitrary",
    "slug": "arbitrary",
    "author": "Chroma",
    "version": "1.0.0",
    "description": "Imported theme with off-palette tokens.",
    "tone": "dark"
  },
  "colors": {
    "background": "#111111",
    "foreground": "#EEEEEE",
    "black": "#222222",
    "red": "#CC3333",
    "green": "#33AA55",
    "yellow": "#CCAA33",
    "blue": "#3377CC",
    "purple": "#AA55CC",
    "cyan": "#33AAAA",
    "white": "#DDDDDD",
    "brightBlack": "#555555",
    "brightRed": "#FF6666",
    "brightGreen": "#66CC88",
    "brightYellow": "#EED077",
    "brightBlue": "#77AAEE",
    "brightPurple": "#CC88EE",
    "brightCyan": "#77DDDD",
    "brightWhite": "#FFFFFF"
  },
  "prompt": {
    "psReadLine": {
      "colors": {
        "Command": "#010203",
        "Default": "#EEEEEE",
        "Error": "#0A0B0C",
        "Selection": "#445566",
        "ListPredictionSelected": "#778899"
      }
    },
    "layout": { "preset": "classic" }
  }
}
'@
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($path, $json, $utf8)
        $imported = chroma import $path -Json | ConvertFrom-Json
        $imported.ok | Should -BeTrue
        InModuleScope Chroma {
            $esc = [string][char]27
            $record = Resolve-ChromaThemeRecord -Slug 'arbitrary'
            $applied = Get-ChromaPsReadLineAppliedColors -Document $record.Document
            $applied.Map['Command'] | Should -Be ($esc + '[38;2;1;2;3m')
            $applied.Map['Default'] | Should -Be ($esc + '[39m')
            $applied.Map['Error'] | Should -Be ($esc + '[38;2;10;11;12m')
            $applied.Map['Selection'] | Should -Be ($esc + '[48;2;68;85;102m')
            $applied.Map['ListPredictionSelected'] | Should -Be ($esc + '[48;2;119;136;153m')
            $entries = @(Get-ChromaPsStyleEntries -Document $record.Document | Where-Object { $_.Id -eq 'Formatting.Error' -or $_.Id -eq 'Formatting.ErrorAccent' })
            @($entries).Count | Should -Be 2
            foreach ($entry in $entries) {
                $entry.Sgr | Should -Be '38;2;10;11;12'
            }
            Set-ChromaPromptFromDocument $record.Document
            $script:ChromaPromptState.Fg | Should -Be ($esc + '[39m')
            $promptText = Get-ChromaThemedPromptText
            $promptText | Should -Match ' > '
            $promptText | Should -Match ([regex]::Escape($esc + '[39m') + '[^\x1b]* > ')
        }
    }

    It 'keeps exit code 0 when apply succeeds and the library has a broken theme' {
        $env:CHROMA_WT_VERSION = '1.21.3231.0'
        $dir = Join-Path $env:CHROMA_HOME 'themes/broken'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $dir 'broken.tctheme.json'), '{ not json', $script:Utf8)
        1..3 | ForEach-Object {
            $doc = chroma apply ember -Json | ConvertFrom-Json
            $doc.ok | Should -BeTrue
            $doc.code | Should -Be 0
            $LASTEXITCODE | Should -Be 0
        }
    }

    It 'suggests cls when apply switches tone and keeps the line out of -Json stdout' {
        $env:CHROMA_WT_VERSION = '1.21.3231.0'
        $tip = 'Tip: run cls to clear text drawn in the previous theme''s colors.'
        $first = @(chroma apply ember)
        (($first | ForEach-Object { [string]$_ }) -join ' ' -replace '\s+', ' ') | Should -Not -Match 'run cls'
        $same = chroma apply cyberpunk -Json | ConvertFrom-Json
        $same.ok | Should -BeTrue
        $same.PSObject.Properties.Name | Should -Not -Contain 'clearTip'
        $items = @(chroma apply linen -Json)
        $items.Count | Should -Be 1
        $doc = $items[0] | ConvertFrom-Json
        $doc.clearTip | Should -Be $tip
        $doc.slug | Should -Be 'linen'
        $still = @(chroma apply glacier)
        (($still | ForEach-Object { [string]$_ }) -join ' ' -replace '\s+', ' ') | Should -Not -Match 'run cls'
        $back = @(chroma apply ember)
        (($back | ForEach-Object { [string]$_ }) -join ' ' -replace '\s+', ' ') | Should -Match ([regex]::Escape($tip))
    }

    It 'wraps host messages on words and keeps a command token whole' {
        InModuleScope Chroma {
            $warning = 'PSReadLine 2.2.0 or newer is required for prediction colors. Those keys were skipped. Install-Module PSReadLine -Scope CurrentUser -Force'
            $command = 'Install-Module PSReadLine -Scope CurrentUser -Force'
            $wrapped = Format-ChromaWordWrap -Text $warning -Width 40 -AtomicTokens
            $lines = @($wrapped -split "`n")
            $lines.Count | Should -BeGreaterThan 1
            @($lines | Where-Object { $_ -eq $command }).Count | Should -Be 1
            foreach ($line in $lines) {
                if ($line -eq $command) { continue }
                $line.Length | Should -BeLessOrEqual 40
            }
            $quoted = 'Run `Install-Module PSReadLine -Scope CurrentUser -Force` now'
            $quotedToken = '`Install-Module PSReadLine -Scope CurrentUser -Force`'
            $quotedLines = @( (Format-ChromaWordWrap -Text $quoted -Width 24 -AtomicTokens) -split "`n" )
            @($quotedLines | Where-Object { $_ -eq $quotedToken }).Count | Should -Be 1
            foreach ($line in $quotedLines) {
                if ($line -eq $quotedToken) { continue }
                $line.Length | Should -BeLessOrEqual 24
            }
            $moduleLine = "After this, new tabs won't know chroma. Run chroma install first, or Import-Module 'C:\Users\me\Documents\Chroma.psd1' to get it back."
            $moduleToken = "Import-Module 'C:\Users\me\Documents\Chroma.psd1'"
            $moduleLines = @((Format-ChromaWordWrap -Text $moduleLine -Width 40 -AtomicTokens) -split "`n")
            @($moduleLines | Where-Object { $_ -eq $moduleToken }).Count | Should -Be 1
            (Format-ChromaHostMessage -Text $warning -Width 0) | Should -Be $warning
            (Format-ChromaHostMessage -Text $warning -Width 49 -Prefix 9) | Should -Be $wrapped
            (Get-ChromaAnsiSlotCode -Slot 'blue') | Should -Be '34'
            (Get-ChromaAnsiSlotCode -Slot 'brightBlack' -Background) | Should -Be '100'
        }
    }

    It 'treats a bare theme slug as apply and suggests a close miss' {
        $env:CHROMA_WT_VERSION = '1.21.3231.0'
        $before = Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH
        $dry = chroma linen -WhatIf -Json | ConvertFrom-Json
        $dry.whatIf | Should -BeTrue
        $dry.slug | Should -Be 'linen'
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before.Hash
        $opt = chroma linen -NoWindowTheme -Json | ConvertFrom-Json
        $opt.ok | Should -BeTrue
        $opt.slug | Should -Be 'linen'
        $opt.windowTheme.results.written | Should -BeFalse
        $env:CHROMA_EDITION = 'Core'
        Reset-ChromaLab
        $env:CHROMA_WT_VERSION = '1.21.3231.0'
        $current = chroma LINEN -CurrentOnly -Force -Json | ConvertFrom-Json
        $current.ok | Should -BeTrue
        $current.slug | Should -Be 'linen'
        (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Match '# chroma:active'
        (Read-ChromaLabText $env:CHROMA_PROFILE_DESKTOP) | Should -Not -Match '# chroma:active'
        $miss = chroma linne -Json | ConvertFrom-Json
        $miss.code | Should -Be 2
        $miss.error | Should -Match '^chroma: '
        $miss.error | Should -Match 'Unknown command ''linne'''
        $miss.error | Should -Match 'Did you mean chroma apply linen\?'
        $typo = chroma aply -Json | ConvertFrom-Json
        $typo.code | Should -Be 2
        $typo.error | Should -Match '^chroma: '
        $typo.error | Should -Match 'Did you mean chroma apply\?'
        $typo.error | Should -Not -Match 'chroma apply apply'
        $shell = (Get-Process -Id $PID).Path
        $manifest = (Join-Path $script:Repo 'Chroma/Chroma.psd1').Replace("'", "''")
        $scriptFile = Join-Path $script:Lab ('usage-' + [guid]::NewGuid().ToString('n') + '.ps1')
        $body = "Import-Module -Name '$manifest' -Force`r`nchroma linne`r`nexit `$LASTEXITCODE`r`n"
        [System.IO.File]::WriteAllText($scriptFile, $body)
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = $shell
        $start.Arguments = '-NoProfile -File "' + $scriptFile + '"'
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.CreateNoWindow = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $start
        [void]$proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(60000)) {
            try { $proc.Kill() } catch { }
            throw 'usage error process timed out'
        }
        [void]$outTask.Wait()
        [void]$errTask.Wait()
        $proc.ExitCode | Should -Be 2
        $visibleErr = ([string]$errTask.Result) -replace ([string]([char]27) + '\[[0-9;]*m'), ''
        $errLines = @($visibleErr.Trim() -split "`r?`n" | Where-Object { $_.Trim() })
        $errLines.Count | Should -Be 1
        $errLines[0] | Should -Match '^chroma: '
        $errLines[0] | Should -Match 'Did you mean chroma apply linen\?'
        $errLines[0] | Should -Not -Match 'CategoryInfo'
        $errLines[0] | Should -Not -Match 'FullyQualifiedErrorId'
        $errLines[0] | Should -Not -Match 'Line \|'
    }

    It 'prints the help line when an unknown command has no close match' {
        $exact = "chroma: Unknown command 'xyzzy'. Run chroma help to see commands."
        $doc = chroma xyzzy -Json | ConvertFrom-Json
        $doc.ok | Should -BeFalse
        $doc.code | Should -Be 2
        $doc.error | Should -Be $exact
        $LASTEXITCODE | Should -Be 2
        $shell = (Get-Process -Id $PID).Path
        $manifest = (Join-Path $script:Repo 'Chroma/Chroma.psd1').Replace("'", "''")
        $scriptFile = Join-Path $script:Lab ('usage-' + [guid]::NewGuid().ToString('n') + '.ps1')
        $body = "Import-Module -Name '$manifest' -Force`r`nchroma xyzzy`r`nexit `$LASTEXITCODE`r`n"
        [System.IO.File]::WriteAllText($scriptFile, $body)
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = $shell
        $start.Arguments = '-NoProfile -File "' + $scriptFile + '"'
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.CreateNoWindow = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $start
        [void]$proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(60000)) {
            try { $proc.Kill() } catch { }
            throw 'usage error process timed out'
        }
        [void]$outTask.Wait()
        [void]$errTask.Wait()
        $proc.ExitCode | Should -Be 2
        $visibleErr = ([string]$errTask.Result) -replace ([string]([char]27) + '\[[0-9;]*m'), ''
        $errLines = @($visibleErr.Trim() -split "`r?`n" | Where-Object { $_.Trim() })
        $errLines.Count | Should -Be 1
        $errLines[0] | Should -Be $exact
        $errLines[0] | Should -Not -Match 'Did you mean'
        $errLines[0] | Should -Not -Match 'CategoryInfo'
        $errLines[0] | Should -Not -Match 'Line \|'
    }
}

Describe 'other Windows Terminal profiles' {
    BeforeAll {
        $script:ProfileSettings = @'
{
    // user comment
    "profiles": {
        "defaults": {
            // defaults comment
            "colorScheme": "Campbell"
        },
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell",
                "commandline": "powershell.exe",
                "hidden": false
            },
            {
                "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}",
                "name": "PowerShell",
                "source": "Windows.Terminal.PowershellCore"
            },
            {
                "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}",
                "name": "Command Prompt",
                "commandline": "cmd.exe",
                "colorScheme": "Campbell"
            },
            {
                "guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}",
                "hidden": false,
                "name": "Git Bash",
                // git bash comment
                "source": "Git",
                "commandline": "bash.exe"
            },
            {
                "guid": "{a5a97cb8-2933-4c6d-9b1a-6b0c1a0e0a11}",
                "name": "Ubuntu",
                "source": "Windows.Terminal.Wsl",
                "hidden": false
            },
            {
                "guid": "{b453ae62-4e3d-5e58-b6f4-34eab3fa5c1d}",
                "name": "Azure Cloud Shell",
                "source": "Windows.Terminal.Azure",
                "hidden": true
            }
        ]
    },
    "schemes": [
        {
            "name": "Campbell",
            "background": "#0C0C0C",
            "foreground": "#CCCCCC"
        }
    ]
}
'@
        $script:ProfileSettings = $script:ProfileSettings.Replace("`r`n", "`n").Replace("`r", "`n")
        function script:Get-ChromaLabProfileSlice {
            param([string]$Text, [string]$Name)
            $needle = '"name": "' + $Name + '"'
            $searchForward = $false
            if ($Name -eq 'defaults') {
                $needle = '"defaults":'
                $searchForward = $true
            }
            $at = $Text.IndexOf($needle)
            if ($at -lt 0) { throw "missing $Name" }
            # Guid values contain braces. A profile object starts at the nearest
            # '{' before its name that is not inside a string. defaults starts
            # at the '{' after the key.
            $open = -1
            if ($searchForward) {
                $open = $Text.IndexOf('{', $at)
            }
            else {
                for ($index = $at; $index -ge 0; $index--) {
                    if ($Text[$index] -ne '{') { continue }
                    $quotes = 0
                    for ($quote = $index + 1; $quote -lt $at; $quote++) {
                        if ($Text[$quote] -eq '"') { $quotes++ }
                    }
                    if (($quotes % 2) -eq 0) { $open = $index; break }
                }
            }
            if ($open -lt 0) { throw "unopened $Name" }
            $depth = 0
            $inString = $false
            $escape = $false
            for ($index = $open; $index -lt $Text.Length; $index++) {
                $char = $Text[$index]
                if ($inString) {
                    if ($escape) { $escape = $false; continue }
                    if ($char -eq '\') { $escape = $true; continue }
                    if ($char -eq '"') { $inString = $false }
                    continue
                }
                if ($char -eq '"') { $inString = $true; continue }
                if ($char -eq '{') { $depth++ }
                elseif ($char -eq '}') {
                    $depth--
                    if ($depth -eq 0) { return $Text.Substring($open, $index - $open + 1) }
                }
            }
            throw "unclosed $Name"
        }
        function script:Remove-ChromaLabProfile {
            param([string]$Text, [string]$Name)
            $slice = Get-ChromaLabProfileSlice -Text $Text -Name $Name
            $at = $Text.IndexOf($slice)
            if ($at -lt 0) { throw "missing slice $Name" }
            $removeStart = $at
            $before = $Text.Substring(0, $at)
            $comma = $before.LastIndexOf(',')
            if ($comma -ge 0) {
                $between = $before.Substring($comma + 1)
                if ($between.Trim().Length -eq 0) { $removeStart = $comma }
            }
            return $Text.Remove($removeStart, ($at + $slice.Length) - $removeStart)
        }
        function script:Get-ChromaPrintedHintCommand {
            param($Printed)
            $lines = New-Object System.Collections.Generic.List[string]
            foreach ($item in @($Printed)) {
                $text = [string]$item
                if ($item -and $item.PSObject -and $item.PSObject.Properties['Message']) { $text = [string]$item.Message }
                foreach ($line in @($text -split "`r?`n")) { $lines.Add([string]$line) }
            }
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i].Trim() -eq 'To theme it again, run:') {
                    if (($i + 1) -ge $lines.Count) { return '' }
                    return $lines[$i + 1].Trim()
                }
            }
            return ''
        }
        function script:Get-ChromaParsedHint {
            param([string]$Hint)
            $prefix = 'To theme it again, run: '
            $command = $Hint
            if ($command.StartsWith($prefix)) { $command = $command.Substring($prefix.Length) }
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($command, [ref]$tokens, [ref]$parseErrors)
            $errorCount = 0
            if ($null -ne $parseErrors) { $errorCount = @($parseErrors).Count }
            $statements = @()
            if ($ast.EndBlock -and $ast.EndBlock.Statements) { $statements = @($ast.EndBlock.Statements) }
            $argument = $null
            $argumentCount = 0
            if ($statements.Count -eq 1 -and $statements[0].PipelineElements) {
                $pipelines = @($statements[0].PipelineElements)
                if ($pipelines.Count -eq 1) {
                    $takeNext = $false
                    foreach ($element in @($pipelines[0].CommandElements)) {
                        if ($takeNext) {
                            $argumentCount++
                            if ($argumentCount -eq 1) { $argument = $element }
                            $takeNext = $false
                            continue
                        }
                        if ($element -is [System.Management.Automation.Language.CommandParameterAst] -and $element.ParameterName -eq 'Profiles') {
                            $takeNext = $true
                        }
                    }
                }
            }
            return [pscustomobject]@{
                Command        = $command
                ErrorCount     = $errorCount
                StatementCount = $statements.Count
                Argument       = $argument
                ArgumentCount  = $argumentCount
            }
        }
        # Straight apostrophe, all four curly quotes, the injection name, and a long name.
        $script:RethemeHintTabs = @(
            "Bob's Shell",
            ('Bob' + [char]0x2019 + 's Shell'),
            ([string][char]0x2018 + 'x'),
            ('a' + [char]0x201A + 'b' + [char]0x201B + 'c'),
            ('x' + [char]0x2019 + '; Write-Output PWNED; ' + [char]0x2019),
            ('Long Tab ' + ('X' * 90))
        )
        function script:New-ChromaSharedGuidSettings {
            $stableDir = Join-Path $script:Lab 'stable-shared-guid'
            $previewDir = Join-Path $script:Lab 'preview-shared-guid'
            New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
            $stable = Join-Path $stableDir 'settings.json'
            $preview = Join-Path $previewDir 'settings.json'
            $stableText = $script:ProfileSettings
            $previewText = $script:ProfileSettings.Replace('"name": "Git Bash"', '"name": "Other Bash"')
            [System.IO.File]::WriteAllText($stable, $stableText, $script:Utf8)
            [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
            $env:CHROMA_LAB_STABLE = $stable
            $env:CHROMA_LAB_PREVIEW = $preview
            return [pscustomobject]@{
                Stable      = $stable
                Preview     = $preview
                StableText  = $stableText
                PreviewText = $previewText
                OtherBash   = (Get-ChromaLabProfileSlice $previewText 'Other Bash')
            }
        }
        function script:Write-ChromaProfileSettings {
            Reset-ChromaLab
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:ProfileSettings, $script:Utf8)
            $env:CHROMA_WT_VERSION = '1.21.3231.0'
        }
        function script:New-ChromaPackageLabPaths {
            param([string]$Name)
            $root = Join-Path $script:Lab $Name
            $stableDir = Join-Path $root (Join-Path 'Packages' (Join-Path 'Microsoft.WindowsTerminal_8wekyb3d8bbwe' 'LocalState'))
            $previewDir = Join-Path $root (Join-Path 'Packages' (Join-Path 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe' 'LocalState'))
            New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
            return [pscustomobject]@{
                Stable  = (Join-Path $stableDir 'settings.json')
                Preview = (Join-Path $previewDir 'settings.json')
            }
        }
        function script:Restore-ChromaNamedProfileApply {
            [System.IO.File]::WriteAllBytes($env:CHROMA_SETTINGS_PATH, $script:NamedProfileSettingsBytes)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $script:NamedProfileStateBytes)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $script:NamedProfileDesktopBytes)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $script:NamedProfileCoreBytes)
        }
        Write-ChromaProfileSettings
        chroma apply ember -Profiles 'Git Bash','Command Prompt' -Json | Out-Null
        $script:NamedProfileSettingsBytes = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
        $script:NamedProfileStateBytes = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
        $script:NamedProfileDesktopBytes = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
        $script:NamedProfileCoreBytes = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
    }

    BeforeEach {
        Write-ChromaProfileSettings
    }

    It 'leaves non-PowerShell profiles alone by default' {
        $applied = chroma apply ember -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        @($applied.extraProfiles).Count | Should -Be 0
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Match '// user comment'
        $text | Should -Match '// git bash comment'
        $defaults = Get-ChromaLabProfileSlice $text 'defaults'
        $defaults | Should -Match '"colorScheme": "Campbell"'
        $defaults | Should -Not -Match 'Chroma - Ember'
        $defaults | Should -Match '// defaults comment'
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Ubuntu') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Azure Cloud Shell') | Should -Not -Match 'colorScheme'
        $cmd = Get-ChromaLabProfileSlice $text 'Command Prompt'
        $cmd | Should -Match '"colorScheme": "Campbell"'
        $cmd | Should -Not -Match 'Chroma - Ember'
        $desktop = Get-ChromaLabProfileSlice $text 'Windows PowerShell'
        $desktop | Should -Match '"colorScheme": "Chroma - Ember"'
        $desktop | Should -Match '"opacity": 100'
    }

    It 'sets colorScheme only on the named profiles' {
        $applied = chroma apply ember -Profiles 'Git Bash','Command Prompt' -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $applied.code | Should -Be 0
        @($applied.extraProfiles) | Should -Contain 'Git Bash'
        @($applied.extraProfiles) | Should -Contain 'Command Prompt'
        @($applied.extraProfiles) | Should -Not -Contain 'Ubuntu'
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $text | Should -Match '// git bash comment'
        $bash = Get-ChromaLabProfileSlice $text 'Git Bash'
        $bash | Should -Match '"colorScheme": "Chroma - Ember"'
        $bash | Should -Match '"source": "Git"'
        $bash | Should -Not -Match 'opacity'
        $bash | Should -Not -Match 'cursorShape'
        $bash | Should -Not -Match 'font'
        $bash | Should -Not -Match 'backgroundImage'
        $cmd = Get-ChromaLabProfileSlice $text 'Command Prompt'
        $cmd | Should -Match '"colorScheme": "Chroma - Ember"'
        $cmd | Should -Not -Match 'Campbell'
        $cmd | Should -Not -Match 'opacity'
        (Get-ChromaLabProfileSlice $text 'Ubuntu') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Azure Cloud Shell') | Should -Not -Match 'colorScheme'
        $defaults = Get-ChromaLabProfileSlice $text 'defaults'
        $defaults | Should -Match '"colorScheme": "Campbell"'
        $defaults | Should -Not -Match 'Chroma - Ember'
        $desktop = Get-ChromaLabProfileSlice $text 'Windows PowerShell'
        $desktop | Should -Match '"colorScheme": "Chroma - Ember"'
        $desktop | Should -Match '"opacity": 100'
        @([regex]::Matches($desktop, 'colorScheme')).Count | Should -Be 1
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
        $saved | Should -Contain 'Git Bash'
        $saved | Should -Contain 'Command Prompt'
        $saved | Should -Not -Contain 'Ubuntu'
    }

    It 'accepts a profile name without regard to case and from a bare slug' {
        $applied = chroma ember -Profiles 'git bash' -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $applied.slug | Should -Be 'ember'
        @($applied.extraProfiles) | Should -Be @('Git Bash')
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
        (Get-ChromaLabProfileSlice $text 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
    }

    It 'covers every profile with -AllProfiles, including dynamic and hidden ones' {
        $applied = chroma apply ember -AllProfiles -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        foreach ($name in @('Git Bash', 'Command Prompt', 'Ubuntu', 'Azure Cloud Shell')) {
            @($applied.extraProfiles) | Should -Contain $name
            $slice = Get-ChromaLabProfileSlice (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) $name
            $slice | Should -Match '"colorScheme": "Chroma - Ember"'
        }
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $ubuntu = Get-ChromaLabProfileSlice $text 'Ubuntu'
        $ubuntu | Should -Match '"source": "Windows.Terminal.Wsl"'
        $ubuntu | Should -Not -Match 'opacity'
        $azure = Get-ChromaLabProfileSlice $text 'Azure Cloud Shell'
        $azure | Should -Match '"hidden": true'
        $azure | Should -Match '"source": "Windows.Terminal.Azure"'
        $defaults = Get-ChromaLabProfileSlice $text 'defaults'
        $defaults | Should -Match '"colorScheme": "Campbell"'
        $defaults | Should -Not -Match 'Chroma - Ember'
        $desktop = Get-ChromaLabProfileSlice $text 'Windows PowerShell'
        @([regex]::Matches($desktop, 'colorScheme')).Count | Should -Be 1
        $help = @(chroma help) -join "`n"
        $help | Should -Match '-Profiles'
        $help | Should -Match '-AllProfiles'
        $help | Should -Match '16 colors, background, foreground, and cursor'
        $help | Should -Match 'mintty'
        $help | Should -Match 'not supported yet'
    }

    It 'rejects an unknown profile name with exit 2 and a close match' {
        $before = Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH
        $failed = chroma apply ember -Profiles 'GitBash' -Json | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 2
        $LASTEXITCODE | Should -Be 2
        $failed.error | Should -Be "chroma: Unknown profile 'GitBash'. Available profiles: Windows PowerShell, PowerShell, Command Prompt, Git Bash, Ubuntu, Azure Cloud Shell. Did you mean 'Git Bash'?"
        $none = chroma apply ember -Profiles 'xyzzy' -Json | ConvertFrom-Json
        $none.code | Should -Be 2
        $none.error | Should -Be "chroma: Unknown profile 'xyzzy'. Available profiles: Windows PowerShell, PowerShell, Command Prompt, Git Bash, Ubuntu, Azure Cloud Shell."
        $none.error | Should -Not -Match 'Did you mean'
        $both = chroma apply ember -Profiles 'Git Bash' -AllProfiles -Json | ConvertFrom-Json
        $both.code | Should -Be 2
        $both.error | Should -Be 'chroma: Pass -Profiles or -AllProfiles, not both.'
        @([regex]::Matches([string]$both.error, 'chroma:')).Count | Should -Be 1
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before.Hash
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
    }

    It 'rejects -Profiles with no name and prints one chroma prefix' {
        $before = Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH
        $failed = chroma apply ember -Profiles '' -Json | ConvertFrom-Json
        $failed.ok | Should -BeFalse
        $failed.code | Should -Be 2
        $failed.error | Should -Be 'chroma: -Profiles needs a profile name.'
        @([regex]::Matches([string]$failed.error, 'chroma:')).Count | Should -Be 1
        $LASTEXITCODE | Should -Be 2
        (Get-FileHash -LiteralPath $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before.Hash
        Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
    }

    It 'restores an absent key and an original colorScheme on undo' {
        Restore-ChromaNamedProfileApply
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.code | Should -Be 0
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Match '// git bash comment'
        $cmd = Get-ChromaLabProfileSlice $text 'Command Prompt'
        $cmd | Should -Match '"colorScheme": "Campbell"'
        $cmd | Should -Not -Match 'Chroma - Ember'
        (Get-ChromaLabProfileSlice $text 'Ubuntu') | Should -Not -Match 'colorScheme'
        $text | Should -Not -Match 'Chroma - Ember'
    }

    It 'leaves a colorScheme the user changed after apply' {
        Restore-ChromaNamedProfileApply
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $bash = Get-ChromaLabProfileSlice $text 'Git Bash'
        $edited = $bash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Vintage"')
        $text = $text.Replace($bash, $edited)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.hashMismatch | Should -BeTrue
        @($undo.conflicts) | Should -Contain 'colorScheme'
        $leftTab = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
        @($undo.warnings) | Should -Contain $leftTab
        @($undo.warnings | Where-Object { $_ -eq $leftTab }).Count | Should -Be 1
        (@($undo.warnings) -join "`n") | Should -Not -Match 'To theme it again'
        $after = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $after 'Git Bash') | Should -Match '"colorScheme": "Vintage"'
        (Get-ChromaLabProfileSlice $after 'Git Bash') | Should -Not -Match 'Chroma - Ember'
        (Get-ChromaLabProfileSlice $after 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
        (Get-ChromaLabProfileSlice $after 'Windows PowerShell') | Should -Not -Match 'colorScheme'
    }

    It 'keeps the extra profile set when the theme changes' {
        Restore-ChromaNamedProfileApply
        $switched = chroma apply moss -Json | ConvertFrom-Json
        $switched.ok | Should -BeTrue
        @($switched.extraProfiles) | Should -Contain 'Git Bash'
        @($switched.extraProfiles) | Should -Contain 'Command Prompt'
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Not -Match 'opacity'
        (Get-ChromaLabProfileSlice $text 'Command Prompt') | Should -Match '"colorScheme": "Chroma - Moss"'
        (Get-ChromaLabProfileSlice $text 'Ubuntu') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Windows PowerShell') | Should -Match '"colorScheme": "Chroma - Moss"'
        $replaced = chroma apply linen -Profiles 'Ubuntu' -Json | ConvertFrom-Json
        $replaced.ok | Should -BeTrue
        @($replaced.extraProfiles) | Should -Be @('Ubuntu')
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
        (Get-ChromaLabProfileSlice $text 'Ubuntu') | Should -Match '"colorScheme": "Chroma - Linen"'
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Ubuntu') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
        $text | Should -Not -Match 'Chroma -'
    }

    It 'restores extra profiles on uninstall, including an absent key' {
        $savedDocs = $env:CHROMA_DOCUMENTS
        $docs = Join-Path $script:Lab 'profile-uninstall-docs'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        try {
            $env:CHROMA_DOCUMENTS = $docs
            Restore-ChromaNamedProfileApply
            $done = chroma uninstall -Json | ConvertFrom-Json
            $done.ok | Should -BeTrue
            $done.code | Should -Be 0
            $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
            (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Not -Match 'colorScheme'
            (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Match '// git bash comment'
            (Get-ChromaLabProfileSlice $text 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
            $text | Should -Not -Match 'Chroma - Ember'
            (Read-ChromaLabText $env:CHROMA_PROFILE_CORE) | Should -Not -Match '# chroma:active'
        }
        finally {
            if ($null -eq $savedDocs) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
            if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        }
    }

    It 'accepts a profile that exists in only one of two settings files' {
        $stableDir = Join-Path $script:Lab 'stable-settings'
        $previewDir = Join-Path $script:Lab 'preview-settings'
        New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
        $stable = Join-Path $stableDir 'settings.json'
        $preview = Join-Path $previewDir 'settings.json'
        $stableText = $script:ProfileSettings.Replace('"name": "Git Bash"', '"name": "Stable Only"')
        $previewText = $script:ProfileSettings
        [System.IO.File]::WriteAllText($stable, $stableText, $script:Utf8)
        [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $stable
        $env:CHROMA_LAB_PREVIEW = $preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $applied.code | Should -Be 0
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Stable Only') | Should -Not -Match 'colorScheme'
            (Read-ChromaLabText $stable) | Should -Not -Match '"name": "Git Bash"'
            $failed = chroma apply ember -Profiles 'GitBash' -Json | ConvertFrom-Json
            $failed.code | Should -Be 2
            $failed.error | Should -Be "chroma: Unknown profile 'GitBash'. Available profiles: Windows PowerShell, PowerShell, Command Prompt, Stable Only, Ubuntu, Azure Cloud Shell, Git Bash. Did you mean 'Git Bash'?"
            $failed.error | Should -Not -Match '\(Preview\)'
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'does not treat PowerShell profiles as extras when -CurrentOnly is set' {
        $env:CHROMA_EDITION = 'Core'
        $applied = chroma apply ember -AllProfiles -CurrentOnly -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $desktop = Get-ChromaLabProfileSlice $text 'Windows PowerShell'
        $desktop | Should -Not -Match 'colorScheme'
        $desktop | Should -Not -Match 'opacity'
        $core = Get-ChromaLabProfileSlice $text 'PowerShell'
        $core | Should -Match '"colorScheme": "Chroma - Ember"'
        $core | Should -Match '"opacity": 100'
        $bash = Get-ChromaLabProfileSlice $text 'Git Bash'
        $bash | Should -Match '"colorScheme": "Chroma - Ember"'
        $bash | Should -Not -Match 'opacity'
        @($applied.extraProfiles) | Should -Not -Contain 'Windows PowerShell'
        @($applied.extraProfiles) | Should -Not -Contain 'PowerShell'
        @($applied.extraProfiles) | Should -Contain 'Git Bash'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
        $saved | Should -Not -Contain 'Windows PowerShell'
        $saved | Should -Not -Contain 'PowerShell'
        $saved | Should -Contain 'Git Bash'
        $again = chroma apply moss -CurrentOnly -Json | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Windows PowerShell') | Should -Not -Match 'colorScheme'
        (Get-ChromaLabProfileSlice $text 'PowerShell') | Should -Match '"colorScheme": "Chroma - Moss"'
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
        $saved | Should -Not -Contain 'Windows PowerShell'
        $saved | Should -Not -Contain 'PowerShell'
    }

    It 'restores the original values after -AllProfiles is applied twice' {
        $original = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        chroma apply ember -AllProfiles -Json | Out-Null
        chroma apply moss -AllProfiles -Json | Out-Null
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.code | Should -Be 0
        $after = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        $after | Should -Be $original
    }

    It 'leaves a changed Git Bash tab alone on the next theme and themes it again from the hint' {
        $original = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        Restore-ChromaNamedProfileApply
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $bash = Get-ChromaLabProfileSlice $text 'Git Bash'
        $edited = $bash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
        $text = $text.Replace($bash, $edited)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $printed = @()
        $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
        $switched.ok | Should -BeTrue
        $left = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
        $hint = "To theme it again, run: chroma apply moss -Profiles 'Git Bash'"
        @($switched.warnings | Where-Object { $_ -eq $left }).Count | Should -Be 1
        @($switched.warnings | Where-Object { $_ -eq $hint }).Count | Should -Be 1
        $flatPrinted = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        @([regex]::Matches($flatPrinted, [regex]::Escape($left))).Count | Should -Be 1
        @($switched.extraProfiles) | Should -Not -Contain 'Git Bash'
        @($switched.extraProfiles) | Should -Contain 'Command Prompt'
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
        (Get-ChromaLabProfileSlice $text 'Git Bash') | Should -Not -Match 'Chroma - Moss'
        (Get-ChromaLabProfileSlice $text 'Command Prompt') | Should -Match '"colorScheme": "Chroma - Moss"'
        $snapshotSettings = Join-Path $script:Lab 'git-bash-snapshot-settings.json'
        $snapshotState = Join-Path $script:Lab 'git-bash-snapshot-state.json'
        [System.IO.File]::Copy($env:CHROMA_SETTINGS_PATH, $snapshotSettings, $true)
        [System.IO.File]::Copy($env:CHROMA_STATE_PATH, $snapshotState, $true)
        $command = Get-ChromaPrintedHintCommand $printed
        $command | Should -Be "chroma apply moss -Profiles 'Git Bash'"
        Invoke-Expression $command | Out-Null
        (Get-ChromaLabProfileSlice (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
        [System.IO.File]::Copy($snapshotSettings, $env:CHROMA_SETTINGS_PATH, $true)
        [System.IO.File]::Copy($snapshotState, $env:CHROMA_STATE_PATH, $true)
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $after = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        (Get-ChromaLabProfileSlice $after 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
        $masked = $after.Replace('"commandline": "bash.exe",' + "`n" + '                "colorScheme": "Solarized"', '"commandline": "bash.exe"')
        $masked | Should -Be $original
    }

    It 'keeps a hand-edited Git Bash scheme that started as One Half Dark' {
        $started = $script:ProfileSettings.Replace('"commandline": "bash.exe"', '"commandline": "bash.exe",' + "`n" + '                "colorScheme": "One Half Dark"')
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $started, $script:Utf8)
        $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        (Get-ChromaLabProfileSlice (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $recorded = @($state.files | ForEach-Object { @($_.entries) } | Where-Object { [string]$_.profileName -eq 'Git Bash' -and [string]$_.property -eq 'colorScheme' })
        @($recorded).Count | Should -Be 1
        [string]$recorded[0].priorText | Should -Be '"One Half Dark"'
        [string]$recorded[0].writtenText | Should -Be '"Chroma - Ember"'
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $bash = Get-ChromaLabProfileSlice $text 'Git Bash'
        $edited = $bash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
        $text = $text.Replace($bash, $edited)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $printed = @()
        $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
        $switched.ok | Should -BeTrue
        $left = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
        $hint = "To theme it again, run: chroma apply moss -Profiles 'Git Bash'"
        @($switched.warnings | Where-Object { $_ -eq $left }).Count | Should -Be 1
        @($switched.warnings | Where-Object { $_ -eq $hint }).Count | Should -Be 1
        $flatPrinted = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        @([regex]::Matches($flatPrinted, [regex]::Escape($left))).Count | Should -Be 1
        @([regex]::Matches($flatPrinted, [regex]::Escape($hint))).Count | Should -Be 1
        @($switched.extraProfiles) | Should -Not -Contain 'Git Bash'
        (Get-ChromaLabProfileSlice (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
        $saved | Should -Not -Contain 'Git Bash'
        $kept = @($state.files | ForEach-Object { @($_.entries) } | Where-Object { [string]$_.profileName -eq 'Git Bash' -and [string]$_.property -eq 'colorScheme' })
        foreach ($entry in @($kept)) {
            if ($null -eq $entry) { continue }
            [string]$entry.priorText | Should -Be '"One Half Dark"'
            [string]$entry.writtenText | Should -Not -Be '"Solarized"'
        }
        $stateRaw = [System.IO.File]::ReadAllText($env:CHROMA_STATE_PATH)
        $stateRaw | Should -Not -Match '"priorText"\s*:\s*"\\"Solarized\\""'
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $after = Get-ChromaLabProfileSlice (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) 'Git Bash'
        $after | Should -Match '"colorScheme": "Solarized"'
        $after | Should -Not -Match 'Chroma - Moss'
        $after | Should -Not -Match 'Chroma - Ember'
        $after | Should -Not -Match 'One Half Dark'
    }

    It 'restores One Half Dark when the user never edits the tab' {
        $started = $script:ProfileSettings.Replace('"commandline": "bash.exe"', '"commandline": "bash.exe",' + "`n" + '                "colorScheme": "One Half Dark"')
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $started, $script:Utf8)
        chroma apply ember -Profiles 'Git Bash' -Json | Out-Null
        $emberState = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $emberPrior = @($emberState.files | ForEach-Object { @($_.entries) } | Where-Object { [string]$_.profileName -eq 'Git Bash' -and [string]$_.property -eq 'colorScheme' })
        [string]$emberPrior[0].priorText | Should -Be '"One Half Dark"'
        $switched = chroma apply moss -Json | ConvertFrom-Json
        $switched.ok | Should -BeTrue
        (Get-ChromaLabProfileSlice (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $priors = @($state.files | ForEach-Object { @($_.entries) } | Where-Object { [string]$_.profileName -eq 'Git Bash' -and [string]$_.property -eq 'colorScheme' })
        @($priors).Count | Should -Be 1
        [string]$priors[0].priorText | Should -Be '"One Half Dark"'
        [string]$priors[0].writtenText | Should -Be '"Chroma - Moss"'
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $after = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        (Get-ChromaLabProfileSlice $after 'Git Bash') | Should -Match '"colorScheme": "One Half Dark"'
        (Get-ChromaLabProfileSlice $after 'Git Bash') | Should -Not -Match 'Chroma -'
        $after | Should -Be $started
    }

    It 'themes only the named tab when the other file shares its guid' {
        $lab = New-ChromaSharedGuidSettings
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $appliedRaw = chroma apply ember -Profiles 'Git Bash' -Json
            $appliedRaw | Should -Not -Match 'Other Bash'
            $applied = $appliedRaw | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $applied.code | Should -Be 0
            @($applied.extraProfiles) | Should -Be @('Git Bash')
            @($applied.warnings | Where-Object { $_ -match 'Other Bash' }).Count | Should -Be 0
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Be $lab.OtherBash
            (Read-ChromaLabText $lab.Preview) | Should -Not -Match '"name": "Git Bash"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
            $printed = @()
            $againRaw = chroma apply moss -Json -WarningVariable printed
            $againRaw | Should -Not -Match 'Other Bash'
            $again = $againRaw | ConvertFrom-Json
            $again.ok | Should -BeTrue
            @($again.extraProfiles) | Should -Be @('Git Bash')
            @($again.warnings | Where-Object { $_ -match 'Other Bash' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ')
            $flat | Should -Not -Match 'Other Bash'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Be $lab.OtherBash
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
            $saved | Should -Contain 'Git Bash'
            $saved | Should -Not -Contain 'Other Bash'
            $otherEntries = @($state.files | ForEach-Object { @($_.entries) } | Where-Object { $_ -and [string]$_.profileName -eq 'Other Bash' })
            @($otherEntries).Count | Should -Be 0
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            @($undo.warnings | Where-Object { $_ -match 'Other Bash' }).Count | Should -Be 0
            [System.IO.File]::ReadAllText($lab.Stable) | Should -Be $lab.StableText
            [System.IO.File]::ReadAllText($lab.Preview) | Should -Be $lab.PreviewText
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'themes every tab with -AllProfiles when the same guid has two names' {
        $lab = New-ChromaSharedGuidSettings
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -AllProfiles -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            @($applied.extraProfiles) | Should -Contain 'Git Bash'
            @($applied.extraProfiles) | Should -Contain 'Other Bash'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            $again = chroma apply moss -Json | ConvertFrom-Json
            $again.ok | Should -BeTrue
            @($again.extraProfiles) | Should -Contain 'Git Bash'
            @($again.extraProfiles) | Should -Contain 'Other Bash'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            [System.IO.File]::ReadAllText($lab.Stable) | Should -Be $lab.StableText
            [System.IO.File]::ReadAllText($lab.Preview) | Should -Be $lab.PreviewText
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'restores every tab when one settings file repeats a guid' {
        $original = @'
{
    "profiles": {
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell"
            },
            {
                "guid": "{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}",
                "name": "Git Bash",
                "colorScheme": "Campbell"
            },
            {
                "guid": "{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}",
                "name": "Other Bash",
                "colorScheme": "One Half Dark"
            }
        ]
    },
    "schemes": []
}
'@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply moss -AllProfiles -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        @($applied.extraProfiles) | Should -Contain 'Git Bash'
        @($applied.extraProfiles) | Should -Contain 'Other Bash'
        $themed = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $themed 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
        (Get-ChromaLabProfileSlice $themed 'Other Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
        $printed = @()
        $again = chroma apply ember -Json -WarningVariable printed | ConvertFrom-Json
        $again.ok | Should -BeTrue
        @($again.extraProfiles) | Should -Contain 'Git Bash'
        @($again.extraProfiles) | Should -Contain 'Other Bash'
        @($again.warnings | Where-Object { $_ -match 'changed after Chroma' }).Count | Should -Be 0
        ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') | Should -Not -Match 'changed after Chroma'
        $againText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $againText 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
        (Get-ChromaLabProfileSlice $againText 'Other Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
        $undoPrinted = @()
        $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        @($undo.warnings | Where-Object { $_ -match 'changed after Chroma' }).Count | Should -Be 0
        ((@($undoPrinted) | ForEach-Object { [string]$_ }) -join ' ') | Should -Not -Match 'changed after Chroma'
        $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        (Get-ChromaLabProfileSlice $restored 'Git Bash') | Should -Match '"colorScheme": "Campbell"'
        (Get-ChromaLabProfileSlice $restored 'Other Bash') | Should -Match '"colorScheme": "One Half Dark"'
        $restored | Should -Be $original
    }

    It 'keeps a valid JSONC file when the last member has an inline comment and no comma' {
        $original = @'
{
    "profiles": {
        "list": [
            {
                "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
                "name": "Windows PowerShell" // my note
            }
        ]
    },
    "schemes": []
}
'@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $parsed = InModuleScope Chroma -Parameters @{ Text = $text } { param($Text) try { $null = Read-ChromaJsonCDocument $Text; $true } catch { $false } }
        $parsed | Should -BeTrue
        $text | Should -Match '"name": "Windows PowerShell", // my note'
        $nameAt = $text.IndexOf('"name": "Windows PowerShell"')
        $schemeAt = $text.IndexOf('"colorScheme"')
        $schemeAt | Should -BeGreaterThan $nameAt
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.code | Should -Be 0
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'keeps key order when the last member has an inline comment and a comma' {
        $original = @'
{
    "profiles": {
        "list": [
            {
                "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}",
                "name": "PowerShell",
                "source": "Windows.Terminal.PowershellCore", // inline note
            }
        ]
    },
    "schemes": []
}
'@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $parsed = InModuleScope Chroma -Parameters @{ Text = $text } { param($Text) try { $null = Read-ChromaJsonCDocument $Text; $true } catch { $false } }
        $parsed | Should -BeTrue
        $sourceAt = $text.IndexOf('"source": "Windows.Terminal.PowershellCore"')
        $schemeAt = $text.LastIndexOf('"colorScheme"')
        $schemeAt | Should -BeGreaterThan $sourceAt
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'restores a single-line profile that already ended with a comma' {
        $original = @'
{
    "profiles": {
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell" },
            { "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "name": "Command Prompt", },
        ]
    },
    "schemes": []
}
'@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -AllProfiles -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Be $original
    }

    It 'restores a single-line profile that Chroma themed' {
        $template = @'
{
    "profiles": {
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", },
            { "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}", "name": "PowerShell", "source": "Windows.Terminal.PowershellCore", },
            { "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "name": "Command Prompt", },
            { "guid": "{b453ae62-4e3d-5e58-b989-0a998ec441b8}", "name": "Azure Cloud Shell", "source": "Windows.Terminal.Azure", }
        ]
    },
    "schemes": []
}
'@
        $template = $template.Replace("`r`n", "`n").Replace("`r", "`n")
        $bom = New-Object System.Text.UTF8Encoding $true
        foreach ($encoding in @('lf', 'crlf', 'bom')) {
            $text = $template
            $writer = $script:Utf8
            if ($encoding -eq 'crlf') { $text = $text.Replace("`n", "`r`n") }
            if ($encoding -eq 'bom') { $writer = $bom }
            if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) {
                Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
            }
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $writer)
            $before = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
            $applied = chroma apply ember -AllProfiles -NoWindowTheme -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $themed = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
            [Convert]::ToBase64String($themed) | Should -Not -Be ([Convert]::ToBase64String($before))
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undo.code | Should -Be 0
            $after = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
            [Convert]::ToBase64String($after) | Should -Be ([Convert]::ToBase64String($before))
        }
    }

    It 'uninstall restores a single-line profile that Chroma themed' {
        $template = @'
{
    "profiles": {
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", },
            { "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}", "name": "PowerShell", "source": "Windows.Terminal.PowershellCore", },
            { "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "name": "Command Prompt", },
            { "guid": "{b453ae62-4e3d-5e58-b989-0a998ec441b8}", "name": "Azure Cloud Shell", "source": "Windows.Terminal.Azure", }
        ]
    },
    "schemes": []
}
'@
        $template = $template.Replace("`r`n", "`n").Replace("`r", "`n")
        $bom = New-Object System.Text.UTF8Encoding $true
        $docs = Join-Path $script:Lab 'single-line-docs'
        if (-not (Test-Path -LiteralPath $docs)) { New-Item -ItemType Directory -Path $docs | Out-Null }
        $env:CHROMA_DOCUMENTS = $docs
        try {
            foreach ($encoding in @('lf', 'crlf', 'bom')) {
                $text = $template
                $writer = $script:Utf8
                if ($encoding -eq 'crlf') { $text = $text.Replace("`n", "`r`n") }
                if ($encoding -eq 'bom') { $writer = $bom }
                if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) {
                    Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
                }
                [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $writer)
                $before = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
                $applied = chroma apply ember -AllProfiles -NoWindowTheme -Json | ConvertFrom-Json
                $applied.ok | Should -BeTrue
                $removed = chroma uninstall -Json | ConvertFrom-Json
                $removed.ok | Should -BeTrue
                $removed.code | Should -Be 0
                $LASTEXITCODE | Should -Be 0
                $after = [System.IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
                [Convert]::ToBase64String($after) | Should -Be ([Convert]::ToBase64String($before))
            }
        }
        finally {
            Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue
        }
    }

    It 'restores a comment-only schemes array and a trailing root comment' {
        $env:CHROMA_WT_VERSION = '1.21.3231.0'
        $cases = @(
            @{
                Name   = 'line-comment'
                Window = $false
                Text   = @'
{
    "profiles": { "list": [
        { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell" }
    ] },
    "schemes": [
        // only a comment
    ]
}
'@
            },
            @{
                Name   = 'block-comment'
                Window = $false
                Text   = @'
{
    "profiles": { "list": [
        { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell" }
    ] },
    "schemes": [
        /* blk */
    ]
}
'@
            },
            @{
                Name   = 'trailing-schemes'
                Window = $true
                Text   = @'
{
    "profiles": { "list": [
        { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell" }
    ] },
    "schemes": [] /* blk */
}
'@
            },
            @{
                Name   = 'trailing-profiles'
                Window = $true
                Text   = @'
{
    "profiles": { "list": [
        { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell" }
    ] } /* blk */
}
'@
            }
        )
        foreach ($case in $cases) {
            $text = [string]$case.Text
            $text = $text.Replace("`r`n", "`n").Replace("`r", "`n")
            if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) {
                Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
            }
            [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
            if ($case.Window) { $applied = chroma apply ember -Json | ConvertFrom-Json }
            else { $applied = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json }
            $applied.ok | Should -BeTrue
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
            if ($restored -cne $text) { throw ($case.Name + ' changed') }
            $restored | Should -Be $text
        }
    }

    It 'restores twin tabs after a profile is inserted ahead of them' {
        $twin = '{99999999-2222-4333-8444-555555555555}'
        $original = @"
{
    `"profiles`": {
        `"list`": [
            { `"guid`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`", `"name`": `"Windows PowerShell`" },
            { `"guid`": `"$twin`", `"name`": `"Twin`", `"colorScheme`": `"Tango Dark`" },
            { `"guid`": `"$twin`", `"name`": `"Twin`" }
        ]
    },
    `"schemes`": []
}
"@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -Profiles 'Twin' -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $inserted = '            { "guid": "{cccccccc-2222-4333-8444-555555555555}", "name": "Inserted" },'
        $marker = '            { "guid": "{99999999'
        $at = $text.IndexOf($marker)
        $at | Should -BeGreaterThan 0
        $text = $text.Substring(0, $at) + $inserted + "`n" + $text.Substring($at)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $printed = @()
        $undo = chroma undo -Json -WarningVariable printed | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $undo.code | Should -Be 0
        ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') | Should -Not -Match 'Argument types do not match'
        [string]$undo.error | Should -BeNullOrEmpty
        $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $restored | Should -Not -Match 'Chroma - '
        $restored | Should -Match '"name": "Inserted"'
        $restored | Should -Match '"colorScheme": "Tango Dark"'
        $needle = '            { "guid": "{99999999'
        $needleAt = $original.IndexOf($needle)
        $expected = $original.Substring(0, $needleAt) + $inserted + "`n" + $original.Substring($needleAt)
        $restored | Should -Be $expected
    }

    It 'round-trips a generated set of commented settings files' {
        $broken = New-Object System.Collections.Generic.List[string]
        $guid = '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}'
        $profiles = @(
            @"
            {
                `"guid`": `"$guid`",
                `"name`": `"Windows PowerShell`",
                `"commandline`": `"powershell.exe`" // keep me
            }
"@,
            @"
            {
                `"guid`": `"$guid`",
                `"name`": `"Windows PowerShell`",
                `"commandline`": `"powershell.exe`", // keep me
            }
"@,
            @"
            {
                `"guid`": `"$guid`",
                `"name`": `"Windows PowerShell`",
                `"commandline`": `"powershell.exe`" /* keep me */
            }
"@,
            @"
            {
                `"guid`": `"$guid`",
                `"name`": `"Windows PowerShell`",
                `"commandline`": `"powershell.exe`", /* keep me */
            }
"@,
            "{ `"guid`": `"$guid`", `"name`": `"Windows PowerShell`", `"commandline`": `"powershell.exe`" /* keep */ }",
            "{ `"guid`": `"$guid`", `"name`": `"Windows PowerShell`", `"commandline`": `"powershell.exe`", /* keep */ }",
            @"
            {
                `"guid`": `"$guid`",
                `"name`": `"Windows PowerShell`"
                // own line
            }
"@
        )
        $schemes = @(
            '[]',
            @"
[
        { `"name`": `"Campbell`", `"background`": `"#0C0C0C`" } // mine
    ]
"@,
            '[ { "name": "Campbell", "background": "#0C0C0C" } /* mine */ ]',
            @"
[
        {
            `"name`": `"Campbell`",
            `"background`": `"#0C0C0C`" // swatch
        }
    ]
"@
        )
        $roots = @(
            'inside',
            'note-after',
            'note-before-schemes'
        )
        $case = 0
        $ran = 0
        foreach ($profile in $profiles) {
            if ($ran -ge 16) { break }
            foreach ($scheme in $schemes) {
                if ($ran -ge 16) { break }
                foreach ($root in $roots) {
                    if ($ran -ge 16) { break }
                    $case++
                    $body = ''
                    if ($root -eq 'inside') {
                        $body = "{`n    `"profiles`": { `"list`": [`n$profile`n    ] },`n    `"schemes`": $scheme`n}`n"
                    }
                    elseif ($root -eq 'note-after') {
                        $body = "{`n    `"profiles`": { `"list`": [`n$profile`n    ] }, // note`n    `"schemes`": $scheme`n}`n"
                    }
                    else {
                        $body = "{`n    `"profiles`": { `"list`": [`n$profile`n    ] } // note`n    , `"schemes`": $scheme`n}`n"
                    }
                    $body = $body.Replace("`r`n", "`n").Replace("`r", "`n")
                    $originalOk = InModuleScope Chroma -Parameters @{ Text = $body } {
                        param($Text)
                        try { $null = Read-ChromaJsonCDocument $Text; $true } catch { $false }
                    }
                    if (-not $originalOk) { continue }
                    $ran++
                    if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) {
                        Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
                    }
                    [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $body, $script:Utf8)
                    $applied = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
                    $text = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
                    $parsed = InModuleScope Chroma -Parameters @{ Text = $text } {
                        param($Text)
                        try { $null = Read-ChromaJsonCDocument $Text; $true } catch { $false }
                    }
                    if (-not $applied.ok -or -not $parsed -or [int]$LASTEXITCODE -ne 0) {
                        $broken.Add('apply ' + $case + ' ' + [string]$applied.error)
                        continue
                    }
                    $undo = chroma undo -Json | ConvertFrom-Json
                    $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
                    if (-not $undo.ok -or ($restored -cne $body)) {
                        $broken.Add('undo ' + $case)
                        continue
                    }
                    $again = chroma apply moss -NoWindowTheme -Json | ConvertFrom-Json
                    $againText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
                    $againOk = InModuleScope Chroma -Parameters @{ Text = $againText } {
                        param($Text)
                        try { $null = Read-ChromaJsonCDocument $Text; $true } catch { $false }
                    }
                    if (-not $again.ok -or -not $againOk) {
                        $broken.Add('reapply ' + $case + ' ' + [string]$again.error)
                    }
                }
            }
        }
        $crlf = "{`r`n    `"profiles`": { `"list`": [`r`n            {`r`n                `"guid`": `"$guid`",`r`n                `"name`": `"Windows PowerShell`",`r`n                `"commandline`": `"powershell.exe`" // keep me`r`n            }`r`n    ] },`r`n    `"schemes`": []`r`n}`r`n"
        if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) {
            Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force
        }
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $crlf, $script:Utf8)
        $appliedCrlf = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
        $crlfText = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $crlfOk = InModuleScope Chroma -Parameters @{ Text = $crlfText } {
            param($Text)
            try { $null = Read-ChromaJsonCDocument $Text; $true } catch { $false }
        }
        if (-not $appliedCrlf.ok -or -not $crlfOk) { $broken.Add('crlf apply ' + [string]$appliedCrlf.error) }
        else {
            $undoCrlf = chroma undo -Json | ConvertFrom-Json
            if (-not $undoCrlf.ok -or ((Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) -cne $crlf)) {
                $broken.Add('crlf undo')
            }
        }
        ($broken -join ' || ') | Should -Be ''
    }

    It 'does not call a deleted duplicate tab hand-edited' {
        $guid = '{11111111-2222-4333-8444-555555555555}'
        $original = @"
{
    `"profiles`": {
        `"list`": [
            { `"guid`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`", `"name`": `"Windows PowerShell`" },
            { `"guid`": `"$guid`", `"name`": `"Dup A`", `"colorScheme`": `"Vintage`" },
            { `"guid`": `"$guid`", `"name`": `"Dup B`" }
        ]
    },
    `"schemes`": []
}
"@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -AllProfiles -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($line in (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH).Split("`n")) { $lines.Add($line) }
        $drop = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '"Dup A"') { $drop = $i }
        }
        $drop | Should -BeGreaterThan 0
        $lines.RemoveAt($drop)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, ($lines -join "`n"), $script:Utf8)
        $printed = @()
        $undo = chroma undo -Json -WarningVariable printed | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ')
        $flat | Should -Not -Match "Left the 'Dup A' tab"
        @($undo.warnings | Where-Object { $_ -match "Left the 'Dup A' tab" }).Count | Should -Be 0
        $restored = Read-ChromaLabText $env:CHROMA_SETTINGS_PATH
        $restored | Should -Not -Match 'Dup A'
        $restored | Should -Not -Match 'Chroma - '
        $restored | Should -Match '"name": "Dup B"'
    }

    It 'says a hand-deleted duplicate tab was left out of this apply' {
        $guid = '{11111111-2222-4333-8444-555555555555}'
        $original = @"
{
    `"profiles`": {
        `"list`": [
            { `"guid`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`", `"name`": `"Windows PowerShell`" },
            { `"guid`": `"$guid`", `"name`": `"Dup A`", `"colorScheme`": `"Vintage`" },
            { `"guid`": `"$guid`", `"name`": `"Dup B`" }
        ]
    },
    `"schemes`": []
}
"@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -AllProfiles -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($line in (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH).Split("`n")) { $lines.Add($line) }
        $drop = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '"Dup A"') { $drop = $i }
        }
        $drop | Should -BeGreaterThan 0
        $lines.RemoveAt($drop)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, ($lines -join "`n"), $script:Utf8)
        $printed = @()
        $again = chroma apply moss -NoWindowTheme -Json -WarningVariable printed | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $deleted = "Profile 'Dup A' is no longer in settings.json, so this apply left it out."
        $left = "Left the 'Dup A' tab's colors as they are, because they were changed after Chroma set them."
        @($again.warnings | Where-Object { $_ -eq $deleted }).Count | Should -Be 1
        @($again.warnings | Where-Object { $_ -eq $left }).Count | Should -Be 0
        $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        $flat | Should -Match ([regex]::Escape($deleted))
        $flat | Should -Not -Match ([regex]::Escape($left))
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match 'Dup A'
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Match '"name": "Dup B"'
    }

    It 'says a duplicate picked by one name was left out when that tab was deleted' {
        $guid = '{11111111-2222-4333-8444-555555555555}'
        $original = @"
{
    `"profiles`": {
        `"list`": [
            { `"guid`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`", `"name`": `"Windows PowerShell`" },
            { `"guid`": `"$guid`", `"name`": `"Dup A`", `"colorScheme`": `"Vintage`" },
            { `"guid`": `"$guid`", `"name`": `"Dup B`" }
        ]
    },
    `"schemes`": []
}
"@
        $original = $original.Replace("`r`n", "`n").Replace("`r", "`n")
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $original, $script:Utf8)
        $applied = chroma apply ember -Profiles 'Dup A' -NoWindowTheme -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($line in (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH).Split("`n")) { $lines.Add($line) }
        $drop = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '"Dup A"') { $drop = $i }
        }
        $drop | Should -BeGreaterThan 0
        $lines.RemoveAt($drop)
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, ($lines -join "`n"), $script:Utf8)
        $printed = @()
        $again = chroma apply moss -NoWindowTheme -Json -WarningVariable printed | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $deleted = "Profile 'Dup A' is no longer in settings.json, so this apply left it out."
        $left = "Left the 'Dup A' tab's colors as they are, because they were changed after Chroma set them."
        @($again.warnings | Where-Object { $_ -eq $deleted }).Count | Should -Be 1
        @($again.warnings | Where-Object { $_ -eq $left }).Count | Should -Be 0
        $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        $flat | Should -Match ([regex]::Escape($deleted))
        $flat | Should -Not -Match ([regex]::Escape($left))
    }

    It 'follows a renamed tab in its settings file and restores that tab on undo' {
        $lab = New-ChromaSharedGuidSettings
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $stableText = [System.IO.File]::ReadAllText($lab.Stable)
            $renamed = $stableText.Replace('"name": "Git Bash"', '"name": "Dev Bash"')
            [System.IO.File]::WriteAllText($lab.Stable, $renamed, $script:Utf8)
            $printed = @()
            $againRaw = chroma apply moss -Json -WarningVariable printed
            $againRaw | Should -Not -Match 'Other Bash'
            $again = $againRaw | ConvertFrom-Json
            $again.ok | Should -BeTrue
            @($again.extraProfiles) | Should -Contain 'Dev Bash'
            @($again.extraProfiles) | Should -Not -Contain 'Other Bash'
            @($again.warnings | Where-Object { $_ -match 'Other Bash|no longer in settings.json' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ')
            $flat | Should -Not -Match 'Other Bash'
            $flat | Should -Not -Match 'no longer in settings.json'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Dev Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Be $lab.OtherBash
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            @($undo.warnings | Where-Object { $_ -match 'Other Bash|Dev Bash|Git Bash' }).Count | Should -Be 0
            $restored = Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Dev Bash'
            $expected = (Get-ChromaLabProfileSlice $lab.StableText 'Git Bash').Replace('"name": "Git Bash"', '"name": "Dev Bash"')
            $restored | Should -Be $expected
            [System.IO.File]::ReadAllText($lab.Preview) | Should -Be $lab.PreviewText
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'ties an older saved tab to the file where its name matches' {
        $lab = New-ChromaSharedGuidSettings
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $recorded = InModuleScope Chroma { Read-ChromaState }
            $paths = New-Object System.Collections.Generic.List[string]
            foreach ($extra in @($recorded['extraProfiles'])) {
                if ($null -eq $extra) { continue }
                $path = ''
                if ($extra -is [System.Collections.IDictionary] -and $extra.Contains('path')) { $path = [string]$extra['path'] }
                $paths.Add($path)
            }
            @($paths) | Should -Contain $lab.Stable
            @($paths) | Should -Not -Contain $lab.Preview
            InModuleScope Chroma {
                $state = Read-ChromaState
                foreach ($extra in @($state['extraProfiles'])) {
                    if ($extra -is [System.Collections.IDictionary] -and $extra.Contains('path')) {
                        [void]$extra.Remove('path')
                    }
                }
                Write-ChromaState $state
            }
            $printed = @()
            $againRaw = chroma apply moss -Json -WarningVariable printed
            $againRaw | Should -Not -Match 'Other Bash'
            $again = $againRaw | ConvertFrom-Json
            $again.ok | Should -BeTrue
            @($again.extraProfiles) | Should -Be @('Git Bash')
            @($again.warnings | Where-Object { $_ -match 'Other Bash|no longer in settings.json' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ')
            $flat | Should -Not -Match 'Other Bash'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Be $lab.OtherBash
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'does not follow an older saved guid into a different tab in another file' {
        $stableDir = Join-Path $script:Lab 'stable-cross-guid'
        $previewDir = Join-Path $script:Lab 'preview-cross-guid'
        New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
        $stable = Join-Path $stableDir 'settings.json'
        $preview = Join-Path $previewDir 'settings.json'
        $stableText = $script:ProfileSettings
        $previewText = $script:ProfileSettings.Replace('"name": "Git Bash"', '"name": "Other Bash"').Replace('"name": "Command Prompt"', '"name": "Git Bash"')
        [System.IO.File]::WriteAllText($stable, $stableText, $script:Utf8)
        [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $stable
        $env:CHROMA_LAB_PREVIEW = $preview
        $gitGuid = '2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b'
        $cmdGuid = '0caa0dad-35be-5f56-a8ff-afceeeaa6101'
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            (Get-ChromaLabProfileSlice $previewText 'Other Bash') | Should -Match ([regex]::Escape($gitGuid))
            (Get-ChromaLabProfileSlice $previewText 'Git Bash') | Should -Match ([regex]::Escape($cmdGuid))
            (Get-ChromaLabProfileSlice $previewText 'Other Bash') | Should -Not -Match 'colorScheme'
            $seeded = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $seeded.ok | Should -BeTrue
            @($seeded.extraProfiles) | Should -Be @('Git Bash')
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Other Bash') | Should -Not -Match 'colorScheme'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            InModuleScope Chroma {
                $state = Read-ChromaState
                foreach ($extra in @($state['extraProfiles'])) {
                    if ($extra -is [System.Collections.IDictionary] -and $extra.Contains('path')) {
                        [void]$extra.Remove('path')
                    }
                }
                Write-ChromaState $state
            }
            $mossOut = @(chroma apply moss)
            $mossText = ((@($mossOut) | ForEach-Object { [string]$_ }) -join ' ')
            $mossText | Should -Match 'Git Bash gets the color scheme only'
            $mossText | Should -Not -Match 'Other Bash'
            $mossText | Should -Not -Match 'Command Prompt'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Command Prompt') | Should -Not -Match 'Chroma - Moss'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Other Bash') | Should -Not -Match 'colorScheme'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Other Bash') | Should -Not -Match 'Chroma - Moss'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            $saved = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $savedNames = @($saved.extraProfiles | ForEach-Object { [string]$_.name })
            @($savedNames | Where-Object { $_ -ne 'Git Bash' }).Count | Should -Be 0
            $savedNames.Count | Should -BeGreaterThan 0
            foreach ($extra in @($saved.extraProfiles)) {
                $savedGuid = ([string]$extra.guid).Trim('{}').ToLowerInvariant()
                if ($extra.path -eq $stable) { $savedGuid | Should -Be $gitGuid }
                elseif ($extra.path -eq $preview) { $savedGuid | Should -Be $cmdGuid }
                else { throw "saved path $($extra.path)" }
            }
            $linenOut = @(chroma apply linen)
            $linenText = ((@($linenOut) | ForEach-Object { [string]$_ }) -join ' ')
            $linenText | Should -Match 'Git Bash gets the color scheme only'
            $linenText | Should -Not -Match 'Other Bash'
            $linenText | Should -Not -Match 'Command Prompt'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Linen"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Command Prompt') | Should -Match '"colorScheme": "Campbell"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Command Prompt') | Should -Not -Match 'Chroma - Linen'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Other Bash') | Should -Not -Match 'colorScheme'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Linen"'
            $again = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $againNames = @($again.extraProfiles | ForEach-Object { [string]$_.name })
            @($againNames | Where-Object { $_ -ne 'Git Bash' }).Count | Should -Be 0
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'does not let an older saved guid theme a different tab that shares it' {
        $lab = New-ChromaSharedGuidSettings
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Ubuntu' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Be $lab.OtherBash
            InModuleScope Chroma {
                $state = Read-ChromaState
                foreach ($extra in @($state['extraProfiles'])) {
                    if ($extra -is [System.Collections.IDictionary]) {
                        if ($extra.Contains('path')) { [void]$extra.Remove('path') }
                        $extra['guid'] = '{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}'
                    }
                }
                Write-ChromaState $state
            }
            $printed = @()
            $againRaw = chroma apply moss -Json -WarningVariable printed
            $againRaw | Should -Not -Match 'Other Bash'
            $again = $againRaw | ConvertFrom-Json
            $again.ok | Should -BeTrue
            @($again.extraProfiles) | Should -Be @('Ubuntu')
            @($again.warnings | Where-Object { $_ -match 'Other Bash|Git Bash|no longer in settings.json' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ')
            $flat | Should -Not -Match 'Other Bash'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Ubuntu') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Ubuntu') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Be (Get-ChromaLabProfileSlice $lab.StableText 'Git Bash')
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Be $lab.OtherBash
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'warns when a saved tab''s settings file is gone' {
        $lab = New-ChromaSharedGuidSettings
        Remove-Item Env:CHROMA_LAB_PREVIEW_GONE -ErrorAction SilentlyContinue
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            if ($env:CHROMA_LAB_PREVIEW_GONE -eq '1') {
                return @($env:CHROMA_LAB_STABLE)
            }
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $stableBefore = [System.IO.File]::ReadAllBytes($lab.Stable)
            $applied = chroma apply ember -Profiles 'Other Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            @($applied.extraProfiles) | Should -Be @('Other Bash')
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Other Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Be (Get-ChromaLabProfileSlice $lab.StableText 'Git Bash')
            Remove-Item -LiteralPath $lab.Preview -Force
            $env:CHROMA_LAB_PREVIEW_GONE = '1'
            $printed = @()
            $again = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $again.ok | Should -BeTrue
            $leftOut = "Profile 'Other Bash' was in a settings.json that's no longer there, so this apply left it out."
            @($again.warnings | Where-Object { $_ -eq $leftOut }).Count | Should -Be 1
            @($again.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($leftOut))).Count | Should -Be 1
            @($again.extraProfiles) | Should -Not -Contain 'Other Bash'
            @($again.extraProfiles) | Should -Not -Contain 'Git Bash'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Be (Get-ChromaLabProfileSlice $lab.StableText 'Git Bash')
            (Test-Path -LiteralPath $lab.Preview -PathType Leaf) | Should -BeFalse
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
            $saved | Should -Not -Contain 'Other Bash'
            $printedAgain = @()
            $later = chroma apply linen -Json -WarningVariable printedAgain | ConvertFrom-Json
            $later.ok | Should -BeTrue
            @($later.warnings | Where-Object { $_ -match 'Other Bash|Git Bash|no longer in settings.json' }).Count | Should -Be 0
            $laterFlat = ((@($printedAgain) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $laterFlat | Should -Not -Match 'Other Bash'
            $laterFlat | Should -Not -Match 'no longer in settings.json'
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($lab.Stable)) | Should -Be ([Convert]::ToBase64String($stableBefore))
            (Test-Path -LiteralPath $lab.Preview -PathType Leaf) | Should -BeFalse
        }
        finally {
            Remove-Item Env:CHROMA_LAB_PREVIEW_GONE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'warns on undo when a saved tab''s settings file is gone' {
        $lab = New-ChromaSharedGuidSettings
        Remove-Item Env:CHROMA_LAB_PREVIEW_GONE -ErrorAction SilentlyContinue
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $stableBefore = [System.IO.File]::ReadAllBytes($lab.Stable)
            $applied = chroma apply ember -Profiles 'Other Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            Remove-Item -LiteralPath $lab.Preview -Force
            $printed = @()
            $undo = chroma undo -Json -WarningVariable printed | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $leftOut = "Profile 'Other Bash' was in a settings.json that's no longer there, so undo left it out."
            @($undo.warnings | Where-Object { $_ -eq $leftOut }).Count | Should -Be 1
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($leftOut))).Count | Should -Be 1
            (Test-Path -LiteralPath $lab.Preview -PathType Leaf) | Should -BeFalse
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($lab.Stable)) | Should -Be ([Convert]::ToBase64String($stableBefore))
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Be (Get-ChromaLabProfileSlice $lab.StableText 'Git Bash')
        }
        finally {
            Remove-Item Env:CHROMA_LAB_PREVIEW_GONE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'warns on uninstall when a saved tab''s settings file is gone' {
        $lab = New-ChromaSharedGuidSettings
        $docs = Join-Path $script:Lab 'gone-settings-docs'
        New-Item -ItemType Directory -Force -Path $docs | Out-Null
        $env:CHROMA_DOCUMENTS = $docs
        Remove-Item Env:CHROMA_LAB_PREVIEW_GONE -ErrorAction SilentlyContinue
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            if ($env:CHROMA_LAB_PREVIEW_GONE -eq '1') {
                return @($env:CHROMA_LAB_STABLE)
            }
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $installed = chroma install -Json | ConvertFrom-Json
            $installed.ok | Should -BeTrue
            $applied = chroma apply ember -Profiles 'Other Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            Remove-Item -LiteralPath $lab.Preview -Force
            $env:CHROMA_LAB_PREVIEW_GONE = '1'
            $printed = @()
            $removed = chroma uninstall -Json -WarningVariable printed | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            $removed.undone | Should -BeTrue
            $leftOut = "Profile 'Other Bash' was in a settings.json that's no longer there, so uninstall left it out."
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($leftOut))).Count | Should -Be 1
            (Test-Path -LiteralPath $lab.Preview -PathType Leaf) | Should -BeFalse
            (Read-ChromaLabText $lab.Stable) | Should -Not -Match 'Chroma - Ember'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Be (Get-ChromaLabProfileSlice $lab.StableText 'Git Bash')
        }
        finally {
            Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW_GONE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'does not warn when a remembered tab exists in only one settings file' {
        $stableDir = Join-Path $script:Lab 'stable-remembered'
        $previewDir = Join-Path $script:Lab 'preview-remembered'
        New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
        $stable = Join-Path $stableDir 'settings.json'
        $preview = Join-Path $previewDir 'settings.json'
        $stableText = $script:ProfileSettings
        $previewText = $script:ProfileSettings.Replace('"guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}"', '"guid": "{8f3e1c2a-6b47-4d9e-9a10-2c5b7e4d6f80}"').Replace('"name": "Git Bash"', '"name": "Other Bash"')
        [System.IO.File]::WriteAllText($stable, $stableText, $script:Utf8)
        [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $stable
        $env:CHROMA_LAB_PREVIEW = $preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $printed = @()
            $again = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $again.ok | Should -BeTrue
            @($again.warnings | Where-Object { $_ -match 'no longer in settings.json' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer in settings.json'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Other Bash') | Should -Not -Match 'colorScheme'
            @($again.extraProfiles) | Should -Contain 'Git Bash'
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'warns when a deleted tab is gone on the next apply' {
        $started = $script:ProfileSettings.Replace('"commandline": "bash.exe"', '"commandline": "bash.exe",' + "`n" + '                "colorScheme": "Campbell"')
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $started, $script:Utf8)
        $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
        $applied.ok | Should -BeTrue
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $recorded = @($state.files | ForEach-Object { @($_.entries) } | Where-Object { [string]$_.profileName -eq 'Git Bash' -and [string]$_.property -eq 'colorScheme' })
        [string]$recorded[0].priorText | Should -Be '"Campbell"'
        $text = Remove-ChromaLabProfile -Text (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) -Name 'Git Bash'
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $printed = @()
        $again = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
        $again.ok | Should -BeTrue
        $leftOut = "Profile 'Git Bash' is no longer in settings.json, so this apply left it out."
        @($again.warnings | Where-Object { $_ -eq $leftOut }).Count | Should -Be 1
        @($again.warnings | Where-Object { $_ -match 'because they were changed after Chroma set them' }).Count | Should -Be 0
        @($again.warnings | Where-Object { $_ -like 'To theme it again, run: *' }).Count | Should -Be 0
        $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        @([regex]::Matches($flat, [regex]::Escape($leftOut))).Count | Should -Be 1
        $flat | Should -Not -Match 'because they were changed after Chroma set them'
        $flat | Should -Not -Match 'To theme it again'
        @($again.extraProfiles) | Should -Not -Contain 'Git Bash'
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
        $saved | Should -Not -Contain 'Git Bash'
        (Read-ChromaLabText $env:CHROMA_SETTINGS_PATH) | Should -Not -Match '"name": "Git Bash"'
        $printedAgain = @()
        $later = chroma apply linen -Json -WarningVariable printedAgain | ConvertFrom-Json
        $later.ok | Should -BeTrue
        @($later.warnings | Where-Object { $_ -match 'Git Bash|no longer in settings.json|To theme it again' }).Count | Should -Be 0
        $laterFlat = ((@($printedAgain) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
        $laterFlat | Should -Not -Match 'Git Bash'
        $laterFlat | Should -Not -Match 'no longer in settings.json'
        $laterFlat | Should -Not -Match 'To theme it again'
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeTrue
        @($undo.warnings | Where-Object { $_ -match 'Git Bash' }).Count | Should -Be 0
        $after = [System.IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
        $after | Should -Not -Match '"name": "Git Bash"'
        $expected = Remove-ChromaLabProfile -Text $started -Name 'Git Bash'
        $after | Should -Be $expected
    }

    It 'warns when a deleted tab is gone from every settings file' {
        $stableDir = Join-Path $script:Lab 'stable-missing'
        $previewDir = Join-Path $script:Lab 'preview-missing'
        New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
        $stable = Join-Path $stableDir 'settings.json'
        $preview = Join-Path $previewDir 'settings.json'
        $started = $script:ProfileSettings.Replace('"commandline": "bash.exe"', '"commandline": "bash.exe",' + "`n" + '                "colorScheme": "Campbell"')
        [System.IO.File]::WriteAllText($stable, $started, $script:Utf8)
        [System.IO.File]::WriteAllText($preview, $started, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $stable
        $env:CHROMA_LAB_PREVIEW = $preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $stableText = Remove-ChromaLabProfile -Text ([System.IO.File]::ReadAllText($stable)) -Name 'Git Bash'
            $previewText = Remove-ChromaLabProfile -Text ([System.IO.File]::ReadAllText($preview)) -Name 'Git Bash'
            [System.IO.File]::WriteAllText($stable, $stableText, $script:Utf8)
            [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
            $printed = @()
            $again = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $again.ok | Should -BeTrue
            $leftOut = "Profile 'Git Bash' is no longer in settings.json, so this apply left it out."
            @($again.warnings | Where-Object { $_ -eq $leftOut }).Count | Should -Be 1
            @($again.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            @($again.warnings | Where-Object { $_ -match 'because they were changed after Chroma set them' }).Count | Should -Be 0
            @($again.warnings | Where-Object { $_ -like 'To theme it again, run: *' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($leftOut))).Count | Should -Be 1
            $flat | Should -Not -Match 'because they were changed after Chroma set them'
            $flat | Should -Not -Match 'Windows Terminal'
            @($again.extraProfiles) | Should -Not -Contain 'Git Bash'
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $saved = @($state.extraProfiles | ForEach-Object { [string]$_.name })
            $saved | Should -Not -Contain 'Git Bash'
            (Read-ChromaLabText $stable) | Should -Not -Match '"name": "Git Bash"'
            (Read-ChromaLabText $preview) | Should -Not -Match '"name": "Git Bash"'
            $printedAgain = @()
            $later = chroma apply linen -Json -WarningVariable printedAgain | ConvertFrom-Json
            $later.ok | Should -BeTrue
            @($later.warnings | Where-Object { $_ -match 'Git Bash|no longer in settings.json|To theme it again' }).Count | Should -Be 0
            $laterFlat = ((@($printedAgain) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $laterFlat | Should -Not -Match 'Git Bash'
            $laterFlat | Should -Not -Match 'no longer in settings.json'
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            @($undo.warnings | Where-Object { $_ -match 'Git Bash' }).Count | Should -Be 0
            $expected = Remove-ChromaLabProfile -Text $started -Name 'Git Bash'
            [System.IO.File]::ReadAllText($stable) | Should -Be $expected
            [System.IO.File]::ReadAllText($preview) | Should -Be $expected
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'keeps the one-file deleted-tab line when that file is Windows Terminal Preview' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $previewDir = Join-Path $script:Lab (Join-Path 'one-file-preview' (Join-Path 'Packages' (Join-Path 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe' 'LocalState')))
        New-Item -ItemType Directory -Force -Path $previewDir | Out-Null
        $preview = Join-Path $previewDir 'settings.json'
        $env:CHROMA_SETTINGS_PATH = $preview
        try {
            $started = $script:ProfileSettings.Replace('"commandline": "bash.exe"', '"commandline": "bash.exe",' + "`n" + '                "colorScheme": "Campbell"')
            [System.IO.File]::WriteAllText($preview, $started, $script:Utf8)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $text = Remove-ChromaLabProfile -Text (Read-ChromaLabText $preview) -Name 'Git Bash'
            [System.IO.File]::WriteAllText($preview, $text, $script:Utf8)
            $printed = @()
            $again = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $again.ok | Should -BeTrue
            $leftOut = "Profile 'Git Bash' is no longer in settings.json, so this apply left it out."
            @($again.warnings | Where-Object { $_ -eq $leftOut }).Count | Should -Be 1
            @($again.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($leftOut))).Count | Should -Be 1
            $flat | Should -Not -Match 'Windows Terminal'
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
        }
    }

    It 'names Windows Terminal or Windows Terminal Preview when a tab is deleted from that file' {
        $lab = New-ChromaPackageLabPaths 'deleted-app'
        $started = $script:ProfileSettings.Replace('"commandline": "bash.exe"', '"commandline": "bash.exe",' + "`n" + '                "colorScheme": "Campbell"')
        [System.IO.File]::WriteAllText($lab.Stable, $started, $script:Utf8)
        [System.IO.File]::WriteAllText($lab.Preview, $started, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $lab.Stable
        $env:CHROMA_LAB_PREVIEW = $lab.Preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $stableText = Remove-ChromaLabProfile -Text ([System.IO.File]::ReadAllText($lab.Stable)) -Name 'Git Bash'
            [System.IO.File]::WriteAllText($lab.Stable, $stableText, $script:Utf8)
            $printed = @()
            $stableApply = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $stableApply.ok | Should -BeTrue
            $stableLine = "Profile 'Git Bash' is no longer in Windows Terminal's settings.json, so this apply left it out."
            $previewLine = "Profile 'Git Bash' is no longer in Windows Terminal Preview's settings.json, so this apply left it out."
            @($stableApply.warnings | Where-Object { $_ -eq $stableLine }).Count | Should -Be 1
            @($stableApply.warnings | Where-Object { $_ -eq $previewLine }).Count | Should -Be 0
            $stableFlat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($stableFlat, [regex]::Escape($stableLine))).Count | Should -Be 1
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            $previewText = Remove-ChromaLabProfile -Text ([System.IO.File]::ReadAllText($lab.Preview)) -Name 'Git Bash'
            [System.IO.File]::WriteAllText($lab.Preview, $previewText, $script:Utf8)
            $printedPreview = @()
            $previewApply = chroma apply linen -Json -WarningVariable printedPreview | ConvertFrom-Json
            $previewApply.ok | Should -BeTrue
            @($previewApply.warnings | Where-Object { $_ -eq $previewLine }).Count | Should -Be 1
            @($previewApply.warnings | Where-Object { $_ -eq $stableLine }).Count | Should -Be 0
            $previewFlat = ((@($printedPreview) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($previewFlat, [regex]::Escape($previewLine))).Count | Should -Be 1
            @($previewApply.extraProfiles) | Should -Not -Contain 'Git Bash'
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'names Stable or Preview when that settings file is gone' {
        $lab = New-ChromaPackageLabPaths 'gone-app'
        $env:CHROMA_LAB_STABLE = $lab.Stable
        $env:CHROMA_LAB_PREVIEW = $lab.Preview
        Remove-Item Env:CHROMA_LAB_HIDE -ErrorAction SilentlyContinue
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            $paths = New-Object System.Collections.Generic.List[string]
            if ($env:CHROMA_LAB_HIDE -ne 'stable') { $paths.Add($env:CHROMA_LAB_STABLE) }
            if ($env:CHROMA_LAB_HIDE -ne 'preview') { $paths.Add($env:CHROMA_LAB_PREVIEW) }
            return @($paths.ToArray())
        }
        try {
            [System.IO.File]::WriteAllText($lab.Stable, $script:ProfileSettings, $script:Utf8)
            [System.IO.File]::WriteAllText($lab.Preview, $script:ProfileSettings, $script:Utf8)
            $originalStable = [System.IO.File]::ReadAllBytes($lab.Stable)
            $seeded = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $seeded.ok | Should -BeTrue
            # Later phases start from this same apply. Copying the bytes keeps
            # the assertions and skips two identical catalog-and-apply passes.
            $seedStable = [System.IO.File]::ReadAllBytes($lab.Stable)
            $seedPreview = [System.IO.File]::ReadAllBytes($lab.Preview)
            $seedState = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
            $seedDesktop = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
            $seedCore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
            Remove-Item -LiteralPath $lab.Preview -Force
            $env:CHROMA_LAB_HIDE = 'preview'
            $printed = @()
            $previewApply = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $previewApply.ok | Should -BeTrue
            $previewApplyLine = "Profile 'Git Bash' was in Windows Terminal Preview's settings.json, which is no longer there, so this apply left it out."
            @($previewApply.warnings | Where-Object { $_ -eq $previewApplyLine }).Count | Should -Be 1
            $previewFlat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($previewFlat, [regex]::Escape($previewApplyLine))).Count | Should -Be 1
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Test-Path -LiteralPath $lab.Preview -PathType Leaf) | Should -BeFalse

            Remove-Item Env:CHROMA_LAB_HIDE -ErrorAction SilentlyContinue
            [System.IO.File]::WriteAllBytes($lab.Stable, $seedStable)
            [System.IO.File]::WriteAllBytes($lab.Preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            Remove-Item -LiteralPath $lab.Stable -Force
            $env:CHROMA_LAB_HIDE = 'stable'
            $stablePrinted = @()
            $stableApply = chroma apply moss -Json -WarningVariable stablePrinted | ConvertFrom-Json
            $stableApply.ok | Should -BeTrue
            $stableApplyLine = "Profile 'Git Bash' was in Windows Terminal's settings.json, which is no longer there, so this apply left it out."
            @($stableApply.warnings | Where-Object { $_ -eq $stableApplyLine }).Count | Should -Be 1
            $stableFlat = ((@($stablePrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($stableFlat, [regex]::Escape($stableApplyLine))).Count | Should -Be 1
            (Test-Path -LiteralPath $lab.Stable -PathType Leaf) | Should -BeFalse
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'

            Remove-Item Env:CHROMA_LAB_HIDE -ErrorAction SilentlyContinue
            [System.IO.File]::WriteAllBytes($lab.Stable, $seedStable)
            [System.IO.File]::WriteAllBytes($lab.Preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            $undoStableBefore = $originalStable
            Remove-Item -LiteralPath $lab.Preview -Force
            $env:CHROMA_LAB_HIDE = 'preview'
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undoLine = "Profile 'Git Bash' was in Windows Terminal Preview's settings.json, which is no longer there, so undo left it out."
            @($undo.warnings | Where-Object { $_ -eq $undoLine }).Count | Should -Be 1
            $undoFlat = ((@($undoPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($undoFlat, [regex]::Escape($undoLine))).Count | Should -Be 1
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($lab.Stable)) | Should -Be ([Convert]::ToBase64String($undoStableBefore))
            (Test-Path -LiteralPath $lab.Preview -PathType Leaf) | Should -BeFalse

            Remove-Item Env:CHROMA_LAB_HIDE -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $env:CHROMA_STATE_PATH) { Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force }
            [System.IO.File]::WriteAllText($lab.Stable, $script:ProfileSettings, $script:Utf8)
            [System.IO.File]::WriteAllText($lab.Preview, $script:ProfileSettings, $script:Utf8)
            $docs = Join-Path $script:Lab 'gone-app-docs'
            New-Item -ItemType Directory -Force -Path $docs | Out-Null
            $env:CHROMA_DOCUMENTS = $docs
            $installed = chroma install -Json | ConvertFrom-Json
            $installed.ok | Should -BeTrue
            $uninstallSeed = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $uninstallSeed.ok | Should -BeTrue
            Remove-Item -LiteralPath $lab.Stable -Force
            $env:CHROMA_LAB_HIDE = 'stable'
            $uninstallPrinted = @()
            $removed = chroma uninstall -Json -WarningVariable uninstallPrinted | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            $uninstallLine = "Profile 'Git Bash' was in Windows Terminal's settings.json, which is no longer there, so uninstall left it out."
            $uninstallFlat = ((@($uninstallPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($uninstallFlat, [regex]::Escape($uninstallLine))).Count | Should -Be 1
        }
        finally {
            Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_HIDE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'names Windows Terminal Preview when the only recorded settings file is gone' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $lab = New-ChromaPackageLabPaths 'gone-one'
        $other = Join-Path $script:Lab 'gone-one-other.json'
        $env:CHROMA_SETTINGS_PATH = $lab.Preview
        try {
            [System.IO.File]::WriteAllText($lab.Preview, $script:ProfileSettings, $script:Utf8)
            [System.IO.File]::WriteAllText($other, $script:ProfileSettings, $script:Utf8)
            $seeded = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $seeded.ok | Should -BeTrue
            Remove-Item -LiteralPath $lab.Preview -Force
            $env:CHROMA_SETTINGS_PATH = $other
            $printed = @()
            $again = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $again.ok | Should -BeTrue
            $named = "Profile 'Git Bash' was in Windows Terminal Preview's settings.json, which is no longer there, so this apply left it out."
            $short = "Profile 'Git Bash' was in a settings.json that's no longer there, so this apply left it out."
            @($again.warnings | Where-Object { $_ -eq $named }).Count | Should -Be 1
            @($again.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($named))).Count | Should -Be 1
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
        }
    }

    It 'restores a settings file that still exists when CHROMA_SETTINGS_PATH points elsewhere' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $dir = Join-Path $script:Lab 'settings-switch'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        $env:CHROMA_SETTINGS_PATH = $first
        try {
            [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
            $before = [System.IO.File]::ReadAllBytes($first)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $env:CHROMA_SETTINGS_PATH = $second
            $printed = @()
            $undo = chroma undo -Json -WarningVariable printed | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undo.code | Should -Be 0
            @($undo.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
        }
    }

    It 'keeps a recorded settings file when apply runs against a different settings path' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $dir = Join-Path $script:Lab 'settings-switch-apply'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        $env:CHROMA_SETTINGS_PATH = $first
        try {
            [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
            $before = [System.IO.File]::ReadAllBytes($first)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $env:CHROMA_SETTINGS_PATH = $second
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            $switched.code | Should -Be 0
            @($switched.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            @($switched.warnings | Where-Object { $_ -match 'left it out' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            $flat | Should -Not -Match 'left it out'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            (Read-ChromaLabText $second) | Should -Match 'Chroma - Moss'
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $filePaths = @($state.files | ForEach-Object { [string]$_.path })
            $filePaths | Should -Contain $first
            $saved = @($state.extraProfiles | Where-Object { [string]$_.name -eq 'Git Bash' -and [string]$_.path -eq $first })
            @($saved).Count | Should -Be 1
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undo.code | Should -Be 0
            @($undo.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            @($undo.warnings | Where-Object { $_ -match 'left it out' }).Count | Should -Be 0
            $undoFlat = ((@($undoPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $undoFlat | Should -Not -Match 'no longer there'
            $undoFlat | Should -Not -Match 'left it out'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
        }
    }

    It 'restores a settings file on uninstall when CHROMA_SETTINGS_PATH points elsewhere' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $savedDocs = $env:CHROMA_DOCUMENTS
        $dir = Join-Path $script:Lab 'settings-switch-uninstall'
        $docs = Join-Path $script:Lab 'settings-switch-uninstall-docs'
        New-Item -ItemType Directory -Force -Path $dir, $docs | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        $env:CHROMA_SETTINGS_PATH = $first
        $env:CHROMA_DOCUMENTS = $docs
        try {
            [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
            $before = [System.IO.File]::ReadAllBytes($first)
            $installed = chroma install -Json | ConvertFrom-Json
            $installed.ok | Should -BeTrue
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
            [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $env:CHROMA_SETTINGS_PATH = $second
            $printed = @()
            $removed = chroma uninstall -Json -WarningVariable printed | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            $removed.undone | Should -BeTrue
            @($removed.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
            if ([string]::IsNullOrEmpty($savedDocs)) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
        }
    }

    It 'restores a settings file on undo when discovery no longer returns it' {
        $dir = Join-Path $script:Lab 'settings-discovery-undo'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
        [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
        $env:CHROMA_LAB_DISCOVERY = $first
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_DISCOVERY)
        }
        try {
            $before = [System.IO.File]::ReadAllBytes($first)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            $env:CHROMA_LAB_DISCOVERY = $second
            $printed = @()
            $undo = chroma undo -Json -WarningVariable printed | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undo.code | Should -Be 0
            @($undo.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
        }
        finally {
            Remove-Item Env:CHROMA_LAB_DISCOVERY -ErrorAction SilentlyContinue
        }
    }

    It 'restores a settings file on uninstall when discovery no longer returns it' {
        $savedDocs = $env:CHROMA_DOCUMENTS
        $dir = Join-Path $script:Lab 'settings-discovery-uninstall'
        $docs = Join-Path $script:Lab 'settings-discovery-uninstall-docs'
        New-Item -ItemType Directory -Force -Path $dir, $docs | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
        [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
        $env:CHROMA_LAB_DISCOVERY = $first
        $env:CHROMA_DOCUMENTS = $docs
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_DISCOVERY)
        }
        try {
            $before = [System.IO.File]::ReadAllBytes($first)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $installed = chroma install -Json | ConvertFrom-Json
            $installed.ok | Should -BeTrue
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
            $env:CHROMA_LAB_DISCOVERY = $second
            $printed = @()
            $removed = chroma uninstall -Json -WarningVariable printed | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            $removed.undone | Should -BeTrue
            @($removed.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
        }
        finally {
            Remove-Item Env:CHROMA_LAB_DISCOVERY -ErrorAction SilentlyContinue
            if ([string]::IsNullOrEmpty($savedDocs)) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
        }
    }

    It 'keeps a recorded settings file when apply runs against a different settings path and uninstall restores it' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $savedDocs = $env:CHROMA_DOCUMENTS
        $dir = Join-Path $script:Lab 'settings-switch-apply-uninstall'
        $docs = Join-Path $script:Lab 'settings-switch-apply-uninstall-docs'
        New-Item -ItemType Directory -Force -Path $dir, $docs | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        $env:CHROMA_SETTINGS_PATH = $first
        $env:CHROMA_DOCUMENTS = $docs
        try {
            [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
            $before = [System.IO.File]::ReadAllBytes($first)
            $installed = chroma install -Json | ConvertFrom-Json
            $installed.ok | Should -BeTrue
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $env:CHROMA_SETTINGS_PATH = $second
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            $switched.code | Should -Be 0
            @($switched.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            @($state.files | ForEach-Object { [string]$_.path }) | Should -Contain $first
            $saved = @($state.extraProfiles | Where-Object { [string]$_.name -eq 'Git Bash' -and [string]$_.path -eq $first })
            @($saved).Count | Should -Be 1
            $uninstallPrinted = @()
            $removed = chroma uninstall -Json -WarningVariable uninstallPrinted | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            $removed.undone | Should -BeTrue
            @($removed.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $uninstallFlat = ((@($uninstallPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $uninstallFlat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
            if ([string]::IsNullOrEmpty($savedDocs)) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
        }
    }

    It 'keeps a recorded settings file when apply runs after discovery changes and undo restores it' {
        $dir = Join-Path $script:Lab 'settings-discovery-apply-undo'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
        [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
        $env:CHROMA_LAB_DISCOVERY = $first
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_DISCOVERY)
        }
        try {
            $before = [System.IO.File]::ReadAllBytes($first)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            $env:CHROMA_LAB_DISCOVERY = $second
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            $switched.code | Should -Be 0
            @($switched.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            @($state.files | ForEach-Object { [string]$_.path }) | Should -Contain $first
            $saved = @($state.extraProfiles | Where-Object { [string]$_.name -eq 'Git Bash' -and [string]$_.path -eq $first })
            @($saved).Count | Should -Be 1
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undo.code | Should -Be 0
            @($undo.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $undoFlat = ((@($undoPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $undoFlat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
        }
        finally {
            Remove-Item Env:CHROMA_LAB_DISCOVERY -ErrorAction SilentlyContinue
        }
    }

    It 'keeps a recorded settings file when apply runs after discovery changes and uninstall restores it' {
        $savedDocs = $env:CHROMA_DOCUMENTS
        $dir = Join-Path $script:Lab 'settings-discovery-apply-uninstall'
        $docs = Join-Path $script:Lab 'settings-discovery-apply-uninstall-docs'
        New-Item -ItemType Directory -Force -Path $dir, $docs | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
        [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
        $env:CHROMA_LAB_DISCOVERY = $first
        $env:CHROMA_DOCUMENTS = $docs
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_DISCOVERY)
        }
        try {
            $before = [System.IO.File]::ReadAllBytes($first)
            $secondBefore = [System.IO.File]::ReadAllBytes($second)
            $installed = chroma install -Json | ConvertFrom-Json
            $installed.ok | Should -BeTrue
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeTrue
            $env:CHROMA_LAB_DISCOVERY = $second
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            $switched.code | Should -Be 0
            @($switched.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match 'no longer there'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $first) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Ember"'
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            @($state.files | ForEach-Object { [string]$_.path }) | Should -Contain $first
            $saved = @($state.extraProfiles | Where-Object { [string]$_.name -eq 'Git Bash' -and [string]$_.path -eq $first })
            @($saved).Count | Should -Be 1
            $uninstallPrinted = @()
            $removed = chroma uninstall -Json -WarningVariable uninstallPrinted | ConvertFrom-Json
            $removed.ok | Should -BeTrue
            $removed.undone | Should -BeTrue
            @($removed.warnings | Where-Object { $_ -match 'no longer there' }).Count | Should -Be 0
            $uninstallFlat = ((@($uninstallPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $uninstallFlat | Should -Not -Match 'no longer there'
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($secondBefore))
            Test-Path -LiteralPath $env:CHROMA_STATE_PATH | Should -BeFalse
        }
        finally {
            Remove-Item Env:CHROMA_LAB_DISCOVERY -ErrorAction SilentlyContinue
            if ([string]::IsNullOrEmpty($savedDocs)) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
        }
    }

    It 'stops apply when a recorded settings file is a folder and leaves state unchanged' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $dir = Join-Path $script:Lab 'settings-folder-record'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $first = Join-Path $dir 'a.json'
        $second = Join-Path $dir 'b.json'
        Remove-Item Env:CHROMA_SETTINGS_PATH -ErrorAction SilentlyContinue
        $env:CHROMA_LAB_DISCOVERY = $first
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_DISCOVERY)
        }
        try {
            [System.IO.File]::WriteAllText($first, $script:ProfileSettings, $script:Utf8)
            $before = [System.IO.File]::ReadAllBytes($first)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $afterEmber = [System.IO.File]::ReadAllBytes($first)
            $desktopBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
            $coreBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
            Remove-Item -LiteralPath $first -Force
            New-Item -ItemType Directory -Path $first | Out-Null
            [System.IO.File]::WriteAllText($second, $script:ProfileSettings, $script:Utf8)
            $stateBefore = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
            $settingsBefore = @{}
            foreach ($settingsFile in @($savedSettings, $second)) {
                if (-not $settingsFile) { continue }
                if (-not (Test-Path -LiteralPath $settingsFile -PathType Leaf)) { continue }
                if ($settingsBefore.ContainsKey($settingsFile)) { continue }
                $settingsBefore[$settingsFile] = [System.IO.File]::ReadAllBytes($settingsFile)
            }
            $recorded = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            foreach ($recordedFile in @($recorded.files)) {
                if ($null -eq $recordedFile) { continue }
                if ([string]$recordedFile.kind -ne 'settings') { continue }
                $recordedPath = [string]$recordedFile.path
                if (-not $recordedPath) { continue }
                if (-not (Test-Path -LiteralPath $recordedPath -PathType Leaf)) { continue }
                if ($settingsBefore.ContainsKey($recordedPath)) { continue }
                $settingsBefore[$recordedPath] = [System.IO.File]::ReadAllBytes($recordedPath)
            }
            $settingsBefore.ContainsKey($savedSettings) | Should -BeTrue
            $settingsBefore.ContainsKey($second) | Should -BeTrue
            $env:CHROMA_LAB_DISCOVERY = $second
            $expected = "chroma: Can't read '" + $first + "' because it's a folder, not a file."
            $switched = chroma apply moss -Json | ConvertFrom-Json
            $switched.ok | Should -BeFalse
            $switched.code | Should -Be 3
            $switched.error | Should -Be $expected
            @([regex]::Matches([string]$switched.error, 'chroma:')).Count | Should -Be 1
            $LASTEXITCODE | Should -Be 3
            (Test-Path -LiteralPath $first -PathType Container) | Should -BeTrue
            foreach ($settingsPath in @($settingsBefore.Keys)) {
                (Test-Path -LiteralPath $settingsPath -PathType Leaf) | Should -BeTrue
                [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($settingsPath)) | Should -Be ([Convert]::ToBase64String($settingsBefore[$settingsPath]))
            }
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)) | Should -Be ([Convert]::ToBase64String($stateBefore))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)) | Should -Be ([Convert]::ToBase64String($desktopBefore))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)) | Should -Be ([Convert]::ToBase64String($coreBefore))
            if ($PSVersionTable.PSVersion.Major -ge 6) {
                $plain = @(chroma apply moss 2>&1)
                $LASTEXITCODE | Should -Be 3
                @($plain).Count | Should -Be 1
                [string]$plain[0] | Should -Be $expected
            }
            foreach ($settingsPath in @($settingsBefore.Keys)) {
                [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($settingsPath)) | Should -Be ([Convert]::ToBase64String($settingsBefore[$settingsPath]))
            }
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)) | Should -Be ([Convert]::ToBase64String($stateBefore))
            Remove-Item -LiteralPath $first -Recurse -Force
            [System.IO.File]::WriteAllBytes($first, $afterEmber)
            $undo = chroma undo -Json | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            $undo.code | Should -Be 0
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($first)) | Should -Be ([Convert]::ToBase64String($before))
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($second)) | Should -Be ([Convert]::ToBase64String($settingsBefore[$second]))
        }
        finally {
            if ([string]::IsNullOrEmpty($savedSettings)) { Remove-Item Env:CHROMA_SETTINGS_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_SETTINGS_PATH = $savedSettings }
            Remove-Item Env:CHROMA_LAB_DISCOVERY -ErrorAction SilentlyContinue
        }
    }

    It 'leaves a hand-edited tab in one settings file and still themes the same name in the other' {
        $stableDir = Join-Path $script:Lab 'stable-hand-edit'
        $previewDir = Join-Path $script:Lab 'preview-hand-edit'
        New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
        $stable = Join-Path $stableDir 'settings.json'
        $preview = Join-Path $previewDir 'settings.json'
        $stableText = $script:ProfileSettings
        $previewText = $script:ProfileSettings.Replace('"guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}"', '"guid": "{8f3e1c2a-6b47-4d9e-9a10-2c5b7e4d6f80}"')
        [System.IO.File]::WriteAllText($stable, $stableText, $script:Utf8)
        [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $stable
        $env:CHROMA_LAB_PREVIEW = $preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        try {
            $previewOriginal = Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash'
            $previewBefore = [System.IO.File]::ReadAllBytes($preview)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $text = Read-ChromaLabText $stable
            $bash = Get-ChromaLabProfileSlice $text 'Git Bash'
            $edited = $bash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($stable, $text.Replace($bash, $edited), $script:Utf8)
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            $left = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
            $hint = "To theme it again, run: chroma apply moss -Profiles 'Git Bash'"
            @($switched.warnings) | Should -Be @($left, $hint)
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $flat | Should -Not -Match ([regex]::Escape($preview))
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Not -Match 'Chroma - Moss'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            @($switched.extraProfiles) | Should -Contain 'Git Bash'
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $previewSaved = @($state.extraProfiles | Where-Object { [string]$_.name -eq 'Git Bash' -and [string]$_.path -eq $preview })
            @($previewSaved).Count | Should -Be 1
            $stableSaved = @($state.extraProfiles | Where-Object { [string]$_.path -eq $stable })
            @($stableSaved).Count | Should -Be 0
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Be $previewOriginal
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($preview)) | Should -Be ([Convert]::ToBase64String($previewBefore))
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $stable) 'Git Bash') | Should -Not -Match 'Chroma - Moss'
            @($undo.warnings | Where-Object { $_ -eq $left }).Count | Should -Be 0
            $undoFlat = ((@($undoPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            $undoFlat | Should -Not -Match ([regex]::Escape($preview))
            $undoFlat | Should -Not -Match 'no longer there'
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'names Windows Terminal or Windows Terminal Preview when a hand-edited tab is in one of two files' {
        $lab = New-ChromaPackageLabPaths 'hand-edit-app'
        $previewText = $script:ProfileSettings.Replace('"guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}"', '"guid": "{8f3e1c2a-6b47-4d9e-9a10-2c5b7e4d6f80}"')
        $env:CHROMA_LAB_STABLE = $lab.Stable
        $env:CHROMA_LAB_PREVIEW = $lab.Preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        $short = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
        $stableLine = "Left the 'Git Bash' tab in Windows Terminal as it is, because its colors were changed after Chroma set them."
        $previewLine = "Left the 'Git Bash' tab in Windows Terminal Preview as it is, because its colors were changed after Chroma set them."
        $hint = "To theme it again, run: chroma apply moss -Profiles 'Git Bash'"
        try {
            [System.IO.File]::WriteAllText($lab.Stable, $script:ProfileSettings, $script:Utf8)
            [System.IO.File]::WriteAllText($lab.Preview, $previewText, $script:Utf8)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $seedStable = [System.IO.File]::ReadAllBytes($lab.Stable)
            $seedPreview = [System.IO.File]::ReadAllBytes($lab.Preview)
            $seedState = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
            $seedDesktop = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
            $seedCore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
            $stableRaw = Read-ChromaLabText $lab.Stable
            $stableBash = Get-ChromaLabProfileSlice $stableRaw 'Git Bash'
            $stableEdited = $stableBash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($lab.Stable, $stableRaw.Replace($stableBash, $stableEdited), $script:Utf8)
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            @($switched.warnings | Where-Object { $_ -eq $stableLine }).Count | Should -Be 1
            @($switched.warnings | Where-Object { $_ -eq $previewLine }).Count | Should -Be 0
            @($switched.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 0
            @($switched.warnings | Where-Object { $_ -eq $hint }).Count | Should -Be 1
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($stableLine))).Count | Should -Be 1
            $flat | Should -Not -Match ([regex]::Escape($short))
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'

            [System.IO.File]::WriteAllBytes($lab.Stable, $seedStable)
            [System.IO.File]::WriteAllBytes($lab.Preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            $stableUndoRaw = Read-ChromaLabText $lab.Stable
            $stableUndoBash = Get-ChromaLabProfileSlice $stableUndoRaw 'Git Bash'
            $stableUndoEdited = $stableUndoBash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($lab.Stable, $stableUndoRaw.Replace($stableUndoBash, $stableUndoEdited), $script:Utf8)
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            @($undo.warnings | Where-Object { $_ -eq $stableLine }).Count | Should -Be 1
            @($undo.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 0
            @($undo.warnings | Where-Object { $_ -like 'To theme it again, run: *' }).Count | Should -Be 0
            $undoFlat = ((@($undoPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($undoFlat, [regex]::Escape($stableLine))).Count | Should -Be 1
            $undoFlat | Should -Not -Match 'To theme it again'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'

            [System.IO.File]::WriteAllBytes($lab.Stable, $seedStable)
            [System.IO.File]::WriteAllBytes($lab.Preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            $previewRaw = Read-ChromaLabText $lab.Preview
            $previewBash = Get-ChromaLabProfileSlice $previewRaw 'Git Bash'
            $previewEdited = $previewBash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($lab.Preview, $previewRaw.Replace($previewBash, $previewEdited), $script:Utf8)
            $previewPrinted = @()
            $previewApply = chroma apply moss -Json -WarningVariable previewPrinted | ConvertFrom-Json
            $previewApply.ok | Should -BeTrue
            @($previewApply.warnings | Where-Object { $_ -eq $previewLine }).Count | Should -Be 1
            @($previewApply.warnings | Where-Object { $_ -eq $stableLine }).Count | Should -Be 0
            @($previewApply.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 0
            @($previewApply.warnings | Where-Object { $_ -eq $hint }).Count | Should -Be 1
            $previewFlat = ((@($previewPrinted) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($previewFlat, [regex]::Escape($previewLine))).Count | Should -Be 1
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Stable) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'

            [System.IO.File]::WriteAllBytes($lab.Stable, $seedStable)
            [System.IO.File]::WriteAllBytes($lab.Preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            $previewUndoRaw = Read-ChromaLabText $lab.Preview
            $previewUndoBash = Get-ChromaLabProfileSlice $previewUndoRaw 'Git Bash'
            $previewUndoEdited = $previewUndoBash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($lab.Preview, $previewUndoRaw.Replace($previewUndoBash, $previewUndoEdited), $script:Utf8)
            $previewUndoPrinted = @()
            $previewUndo = chroma undo -Json -WarningVariable previewUndoPrinted | ConvertFrom-Json
            $previewUndo.ok | Should -BeTrue
            @($previewUndo.warnings | Where-Object { $_ -eq $previewLine }).Count | Should -Be 1
            @($previewUndo.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 0
            @($previewUndo.warnings | Where-Object { $_ -like 'To theme it again, run: *' }).Count | Should -Be 0
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $lab.Preview) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'keeps the hand-edited line when only one settings file is in play' {
        $savedSettings = $env:CHROMA_SETTINGS_PATH
        $previewDir = Join-Path $script:Lab (Join-Path 'one-file-hand-edit' (Join-Path 'Packages' (Join-Path 'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe' 'LocalState')))
        New-Item -ItemType Directory -Force -Path $previewDir | Out-Null
        $preview = Join-Path $previewDir 'settings.json'
        $env:CHROMA_SETTINGS_PATH = $preview
        $short = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
        $hint = "To theme it again, run: chroma apply moss -Profiles 'Git Bash'"
        try {
            [System.IO.File]::WriteAllText($preview, $script:ProfileSettings, $script:Utf8)
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $seedPreview = [System.IO.File]::ReadAllBytes($preview)
            $seedState = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
            $seedDesktop = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
            $seedCore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
            $raw = Read-ChromaLabText $preview
            $bash = Get-ChromaLabProfileSlice $raw 'Git Bash'
            $edited = $bash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($preview, $raw.Replace($bash, $edited), $script:Utf8)
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            @($switched.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 1
            @($switched.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            @($switched.warnings | Where-Object { $_ -eq $hint }).Count | Should -Be 1
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($short))).Count | Should -Be 1
            $flat | Should -Not -Match 'Windows Terminal'
            [System.IO.File]::WriteAllBytes($preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            $undoRaw = Read-ChromaLabText $preview
            $undoBash = Get-ChromaLabProfileSlice $undoRaw 'Git Bash'
            $undoEdited = $undoBash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($preview, $undoRaw.Replace($undoBash, $undoEdited), $script:Utf8)
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            @($undo.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 1
            @($undo.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            @($undo.warnings | Where-Object { $_ -like 'To theme it again, run: *' }).Count | Should -Be 0
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Solarized"'
        }
        finally {
            $env:CHROMA_SETTINGS_PATH = $savedSettings
        }
    }

    It 'keeps the hand-edited line when the settings path is not a Windows Terminal install' {
        $stableDir = Join-Path $script:Lab 'unknown-hand-edit-a'
        $previewDir = Join-Path $script:Lab 'unknown-hand-edit-b'
        New-Item -ItemType Directory -Force -Path $stableDir, $previewDir | Out-Null
        $stable = Join-Path $stableDir 'a.json'
        $preview = Join-Path $previewDir 'b.json'
        $previewText = $script:ProfileSettings.Replace('"guid": "{2ece5bfe-50ed-5f3a-ab87-5cd4baafed2b}"', '"guid": "{8f3e1c2a-6b47-4d9e-9a10-2c5b7e4d6f80}"')
        [System.IO.File]::WriteAllText($stable, $script:ProfileSettings, $script:Utf8)
        [System.IO.File]::WriteAllText($preview, $previewText, $script:Utf8)
        $env:CHROMA_LAB_STABLE = $stable
        $env:CHROMA_LAB_PREVIEW = $preview
        Mock Get-ChromaSettingsPaths -ModuleName Chroma -MockWith {
            return @($env:CHROMA_LAB_STABLE, $env:CHROMA_LAB_PREVIEW)
        }
        $short = "Left the 'Git Bash' tab's colors as they are, because they were changed after Chroma set them."
        $hint = "To theme it again, run: chroma apply moss -Profiles 'Git Bash'"
        try {
            $applied = chroma apply ember -Profiles 'Git Bash' -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            $seedStable = [System.IO.File]::ReadAllBytes($stable)
            $seedPreview = [System.IO.File]::ReadAllBytes($preview)
            $seedState = [System.IO.File]::ReadAllBytes($env:CHROMA_STATE_PATH)
            $seedDesktop = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_DESKTOP)
            $seedCore = [System.IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
            $raw = Read-ChromaLabText $stable
            $bash = Get-ChromaLabProfileSlice $raw 'Git Bash'
            $edited = $bash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($stable, $raw.Replace($bash, $edited), $script:Utf8)
            $printed = @()
            $switched = chroma apply moss -Json -WarningVariable printed | ConvertFrom-Json
            $switched.ok | Should -BeTrue
            @($switched.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 1
            @($switched.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            @($switched.warnings | Where-Object { $_ -eq $hint }).Count | Should -Be 1
            $flat = ((@($printed) | ForEach-Object { [string]$_ }) -join ' ') -replace '\s+', ' '
            @([regex]::Matches($flat, [regex]::Escape($short))).Count | Should -Be 1
            $flat | Should -Not -Match 'Windows Terminal'
            (Get-ChromaLabProfileSlice (Read-ChromaLabText $preview) 'Git Bash') | Should -Match '"colorScheme": "Chroma - Moss"'
            [System.IO.File]::WriteAllBytes($stable, $seedStable)
            [System.IO.File]::WriteAllBytes($preview, $seedPreview)
            [System.IO.File]::WriteAllBytes($env:CHROMA_STATE_PATH, $seedState)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_DESKTOP, $seedDesktop)
            [System.IO.File]::WriteAllBytes($env:CHROMA_PROFILE_CORE, $seedCore)
            $undoRaw = Read-ChromaLabText $stable
            $undoBash = Get-ChromaLabProfileSlice $undoRaw 'Git Bash'
            $undoEdited = $undoBash.Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Solarized"')
            [System.IO.File]::WriteAllText($stable, $undoRaw.Replace($undoBash, $undoEdited), $script:Utf8)
            $undoPrinted = @()
            $undo = chroma undo -Json -WarningVariable undoPrinted | ConvertFrom-Json
            $undo.ok | Should -BeTrue
            @($undo.warnings | Where-Object { $_ -eq $short }).Count | Should -Be 1
            @($undo.warnings | Where-Object { $_ -match 'Windows Terminal' }).Count | Should -Be 0
            @($undo.warnings | Where-Object { $_ -like 'To theme it again, run: *' }).Count | Should -Be 0
        }
        finally {
            Remove-Item Env:CHROMA_LAB_STABLE -ErrorAction SilentlyContinue
            Remove-Item Env:CHROMA_LAB_PREVIEW -ErrorAction SilentlyContinue
        }
    }

    It 'builds a re-theme hint whose command is one profile-name argument' {
        $hints = InModuleScope Chroma -Parameters @{ Names = @($script:RethemeHintTabs) } {
            param($Names)
            $built = New-Object System.Collections.Generic.List[string]
            foreach ($name in @($Names)) {
                $built.Add((Get-ChromaRethemeHint -Slug 'moss' -TabName ([string]$name)))
            }
            return ,$built.ToArray()
        }
        $hints = @($hints)
        $tabs = @($script:RethemeHintTabs)
        $hints.Count | Should -Be $tabs.Count
        for ($i = 0; $i -lt $tabs.Count; $i++) {
            $tab = [string]$tabs[$i]
            $hint = [string]$hints[$i]
            $hint | Should -Not -Match "`n"
            $parsed = Get-ChromaParsedHint -Hint $hint
            $parsed.ErrorCount | Should -Be 0
            $parsed.StatementCount | Should -Be 1
            $parsed.ArgumentCount | Should -Be 1
            $parsed.Argument | Should -BeOfType 'System.Management.Automation.Language.StringConstantExpressionAst'
            $parsed.Argument.Value | Should -Be $tab
        }
        $long = [string]$tabs[$tabs.Count - 1]
        $longHint = [string]$hints[$hints.Count - 1]
        $longHint | Should -Be ("To theme it again, run: chroma apply moss -Profiles '" + $long + "'")
        $longParsed = Get-ChromaParsedHint -Hint $longHint
        $longParsed.Command.Length | Should -BeGreaterThan 80
        $plain = 'To theme it again, run:' + "`n" + '  ' + $longParsed.Command
        $printed = @()
        InModuleScope Chroma -Parameters @{ Text = $plain } -WarningVariable printed {
            param($Text)
            Write-ChromaHostMessage -Warning -Literal -Message $Text
        }
        $record = ''
        foreach ($item in @($printed)) {
            $message = [string]$item
            if ($item -and $item.PSObject -and $item.PSObject.Properties['Message']) { $message = [string]$item.Message }
            if ($message -match 'To theme it again, run:') { $record = $message }
        }
        $lines = @($record -split "`n")
        $lines.Count | Should -Be 2
        $lines[0] | Should -Be 'To theme it again, run:'
        $lines[1] | Should -Be ('  ' + $longParsed.Command)
        $lines[1].Length | Should -BeGreaterThan 80
    }

    It 'shows an apostrophe in an unknown profile name as it was typed' {
        $text = $script:ProfileSettings.Replace('"name": "Git Bash"', '"name": "Bob''s Shell"')
        [System.IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        $failed = chroma apply ember -Profiles "Bob's Shel" -Json | ConvertFrom-Json
        $failed.code | Should -Be 2
        $failed.error | Should -Be "chroma: Unknown profile 'Bob's Shel'. Available profiles: Windows PowerShell, PowerShell, Command Prompt, Bob's Shell, Ubuntu, Azure Cloud Shell. Did you mean 'Bob's Shell'?"
        $failed.error | Should -Not -Match "''"
        $LASTEXITCODE | Should -Be 2
    }

    It 'keeps pwsh -File exit codes when ErrorAction is Stop' {
        $pwsh = $null
        $command = Get-Command pwsh -ErrorAction SilentlyContinue
        if ($command -and $command.Source) { $pwsh = $command.Source }
        if (-not $pwsh -and $env:ProgramFiles) {
            $candidate = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
            if (Test-Path -LiteralPath $candidate) { $pwsh = $candidate }
        }
        foreach ($candidate in @('/usr/local/bin/pwsh', '/usr/bin/pwsh', (Join-Path $HOME 'powershell/pwsh'))) {
            if ($pwsh) { break }
            if ($candidate -and (Test-Path -LiteralPath $candidate)) { $pwsh = $candidate }
        }
        $pwsh | Should -Not -BeNullOrEmpty
        $manifest = Join-Path $script:Repo (Join-Path 'Chroma' 'Chroma.psd1')
        $runner = Join-Path $script:Lab 'pwsh-exit.ps1'
        $runnerText = @'
param(
    [string]$ModulePath,
    [string]$Work,
    [string]$Case,
    [string]$Mode
)
$ErrorActionPreference = 'Continue'
if ($Mode -eq 'preference') { $ErrorActionPreference = 'Stop' }
$env:CHROMA_HOME = Join-Path $Work 'home'
$env:CHROMA_STATE_PATH = Join-Path $Work 'state.json'
$env:CHROMA_SETTINGS_PATH = Join-Path $Work 'settings.json'
$env:CHROMA_PROFILE_DESKTOP = Join-Path $Work 'desktop.ps1'
$env:CHROMA_PROFILE_CORE = Join-Path $Work 'core.ps1'
$env:CHROMA_DOCUMENTS = Join-Path $Work 'documents'
$env:CHROMA_EDITION = 'Core'
Remove-Item Env:CHROMA_WT_VERSION -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $env:CHROMA_HOME -Force | Out-Null
New-Item -ItemType Directory -Path $env:CHROMA_DOCUMENTS -Force | Out-Null
Import-Module -Name $ModulePath -Force
try {
    if ($Case -eq 'usage') {
        if ($Mode -eq 'bound') { chroma dance -ErrorAction Stop }
        else { chroma dance }
    }
    elseif ($Case -eq 'theme') {
        if ($Mode -eq 'bound') { chroma apply missing-theme -ErrorAction Stop }
        else { chroma apply missing-theme }
    }
    else {
        chroma install | Out-Null
        if ($LASTEXITCODE -ne 0) { exit 11 }
        $moduleDir = Join-Path $env:CHROMA_DOCUMENTS (Join-Path 'WindowsPowerShell' (Join-Path 'Modules' 'Chroma'))
        if ($env:OS -eq 'Windows_NT') {
            $account = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            & icacls.exe $moduleDir /deny "${account}:(WD,AD,DC)" | Out-Null
        }
        else {
            & chmod a-w $moduleDir
        }
        if ($Mode -eq 'bound') { chroma uninstall -ErrorAction Stop }
        else { chroma uninstall }
    }
}
catch {
    Write-Output 'THREW'
    exit 99
}
if ($null -eq $global:LASTEXITCODE) { exit 98 }
exit $global:LASTEXITCODE
'@
        [System.IO.File]::WriteAllText($runner, ($runnerText.Replace("`r`n", "`n")))
        $cases = @(
            @{ Case = 'usage'; Code = 2; Pattern = 'Unknown command' },
            @{ Case = 'theme'; Code = 1; Pattern = "Theme 'missing-theme' was not found" },
            @{ Case = 'uninstall'; Code = 3; Pattern = 'Could not uninstall' }
        )
        foreach ($case in $cases) {
            foreach ($mode in @('bound', 'preference')) {
                $work = Join-Path $script:Lab ('pwsh-exit-' + $case.Case + '-' + $mode)
                if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
                New-Item -ItemType Directory -Path $work | Out-Null
                $start = New-Object System.Diagnostics.ProcessStartInfo
                $start.FileName = $pwsh
                $start.Arguments = '-NoProfile -File "' + $runner + '" -ModulePath "' + $manifest + '" -Work "' + $work + '" -Case ' + $case.Case + ' -Mode ' + $mode
                $start.UseShellExecute = $false
                $start.RedirectStandardOutput = $true
                $start.RedirectStandardError = $true
                $start.CreateNoWindow = $true
                $proc = New-Object System.Diagnostics.Process
                $proc.StartInfo = $start
                try {
                    [void]$proc.Start()
                    $outTask = $proc.StandardOutput.ReadToEndAsync()
                    $errTask = $proc.StandardError.ReadToEndAsync()
                    if (-not $proc.WaitForExit(120000)) {
                        try { $proc.Kill() } catch { }
                        throw ('pwsh exit test timed out for ' + $case.Case + ' ' + $mode)
                    }
                    [void]$outTask.Wait()
                    [void]$errTask.Wait()
                    $stdout = [string]$outTask.Result
                    $stderr = ([string]$errTask.Result) -replace ([string]([char]27) + '\[[0-9;]*m'), ''
                    $stdout | Should -Not -Match 'THREW'
                    $proc.ExitCode | Should -Be $case.Code
                    $stderr | Should -Match 'chroma:'
                    $stderr | Should -Match ([regex]::Escape($case.Pattern))
                }
                finally {
                    if ($env:OS -eq 'Windows_NT') {
                        $locked = Join-Path $work 'documents\WindowsPowerShell\Modules\Chroma'
                        if (Test-Path -LiteralPath $locked) {
                            & icacls.exe $locked /reset /t /c | Out-Null
                        }
                    }
                    else {
                        & chmod -R u+w $work
                    }
                    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
                }
            }
        }
    }
}

Describe 'gallery readiness' {
    BeforeEach {
        Reset-ChromaLab
        $env:CHROMA_DOCUMENTS = $script:LabDocuments
    }

    It 'prints the empty catalog line and exits 0' {
        $themes = Join-Path $script:Lab 'empty-themes'
        $examples = Join-Path $script:Lab 'empty-examples-list'
        New-Item -ItemType Directory -Path $themes -Force | Out-Null
        New-Item -ItemType Directory -Path $examples -Force | Out-Null
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        try {
            $env:CHROMA_THEMES_PATH = $themes
            $env:CHROMA_EXAMPLES_PATH = $examples
            InModuleScope Chroma {
                $script:ChromaThemeRecordCacheKey = $null
                $script:ChromaThemeRecordCache = $null
                $script:ChromaCatalogCommandResult = $null
            }
            $expected = "No themes found in '$themes'. Reinstall Chroma to get the bundled themes back."
            $lines = @(chroma list)
            $LASTEXITCODE | Should -Be 0
            @($lines | ForEach-Object { [string]$_ } | Where-Object { $_ -ceq $expected }).Count | Should -Be 1
            $doc = chroma list -Json | ConvertFrom-Json
            $LASTEXITCODE | Should -Be 0
            @($doc.themes).Count | Should -Be 0
            @($doc.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        }
        finally {
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }

    It 'treats a PowerShellGet release note that mentions PSResourceGet as PowerShellGet' {
        $root = Join-Path $script:Lab 'psget-note'
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
        New-Item -ItemType Directory -Path $root | Out-Null
        $fixture = Join-Path $script:Repo 'tests/fixtures/psgetmoduleinfo/powershellget2.xml'
        $text = [System.IO.File]::ReadAllText($fixture)
        $text = $text.Replace('</Objs>', '<S N="ReleaseNotes">Update with PSResourceGet or PowerShellGet.</S></Objs>')
        $text | Should -Match 'PSResourceGet'
        $text | Should -Match 'PSRepositoryItemInfo'
        [System.IO.File]::WriteAllText((Join-Path $root 'PSGetModuleInfo.xml'), $text, $script:Utf8)
        $bare = Join-Path $script:Lab 'psget-bare'
        New-Item -ItemType Directory -Path $bare | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $bare 'PSGetModuleInfo.xml'), '<Objs><S>PSResourceGet</S></Objs>', $script:Utf8)
        $lines = InModuleScope Chroma -Parameters @{ Noted = $root; Bare = $bare } {
            param($Noted, $Bare)
            $saved = $script:ChromaModuleRoot
            $found = New-Object System.Collections.Generic.List[string]
            try {
                $script:ChromaModuleRoot = $Noted
                $found.Add((Get-ChromaInstallUpdateLine))
                $script:ChromaModuleRoot = $Bare
                $found.Add((Get-ChromaInstallUpdateLine))
            }
            finally { $script:ChromaModuleRoot = $saved }
            return @($found.ToArray())
        }
        $lines[0] | Should -Be 'To update, run Update-Module Chroma.'
        $lines[1] | Should -Be 'To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.'
    }

    It 'shows the Windows PowerShell 5.1 prompt hint once' {
        $docs = Join-Path $script:Lab 'hint-documents'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        $saved = $env:CHROMA_DOCUMENTS
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $hint = "Windows PowerShell 5.1 tabs won't get this theme's prompt colors until you run chroma install."
            $first = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
            $first.ok | Should -BeTrue
            $LASTEXITCODE | Should -Be 0
            @($first.warnings | ForEach-Object { [string]$_ }) | Should -Contain $hint
            $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
            $state.desktopPromptHintShown | Should -BeTrue
            $second = chroma apply moss -NoWindowTheme -Json | ConvertFrom-Json
            $second.ok | Should -BeTrue
            @($second.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -ceq $hint }).Count | Should -Be 0
        }
        finally {
            $env:CHROMA_DOCUMENTS = $saved
        }
    }

    It 'stays quiet about Windows PowerShell 5.1 when that edition is already current' {
        $docs = Join-Path $script:Lab 'hint-desktop-edition'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        $savedDocs = $env:CHROMA_DOCUMENTS
        $savedEdition = $env:CHROMA_EDITION
        $hint = "Windows PowerShell 5.1 tabs won't get this theme's prompt colors until you run chroma install."
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $env:CHROMA_EDITION = 'Desktop'
            $applied = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -ceq $hint }).Count | Should -Be 0
        }
        finally {
            if ($null -eq $savedDocs) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
            if ($null -eq $savedEdition) { Remove-Item Env:CHROMA_EDITION -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EDITION = $savedEdition }
        }
    }

    It 'stays quiet about Windows PowerShell 5.1 when an AllUsers copy exists' {
        $docs = Join-Path $script:Lab 'hint-allusers-docs'
        $program = Join-Path $script:Lab 'hint-program-files'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        if (Test-Path -LiteralPath $program) { Remove-Item -LiteralPath $program -Recurse -Force }
        New-Item -ItemType Directory -Path $docs | Out-Null
        $module = Join-Path $program 'WindowsPowerShell/Modules/Chroma/1.0.0'
        New-Item -ItemType Directory -Path $module -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $module 'Chroma.psd1'), "@{ ModuleVersion = '1.0.0' }`n", $script:Utf8)
        $savedDocs = $env:CHROMA_DOCUMENTS
        $savedProgram = $env:ProgramFiles
        $hint = "Windows PowerShell 5.1 tabs won't get this theme's prompt colors until you run chroma install."
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $env:ProgramFiles = $program
            $applied = chroma apply ember -NoWindowTheme -Json | ConvertFrom-Json
            $applied.ok | Should -BeTrue
            @($applied.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -ceq $hint }).Count | Should -Be 0
        }
        finally {
            if ($null -eq $savedDocs) { Remove-Item Env:CHROMA_DOCUMENTS -ErrorAction SilentlyContinue }
            else { $env:CHROMA_DOCUMENTS = $savedDocs }
            if ($null -eq $savedProgram) { Remove-Item Env:ProgramFiles -ErrorAction SilentlyContinue }
            else { $env:ProgramFiles = $savedProgram }
        }
    }

    It 'names different installed Chroma versions only on chroma current -Verbose' {
        $docs = Join-Path $script:Lab 'version-documents'
        if (Test-Path -LiteralPath $docs) { Remove-Item -LiteralPath $docs -Recurse -Force }
        $desktop = Join-Path $docs (Join-Path 'WindowsPowerShell' (Join-Path 'Modules' (Join-Path 'Chroma' '1.0.0')))
        $core = Join-Path $docs (Join-Path 'PowerShell' (Join-Path 'Modules' (Join-Path 'Chroma' '1.2.0')))
        New-Item -ItemType Directory -Path $desktop -Force | Out-Null
        New-Item -ItemType Directory -Path $core -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $desktop 'Chroma.psd1'), "@{ ModuleVersion = '1.0.0' }`n", $script:Utf8)
        [System.IO.File]::WriteAllText((Join-Path $core 'Chroma.psd1'), "@{ ModuleVersion = '1.2.0' }`n", $script:Utf8)
        $saved = $env:CHROMA_DOCUMENTS
        $note = 'Windows PowerShell 5.1 has Chroma 1.0.0 and PowerShell 7 has Chroma 1.2.0. To match them, run chroma install from PowerShell 7.'
        try {
            $env:CHROMA_DOCUMENTS = $docs
            $plain = @(chroma current)
            @($plain | ForEach-Object { [string]$_ } | Where-Object { $_ -ceq $note }).Count | Should -Be 0
            $verbose = New-Object System.Collections.Generic.List[string]
            $lines = @(chroma current -Verbose 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) { $verbose.Add([string]$_.Message); return }
                    $_
                })
            @($lines | ForEach-Object { [string]$_ } | Where-Object { $_ -ceq $note }).Count | Should -Be 0
            @($verbose | Where-Object { $_ -ceq $note }).Count | Should -Be 1
            $doc = chroma current -Json | ConvertFrom-Json
            @($doc.warnings | ForEach-Object { [string]$_ }) | Should -Contain $note
            $LASTEXITCODE | Should -Be 0
            $sameDocs = Join-Path $script:Lab 'version-same'
            $sameDesktop = Join-Path $sameDocs 'WindowsPowerShell/Modules/Chroma/1.0'
            $sameCore = Join-Path $sameDocs 'PowerShell/Modules/Chroma/1.0.0'
            New-Item -ItemType Directory -Path $sameDesktop -Force | Out-Null
            New-Item -ItemType Directory -Path $sameCore -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $sameDesktop 'Chroma.psd1'), "@{ ModuleVersion = '1.0' }`n", $script:Utf8)
            [System.IO.File]::WriteAllText((Join-Path $sameCore 'Chroma.psd1'), "@{ ModuleVersion = '1.0.0' }`n", $script:Utf8)
            $env:CHROMA_DOCUMENTS = $sameDocs
            $sameVerbose = New-Object System.Collections.Generic.List[string]
            $null = @(chroma current -Verbose 4>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.VerboseRecord]) { $sameVerbose.Add([string]$_.Message) }
                })
            @($sameVerbose | Where-Object { $_ -match 'Windows PowerShell 5.1 has Chroma' }).Count | Should -Be 0
            $sameDoc = chroma current -Json | ConvertFrom-Json
            @($sameDoc.warnings | ForEach-Object { [string]$_ } | Where-Object { $_ -match 'Windows PowerShell 5.1 has Chroma' }).Count | Should -Be 0
            $LASTEXITCODE | Should -Be 0
        }
        finally {
            $env:CHROMA_DOCUMENTS = $saved
        }
    }

    It 'deletes a profile Chroma created only when that write is still intact' {
        Remove-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP -Force
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $state = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $created = @($state.files | Where-Object { $_.kind -eq 'profile' -and $_.path -eq $env:CHROMA_PROFILE_DESKTOP })
        $created.Count | Should -Be 1
        $created[0].created | Should -BeTrue
        [int64]$created[0].size | Should -Be (Get-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP).Length
        chroma undo -Json | Out-Null
        Test-Path -LiteralPath $env:CHROMA_PROFILE_DESKTOP | Should -BeFalse

        Remove-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP -Force -ErrorAction SilentlyContinue
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $item = Get-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP
        $item.LastWriteTimeUtc = $item.LastWriteTimeUtc.AddMinutes(5)
        chroma undo -Json | Out-Null
        Test-Path -LiteralPath $env:CHROMA_PROFILE_DESKTOP | Should -BeTrue
        (Read-ChromaLabText $env:CHROMA_PROFILE_DESKTOP) | Should -Not -Match 'chroma:active'

        Remove-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP -Force
        chroma apply ember -NoWindowTheme -Json | Out-Null
        $raw = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw
        $raw = $raw.Replace('"created": true', '"created": false')
        [System.IO.File]::WriteAllText($env:CHROMA_STATE_PATH, $raw, $script:Utf8)
        chroma undo -Json | Out-Null
        Test-Path -LiteralPath $env:CHROMA_PROFILE_DESKTOP | Should -BeTrue

        Remove-Item -LiteralPath $env:CHROMA_PROFILE_DESKTOP -Force
        chroma apply ember -NoWindowTheme -Json | Out-Null
        chroma apply moss -NoWindowTheme -Json | Out-Null
        $switched = Get-Content -LiteralPath $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $still = @($switched.files | Where-Object { $_.kind -eq 'profile' -and $_.path -eq $env:CHROMA_PROFILE_DESKTOP })
        $still.Count | Should -Be 1
        $still[0].created | Should -BeTrue
        chroma undo -Json | Out-Null
        Test-Path -LiteralPath $env:CHROMA_PROFILE_DESKTOP | Should -BeFalse
    }

    It 'skips a BOM, UTF-16, and invalid UTF-8 as files that could not be read' {
        $themes = Join-Path $script:Lab 'encoding-themes'
        $examples = Join-Path $script:Lab 'encoding-examples'
        if (Test-Path -LiteralPath $themes) { Remove-Item -LiteralPath $themes -Recurse -Force }
        New-Item -ItemType Directory -Path $examples -Force | Out-Null
        $body = [System.IO.File]::ReadAllText((Join-Path $script:Repo 'themes/moss/moss.tctheme.json'))
        $cases = @(
            @{ Name = 'bom'; Write = {
                    param($Path, $Text)
                    $payload = [byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes($Text)
                    [System.IO.File]::WriteAllBytes($Path, $payload)
                } },
            @{ Name = 'utf16bom'; Write = {
                    param($Path, $Text)
                    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.Encoding]::Unicode)
                } },
            @{ Name = 'utf16'; Write = {
                    param($Path, $Text)
                    $encoding = New-Object System.Text.UnicodeEncoding $false, $false
                    [System.IO.File]::WriteAllBytes($Path, $encoding.GetBytes($Text))
                } },
            @{ Name = 'badutf8'; Write = {
                    param($Path, $Text)
                    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text.Replace('"Moss"', '"Mo__"'))
                    $index = [System.Text.Encoding]::UTF8.GetString($bytes).IndexOf('Mo__') + 2
                    $bytes[$index] = 0xC3
                    $bytes[$index + 1] = 0x28
                    [System.IO.File]::WriteAllBytes($Path, $bytes)
                } }
        )
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        try {
            $env:CHROMA_THEMES_PATH = $themes
            $env:CHROMA_EXAMPLES_PATH = $examples
            foreach ($case in $cases) {
                if (Test-Path -LiteralPath $themes) { Remove-Item -LiteralPath $themes -Recurse -Force }
                $slug = [string]$case.Name
                $dir = Join-Path $themes $slug
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                $themePath = Join-Path $dir ($slug + '.tctheme.json')
                $rewritten = $body.Replace('"slug": "moss"', '"slug": "' + $slug + '"')
                & $case.Write $themePath $rewritten
                InModuleScope Chroma {
                    $script:ChromaThemeRecordCacheKey = $null
                    $script:ChromaThemeRecordCache = $null
                    $script:ChromaCatalogCommandResult = $null
                    $script:ChromaUnreadableThemeFiles = New-Object System.Collections.Generic.List[object]
                }
                $expected = "Skipped theme file '$themePath' because it isn't saved as UTF-8 without a BOM."
                $printed = @()
                $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
                $LASTEXITCODE | Should -Be 0
                @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
                (@($printed) -join "`n") | Should -Not -Match 'isn''t a valid theme'
                @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Contain $expected
            }
        }
        finally {
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }

    It 'skips UTF-16 without a BOM as a file that could not be read' {
        $themes = Join-Path $script:Lab 'utf16-themes'
        $examples = Join-Path $script:Lab 'utf16-examples'
        $dir = Join-Path $themes 'ember'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-Item -ItemType Directory -Path $examples -Force | Out-Null
        $themePath = Join-Path $dir 'ember.tctheme.json'
        $body = Get-Content -LiteralPath (Join-Path $script:Repo 'themes/ember/ember.tctheme.json') -Raw
        $utf16 = New-Object System.Text.UnicodeEncoding $false, $false
        [System.IO.File]::WriteAllBytes($themePath, $utf16.GetBytes($body))
        $mossDir = Join-Path $themes 'moss'
        New-Item -ItemType Directory -Path $mossDir -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:Repo (Join-Path 'themes' (Join-Path 'moss' 'moss.tctheme.json'))) -Destination (Join-Path $mossDir 'moss.tctheme.json')
        $savedThemes = $env:CHROMA_THEMES_PATH
        $savedExamples = $env:CHROMA_EXAMPLES_PATH
        try {
            $env:CHROMA_THEMES_PATH = $themes
            $env:CHROMA_EXAMPLES_PATH = $examples
            InModuleScope Chroma {
                $script:ChromaThemeRecordCacheKey = $null
                $script:ChromaThemeRecordCache = $null
                $script:ChromaCatalogCommandResult = $null
            }
            $expected = "Skipped theme file '${themePath}' because it isn't saved as UTF-8 without a BOM."
            $printed = @()
            $listed = chroma list -Json -WarningVariable printed | ConvertFrom-Json
            $LASTEXITCODE | Should -Be 0
            @($printed | ForEach-Object { [string]$_ } | Where-Object { $_ -like 'Skipped theme file*' }) | Should -Be @($expected)
            (@($printed) -join "`n") | Should -Not -Match 'isn''t a valid theme'
            @($listed.warnings | ForEach-Object { [string]$_ }) | Should -Be @($expected)
        }
        finally {
            if ($null -eq $savedThemes) { Remove-Item Env:CHROMA_THEMES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_THEMES_PATH = $savedThemes }
            if ($null -eq $savedExamples) { Remove-Item Env:CHROMA_EXAMPLES_PATH -ErrorAction SilentlyContinue }
            else { $env:CHROMA_EXAMPLES_PATH = $savedExamples }
        }
    }
}
