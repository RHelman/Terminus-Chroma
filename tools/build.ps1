# Stages a Gallery folder at out/Chroma. The repo layout is left where it is.
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$out = Join-Path $repo (Join-Path 'out' 'Chroma')
if (Test-Path -LiteralPath $out) {
    Remove-Item -LiteralPath $out -Recurse -Force
}
$outParent = Split-Path -Parent $out
if (-not (Test-Path -LiteralPath $outParent)) {
    New-Item -ItemType Directory -Path $outParent -Force | Out-Null
}
New-Item -ItemType Directory -Path $out -Force | Out-Null

$problems = New-Object System.Collections.Generic.List[string]

function Test-ChromaStageLink {
    param($Item)
    if ($null -eq $Item) { return $false }
    # A hard link is a regular file. Only a symlink, junction, or reparse point is refused.
    $link = $Item.PSObject.Properties['LinkType']
    if ($link -and $link.Value) {
        $kind = [string]$link.Value
        if ($kind -eq 'HardLink') { return $false }
        return $true
    }
    try {
        $attrs = [System.IO.FileAttributes]$Item.Attributes
        if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $true }
    }
    catch { }
    return $false
}

function Publish-ChromaStageFailure {
    param([string]$OutPath)
    foreach ($problem in $script:problems) {
        if ($problem) { Write-Error -Message $problem -ErrorAction Continue }
    }
    if ($OutPath -and (Test-Path -LiteralPath $OutPath)) {
        Remove-Item -LiteralPath $OutPath -Recurse -Force -ErrorAction Continue
    }
    exit 1
}

function Add-ChromaStageProblem {
    param([string]$Message)
    $script:problems.Add($Message)
}

function Get-ChromaStageRelative {
    param([string]$Root, [string]$Full)
    $relative = $Full.Substring($Root.Length).TrimStart('\', '/')
    return ($relative -replace '\\', '/')
}

function Get-ChromaStageEntries {
    param([string]$Root)
    $entries = New-Object System.Collections.Generic.List[object]
    $pending = New-Object System.Collections.Generic.Queue[string]
    $pending.Enqueue($Root)
    while ($pending.Count -gt 0) {
        $current = $pending.Dequeue()
        $item = Get-Item -LiteralPath $current -Force
        $isRoot = ($current -eq $Root)
        if (Test-ChromaStageLink $item) {
            Add-ChromaStageProblem ("Refusing to stage a link or reparse point: " + $current)
            continue
        }
        if (-not $isRoot) {
            $entries.Add($item)
        }
        if ($item.PSIsContainer) {
            foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
                $pending.Enqueue($child.FullName)
            }
        }
    }
    return @($entries.ToArray())
}

function Add-ChromaDeclaredAsset {
    param($Node, $Into)
    if ($null -eq $Node) { return }
    if ($Node -is [string]) {
        $text = [string]$Node
        if ($text -match '^assets/[A-Za-z0-9][A-Za-z0-9_.-]*$') {
            if (-not $Into.Contains($text)) { $Into.Add($text) }
        }
        return
    }
    if ($Node -is [System.Array] -or $Node -is [System.Collections.IList]) {
        foreach ($entry in @($Node)) { Add-ChromaDeclaredAsset -Node $entry -Into $Into }
        return
    }
    foreach ($prop in @($Node.PSObject.Properties)) {
        Add-ChromaDeclaredAsset -Node $prop.Value -Into $Into
    }
}

function Test-ChromaStageDirectory {
    param([string]$Relative, [string[]]$Files)
    foreach ($file in @($Files)) {
        if ($file.StartsWith($Relative + '/')) { return $true }
    }
    return $false
}

$moduleFiles = @(
    'Chroma.psd1',
    'Chroma.psm1',
    'Chroma.Format.ps1xml',
    'Private/Common.ps1',
    'Private/Display.ps1',
    'Private/Install.ps1',
    'Private/JsonC.ps1',
    'Private/Library.ps1',
    'Private/PsStyle.ps1',
    'Private/Session.ps1',
    'Private/StrictJson.ps1',
    'Private/State.ps1',
    'Private/Terminal.ps1',
    'Private/Validate.ps1',
    'Private/Usability.ps1',
    'Private/WindowTheme.ps1',
    'Public/Commands.ps1'
)

