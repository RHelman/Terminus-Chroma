# Chroma QA extra cases (X1-X9). Run: pwsh -NoProfile -File tests/qa/extra.ps1
# X7 symlink creation needs Developer Mode or an elevated session on Windows.
# [char]27, not `e, so Windows PowerShell 5.1 can parse this file.
. (Join-Path $PSScriptRoot 'qa.ps1') *> $null
$escPattern = [regex]::Escape([string][char]27)
$shell = (Get-Process -Id $PID).Path
$pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
if ($pwshCmd) { $shell = $pwshCmd.Source }

# redirected output
Reset; $f = Join-Path $Lab 'out.txt'; chroma list > $f; $t = [IO.File]::ReadAllText($f)
Rep 'X1 list redirected has no ESC' ($t -notmatch $escPattern) "len=$($t.Length)"
$t2 = (chroma preview ember | Out-String); Rep 'X2 preview piped has no ESC' ($t2 -notmatch $escPattern)
$manifest = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot (Join-Path '..' (Join-Path '..' (Join-Path 'Chroma' 'Chroma.psd1')))))
$manifestArg = $manifest.Replace("'", "''")
$env:NO_COLOR = '1'
try {
    $t3 = (& $shell -NoProfile -Command "Import-Module -Name '$manifestArg'; chroma list" | Out-String)
}
finally {
    Remove-Item Env:NO_COLOR -ErrorAction SilentlyContinue
}
Rep 'X3 NO_COLOR has no ESC' ($t3 -notmatch $escPattern)
$sl = (Get-ChromaTheme | Select-Object -First 1 | Out-String); Rep 'X4 Get-ChromaTheme objects have no ESC' ($sl -notmatch $escPattern)
# A B C undo
Reset; $h0 = Hs $env:CHROMA_SETTINGS_PATH
'harbor-night', 'cyberpunk', 'linen', 'glacier' | ForEach-Object { Q apply $_ | Assert-QSuccess }; $u = Q undo; Assert-QSuccess $u
Rep 'X5 four applies then undo restores original' ((Hs $env:CHROMA_SETTINGS_PATH) -eq $h0) "code=$($u.code)"
# orphan schemes
Reset; 'ember', 'moss', 'tidepool' | ForEach-Object { Q apply $_ | Assert-QSuccess }
$n = ([regex]::Matches([IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH), '"name":\s*"Chroma - (?!Not Chroma)')).Count
Rep 'X6 only active Chroma scheme left after switching' ($n -eq 1) "chroma schemes=$n"
Rep 'X6b user scheme "Chroma - Not Chroma" untouched' ([IO.File]::ReadAllText($env:CHROMA_SETTINGS_PATH) -match 'Chroma - Not Chroma')
# symlinked settings.json
Reset
$probeTarget = Join-Path $Lab 'symlink-probe-target'
$probeLink = Join-Path $Lab 'symlink-probe'
[IO.File]::WriteAllText($probeTarget, 'x')
$canLink = $false
try {
    New-Item -ItemType SymbolicLink -Path $probeLink -Target $probeTarget -ErrorAction Stop | Out-Null
    $probeItem = Get-Item -LiteralPath $probeLink -Force -ErrorAction Stop
    $isReparse = [bool]($probeItem.Attributes -band [IO.FileAttributes]::ReparsePoint)
    $hasLinkType = -not [string]::IsNullOrWhiteSpace([string]$probeItem.LinkType)
    $canLink = $isReparse -or $hasLinkType
}
catch { $canLink = $false }
Remove-Item $probeLink, $probeTarget -Force -ErrorAction SilentlyContinue
if (-not $canLink) {
    'SKIP X7: symbolic links are not permitted in this process. On Windows, enable Developer Mode or run elevated. The symlink case was not run.'
}
else {
    $real = Join-Path $Lab 'dotfiles-settings.json'
    try {
        Move-Item $env:CHROMA_SETTINGS_PATH $real -ErrorAction Stop
        New-Item -ItemType SymbolicLink -Path $env:CHROMA_SETTINGS_PATH -Target $real -ErrorAction Stop | Out-Null
        Q apply ember | Assert-QSuccess
        $linked = Get-Item -LiteralPath $env:CHROMA_SETTINGS_PATH -Force
        $isReparse = [bool]($linked.Attributes -band [IO.FileAttributes]::ReparsePoint)
        $isLink = $isReparse -or (-not [string]::IsNullOrWhiteSpace([string]$linked.LinkType))
        Rep 'X7 symlinked settings.json stays a symlink' $isLink "real has scheme=$([IO.File]::ReadAllText($real) -match 'Chroma - Ember')"
    }
    catch {
        if ((Test-Path -LiteralPath $real) -and -not (Test-Path -LiteralPath $env:CHROMA_SETTINGS_PATH)) {
            Move-Item -LiteralPath $real -Destination $env:CHROMA_SETTINGS_PATH -ErrorAction SilentlyContinue
        }
        "SKIP X7: symbolic links are not permitted in this process. $($_.Exception.Message) On Windows, enable Developer Mode or run elevated. The symlink case was not run."
    }
}
# profile line after uninstall
Reset; Q apply ember | Assert-QSuccess; $line = (Get-Content $env:CHROMA_PROFILE_CORE | Where-Object { $_ -match 'chroma:active' })
Rep 'X8 profile line' $true $line
# Replace either supported import form, even when Chroma is already installed.
$missingManifest = (Join-Path $Lab 'gone/Chroma.psd1').Replace("'", "''")
$missing = [regex]::Replace($line, "Import-Module (?:-Name '[^']*(?:''[^']*)*'|Chroma)(?= -PassThru)", [System.Text.RegularExpressions.MatchEvaluator]{ param($match) "Import-Module -Name '$missingManifest'" })
# Simulate an uninstalled module: the control must not auto-load a real copy.
$noAutoLoad = '$PSModuleAutoLoadingPreference = ''None''; '
$out = & $shell -NoProfile -Command ($noAutoLoad + $missing) 2>&1 | Out-String
Rep 'X8b profile line silent when module missing' ($missing -ne $line -and [string]::IsNullOrWhiteSpace($out)) ($out -replace '\s+', ' ')
$old = $missing -replace '^if \((Import-Module .+?) -PassThru (-ErrorAction SilentlyContinue)\) \{ Import-ChromaSession \}', '$1 $2; Import-ChromaSession'
$outOld = & $shell -NoProfile -Command ($noAutoLoad + $old) 2>&1 | Out-String
Rep 'X8c control: old unguarded line errors, so X8b can fail' (-not [string]::IsNullOrWhiteSpace($outOld))
# preview lines at 80 columns, independent of the host window width
$emberPreview = & (Get-Module Chroma) {
    $record = Resolve-ChromaThemeRecord -Slug 'ember'
    Get-ChromaPreviewLines -Record $record -Plain -Width 80
}
$max = 0
foreach ($previewLine in @($emberPreview)) {
    foreach ($part in @([string]$previewLine -split "`n")) {
        $len = $part.TrimEnd().Length
        if ($len -gt $max) { $max = $len }
    }
}
Rep 'X9 preview fits 80 columns' ($max -le 80) "max=$max"

if ($script:ChromaQaFailureCount -gt 0) { exit 1 }
