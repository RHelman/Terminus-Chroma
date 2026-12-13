BeforeAll {
    $script:Repo = Split-Path $PSScriptRoot -Parent
    $script:Lab = Join-Path ([IO.Path]::GetTempPath()) ('chroma-palette-' + [guid]::NewGuid().ToString('n'))
    $null = New-Item -ItemType Directory $script:Lab
    $env:CHROMA_HOME = Join-Path $script:Lab 'home'
    $env:CHROMA_STATE_PATH = Join-Path $script:Lab 'state.json'
    $env:CHROMA_SETTINGS_PATH = Join-Path $script:Lab 'settings.json'
    $env:CHROMA_PROFILE_CORE = Join-Path $script:Lab 'core.ps1'
    $env:CHROMA_PROFILE_DESKTOP = Join-Path $script:Lab 'desktop.ps1'
    $env:CHROMA_DOCUMENTS = Join-Path $script:Lab 'documents'
    $env:CHROMA_EDITION = 'Core'
    $script:Utf8 = New-Object Text.UTF8Encoding $false
    $script:Settings = @'
{
    // keep this comment
    "theme": "light",
    "profiles": {"list": [
        {"name": "PS7", "commandline": "pwsh.exe", "font": {"face": "Consolas", "size": 17}, "opacity": 72, "backgroundImage": "C:/wallpaper.png"},
        {"name": "PS5", "commandline": "powershell.exe"},
        {"name": "Command Prompt", "commandline": "cmd.exe"}
    ]}
}
'@
    Import-Module (Join-Path $script:Repo 'Chroma/Chroma.psd1') -Force
    $script:OriginalPrompt = (Get-Command prompt).ScriptBlock
}

AfterAll {
    Set-Item function:global:prompt $script:OriginalPrompt
    Remove-Module Chroma -Force
    if ($script:Lab -and [IO.Path]::GetFileName($script:Lab) -like 'chroma-palette-*') {
        Remove-Item -LiteralPath $script:Lab -Recurse -Force
    }
}

