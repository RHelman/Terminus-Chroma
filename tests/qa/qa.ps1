# Chroma QA messy-settings scenarios. Place in tests/qa/ next to std.json. Run: pwsh -NoProfile -File tests/qa/qa.ps1
$ErrorActionPreference = 'Continue'
$Lab = Join-Path ([IO.Path]::GetTempPath()) ("chroma-qa-" + [guid]::NewGuid())
New-Item -ItemType Directory $Lab | Out-Null
$env:CHROMA_HOME = "$Lab/home"; $env:CHROMA_STATE_PATH = "$Lab/state.json"
$env:CHROMA_SETTINGS_PATH = "$Lab/settings.json"; $env:CHROMA_PROFILE_DESKTOP = "$Lab/desktop.ps1"
$env:CHROMA_PROFILE_CORE = "$Lab/core.ps1"; $env:CHROMA_EDITION = 'Core'
Import-Module (Join-Path $PSScriptRoot '../../Chroma/Chroma.psd1') -Force
$U8 = New-Object Text.UTF8Encoding $false; $U8B = New-Object Text.UTF8Encoding $true
$Std = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'std.json'))
function Reset($settings = $Std, $settingsEnc = $U8, $core = "# user core`n", $coreEnc = $U8) {
  [IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $settings, $settingsEnc)
  [IO.File]::WriteAllText($env:CHROMA_PROFILE_CORE, $core, $coreEnc)
  [IO.File]::WriteAllText($env:CHROMA_PROFILE_DESKTOP, "# user desktop`n", $U8)
  Remove-Item $env:CHROMA_STATE_PATH, $env:CHROMA_HOME -Recurse -Force -ErrorAction SilentlyContinue
}
function Hs($p) { (Get-FileHash -LiteralPath $p).Hash }
$script:ChromaQaFailureCount = 0
function Rep($name, $ok, $detail='') {
  if (-not $ok) { $script:ChromaQaFailureCount++ }
  "{0} {1} {2}" -f ($(if($ok){'PASS'}else{'FAIL'})), $name, $detail
}
function Assert-QSuccess {
  param([Parameter(ValueFromPipeline)]$Result)
  process { if ($Result.code -ne 0) { throw ("Expected a successful Chroma command: " + $Result.doc) } }
}
function Q { param([Parameter(ValueFromRemainingArguments)]$a) $o = chroma @a -Json 2>$null; [pscustomobject]@{ code = $LASTEXITCODE; doc = ($o | Out-String) } }

