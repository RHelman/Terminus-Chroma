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
    }
    function script:Read-ChromaLabText {
        param([string]$Path)
        return [System.IO.File]::ReadAllText($Path)
    }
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
        $names | Should -Contain 'Set-ChromaTheme'
        $names | Should -Contain 'Show-ChromaTheme'
        $names | Should -Contain 'Import-ChromaTheme'
        $names | Should -Contain 'Restore-ChromaTheme'
        $names | Should -Contain 'Test-ChromaTheme'
        $names | Should -Contain 'chroma'
    }

    It 'does not warn about unapproved verbs' {
        $script:ImportWarnings | Should -BeNullOrEmpty
    }
}

Describe 'theme validation' {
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

    It 'lists the seven bundled themes and both examples' {
        $records = @(Get-ChromaTheme)
        $slugs = @($records | ForEach-Object { $_.Slug })
        foreach ($slug in @('ember', 'tidepool', 'moss', 'neon-arcade', 'cyberpunk', 'linen', 'glacier')) {
            $slugs | Should -Contain $slug
            $match = $records | Where-Object { $_.Slug -eq $slug }
            $match.Source | Should -Be 'bundled'
        }
        ($records | Where-Object { $_.Slug -eq 'harbor-night' }).Source | Should -Be 'example'
        ($records | Where-Object { $_.Slug -eq 'paper-lantern' }).Source | Should -Be 'example'
        ($records | Where-Object { $_.Slug -eq 'ember' }).Scheme | Should -Be 'Chroma - Ember'
        ($records | Where-Object { $_.Slug -eq 'ember' }).Swatch | Should -Match '\[48;2;229;91;76m'
    }

    It 'prints list and preview JSON with no ANSI' {
        $list = chroma list -Json
        $list | Should -Not -Match ([char]27)
        $listDoc = $list | ConvertFrom-Json
        $listDoc.ok | Should -BeTrue
        @($listDoc.themes).Count | Should -Be 9

        foreach ($slug in @('ember', 'tidepool', 'moss', 'neon-arcade', 'cyberpunk', 'linen', 'glacier', 'harbor-night', 'paper-lantern')) {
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
    BeforeEach {
        Reset-ChromaLab
    }

    It 'applies each bundled theme and both examples' {
        $expect = @{
            ember         = 'Chroma - Ember'
            tidepool      = 'Chroma - Tidepool'
            moss          = 'Chroma - Moss'
            'neon-arcade' = 'Chroma - Neon Arcade'
            cyberpunk     = 'Chroma - Cyberpunk'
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
                $text | Should -Match '"opacity": 96'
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
        $after | Should -Not -Match '"opacity": 96'
        $after | Should -Match '"name": "Chroma - Not Chroma"'
        $after | Should -Match '// user comment'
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
}

Describe 'exit codes and completion' {
    BeforeAll {
        Reset-ChromaLab
    }

    It 'uses codes 0 and 1 for help, unknown commands, and unknown slugs' {
        $help = @(chroma help) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $help | Should -Match 'preview'
        chroma 2>&1 | Out-Null
        $LASTEXITCODE | Should -Be 1
        $unknown = chroma dance -Json | ConvertFrom-Json
        $unknown.code | Should -Be 1
        $slug = chroma apply missing-theme -Json | ConvertFrom-Json
        $slug.code | Should -Be 1
        $extra = chroma list extra -Json | ConvertFrom-Json
        $extra.code | Should -Be 1
    }

    It 'completes bundled slugs for apply and preview' {
        $set = TabExpansion2 -inputScript 'Set-ChromaTheme -Slug em' -cursorColumn 24
        @($set.CompletionMatches | ForEach-Object { $_.CompletionText }) | Should -Contain 'ember'
        $scriptText = 'chroma preview ne'
        $preview = TabExpansion2 -inputScript $scriptText -cursorColumn $scriptText.Length
        @($preview.CompletionMatches | ForEach-Object { $_.CompletionText }) | Should -Contain 'neon-arcade'
    }
}
