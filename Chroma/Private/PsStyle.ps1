# PSStyle exists on PowerShell 7.2 and newer. Windows PowerShell 5.1 and older
# pwsh builds do not define it. Callers check the version before resolving the
# variable, so strict mode never evaluates a missing automatic variable.

function Get-ChromaAnsiSequence {
    param([Parameter(Mandatory = $true)][string]$Sgr)
    return ([string][char]27) + '[' + $Sgr + 'm'
}

function Test-ChromaPsStyleVersion {
    param([version]$Version)
    if (-not $Version) { $Version = $PSVersionTable.PSVersion }
    return ($Version -ge [version]'7.2')
}

function Get-ChromaPsStyleInstance {
    # Only call this after Test-ChromaPsStyleVersion succeeds.
    $variable = Get-Variable -Name 'PSStyle' -ErrorAction SilentlyContinue
    if (-not $variable) { return $null }
    return $variable.Value
}

function Get-ChromaPsStyleErrorSgr {
    param($Document)
    $fallback = '91'
    $prompt = Get-ChromaDictValue $Document 'prompt'
    $ps = Get-ChromaDictValue $prompt 'psReadLine'
    $colors = Get-ChromaDictValue $ps 'colors'
    $hex = Get-ChromaDictValue $colors 'Error'
    if (-not $hex) { return $fallback }
    $text = [string]$hex
    # #RGB and #RRGGBB only. The digits become integers; the theme string is not concatenated into the sequence.
    if ($text -notmatch '^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$') { return $fallback }
    $palette = Get-ChromaDictValue $Document 'colors'
    return (Get-ChromaPaletteSgr -Palette $palette -Hex $text)
}

function Get-ChromaPsStyleEntries {
    param($Document)
    $errorSgr = Get-ChromaPsStyleErrorSgr $Document
    # FileInfo.Extension is intentionally absent. v1 leaves extension colors alone.
    # Defaults are the sequences PowerShell 7.2+ stores on these properties.
    # Indexed slots come from Get-ChromaAnsiSlotCode, shared with session colors.
    $blue = Get-ChromaAnsiSlotCode -Slot 'blue'
    $green = Get-ChromaAnsiSlotCode -Slot 'green'
    $yellow = Get-ChromaAnsiSlotCode -Slot 'yellow'
    $cyan = Get-ChromaAnsiSlotCode -Slot 'cyan'
    $brightBlack = Get-ChromaAnsiSlotCode -Slot 'brightBlack'
    $rows = @(
        @{ Id = 'FileInfo.Directory'; Group = 'FileInfo'; Name = 'Directory'; Default = '44;1'; Sgr = ('1;' + $blue) },
        @{ Id = 'FileInfo.SymbolicLink'; Group = 'FileInfo'; Name = 'SymbolicLink'; Default = '36;1'; Sgr = $cyan },
        @{ Id = 'FileInfo.Executable'; Group = 'FileInfo'; Name = 'Executable'; Default = '32;1'; Sgr = $green },
        @{ Id = 'Formatting.TableHeader'; Group = 'Formatting'; Name = 'TableHeader'; Default = '32;1'; Sgr = '1;39' },
        @{ Id = 'Formatting.FormatAccent'; Group = 'Formatting'; Name = 'FormatAccent'; Default = '32;1'; Sgr = ('1;' + $blue) },
        @{ Id = 'Formatting.Warning'; Group = 'Formatting'; Name = 'Warning'; Default = '33;1'; Sgr = $yellow },
        @{ Id = 'Formatting.Error'; Group = 'Formatting'; Name = 'Error'; Default = '31;1'; Sgr = $errorSgr },
        @{ Id = 'Formatting.ErrorAccent'; Group = 'Formatting'; Name = 'ErrorAccent'; Default = '36;1'; Sgr = $errorSgr },
        @{ Id = 'Formatting.Verbose'; Group = 'Formatting'; Name = 'Verbose'; Default = '33;1'; Sgr = $cyan },
        @{ Id = 'Formatting.Debug'; Group = 'Formatting'; Name = 'Debug'; Default = '33;1'; Sgr = $brightBlack }
    )
    foreach ($row in $rows) {
        $sgr = [string]$row.Sgr
        [pscustomobject]@{
            Id      = [string]$row.Id
            Group   = [string]$row.Group
            Name    = [string]$row.Name
            Default = (Get-ChromaAnsiSequence ([string]$row.Default))
            Target  = (Get-ChromaAnsiSequence $sgr)
            Sgr     = $sgr
        }
    }
}