# extra.ps1 dotsources this file for Reset, Q, and Rep. Running it directly
# is what executes the scenarios, so a second process does not repeat them.
if ($MyInvocation.InvocationName -ne '.') {
# S1 A -> B -> undo
Reset; $h0 = Hs $env:CHROMA_SETTINGS_PATH; $p0 = Hs $env:CHROMA_PROFILE_CORE
Q apply harbor-night | Assert-QSuccess; Q apply cyberpunk | Assert-QSuccess; $u = Q undo; Assert-QSuccess $u
$t = [IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
Rep 'S1 apply harbor-night, apply cyberpunk, undo restores original settings' ((Hs $env:CHROMA_SETTINGS_PATH) -eq $h0) ("undo code=$($u.code); leftovers: " + (([regex]::Matches($t,'"(colorScheme|backgroundImage|useAcrylic|font)"\s*:\s*[^,\n]+') | % Value) -join '; '))
Rep 'S1b profile restored' ((Hs $env:CHROMA_PROFILE_CORE) -eq $p0)
$u2 = Q undo; Rep 'S1c second undo after state cleared gives nonzero, no crash' ($u2.code -ne 0 -and $u2.code -le 3) "code=$($u2.code)"

# S2 BOM profile with non-ASCII
Reset -core ("# Profil de Jos" + [char]0x00E9 + " " + [char]0x2014 + " caf" + [char]0x00E9 + "`nSet-Alias ll Get-ChildItem`n") -coreEnc $U8B
$b0 = [IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
Q apply ember | Assert-QSuccess; $b1 = [IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
$bom1 = ($b1[0] -eq 0xEF -and $b1[1] -eq 0xBB)
Q undo | Assert-QSuccess; $b2 = [IO.File]::ReadAllBytes($env:CHROMA_PROFILE_CORE)
Rep 'S2 BOM kept on profile after apply' $bom1
Rep 'S2b profile byte-identical after undo' ([Convert]::ToBase64String($b0) -eq [Convert]::ToBase64String($b2)) ("len before=$($b0.Length) after=$($b2.Length)")

# S3 CRLF + tabs
$crlf = ($Std -replace "`r?`n","`r`n") -replace '    ',"`t"
Reset -settings $crlf; $h0 = Hs $env:CHROMA_SETTINGS_PATH
Q apply moss | Assert-QSuccess; $t = [IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH)
$lf = ([regex]::Matches($t,"(?<!`r)`n")).Count
Rep 'S3 CRLF preserved after apply' ($lf -eq 0) "bare LF count=$lf"
Rep 'S3b tabs preserved' (-not ($t -match "`n {4}`"")) 
Q undo | Assert-QSuccess; Rep 'S3c byte-identical after undo' ((Hs $env:CHROMA_SETTINGS_PATH) -eq $h0)

# S4 settings.json with UTF-8 BOM
Reset -settingsEnc $U8B; $h0 = Hs $env:CHROMA_SETTINGS_PATH
$a = Q apply tidepool; $bb = [IO.File]::ReadAllBytes($env:CHROMA_SETTINGS_PATH)
Rep 'S4 BOM settings.json applies and keeps BOM' ($a.code -eq 0 -and $bb[0] -eq 0xEF) "code=$($a.code)"
Q undo | Assert-QSuccess; Rep 'S4b byte-identical after undo' ((Hs $env:CHROMA_SETTINGS_PATH) -eq $h0)

# S5 legacy profiles array
$legacy = '{ "profiles": [ { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", "commandline": "powershell.exe" } ], "schemes": [] }'
Reset -settings $legacy; $env:CHROMA_EDITION = 'Desktop'; $a = Q apply linen; Rep 'S5 legacy profiles array: applies' ($a.code -eq 0) "code=$($a.code) $($a.doc.Substring(0,[Math]::Min(200,$a.doc.Length)) -replace '\s+',' ')"

# S6 no PowerShell profile
$nops = '{ "profiles": { "defaults": {}, "list": [ { "guid": "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}", "name": "Command Prompt", "commandline": "cmd.exe" } ] }, "schemes": [] }'
Reset -settings $nops; $h0 = Hs $env:CHROMA_SETTINGS_PATH; $a = Q apply glacier
Rep 'S6 no PowerShell profile exits nonzero, settings untouched' ($a.code -ne 0 -and (Hs $env:CHROMA_SETTINGS_PATH) -eq $h0) "code=$($a.code) $(($a.doc -replace '\s+',' ').Substring(0,[Math]::Min(220,($a.doc -replace '\s+',' ').Length)))"

# S7 missing / empty settings
Reset; Remove-Item $env:CHROMA_SETTINGS_PATH; $a = Q apply ember; Rep 'S7 missing settings.json exits 3' ($a.code -eq 3) "code=$($a.code)"
Reset -settings ''; $a = Q apply ember; Rep 'S7b empty settings.json exits 3, file untouched' ($a.code -eq 3 -and (Get-Item $env:CHROMA_SETTINGS_PATH).Length -eq 0) "code=$($a.code)"

# S8 WhatIf / unknown slug / same theme twice
Reset; $h0 = Hs $env:CHROMA_SETTINGS_PATH; $null = chroma apply ember -WhatIf -Json 2>$null; $a = [pscustomobject]@{ code = $LASTEXITCODE }
Rep 'S8 -WhatIf writes nothing' ($a.code -eq 0 -and (Hs $env:CHROMA_SETTINGS_PATH) -eq $h0 -and -not (Test-Path $env:CHROMA_STATE_PATH))
$a = Q apply nope; Rep 'S8b unknown slug exit 1' ($a.code -eq 1) "code=$($a.code)"
Q apply ember | Assert-QSuccess; Q apply ember | Assert-QSuccess; Q undo | Assert-QSuccess
Rep 'S8c apply same theme twice then undo restores original' ((Hs $env:CHROMA_SETTINGS_PATH) -eq $h0)

# S9 user edits colorScheme after apply, then undo keeps user edit
Reset; Q apply ember | Assert-QSuccess
$t = [IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH) -replace '"colorScheme":\s*"Chroma - Ember"','"colorScheme": "Campbell"'
[IO.File]::WriteAllText($env:CHROMA_SETTINGS_PATH, $t, $U8); Q undo | Assert-QSuccess
Rep 'S9 undo keeps user''s later colorScheme edit' ([IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH) -match '"colorScheme":\s*"Campbell"')

# S10 read-only settings.json. IsReadOnly works on Windows and on Linux; chmod 444 does not.
Reset; $h0 = Hs $env:CHROMA_SETTINGS_PATH
$settingsItem = Get-Item -LiteralPath $env:CHROMA_SETTINGS_PATH
$settingsItem.IsReadOnly = $true
try { $a = Q apply ember }
finally { $settingsItem.IsReadOnly = $false }
Rep 'S10 read-only settings: exit 3, no state left, profile untouched' ($a.code -eq 3 -and -not (Test-Path $env:CHROMA_STATE_PATH) -and [IO.File]::ReadAllText($env:CHROMA_PROFILE_CORE) -eq "# user core`n") "code=$($a.code) state=$(Test-Path $env:CHROMA_STATE_PATH)"

# S11 import from path with spaces + unicode
Reset; $d = Join-Path $Lab ("my th" + [char]0x00E9 + "mes"); New-Item -ItemType Directory $d | Out-Null
$j = Get-Content (Join-Path $PSScriptRoot '../../themes/ember/ember.tctheme.json') -Raw | ConvertFrom-Json
$j.metadata.slug = 'ember-copy'; $j.metadata.name = 'Ember Copy'
[IO.File]::WriteAllText("$d/ember copy.tctheme.json", ($j | ConvertTo-Json -Depth 10), $U8)
$a = Q import "$d/ember copy.tctheme.json"; Rep 'S11 import from path with spaces and accents' ($a.code -eq 0) "code=$($a.code)"
$a = Q import "$d/ember copy.tctheme.json"; Rep 'S11b re-import without -Force exits 1' ($a.code -eq 1) "code=$($a.code)"

# S12 tab completion. A single match is a scalar on Windows PowerShell 5.1, so wrap it.
$c = TabExpansion2 -inputScript 'chroma apply cy' -cursorColumn 15
$names = @($c.CompletionMatches | ForEach-Object { $_.CompletionText })
Rep 'S12 tab completes slugs' ($names -contains 'cyberpunk') ($names -join ',')
$c = TabExpansion2 -inputScript 'Set-ChromaTheme ne' -cursorColumn 18
$names = @($c.CompletionMatches | ForEach-Object { $_.CompletionText })
Rep 'S12b Set-ChromaTheme tab completes' ($names -contains 'neon-arcade') ($names -join ',')

# S13 json output clean. [char]27, not `e, so Windows PowerShell 5.1 can parse this file.
Reset; $o = chroma list -Json | Out-String; Rep 'S13 list -Json parses, no ESC' ((($o | ConvertFrom-Json).themes.Count -eq 10) -and ($o -notmatch [regex]::Escape([string][char]27))) 
$o = chroma apply nope -Json 2>&1 | Out-String; Rep 'S13b error -Json parses' ($null -ne ($o | ConvertFrom-Json -ErrorAction SilentlyContinue)) ($o -replace '\s+',' ')
if ($script:ChromaQaFailureCount -gt 0) { exit 1 }
}