Describe 'Palette workflow' {
    BeforeEach {
        [IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $script:Settings, $script:Utf8)
        [IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, "# core`n", $script:Utf8)
        [IO.File]::WriteAllText($env:CHROMA_PROFILE_DESKTOP, "# desktop`n", $script:Utf8)
        Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force -ErrorAction SilentlyContinue
        $env:CHROMA_EDITION = 'Core'
        Set-Item function:global:prompt { 'MY PROMPT> ' }
    }

    It 'applies only colors to the current edition by default and restores the original bytes' {
        $before = (Get-FileHash $env:CHROMA_SETTINGS_PATH).Hash
        $result = chroma apply ember -Json | ConvertFrom-Json
        $result.ok | Should -BeTrue
        @($result.profiles).Count | Should -Be 1
        $result.profiles[0] | Should -Be $env:CHROMA_PROFILE_CORE
        $settings = Get-Content $env:CHROMA_SETTINGS_PATH -Raw
        $settings | Should -Match '"theme": "light"'
        $settings | Should -Match '"face": "Consolas", "size": 17'
        $settings | Should -Match '"opacity": 72'
        $settings | Should -Match 'C:/wallpaper.png'
        $settings | Should -Not -Match '"themes"'
        (Get-Content $env:CHROMA_PROFILE_DESKTOP -Raw) | Should -Be "# desktop`n"
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        (Get-FileHash $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $before
        (Get-Content $env:CHROMA_PROFILE_CORE -Raw) | Should -Be "# core`n"
    }

    It 'preserves a custom prompt through apply, startup, replacement and undo' {
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeTrue
        Import-ChromaSession
        prompt | Should -Be 'MY PROMPT> '
        Set-Item function:global:prompt { 'NEW PROMPT> ' }
        (chroma apply moss -KeepPrompt:$false -Json | ConvertFrom-Json).ok | Should -BeTrue
        Import-ChromaSession
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        prompt | Should -Be 'NEW PROMPT> '
        (Get-Module Chroma).ExportedFunctions.Keys | Should -Not -Contain 'Invoke-ChromaPrompt'
    }

    It 'keeps earlier profile ownership when scope is narrowed and gates startup by edition' {
        (chroma apply ember -Scope BothEditions -Json | ConvertFrom-Json).ok | Should -BeTrue
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
        $state = Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        @($state.files | Where-Object kind -eq profile).Count | Should -Be 2
        $state.activeEditions | Should -Be 'Core'
        Mock Update-ChromaSessionColors -ModuleName Chroma { }
        $env:CHROMA_EDITION = 'Desktop'
        Import-ChromaSession
        Should -Invoke Update-ChromaSessionColors -ModuleName Chroma -Times 0
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        (Get-Content $env:CHROMA_PROFILE_CORE -Raw) | Should -Be "# core`n"
        (Get-Content $env:CHROMA_PROFILE_DESKTOP -Raw) | Should -Be "# desktop`n"
    }

    It 'defaults to Desktop when invoked from Windows PowerShell' {
        $env:CHROMA_EDITION = 'Desktop'
        $result = chroma apply ember -Json | ConvertFrom-Json
        $result.ok | Should -BeTrue
        @($result.profiles).Count | Should -Be 1
        $result.profiles[0] | Should -Be $env:CHROMA_PROFILE_DESKTOP
        (Get-Content $env:CHROMA_PROFILE_CORE -Raw) | Should -Be "# core`n"
    }

    It 'loads older state without edition metadata while preserving the prompt' {
        chroma apply ember -Json | Out-Null
        & (Get-Module Chroma) {
            $state = Read-ChromaState
            $state.Remove('activeEditions')
            $state['keepPrompt'] = $false
            Write-ChromaState $state
        }
        Mock Update-ChromaSessionColors -ModuleName Chroma { }
        Import-ChromaSession
        Should -Invoke Update-ChromaSessionColors -ModuleName Chroma -Times 1
        prompt | Should -Be 'MY PROMPT> '
    }

    It 'ignores appearance and layout in legacy theme files' {
        $result = chroma apply harbor-night -Json | ConvertFrom-Json
        $result.ok | Should -BeTrue
        $settings = Get-Content $env:CHROMA_SETTINGS_PATH -Raw
        $settings | Should -Not -Match 'harbor-glow|useAcrylic|Cascadia'
        $settings | Should -Match 'C:/wallpaper.png'
        prompt | Should -Be 'MY PROMPT> '
    }

    It 'keeps a later Terminal color edit on undo' {
        chroma apply ember -Json | Out-Null
        $text = (Get-Content $env:CHROMA_SETTINGS_PATH -Raw).Replace('"colorScheme": "Chroma - Ember"', '"colorScheme": "Campbell"')
        [IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $text, $script:Utf8)
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        (Get-Content $env:CHROMA_SETTINGS_PATH -Raw) | Should -Match '"colorScheme": "Campbell"'
    }

    It 'restores legacy font, wallpaper and global theme entries after a palette upgrade' {
        chroma apply ember -Json | Out-Null
        & (Get-Module Chroma) {
            $state = Read-ChromaState
            $file = @($state.files | Where-Object { $_.kind -eq 'settings' })[0]
            $text = [IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
            $text = $text.Replace('"face": "Consolas"', '"face": "Old Chroma Font"').Replace('"C:/wallpaper.png"', '"C:/old-chroma.png"').Replace('"theme": "light"', '"theme": "dark"')
            $entries = @($file.entries)
            $entries += New-ChromaEntry -Type profileProperty -ProfileName PS7 -Kind core -ProfileIndex 0 -Property font.face -PriorText '"Consolas"' -WrittenText '"Old Chroma Font"'
            $entries += New-ChromaEntry -Type profileProperty -ProfileName PS7 -Kind core -ProfileIndex 0 -Property backgroundImage -PriorText '"C:/wallpaper.png"' -WrittenText '"C:/old-chroma.png"'
            $entries += New-ChromaEntry -Type settingsProperty -Property theme -PriorText '"light"' -WrittenText '"dark"'
            $file.entries = $entries
            $file.hash = Get-ChromaSha256Text -Text $text -Bom $false
            Write-ChromaUtf8File -Path $env:CHROMA_SETTINGS_PATH -Text $text
            Write-ChromaState $state
        }
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
        $text = Get-Content $env:CHROMA_SETTINGS_PATH -Raw
        $text | Should -Match '"face": "Consolas"'
        $text | Should -Match 'C:/wallpaper.png'
        $text | Should -Match '"theme": "light"'
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        (Get-Content $env:CHROMA_SETTINGS_PATH -Raw) | Should -Be $script:Settings
    }

    It 'provides token colors for a palette without prompt configuration' {
        InModuleScope Chroma {
            $record = Resolve-ChromaThemeRecord ember
            $doc = [ordered]@{ colors = $record.Colors }
            $applied = Get-ChromaPsReadLineAppliedColors -Document $doc -Version '2.2.0' -PredictionVersion '2.2.0'
            $applied.Map.Contains('Command') | Should -BeTrue
            $applied.Map.Contains('Selection') | Should -BeTrue
        }
    }

    It 'restores only PSReadLine values that still match the applied colors' {
        InModuleScope Chroma {
            Mock Get-ChromaPsReadLineModule { [pscustomobject]@{ Version = [version]'2.2.0' } }
            Mock Get-ChromaPsReadLineSnapshot { @{ Command = 'user-edit'; Error = 'applied-error' } }
            Mock Set-PSReadLineOption { }
            Restore-ChromaPsReadLineColors -Snapshot @{ Command = 'old-command'; Error = 'old-error' } -Applied @{ Command = 'applied-command'; Error = 'applied-error' }
            Should -Invoke Set-PSReadLineOption -Times 1 -ParameterFilter { $Colors.Count -eq 1 -and $Colors.Error -eq 'old-error' }
        }
    }

    It 'supports WhatIf without writing state or settings' {
        $hash = (Get-FileHash $env:CHROMA_SETTINGS_PATH).Hash
        (chroma apply ember -WhatIf -Json | ConvertFrom-Json).whatIf | Should -BeTrue
        Test-Path $env:CHROMA_STATE_PATH | Should -BeFalse
        (Get-FileHash $env:CHROMA_SETTINGS_PATH).Hash | Should -Be $hash
    }

    It 'opens the picker with no arguments and cancels without writes' {
        Mock Test-ChromaPickerHost -ModuleName Chroma { $true }
        Mock Test-ChromaPickerScreen -ModuleName Chroma { $false }
        Mock Read-ChromaPickerKey -ModuleName Chroma { 'Escape' }
        Mock Show-ChromaTheme -ModuleName Chroma { }
        Mock Set-ChromaTheme -ModuleName Chroma { }
        chroma | Should -Match 'Cancelled'
        Should -Invoke Set-ChromaTheme -ModuleName Chroma -Times 0
        Test-Path $env:CHROMA_STATE_PATH | Should -BeFalse
    }

    It 'leaves the temporary screen even when reading a key fails' {
        Mock Test-ChromaPickerHost -ModuleName Chroma { $true }
        Mock Test-ChromaPickerScreen -ModuleName Chroma { $true }
        Mock Show-ChromaTheme -ModuleName Chroma { }
        Mock Write-Host -ModuleName Chroma { }
        Mock Read-ChromaPickerKey -ModuleName Chroma { throw 'key failed' }
        { Select-ChromaTheme } | Should -Throw '*key failed*'
        Should -Invoke Write-Host -ModuleName Chroma -Times 1 -ParameterFilter { "$Object".EndsWith('[?1049l') }
    }

    It 'applies only on Enter and ignores unrelated keys without rendering again' {
        Mock Test-ChromaPickerHost -ModuleName Chroma { $true }
        Mock Test-ChromaPickerScreen -ModuleName Chroma { $false }
        Mock Read-ChromaPickerKey -ModuleName Chroma {
            $script:PaletteKeyRead++
            switch ($script:PaletteKeyRead) { 1 { 'Spacebar' } 2 { 'RightArrow' } default { 'Enter' } }
        }
        Mock Show-ChromaTheme -ModuleName Chroma { }
        Mock Set-ChromaTheme -ModuleName Chroma { }
        Select-ChromaTheme
        Should -Invoke Show-ChromaTheme -ModuleName Chroma -Times 2
        Should -Invoke Set-ChromaTheme -ModuleName Chroma -Times 1 -ParameterFilter { $Slug -eq 'cyberpunk' }
    }

    It 'emits a plain JSON welcome for scripts and color samples without a fake Git prompt' {
        (chroma -Json | ConvertFrom-Json).ok | Should -BeTrue
        $preview = chroma preview ember -Json | ConvertFrom-Json
        $preview.samples.foreground | Should -Be '#FFE8C7'
        $preview.samples.PSObject.Properties.Name | Should -Not -Contain 'gitStatus'
    }
}