$copies = New-Object System.Collections.Generic.List[object]
$chromaRoot = Join-Path $repo 'Chroma'
$allowedModule = @{}
foreach ($relative in @($moduleFiles)) { $allowedModule[$relative] = $true }
foreach ($entry in @(Get-ChromaStageEntries -Root $chromaRoot)) {
    $relative = Get-ChromaStageRelative -Root $chromaRoot -Full $entry.FullName
    if ($entry.PSIsContainer) {
        if (-not (Test-ChromaStageDirectory -Relative $relative -Files $moduleFiles)) {
            Add-ChromaStageProblem ("Unexpected module folder: " + $relative)
        }
        continue
    }
    if (-not $allowedModule.ContainsKey($relative)) {
        Add-ChromaStageProblem ("Unexpected module file: " + $relative)
        continue
    }
    $copies.Add([pscustomobject]@{ Source = $entry.FullName; Relative = $relative })
}
foreach ($relative in @($moduleFiles)) {
    $source = Join-Path $chromaRoot ($relative -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        Add-ChromaStageProblem ("Missing module file: " + $relative)
    }
}

$license = Join-Path $repo 'LICENSE'
$licenseItem = Get-Item -LiteralPath $license -Force -ErrorAction SilentlyContinue
if (-not $licenseItem -or $licenseItem.PSIsContainer) {
    Add-ChromaStageProblem 'Missing LICENSE.'
}
elseif (Test-ChromaStageLink $licenseItem) {
    Add-ChromaStageProblem 'Refusing to stage a link or reparse point: LICENSE'
}
else {
    $copies.Add([pscustomobject]@{ Source = $licenseItem.FullName; Relative = 'LICENSE' })
}

function Add-ChromaThemeCopies {
    param(
        [string]$SourceRoot,
        [string]$DestPrefix,
        [string]$Layout
    )
    $allowed = New-Object System.Collections.Generic.List[string]
    if ($Layout -eq 'folder') {
        foreach ($dir in @(Get-ChildItem -LiteralPath $SourceRoot -Force)) {
            if (Test-ChromaStageLink $dir) {
                Add-ChromaStageProblem ("Refusing to stage a link or reparse point: " + $dir.FullName)
                continue
            }
            if (-not $dir.PSIsContainer) {
                if ($dir.Name -eq 'README.md') { continue }
                Add-ChromaStageProblem ("Unexpected file in " + $DestPrefix + ": " + $dir.Name)
                continue
            }
            $jsonName = $dir.Name + '.tctheme.json'
            $jsonPath = Join-Path $dir.FullName $jsonName
            if (-not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) {
                Add-ChromaStageProblem ("Missing theme file: " + $jsonPath)
                continue
            }
            $relative = $DestPrefix + '/' + $dir.Name + '/' + $jsonName
            $allowed.Add($relative)
            $doc = Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json
            $assets = New-Object System.Collections.Generic.List[string]
            Add-ChromaDeclaredAsset -Node $doc -Into $assets
            foreach ($asset in @($assets)) {
                $assetPath = Join-Path $dir.FullName ($asset -replace '/', [System.IO.Path]::DirectorySeparatorChar)
                $assetRelative = $DestPrefix + '/' + $dir.Name + '/' + $asset
                if (-not (Test-Path -LiteralPath $assetPath -PathType Leaf)) {
                    Add-ChromaStageProblem ("Missing declared asset: " + $assetPath)
                    continue
                }
                $allowed.Add($assetRelative)
            }
        }
    }
    else {
        foreach ($file in @(Get-ChildItem -LiteralPath $SourceRoot -File -Force -Filter '*.tctheme.json')) {
            if (Test-ChromaStageLink $file) {
                Add-ChromaStageProblem ("Refusing to stage a link or reparse point: " + $file.FullName)
                continue
            }
            $relative = $DestPrefix + '/' + $file.Name
            $allowed.Add($relative)
            $doc = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
            $assets = New-Object System.Collections.Generic.List[string]
            Add-ChromaDeclaredAsset -Node $doc -Into $assets
            foreach ($asset in @($assets)) {
                $assetPath = Join-Path $SourceRoot ($asset -replace '/', [System.IO.Path]::DirectorySeparatorChar)
                $assetRelative = $DestPrefix + '/' + $asset
                if (-not (Test-Path -LiteralPath $assetPath -PathType Leaf)) {
                    Add-ChromaStageProblem ("Missing declared asset: " + $assetPath)
                    continue
                }
                $allowed.Add($assetRelative)
            }
        }
    }
    $allowedFiles = @($allowed.ToArray())
    foreach ($entry in @(Get-ChromaStageEntries -Root $SourceRoot)) {
        $relative = $DestPrefix + '/' + (Get-ChromaStageRelative -Root $SourceRoot -Full $entry.FullName)
        if ($entry.PSIsContainer) {
            if (-not (Test-ChromaStageDirectory -Relative $relative -Files $allowedFiles)) {
                Add-ChromaStageProblem ("Unexpected folder: " + $relative)
            }
            continue
        }
        if ($relative -eq ($DestPrefix + '/README.md')) { continue }
        $known = $false
        foreach ($file in @($allowedFiles)) {
            if ($file -ceq $relative) { $known = $true }
        }
        if (-not $known) {
            Add-ChromaStageProblem ("Unexpected file: " + $relative)
            continue
        }
        $copies.Add([pscustomobject]@{ Source = $entry.FullName; Relative = $relative })
    }
}