function Copy-ChromaStringMap {
    param($Source)
    $copy = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($key in @(Get-ChromaDictKeys $Source)) {
        $value = Get-ChromaDictValue $Source ([string]$key)
        if ($null -ne $value) {
            $copy.Add([string]$key, [string]$value)
        }
    }
    return $copy
}

function Get-ChromaPsStyleProperty {
    param($Style, [string]$Group, [string]$Name)
    if ($null -eq $Style) { return $null }
    $groupProp = $Style.PSObject.Properties[$Group]
    if (-not $groupProp -or $null -eq $groupProp.Value) { return $null }
    $prop = $groupProp.Value.PSObject.Properties[$Name]
    if (-not $prop -or $null -eq $prop.Value) { return $null }
    return [string]$prop.Value
}

function Set-ChromaPsStyleProperty {
    param($Style, [string]$Group, [string]$Name, [string]$Value)
    if ($null -eq $Style) { return $false }
    $groupProp = $Style.PSObject.Properties[$Group]
    if (-not $groupProp -or $null -eq $groupProp.Value) { return $false }
    $prop = $groupProp.Value.PSObject.Properties[$Name]
    if (-not $prop -or -not $prop.IsSettable) { return $false }
    $prop.Value = $Value
    return $true
}

function Test-ChromaPsStyleEligible {
    param(
        [string]$Current,
        [string]$Default,
        [bool]$Owned,
        [string]$Original,
        [string]$Last
    )
    if (-not $Owned) {
        return ($Current -ceq $Default)
    }
    if ($Current -ceq $Default) { return $true }
    if ($Current -ceq $Original) { return $true }
    if ($Last -and $Current -ceq $Last) { return $true }
    return $false
}

