BeforeAll {
    $script:Repo = Split-Path $PSScriptRoot -Parent
    $script:Lab = Join-Path $TestDrive 'state-audit'
    $null = New-Item -ItemType Directory $script:Lab
    $script:SavedEnv = @{}
    foreach ($key in @('HOME','STATE_PATH','SETTINGS_PATH','PROFILE_CORE','PROFILE_DESKTOP','DOCUMENTS','EDITION')) {
        $script:SavedEnv[$key] = [Environment]::GetEnvironmentVariable('CHROMA_' + $key)
    }
    $env:CHROMA_HOME = Join-Path $script:Lab 'home'
    $env:CHROMA_STATE_PATH = Join-Path $script:Lab 'state.json'
    $env:CHROMA_SETTINGS_PATH = Join-Path $script:Lab 'settings.json'
    $env:CHROMA_PROFILE_CORE = Join-Path $script:Lab 'core.ps1'
    $env:CHROMA_PROFILE_DESKTOP = Join-Path $script:Lab 'desktop.ps1'
    $env:CHROMA_DOCUMENTS = Join-Path $script:Lab 'documents'
    Import-Module (Join-Path $script:Repo 'Chroma/Chroma.psd1') -Force
    Import-Module PSReadLine
}

AfterAll {
    foreach ($key in $script:SavedEnv.Keys) {
        [Environment]::SetEnvironmentVariable('CHROMA_' + $key, $script:SavedEnv[$key])
    }
    Remove-Variable ChromaAuditTestColors,ChromaAuditTestFail,ChromaAuditWrite,ChromaAuditSave,ChromaAuditFaultMode,ChromaAuditInjected,ChromaAuditSecond,ChromaAuditPartial,ChromaAuditReadbackMissing -Scope Global -ErrorAction SilentlyContinue
    Remove-Module Chroma -Force
}