try {
Add-ChromaThemeCopies -SourceRoot (Join-Path $repo 'themes') -DestPrefix 'themes' -Layout 'folder'
Add-ChromaThemeCopies -SourceRoot (Join-Path $repo 'examples') -DestPrefix 'examples' -Layout 'flat'

if ($problems.Count -gt 0) {
    Publish-ChromaStageFailure -OutPath $out
}

$seen = @{}
foreach ($copy in $copies) {
    if ($seen.ContainsKey($copy.Relative)) {
        Add-ChromaStageProblem ("Duplicate staged file: " + $copy.Relative)
        continue
    }
    $seen[$copy.Relative] = $true
    $destination = Join-Path $out ($copy.Relative -replace '/', [System.IO.Path]::DirectorySeparatorChar)
    $parent = Split-Path -Parent $destination
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Copy-Item -LiteralPath $copy.Source -Destination $destination -Force
}

$themeFiles = @($seen.Keys | Where-Object { $_ -like 'themes/*/*.tctheme.json' })
$exampleFiles = @($seen.Keys | Where-Object { $_ -like 'examples/*.tctheme.json' })
if ($themeFiles.Count -ne 9) {
    Add-ChromaStageProblem ('Expected 9 bundled themes, found ' + $themeFiles.Count + '.')
}
if ($exampleFiles.Count -ne 2) {
    Add-ChromaStageProblem ('Expected 2 examples, found ' + $exampleFiles.Count + '.')
}

foreach ($entry in @(Get-ChromaStageEntries -Root $out)) {
    if ($entry.PSIsContainer) { continue }
    $relative = Get-ChromaStageRelative -Root $out -Full $entry.FullName
    if (-not $seen.ContainsKey($relative)) {
        Add-ChromaStageProblem ("Staged folder contains a stray file: " + $relative)
    }
}
if (-not $seen.ContainsKey('LICENSE')) {
    Add-ChromaStageProblem 'Staged folder is missing LICENSE.'
}

if ($problems.Count -gt 0) {
    Publish-ChromaStageFailure -OutPath $out
}
Write-Output ("Staged " + $out)
exit 0
}
catch {
    $script:problems.Add([string]$_.Exception.Message)
    Publish-ChromaStageFailure -OutPath $out
}