function Invoke-ChromaPsStyleApply {
    param(
        $Document,
        $State,
        [version]$Version,
        [switch]$Apply
    )
    $previousIn = $null
    $appliedIn = $null
    if ($State) {
        $previousIn = Get-ChromaDictValue $State 'psStylePrevious'
        $appliedIn = Get-ChromaDictValue $State 'psStyleApplied'
    }
    $previous = Copy-ChromaStringMap $previousIn
    $applied = Copy-ChromaStringMap $appliedIn
    $set = New-Object System.Collections.Generic.List[object]
    $unchanged = New-Object System.Collections.Generic.List[string]
    $lines = New-Object System.Collections.Generic.List[string]
    $recordedNew = $false
    $supported = Test-ChromaPsStyleVersion -Version $Version
    $style = $null
    if ($supported) {
        $style = Get-ChromaPsStyleInstance
        if ($null -eq $style) { $supported = $false }
    }
    if (-not $supported) {
        $lines.Add('PSStyle formatting colors skipped')
        $prevOut = $null
        if ($previous.Count -gt 0) { $prevOut = $previous }
        $appliedOut = $null
        if ($applied.Count -gt 0) { $appliedOut = $applied }
        return [pscustomobject]@{
            Supported   = $false
            Set         = @()
            Unchanged   = @()
            Previous    = $prevOut
            Applied     = $appliedOut
            PlanLines   = @($lines.ToArray())
            RecordedNew = $false
        }
    }
    foreach ($entry in @(Get-ChromaPsStyleEntries $Document)) {
        $current = Get-ChromaPsStyleProperty -Style $style -Group $entry.Group -Name $entry.Name
        if ($null -eq $current) {
            $unchanged.Add($entry.Id)
            $lines.Add('PSStyle ' + $entry.Id + ' unchanged')
            continue
        }
        $owned = $previous.Contains($entry.Id)
        $original = ''
        if ($owned) { $original = [string]$previous[$entry.Id] }
        $last = ''
        if ($applied.Contains($entry.Id)) { $last = [string]$applied[$entry.Id] }
        $eligible = Test-ChromaPsStyleEligible -Current $current -Default $entry.Default -Owned $owned -Original $original -Last $last
        if (-not $eligible) {
            $unchanged.Add($entry.Id)
            $lines.Add('PSStyle ' + $entry.Id + ' unchanged')
            continue
        }
        if (-not $owned) {
            $previous.Add($entry.Id, $current)
            $recordedNew = $true
        }
        if ($applied.Contains($entry.Id)) {
            $applied[$entry.Id] = [string]$entry.Target
        }
        else {
            $applied.Add($entry.Id, [string]$entry.Target)
        }
        if ($Apply) {
            $wrote = $false
            try {
                $wrote = Set-ChromaPsStyleProperty -Style $style -Group $entry.Group -Name $entry.Name -Value $entry.Target
            }
            catch { $wrote = $false }
            if (-not $wrote) {
                $unchanged.Add($entry.Id)
                $lines.Add('PSStyle ' + $entry.Id + ' unchanged')
                continue
            }
        }
        $set.Add([pscustomobject]@{ Name = $entry.Id; Sgr = $entry.Sgr })
        $lines.Add('PSStyle ' + $entry.Id + ' -> ' + $entry.Sgr)
    }
    $prevOut = $null
    if ($previous.Count -gt 0) { $prevOut = $previous }
    $appliedOut = $null
    if ($applied.Count -gt 0) { $appliedOut = $applied }
    return [pscustomobject]@{
        Supported   = $true
        Set         = @($set.ToArray())
        Unchanged   = @($unchanged.ToArray())
        Previous    = $prevOut
        Applied     = $appliedOut
        PlanLines   = @($lines.ToArray())
        RecordedNew = [bool]$recordedNew
    }
}

function Save-ChromaPsStyleOwnership {
    param($State, $Plan)
    if (-not $Plan -or -not $Plan.RecordedNew) { return }
    if ($null -eq $State) { return }
    if (-not ($State -is [System.Collections.IDictionary])) { return }
    $stateLock = $null
    try {
        $stateLock = Enter-ChromaStateLock
        $latest = Read-ChromaState
        if (-not $latest) { return }
        # A delayed startup must not replace a newer apply/undo transaction.
        if ((Get-ChromaDictValue $latest 'revision') -cne (Get-ChromaDictValue $State 'revision')) { return }
        if ((Get-ChromaDictValue $latest 'activeSlug') -cne (Get-ChromaDictValue $State 'activeSlug')) { return }
        if (-not (Get-ChromaDictValue $State 'revision') -and
            (ConvertTo-ChromaJsonText $latest) -cne (ConvertTo-ChromaJsonText $State)) { return }
        $latest['psStylePrevious'] = $Plan.Previous
        $latest['psStyleApplied'] = $Plan.Applied
        Write-ChromaState $latest
    }
    finally { Exit-ChromaStateLock $stateLock }
}