Describe 'State and session recovery' {
    BeforeEach {
        $env:CHROMA_EDITION = 'Core'
        [IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, '{"profiles":{"list":[{"name":"PS7","commandline":"pwsh.exe"},{"name":"PS5","commandline":"powershell.exe"}]}}')
        [IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, "# core`n")
        [IO.File]::WriteAllText($env:CHROMA_PROFILE_DESKTOP, "# desktop`n")
        Remove-Item -LiteralPath $env:CHROMA_STATE_PATH -Force -ErrorAction SilentlyContinue
        InModuleScope Chroma {
            $global:ChromaAuditTestColors = @{ Command = 'original-core'; Error = 'original-error' }
            $global:ChromaAuditTestFail = $false
            $global:ChromaAuditWrite = ${function:Write-ChromaUtf8File}
            $global:ChromaAuditSave = ${function:Write-ChromaState}
        }
        Mock Get-ChromaPsReadLineModule -ModuleName Chroma { [pscustomobject]@{Version=[version]'2.2.0'} }
        Mock Get-ChromaPsReadLineSnapshot -ModuleName Chroma { return ,$global:ChromaAuditTestColors.Clone() }
        Mock Set-PSReadLineOption -ModuleName Chroma {
            param($Colors)
            if ($global:ChromaAuditTestFail) { throw 'Simulated setter failure' }
            foreach ($key in $Colors.Keys) { $global:ChromaAuditTestColors[$key] = $Colors[$key] }
        }
        Mock Get-ChromaPsStyleInstance -ModuleName Chroma { $null }
    }

    It 'restores each edition from its own baseline' {
        $env:CHROMA_EDITION = 'Desktop'
        InModuleScope Chroma { $global:ChromaAuditTestColors.Command = 'original-desktop' }
        $result = chroma apply ember -Json | ConvertFrom-Json
        $result.ok | Should -BeTrue -Because $result.error
        $env:CHROMA_EDITION = 'Core'
        InModuleScope Chroma { $global:ChromaAuditTestColors.Command = 'original-core' }
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        InModuleScope Chroma { $global:ChromaAuditTestColors.Command | Should -Be 'original-core' }
    }

    It 'retains a failed session restore and permits retry without file entries' {
        chroma apply ember -Json | Out-Null
        InModuleScope Chroma { $global:ChromaAuditTestFail = $true }
        $undo = chroma undo -Json | ConvertFrom-Json
        $undo.ok | Should -BeFalse
        $undo.code | Should -Be 3
        $state = Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $state.sessionRestorePending | Should -BeTrue
        @($state.files).Count | Should -Be 0
        $state.psReadLineByEdition.Core.Previous.Command | Should -Be 'original-core'
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeFalse
        $env:CHROMA_EDITION = 'Desktop'
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeFalse
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).sessionRestorePending | Should -BeTrue
        $env:CHROMA_EDITION = 'Core'
        InModuleScope Chroma { $global:ChromaAuditTestFail = $false }
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        InModuleScope Chroma { $global:ChromaAuditTestColors.Command | Should -Be 'original-core' }
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).sessionRestorePending | Should -BeFalse
    }

    It 'captures a second editions baseline before startup applies its first colors' {
        $env:CHROMA_EDITION = 'Desktop'
        $global:ChromaAuditTestColors.Command = 'original-desktop'
        (chroma apply ember -Scope BothEditions -Json | ConvertFrom-Json).ok | Should -BeTrue
        $env:CHROMA_EDITION = 'Core'
        $global:ChromaAuditTestColors.Command = 'original-core'
        Mock Test-ChromaInteractiveHost -ModuleName Chroma { $true }
        Import-ChromaSession
        $state = Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $state.psReadLineByEdition.Core.Previous.Command | Should -Be 'original-core'
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        $global:ChromaAuditTestColors.Command | Should -Be 'original-core'
    }

    It 'retains recovery state when PSStyle restoration fails' {
        chroma apply ember -Json | Out-Null
        Mock Restore-ChromaPsStyle -ModuleName Chroma {
            param($Apply)
            [pscustomobject]@{Supported=$true;Restored=@();PlanLines=@();Failed=@('Formatting.Error')}
        }
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeFalse
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).sessionRestorePending | Should -BeTrue
        InModuleScope Chroma { Test-ChromaStateHasApply (Read-ChromaState) | Should -BeTrue }
    }

    It 'does not overwrite a newer apply or resurrect an undone palette from a delayed startup save' {
        chroma apply ember -Json | Out-Null
        $stale = & (Get-Module Chroma) { Read-ChromaState }
        chroma apply moss -Json | Out-Null
        & (Get-Module Chroma) {
            param($old)
            Save-ChromaPsStyleOwnership $old ([pscustomobject]@{RecordedNew=$true;Previous=@{};Applied=@{}})
        } $stale
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).activeSlug | Should -Be 'moss'
        chroma undo -Json | Out-Null
        & (Get-Module Chroma) {
            param($old)
            Save-ChromaPsStyleOwnership $old ([pscustomobject]@{RecordedNew=$true;Previous=@{};Applied=@{}})
        } $stale
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).activeSlug | Should -BeNullOrEmpty
    }

    It 'still restores legacy state without edition-specific snapshots' {
        chroma apply ember -Json | Out-Null
        & (Get-Module Chroma) {
            $state = Read-ChromaState
            $state.Remove('psReadLineByEdition')
            Write-ChromaState $state
        }
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        InModuleScope Chroma { $global:ChromaAuditTestColors.Command | Should -Be 'original-core' }
    }

    It 'releases the transaction lock after a failed command' {
        (chroma apply unknown-palette -Json | ConvertFrom-Json).ok | Should -BeFalse
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeTrue
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
    }

    It 'rejects excessive nesting before recursive parsers can exhaust the stack' {
        InModuleScope Chroma {
            $deep = ('[' * 100) + '0' + (']' * 100)
            { Read-ChromaStrictJson $deep } | Should -Throw '*nesting*64*'
            { Read-ChromaJsonCDocument $deep } | Should -Throw '*nesting*64*'
            (Read-ChromaStrictJson '{"ok":true}')['ok'] | Should -BeTrue
            (Read-ChromaJsonCDocument '{"ok":true}').Root.Kind | Should -Be 'Object'
        }
    }

    It 'keeps recovery records when both apply and rollback fail (switch: <SwitchPalette>)' -TestCases @(@{SwitchPalette=$false}, @{SwitchPalette=$true}) {
        param($SwitchPalette)
        if ($SwitchPalette) { (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue }
        $global:ChromaAuditFaultMode = 'apply'
        Mock Write-ChromaUtf8File -ModuleName Chroma {
            param($Path, $Text, $Bom)
            if ($Path -eq $env:CHROMA_PROFILE_CORE -and $global:ChromaAuditFaultMode -eq 'apply') {
                $global:ChromaAuditFaultMode = 'rollback'
                throw 'Simulated profile write failure'
            }
            if ($Path -eq $env:CHROMA_SETTINGS_PATH -and $global:ChromaAuditFaultMode -eq 'rollback') { throw 'Simulated rollback failure' }
            & $global:ChromaAuditWrite -Path $Path -Text $Text -Bom $Bom
        }
        $result = chroma apply ember -Json | ConvertFrom-Json
        $result.ok | Should -BeFalse
        $result.error | Should -Match 'could not be rolled back'
        $result.error | Should -Not -Match 'No changes were written'
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).restoreInProgress | Should -BeTrue
        (Get-Content $env:CHROMA_SETTINGS_PATH -Raw) | Should -Match 'Chroma - Ember'
        $global:ChromaAuditFaultMode = 'none'
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        (Get-Content $env:CHROMA_SETTINGS_PATH -Raw) | Should -Not -Match 'Chroma - Ember'
        InModuleScope Chroma { $global:ChromaAuditTestColors.Command | Should -Be 'original-core' }
    }

    It 'does not overwrite a profile edited after the apply plan was built' {
        $global:ChromaAuditInjected = $false
        Mock Write-ChromaState -ModuleName Chroma {
            param($State)
            & $global:ChromaAuditSave $State
            if (-not $global:ChromaAuditInjected) {
                $global:ChromaAuditInjected = $true
                [IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, '# edited by another program')
            }
        }
        $result = chroma apply ember -Json | ConvertFrom-Json
        $result.ok | Should -BeFalse
        $result.error | Should -Match 'changed while Chroma'
        (Get-Content $env:CHROMA_PROFILE_CORE -Raw) | Should -Be '# edited by another program'
        (Get-Content $env:CHROMA_SETTINGS_PATH -Raw) | Should -Not -Match 'Chroma - Ember'
    }

    It 'serializes transactions across processes and releases nested ownership' {
        $ready = Join-Path $script:Lab 'lock-ready'
        $release = Join-Path $script:Lab 'lock-release'
        $runner = Join-Path $script:Lab 'lock-runner.ps1'
        $manifest = Join-Path $script:Repo 'Chroma/Chroma.psd1'
        $body = @'
param($Manifest, $Ready, $Release)
Import-Module $Manifest -Force
& (Get-Module Chroma) {
    param($Ready, $Release)
    $lock = Enter-ChromaStateLock
    try {
        [IO.File]::WriteAllText($Ready, 'ready')
        $end = [DateTime]::UtcNow.AddSeconds(15)
        while (-not [IO.File]::Exists($Release) -and [DateTime]::UtcNow -lt $end) { Start-Sleep -Milliseconds 25 }
    } finally { Exit-ChromaStateLock $lock }
} $Ready $Release
'@
        [IO.File]::WriteAllText($runner, $body)
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = (Get-Process -Id $PID).Path
        $start.Arguments = '-NoProfile -File "' + $runner + '" -Manifest "' + $manifest + '" -Ready "' + $ready + '" -Release "' + $release + '"'
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($start)
        try {
            $end = [DateTime]::UtcNow.AddSeconds(10)
            while (-not [IO.File]::Exists($ready) -and [DateTime]::UtcNow -lt $end) { Start-Sleep -Milliseconds 25 }
            Test-Path $ready | Should -BeTrue
            InModuleScope Chroma {
                { Enter-ChromaStateLock -TimeoutMilliseconds 100 } | Should -Throw '*Another Chroma operation*'
            }
            [IO.File]::WriteAllText($release, 'release')
            $process.WaitForExit(10000) | Should -BeTrue
            $process.ExitCode | Should -Be 0
            InModuleScope Chroma {
                $first = Enter-ChromaStateLock -TimeoutMilliseconds 100
                $second = $null
                try { $second = Enter-ChromaStateLock -TimeoutMilliseconds 100 }
                finally { Exit-ChromaStateLock $second; Exit-ChromaStateLock $first }
            }
        }
        finally {
            if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
            $process.Dispose()
        }
    }
    It 'restores both settings files after a partially successful rollback (switch: <SwitchPalette>)' -TestCases @(@{SwitchPalette=$false}, @{SwitchPalette=$true}) {
        param($SwitchPalette)
        $global:ChromaAuditSecond = Join-Path $script:Lab 'second.json'
        Copy-Item $env:CHROMA_SETTINGS_PATH $global:ChromaAuditSecond
        Mock Get-ChromaSettingsPaths -ModuleName Chroma { @($env:CHROMA_SETTINGS_PATH,$global:ChromaAuditSecond) }
        if ($SwitchPalette) { (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue }
        $global:ChromaAuditFaultMode = 'apply'
        Mock Write-ChromaUtf8File -ModuleName Chroma {
            param($Path,$Text,$Bom)
            if($Path -eq $env:CHROMA_PROFILE_CORE -and $global:ChromaAuditFaultMode -eq 'apply') {
                $global:ChromaAuditFaultMode='rollback'; throw 'profile failure'
            }
            if($Path -eq $global:ChromaAuditSecond -and $global:ChromaAuditFaultMode -eq 'rollback') { throw 'rollback failure' }
            & $global:ChromaAuditWrite -Path $Path -Text $Text -Bom $Bom
        }
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeFalse
        $global:ChromaAuditFaultMode='none'
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        foreach ($path in @($env:CHROMA_SETTINGS_PATH,$global:ChromaAuditSecond)) {
            $settings = Get-Content $path -Raw | ConvertFrom-Json
            $settings.profiles.list[0].colorScheme | Should -BeNullOrEmpty
            @($settings.schemes | Where-Object { $_.name -like 'Chroma -*' }).Count | Should -Be 0
        }
        (Get-Content $env:CHROMA_PROFILE_CORE -Raw) | Should -Be "# core`n"
        @((Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).files).Count | Should -Be 0
    }
    It 'allows undo when PSReadLine was removed after applying' {
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeTrue
        Mock Get-ChromaPsReadLineModule -ModuleName Chroma { $null }
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        (Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json).sessionRestorePending | Should -BeFalse
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
    }
    It 'allows uninstall when PSReadLine was removed after applying' {
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeTrue
        Mock Get-ChromaPsReadLineModule -ModuleName Chroma { $null }
        Mock Get-ChromaInstallTargets -ModuleName Chroma { @() }
        Mock Test-ChromaUninstallShouldProcess -ModuleName Chroma { 'yes' }
        (Uninstall-ChromaModule -Json -Confirm:$false | ConvertFrom-Json).ok | Should -BeTrue
        Test-Path $env:CHROMA_STATE_PATH | Should -BeFalse
    }
    It 'restores actual syntax colors after a failed switch (partial: <Partial>, startup: <Startup>)' -TestCases @(
        @{Partial=$false;Startup=$false}, @{Partial=$true;Startup=$false},
        @{Partial=$false;Startup=$true}, @{Partial=$true;Startup=$true}
    ) {
        param($Partial,$Startup)
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
        $global:ChromaAuditTestColors.Comment = 'user-comment'
        $global:ChromaAuditPartial = $Partial
        Mock Set-PSReadLineOption -ModuleName Chroma {
            param($Colors)
            if ($global:ChromaAuditTestFail) {
                if ($global:ChromaAuditPartial) { $global:ChromaAuditTestColors.Command = $Colors['Command'] }
                throw 'Simulated failed or partial palette switch'
            }
            foreach ($key in $Colors.Keys) { $global:ChromaAuditTestColors[$key] = $Colors[$key] }
        }
        $global:ChromaAuditTestFail = $true
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeTrue
        if ($Startup) {
            Mock Test-ChromaInteractiveHost -ModuleName Chroma { $true }
            Import-ChromaSession
        }
        $saved = Get-Content $env:CHROMA_STATE_PATH -Raw | ConvertFrom-Json
        $saved.psReadLineByEdition.Core.Applied.Command | Should -Be $global:ChromaAuditTestColors.Command
        $saved.psReadLineByEdition.Core.Applied.Error | Should -Be $global:ChromaAuditTestColors.Error
        $global:ChromaAuditTestFail = $false
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        $global:ChromaAuditTestColors.Command | Should -Be 'original-core'
        $global:ChromaAuditTestColors.Error | Should -Be 'original-error'
        $global:ChromaAuditTestColors.Comment | Should -Be 'user-comment'
    }
    It 'retains both ownership candidates when a failed setter also prevents readback' {
        (chroma apply moss -Json | ConvertFrom-Json).ok | Should -BeTrue
        $global:ChromaAuditReadbackMissing=$false
        Mock Get-ChromaPsReadLineSnapshot -ModuleName Chroma {
            if ($global:ChromaAuditReadbackMissing) { return $null }
            return ,$global:ChromaAuditTestColors.Clone()
        }
        Mock Set-PSReadLineOption -ModuleName Chroma {
            param($Colors)
            if ($global:ChromaAuditTestFail) {
                $global:ChromaAuditReadbackMissing=$true
                $global:ChromaAuditTestColors.Command=$Colors['Command']
                throw 'Partial setter and unavailable readback'
            }
            foreach ($key in $Colors.Keys) { $global:ChromaAuditTestColors[$key]=$Colors[$key] }
        }
        $global:ChromaAuditTestFail=$true
        (chroma apply ember -Json | ConvertFrom-Json).ok | Should -BeTrue
        $saved=Get-Content $env:CHROMA_STATE_PATH -Raw
        (chroma apply linen -Json | ConvertFrom-Json).ok | Should -BeFalse
        (Get-Content $env:CHROMA_STATE_PATH -Raw) | Should -Be $saved
        $global:ChromaAuditTestFail=$false
        $global:ChromaAuditReadbackMissing=$false
        (chroma undo -Json | ConvertFrom-Json).ok | Should -BeTrue
        $global:ChromaAuditTestColors.Command | Should -Be 'original-core'
        $global:ChromaAuditTestColors.Error | Should -Be 'original-error'
    }
}