function Restore-ChromaPsStyle {
    param(
        $State,
        [version]$Version,
        [switch]$Apply
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $restored = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    $supported = Test-ChromaPsStyleVersion -Version $Version
    $style = $null
    if ($supported) {
        $style = Get-ChromaPsStyleInstance
        if ($null -eq $style) { $supported = $false }
    }
    $previous = $null
    $applied = $null
    if ($State) {
        $previous = Get-ChromaDictValue $State 'psStylePrevious'
        $applied = Get-ChromaDictValue $State 'psStyleApplied'
    }
    $keys = New-Object System.Collections.Generic.List[string]
    foreach ($key in @(Get-ChromaDictKeys $previous)) {
        if ($key) { $keys.Add([string]$key) }
    }
    if (-not $supported -or $keys.Count -eq 0) {
        if (-not $supported) { $lines.Add('PSStyle formatting colors skipped') }
        else { $lines.Add('PSStyle formatting colors unchanged') }
        return [pscustomobject]@{
            Supported = [bool]$supported
            Restored  = @()
            Failed    = @()
            PlanLines = @($lines.ToArray())
        }
    }
    $targets = New-Object System.Collections.Specialized.OrderedDictionary
    $slug = Get-ChromaDictValue $State 'activeSlug'
    if ($slug) {
        $record = Resolve-ChromaThemeRecord -Slug ([string]$slug)
        if ($record) {
            foreach ($entry in @(Get-ChromaPsStyleEntries $record.Document)) {
                $targets.Add($entry.Id, [string]$entry.Target)
            }
        }
    }
    foreach ($key in $keys) {
        if (-not $key) { continue }
        $id = [string]$key
        $dot = $id.IndexOf('.')
        if ($dot -lt 1) { continue }
        $group = $id.Substring(0, $dot)
        $name = $id.Substring($dot + 1)
        $original = [string](Get-ChromaDictValue $previous $id)
        $current = Get-ChromaPsStyleProperty -Style $style -Group $group -Name $name
        if ($null -eq $current) { continue }
        $last = [string](Get-ChromaDictValue $applied $id)
        $target = [string](Get-ChromaDictValue $targets $id)
        $isOurs = $false
        if ($current -ceq $original) { $isOurs = $true }
        elseif ($last -and $current -ceq $last) { $isOurs = $true }
        elseif ($target -and $current -ceq $target) { $isOurs = $true }
        if (-not $isOurs) { continue }
        if ($Apply -and $current -cne $original) {
            $wrote = $false
            try {
                $wrote = Set-ChromaPsStyleProperty -Style $style -Group $group -Name $name -Value $original
            }
            catch { $wrote = $false }
            if (-not $wrote) { $failed.Add($id); continue }
        }
        $restored.Add($id)
        $lines.Add('Restore PSStyle ' + $id)
    }
    if ($restored.Count -eq 0) {
        $lines.Add('PSStyle formatting colors unchanged')
    }
    return [pscustomobject]@{
        Supported = $true
        Restored  = @($restored.ToArray())
        Failed    = @($failed.ToArray())
        PlanLines = @($lines.ToArray())
    }
}

function ConvertTo-ChromaPsStyleJson {
    param($Plan)
    $payload = New-Object System.Collections.Specialized.OrderedDictionary
    $supported = $false
    if ($Plan -and $Plan.Supported) { $supported = $true }
    $payload.Add('supported', $supported)
    $items = New-Object System.Collections.Generic.List[object]
    $setItems = @()
    if ($Plan) { $setItems = @($Plan.Set) }
    foreach ($item in $setItems) {
        if ($null -eq $item) { continue }
        $row = New-Object System.Collections.Specialized.OrderedDictionary
        $row.Add('name', [string]$item.Name)
        $row.Add('sgr', [string]$item.Sgr)
        $items.Add($row)
    }
    $payload.Add('set', $items.ToArray())
    $unchanged = New-Object System.Collections.Generic.List[string]
    $unchangedItems = @()
    if ($Plan) { $unchangedItems = @($Plan.Unchanged) }
    foreach ($name in $unchangedItems) {
        if ($name) { $unchanged.Add([string]$name) }
    }
    $payload.Add('unchanged', $unchanged.ToArray())
    return $payload
}

function ConvertTo-ChromaPsStyleUndoJson {
    param($Plan)
    $payload = New-Object System.Collections.Specialized.OrderedDictionary
    $supported = $false
    if ($Plan -and $Plan.Supported) { $supported = $true }
    $payload.Add('supported', $supported)
    $names = New-Object System.Collections.Generic.List[string]
    $restoredItems = @()
    if ($Plan) { $restoredItems = @($Plan.Restored) }
    foreach ($name in $restoredItems) {
        if ($name) { $names.Add([string]$name) }
    }
    $payload.Add('restored', $names.ToArray())
    return $payload
}
