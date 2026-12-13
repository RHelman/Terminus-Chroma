Set-StrictMode -Version 2.0

# A failure sets this so a later success assignment does not wipe that exit code.
$script:ChromaKeepExitCode = $false

$script:ChromaAnsiKeys = @(
    'black', 'red', 'green', 'yellow', 'blue', 'purple', 'cyan', 'white',
    'brightBlack', 'brightRed', 'brightGreen', 'brightYellow',
    'brightBlue', 'brightPurple', 'brightCyan', 'brightWhite'
)

$script:ChromaSchemeColorKeys = @(
    'background', 'foreground', 'cursorColor', 'selectionBackground'
) + $script:ChromaAnsiKeys

$script:ChromaBuiltInSchemes = @(
    'Campbell',
    'Campbell Powershell',
    'Vintage',
    'One Half Dark',
    'One Half Light',
    'Solarized Dark',
    'Solarized Light',
    'Tango Dark',
    'Tango Light',
    'Ubuntu',
    'Ubuntu-22.04-ColorScheme',
    'Dark+',
    'Light+',
    'Abyss',
    'CGA',
    'IBM 5153'
)

$script:ChromaProfileMarker = '# chroma:active'
$script:ChromaPsReadLineMinimum = [version]'2.0.0'
$script:ChromaPsReadLinePrediction = [version]'2.2.0'
$script:ChromaForcePlain = $false
$script:ChromaUndoEntryFailed = $false
$script:ChromaInsideCli = $false
$script:ChromaDirectCallDepth = 0
$script:ChromaDirectErrorLine = ''
$script:ChromaDirectErrorAction = ''
$script:ChromaDirectErrorId = ''
$script:ChromaDirectErrorCategory = [System.Management.Automation.ErrorCategory]::WriteError
$script:ChromaDirectErrorTarget = $null
$script:ChromaErrorCallFrames = New-Object System.Collections.Generic.List[object]
$script:ChromaImportNameToken = ''

function Set-ChromaExceptionOp {
    param($Exception, [string]$Op)
    if (-not $Exception -or -not $Op) { return }
    $current = $Exception
    if ($current -is [System.Management.Automation.ErrorRecord]) { $current = $current.Exception }
    if (-not $current -or -not $current.Data) { return }
    try {
        if (-not $current.Data.Contains('ChromaOp')) {
            $null = $current.Data.Add('ChromaOp', $Op)
        }
    }
    catch { }
}

function Get-ChromaExceptionDataValue {
    param($Exception, [string]$Key)
    $current = $Exception
    if ($current -is [System.Management.Automation.ErrorRecord]) { $current = $current.Exception }
    while ($current) {
        if ($current.Data -and $current.Data.Contains($Key)) {
            return [string]$current.Data[$Key]
        }
        $current = $current.InnerException
    }
    return ''
}

function Test-ChromaJsonExceptionTypeName {
    param([string]$TypeName)
    if (-not $TypeName) { return $false }
    return (
        $TypeName -eq 'System.Text.Json.JsonException' -or
        $TypeName -eq 'Newtonsoft.Json.JsonReaderException' -or
        $TypeName -eq 'Newtonsoft.Json.JsonException' -or
        $TypeName -eq 'Newtonsoft.Json.JsonSerializationException'
    )
}

function Test-ChromaExceptionTypeName {
    param([string]$TypeName, [type]$BaseType)
    if (-not $TypeName -or -not $BaseType) { return $false }
    if ($TypeName -eq $BaseType.FullName) { return $true }
    $resolved = $null
    try { $resolved = [type]$TypeName }
    catch { return $false }
    if (-not $resolved) { return $false }
    if ($resolved -eq $BaseType) { return $true }
    return $resolved.IsSubclassOf($BaseType)
}

function Get-ChromaCategoryFromTypeName {
    param(
        [string]$TypeName,
        [string]$Op,
        [string]$Kind
    )
    if ($Kind -eq 'StrictJson' -or $Kind -eq 'ThemeSchema') {
        return [System.Management.Automation.ErrorCategory]::InvalidData
    }
    if ((Test-ChromaExceptionTypeName $TypeName ([System.UnauthorizedAccessException])) -or (Test-ChromaExceptionTypeName $TypeName ([System.Security.SecurityException]))) {
        return [System.Management.Automation.ErrorCategory]::PermissionDenied
    }
    if (Test-ChromaExceptionTypeName $TypeName ([System.ArgumentException])) {
        return [System.Management.Automation.ErrorCategory]::InvalidArgument
    }
    if (Test-ChromaJsonExceptionTypeName $TypeName) {
        return [System.Management.Automation.ErrorCategory]::InvalidData
    }
    if (Test-ChromaExceptionTypeName $TypeName ([System.IO.IOException])) {
        if ($Op -eq 'read') {
            return [System.Management.Automation.ErrorCategory]::ReadError
        }
        return [System.Management.Automation.ErrorCategory]::WriteError
    }
    if (-not $TypeName) {
        return [System.Management.Automation.ErrorCategory]::InvalidData
    }
    return [System.Management.Automation.ErrorCategory]::WriteError
}

function Get-ChromaClassifiedExceptionTypeName {
    param($Exception)
    $current = $Exception
    if ($current -is [System.Management.Automation.ErrorRecord]) { $current = $current.Exception }
    while ($current) {
        # ArgumentException is checked before its inner JSON exception, so
        # ConvertFrom-Json stays InvalidArgument.
        if ($current -is [System.UnauthorizedAccessException] -or $current -is [System.Security.SecurityException] -or $current -is [System.ArgumentException]) {
            return $current.GetType().FullName
        }
        $name = $current.GetType().FullName
        if (Test-ChromaJsonExceptionTypeName $name) { return $name }
        if ($current -is [System.IO.IOException]) { return $name }
        $current = $current.InnerException
    }
    return ''
}

function Get-ChromaErrorRecordCategory {
    param($Exception)
    if (-not $Exception) { return $null }
    $record = $null
    if ($Exception -is [System.Management.Automation.ErrorRecord]) {
        $record = $Exception
    }
    else {
        $prop = $Exception.PSObject.Properties['ErrorRecord']
        if ($prop -and $prop.Value -is [System.Management.Automation.ErrorRecord]) {
            $record = $prop.Value
        }
    }
    if (-not $record -or -not $record.CategoryInfo) { return $null }
    $category = $record.CategoryInfo.Category
    if ($category -eq [System.Management.Automation.ErrorCategory]::NotSpecified) { return $null }
    return $category
}

function Get-ChromaExceptionCategory {
    param(
        $Exception,
        [string]$Op,
        [string]$TypeName,
        [string]$Kind
    )
    if ($Kind -eq 'StrictJson' -or $Kind -eq 'ThemeSchema') {
        return [System.Management.Automation.ErrorCategory]::InvalidData
    }
    if ($Exception) {
        if (Test-ChromaExceptionKind $Exception 'StrictJson') {
            return [System.Management.Automation.ErrorCategory]::InvalidData
        }
        if (Test-ChromaExceptionKind $Exception 'ThemeSchema') {
            return [System.Management.Automation.ErrorCategory]::InvalidData
        }
        $dataOp = $Op
        if (-not $dataOp) { $dataOp = Get-ChromaExceptionDataValue -Exception $Exception -Key 'ChromaOp' }
        $dataType = Get-ChromaExceptionDataValue -Exception $Exception -Key 'ChromaExceptionType'
        if (-not $dataType) { $dataType = Get-ChromaClassifiedExceptionTypeName -Exception $Exception }
        if ($dataType) {
            return (Get-ChromaCategoryFromTypeName -TypeName $dataType -Op $dataOp -Kind '')
        }
        # Chroma's own exception has no system type. Keep a category that was
        # already chosen on an ErrorRecord. Never invent WriteError.
        $recorded = Get-ChromaErrorRecordCategory $Exception
        if ($null -ne $recorded) { return $recorded }
        return [System.Management.Automation.ErrorCategory]::InvalidData
    }
    if ($TypeName) {
        return (Get-ChromaCategoryFromTypeName -TypeName $TypeName -Op $Op -Kind $Kind)
    }
    return [System.Management.Automation.ErrorCategory]::InvalidData
}

function Stop-Chroma {
    param(
        [Parameter(Mandatory = $true)][int]$Code,
        [Parameter(Mandatory = $true)][string]$Message,
        [object[]]$Errors,
        [string]$Kind,
        [string]$VerboseDetail,
        $Exception
    )
    $global:LASTEXITCODE = $Code
    $script:ChromaKeepExitCode = $true
    if (-not $Kind -and $Exception) {
        $carriedKind = Get-ChromaExceptionDataValue -Exception $Exception -Key 'ChromaKind'
        if ($carriedKind) { $Kind = $carriedKind }
    }
    $ex = New-Object System.Exception $Message
    $null = $ex.Data.Add('ChromaExitCode', $Code)
    if ($Kind) { $null = $ex.Data.Add('ChromaKind', $Kind) }
    if ($VerboseDetail) { $null = $ex.Data.Add('ChromaVerbose', $VerboseDetail) }
    if ($Errors) {
        $null = $ex.Data.Add('ChromaErrors', @($Errors))
    }
    $category = [System.Management.Automation.ErrorCategory]::InvalidData
    if ($Exception) {
        $op = Get-ChromaExceptionDataValue -Exception $Exception -Key 'ChromaOp'
        if ($op) { $null = $ex.Data.Add('ChromaOp', $op) }
        $typeName = Get-ChromaExceptionDataValue -Exception $Exception -Key 'ChromaExceptionType'
        if (-not $typeName) { $typeName = Get-ChromaClassifiedExceptionTypeName -Exception $Exception }
        if ($typeName) { $null = $ex.Data.Add('ChromaExceptionType', $typeName) }
        $category = Get-ChromaExceptionCategory -Exception $Exception -Kind $Kind
    }
    $record = New-Object System.Management.Automation.ErrorRecord(
        $ex,
        ('Chroma' + $Code),
        $category,
        $null
    )
    throw $record
}

function Enter-ChromaErrorCall {
    param($Cmdlet)
    # Each command keeps its own frame. A later direct call must not reuse the
    # previous command's error variable or a count saved on the module.
    $name = ''
    if ($Cmdlet -and $Cmdlet.MyInvocation.BoundParameters.ContainsKey('ErrorVariable')) {
        $name = ([string]$Cmdlet.MyInvocation.BoundParameters['ErrorVariable']).TrimStart('+')
    }
    $initial = Get-ChromaErrorVariableList -Cmdlet $Cmdlet -Name $name
    $script:ChromaErrorCallFrames.Add([pscustomobject]@{
            Cmdlet         = $Cmdlet
            VariableName   = $name
            InitialRecords = $initial
        })
}

function Exit-ChromaErrorCall {
    $count = $script:ChromaErrorCallFrames.Count
    if ($count -gt 0) {
        $script:ChromaErrorCallFrames.RemoveAt($count - 1)
    }
}

function Get-ChromaErrorReferenceList {
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($record in $global:Error) {
        if ($null -ne $record) { $list.Add($record) }
    }
    return $list
}

function Get-ChromaErrorVariableList {
    param($Cmdlet, [string]$Name)
    $list = New-Object System.Collections.Generic.List[object]
    if (-not $Name -or -not $Cmdlet) { return $list }
    $variable = $Cmdlet.SessionState.PSVariable.Get($Name)
    if (-not $variable -or $null -eq $variable.Value) { return $list }
    foreach ($item in $variable.Value) {
        if ($null -ne $item) { $list.Add($item) }
    }
    return $list
}

function Get-ChromaErrorFrameSnapshots {
    $frames = New-Object System.Collections.Generic.List[object]
    foreach ($frame in $script:ChromaErrorCallFrames) {
        $name = [string]$frame.VariableName
        $frames.Add([pscustomobject]@{
                Cmdlet       = $frame.Cmdlet
                VariableName = $name
                Records      = (Get-ChromaErrorVariableList -Cmdlet $frame.Cmdlet -Name $name)
            })
    }
    return ,$frames.ToArray()
}

function Test-ChromaSameErrorRecord {
    param($Left, $Right)
    return [object]::ReferenceEquals($Left, $Right)
}

function Test-ChromaErrorRecordListed {
    param($Record, $Listed)
    if ($null -eq $Record -or $null -eq $Listed) { return $false }
    foreach ($item in $Listed) {
        if (Test-ChromaSameErrorRecord $item $Record) { return $true }
    }
    return $false
}

function Test-ChromaVerboseRequested {
    # A nested advanced function resets VerbosePreference. The caller's
    # -Verbose switch is on the stack. Neither check uses Get-Variable, so a
    # missing preference cannot write an error record.
    if (Test-Path -Path 'variable:VerbosePreference') {
        if ([string]$VerbosePreference -eq 'Continue') { return $true }
    }
    foreach ($frame in @(Get-PSCallStack)) {
        if ($null -eq $frame) { continue }
        $info = $frame.InvocationInfo
        if ($null -eq $info) { continue }
        $bound = $info.BoundParameters
        $dict = $bound -as [System.Collections.IDictionary]
        if (-not $dict) { continue }
        foreach ($key in @($dict.Keys)) {
            if ([string]$key -ceq 'Verbose' -and $dict[$key]) { return $true }
        }
    }
    return $false
}

function Remove-ChromaNewErrorRecords {
    param($ErrorBefore)
    # Drop records this call just wrote into $Error. Leave -ErrorVariable
    # alone: that list is the caller's copy of the same line.
    if ($null -eq $global:Error) { return }
    for ($i = $global:Error.Count - 1; $i -ge 0; $i--) {
        $record = $global:Error[$i]
        if ($null -eq $record) { continue }
        if (-not (Test-ChromaErrorRecordListed -Record $record -Listed $ErrorBefore)) {
            $global:Error.RemoveAt($i)
        }
    }
}

function Remove-ChromaCaughtErrorRecords {
    param($ErrorBefore, $FramesBefore)
    # Drop the ErrorRecord objects this catch added. Compare by reference so a
    # call cannot erase errors the user recorded before it started.
    $caught = New-Object System.Collections.Generic.List[object]
    foreach ($record in $global:Error) {
        if ($null -eq $record) { continue }
        if (-not (Test-ChromaErrorRecordListed -Record $record -Listed $ErrorBefore)) {
            $caught.Add($record)
        }
    }
    foreach ($frame in $FramesBefore) {
        if ($null -eq $frame) { continue }
        $name = [string]$frame.VariableName
        if (-not $name -or -not $frame.Cmdlet) { continue }
        $variable = $frame.Cmdlet.SessionState.PSVariable.Get($name)
        if (-not $variable -or $null -eq $variable.Value) { continue }
        foreach ($item in $variable.Value) {
            if ($null -eq $item) { continue }
            if (Test-ChromaErrorRecordListed -Record $item -Listed $frame.Records) { continue }
            $known = $false
            foreach ($existing in $caught) {
                if (Test-ChromaSameErrorRecord $existing $item) { $known = $true }
            }
            if (-not $known) { $caught.Add($item) }
        }
    }
    foreach ($record in $caught) {
        for ($i = $global:Error.Count - 1; $i -ge 0; $i--) {
            if (Test-ChromaSameErrorRecord $global:Error[$i] $record) {
                $global:Error.RemoveAt($i)
            }
        }
        foreach ($frame in $script:ChromaErrorCallFrames) {
            $name = [string]$frame.VariableName
            if (-not $name -or -not $frame.Cmdlet) { continue }
            $variable = $frame.Cmdlet.SessionState.PSVariable.Get($name)
            if (-not $variable -or $null -eq $variable.Value) { continue }
            if (-not ($variable.Value -is [System.Collections.IList])) { continue }
            $stored = $variable.Value
            for ($i = $stored.Count - 1; $i -ge 0; $i--) {
                if (Test-ChromaSameErrorRecord $stored[$i] $record) {
                    $stored.RemoveAt($i)
                }
            }
        }
    }
}

function Get-ChromaEffectiveErrorAction {
    param(
        $Cmdlet,
        [string]$LocalAction
    )
    # -ErrorAction is copied into chroma's own preference. A preference assigned
    # in the caller's function is not, but the session state still has it.
    # SilentlyContinue is enum 0, so compare the text.
    $action = $LocalAction
    $bound = $false
    if ($Cmdlet) {
        $bound = [bool]$Cmdlet.MyInvocation.BoundParameters.ContainsKey('ErrorAction')
    }
    if (-not $bound -and $Cmdlet) {
        $callerPref = $Cmdlet.SessionState.PSVariable.Get('ErrorActionPreference')
        if ($callerPref -and $null -ne $callerPref.Value) {
            $callerText = [string]$callerPref.Value
            if ($callerText) { $action = $callerText }
        }
    }
    if (-not $action) { $action = 'Continue' }
    return $action
}

function Clear-ChromaExtraErrorVariableRecords {
    param($Keep)
    # -ErrorVariable collects every error written during the command, including
    # an IOException this call already caught. Keep records that were there
    # when the command started, and the one record this command reports.
    foreach ($frame in $script:ChromaErrorCallFrames) {
        if ($null -eq $frame) { continue }
        $name = [string]$frame.VariableName
        if (-not $name -or -not $frame.Cmdlet) { continue }
        $variable = $frame.Cmdlet.SessionState.PSVariable.Get($name)
        if (-not $variable -or $null -eq $variable.Value) { continue }
        if ($variable.Value -isnot [System.Collections.IList]) { continue }
        $stored = $variable.Value
        if ($stored.IsFixedSize) { continue }
        $initial = $frame.InitialRecords
        for ($i = $stored.Count - 1; $i -ge 0; $i--) {
            $item = $stored[$i]
            if ($null -eq $item) { continue }
            if (Test-ChromaSameErrorRecord $item $Keep) { continue }
            if (Test-ChromaErrorRecordListed -Record $item -Listed $initial) { continue }
            $stored.RemoveAt($i)
        }
    }
}

function Reset-ChromaUndoAttempt {
    # A nested restore must keep a failure recorded earlier in this command.
    # The outermost call starts clean, so a direct retry is not stuck on the
    # previous attempt's flag.
    if ($script:ChromaDirectCallDepth -gt 1) { return }
    $script:ChromaUndoEntryFailed = $false
    $script:ChromaDirectErrorLine = ''
    $script:ChromaDirectErrorAction = ''
    $script:ChromaDirectErrorId = ''
    $script:ChromaDirectErrorCategory = [System.Management.Automation.ErrorCategory]::WriteError
    $script:ChromaDirectErrorTarget = $null
}

function Enter-ChromaDirectCall {
    # chroma owns the error stream for a wrapper call. A direct cmdlet nests
    # when uninstall calls restore, and only the outer call writes the record.
    if ($script:ChromaInsideCli) { return }
    $script:ChromaDirectCallDepth++
}

function Exit-ChromaDirectCall {
    if ($script:ChromaInsideCli) { return }
    if ($script:ChromaDirectCallDepth -gt 0) {
        $script:ChromaDirectCallDepth--
    }
    if ($script:ChromaDirectCallDepth -le 0) {
        $script:ChromaDirectCallDepth = 0
        $script:ChromaDirectErrorLine = ''
        $script:ChromaDirectErrorAction = ''
        $script:ChromaDirectErrorId = ''
        $script:ChromaDirectErrorCategory = [System.Management.Automation.ErrorCategory]::WriteError
        $script:ChromaDirectErrorTarget = $null
    }
}

function Write-ChromaOrdinaryError {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [AllowEmptyString()][string]$RecommendedAction,
        $Cmdlet,
        [string]$ErrorId = 'ChromaTabRestoreFailed',
        [System.Management.Automation.ErrorCategory]$Category = [System.Management.Automation.ErrorCategory]::WriteError,
        $TargetObject = $null
    )
    # An ordinary record, so -ErrorAction Stop throws and $? is false.
    # The message is the first chroma: line. The retry line is the
    # recommended action, not a second sentence in the message.
    # NativeCommandError is reserved for the chroma wrapper.
    if (-not $ErrorId) { $ErrorId = 'ChromaTabRestoreFailed' }
    $ex = New-Object System.Exception $Message
    $record = New-Object System.Management.Automation.ErrorRecord(
        $ex,
        $ErrorId,
        $Category,
        $TargetObject
    )
    $details = New-Object System.Management.Automation.ErrorDetails $Message
    if ($RecommendedAction) { $details.RecommendedAction = $RecommendedAction }
    $record.ErrorDetails = $details
    $global:LASTEXITCODE = 3
    $script:ChromaKeepExitCode = $true
    if ($Cmdlet) {
        try { $Cmdlet.WriteError($record) }
        finally { Clear-ChromaExtraErrorVariableRecords -Keep $record }
        return
    }
    Write-Error -ErrorRecord $record -ErrorAction Continue
    Clear-ChromaExtraErrorVariableRecords -Keep $record
}

function Write-ChromaCliError {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        $Cmdlet,
        [string]$Action,
        [switch]$PreserveBreaks,
        [System.Management.Automation.ErrorCategory]$Category = [System.Management.Automation.ErrorCategory]::NotSpecified
    )
    $text = $Message
    if ($text -notlike 'chroma:*') { $text = 'chroma: ' + $text }
    # Unknown-command text is one sentence. A cleanup failure is the exception:
    # its steps stay on their own lines. Every other message is folded.
    if (-not $PreserveBreaks -and $text -notlike '*Already done:*') {
        $text = [string]($text -replace '(\r\n|\n|\r)+', ' ')
    }
    # SilentlyContinue is 0, so a boolean test treats it as missing and would
    # keep showing the line. Stop would terminate chroma, which returns and
    # sets $LASTEXITCODE instead. The caller passes the action because this
    # function's own preference is the module default.
    $action = $Action
    if (-not $action) { $action = [string]$ErrorActionPreference }
    if (-not $action) { $action = 'Continue' }
    if ($action -eq 'Stop' -or $action -eq 'Suspend') { $action = 'Continue' }
    $ex = New-Object System.Exception $text
    $record = New-Object System.Management.Automation.ErrorRecord(
        $ex,
        'NativeCommandError',
        $Category,
        $null
    )
    $record.ErrorDetails = New-Object System.Management.Automation.ErrorDetails $text
    # PowerShell 7 ConciseView adds a script position when the record points at
    # a .ps1 file. An id of exactly NativeCommandError skips that and prints
    # only the message. $PSCmdlet.WriteError from chroma would append the
    # command name and change the id. A scriptblock with no file keeps the id
    # exact, using only public ErrorRecord members. $ErrorView is never assigned.
    $writer = [scriptblock]::Create(@'
[CmdletBinding()]
param($Record)
$PSCmdlet.WriteError($Record)
'@)
    # $PSCmdlet.WriteError ignores SilentlyContinue and still writes the error
    # stream. Discard that stream so the record stays on -ErrorVariable and
    # $Error. Ignore adds nothing. Continue and Inquire stay visible.
    if ($action -eq 'Ignore') { return }
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        if ($action -eq 'SilentlyContinue') {
            $null = & $writer $record -ErrorAction SilentlyContinue 2>$null
            return
        }
        & $writer $record -ErrorAction $action
        return
    }
    # Windows PowerShell 5.1 formats every error-stream record with CategoryInfo
    # and FullyQualifiedErrorId. The visible line goes to the host error output.
    # A redirected WriteError still fills -ErrorVariable without that suffix.
    if ($action -eq 'Continue' -or $action -eq 'Inquire') {
        if ($Host -and $Host.UI) {
            $Host.UI.WriteErrorLine($text)
        }
        else {
            [Console]::Error.WriteLine($text)
        }
    }
    $null = & $writer $record -ErrorAction SilentlyContinue 2>$null
}

function Test-ChromaExceptionKind {
    param($Exception, [string]$Kind)
    $current = $Exception
    while ($current) {
        if ($current.Data -and $current.Data.Contains('ChromaKind')) {
            if ([string]$current.Data['ChromaKind'] -eq $Kind) { return $true }
        }
        $current = $current.InnerException
    }
    return $false
}

function Test-ChromaAccessDeniedException {
    param($Exception)
    $current = $Exception
    if ($current -is [System.Management.Automation.ErrorRecord]) { $current = $current.Exception }
    while ($current) {
        if ($current -is [System.UnauthorizedAccessException]) { return $true }
        if ($current -is [System.Security.SecurityException]) { return $true }
        $current = $current.InnerException
    }
    return $false
}

function Get-ChromaAccessDeniedException {
    param($Exception)
    $current = $Exception
    if ($current -is [System.Management.Automation.ErrorRecord]) { $current = $current.Exception }
    while ($current) {
        if ($current -is [System.UnauthorizedAccessException] -or $current -is [System.Security.SecurityException]) {
            return $current
        }
        $current = $current.InnerException
    }
    return $Exception
}

function Test-ChromaGuardedArgumentException {
    param($Exception)
    # Path failures are ArgumentException with ParamName path. The message
    # text depends on the locale, and PowerShell 7's empty-path wording is
    # not the Framework sentence. GetFullPath and Join-Path are rewritten to
    # that ParamName before undo sees them. A bare ArgumentException is still
    # a bug.
    if (-not $Exception) { return $false }
    $inner = $Exception
    while ($inner) {
        if (Test-ChromaJsonExceptionTypeName $inner.GetType().FullName) { return $true }
        if (Test-ChromaExceptionKind $inner 'StrictJson') { return $true }
        # ArgumentNullException is an ArgumentException. A null argument is a
        # bug even when ParamName is path, so it must not stay on this entry.
        if ($inner -is [System.ArgumentNullException]) {
            $inner = $inner.InnerException
            continue
        }
        if ($inner -is [System.ArgumentException]) {
            $paramName = ''
            $paramProp = $inner.PSObject.Properties['ParamName']
            if ($paramProp -and $null -ne $paramProp.Value) { $paramName = [string]$paramProp.Value }
            if ($paramName -eq 'path') { return $true }
        }
        $inner = $inner.InnerException
    }
    return $false
}

function Test-ChromaCaughtUndoError {
    param($ErrorRecord)
    # Undo keeps going when a tab hits a file or JSON error. A programming
    # error is not one of those, and the caller lets it surface.
    $current = $null
    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) {
        $current = $ErrorRecord.Exception
    }
    elseif ($ErrorRecord -is [System.Exception]) {
        $current = $ErrorRecord
    }
    while ($current) {
        if ($current -is [System.IO.IOException]) { return $true }
        if ($current -is [System.UnauthorizedAccessException]) { return $true }
        if ($current -is [System.Security.SecurityException]) { return $true }
        if ($current -is [System.ArgumentNullException]) {
            # A null argument is a programming error, not a path failure.
        }
        elseif ($current -is [System.ArgumentException]) {
            # A bare ArgumentException is a bug. Only a JSON or path failure
            # from the guarded operation stays on this entry.
            if (Test-ChromaGuardedArgumentException $current) { return $true }
        }
        if (Test-ChromaExceptionKind $current 'StrictJson') { return $true }
        if (Test-ChromaExceptionKind $current 'ThemeSchema') { return $true }
        $typeName = $current.GetType().FullName
        if ($typeName -eq 'Newtonsoft.Json.JsonReaderException') { return $true }
        if ($typeName -eq 'Newtonsoft.Json.JsonException') { return $true }
        if ($typeName -eq 'System.Text.Json.JsonException') { return $true }
        $current = $current.InnerException
    }
    return $false
}

function Get-ChromaErrorCode {
    param($ErrorRecord)
    $ex = $ErrorRecord.Exception
    if ($ex -and $ex.Data -and $ex.Data.Contains('ChromaExitCode')) {
        return [int]$ex.Data['ChromaExitCode']
    }
    $id = [string]$ErrorRecord.FullyQualifiedErrorId
    if ($id -match 'Chroma(\d+)') {
        return [int]$Matches[1]
    }
    return 1
}

function Get-ChromaErrorDetails {
    param($ErrorRecord)
    $ex = $ErrorRecord.Exception
    if ($ex -and $ex.Data -and $ex.Data.Contains('ChromaErrors')) {
        return @($ex.Data['ChromaErrors'])
    }
    return @()
}

function Join-ChromaPath {
    $path = [string]$args[0]
    for ($i = 1; $i -lt $args.Count; $i++) {
        $path = [System.IO.Path]::Combine($path, [string]$args[$i])
    }
    return $path
}

function Get-ChromaRepoRoot {
    # An installed copy keeps bundled themes inside the version folder. A repo
    # checkout keeps them next to the Chroma module directory.
    $inside = Join-Path $script:ChromaModuleRoot 'themes'
    if (Test-Path -LiteralPath $inside) { return $script:ChromaModuleRoot }
    return (Split-Path -Parent $script:ChromaModuleRoot)
}

function Get-ChromaHome {
    if ($env:CHROMA_HOME) { return $env:CHROMA_HOME }
    if ($env:LOCALAPPDATA) { return (Join-Path $env:LOCALAPPDATA 'Chroma') }
    return (Join-Path (Join-Path $HOME '.local') (Join-Path 'share' 'Chroma'))
}

function Get-ChromaStatePath {
    if ($env:CHROMA_STATE_PATH) { return $env:CHROMA_STATE_PATH }
    return (Join-Path (Get-ChromaHome) 'state.json')
}

function Get-ChromaLibraryPath {
    return (Join-Path (Get-ChromaHome) 'themes')
}

function Test-ChromaWindows {
    # Windows PowerShell 5.1 does not define a Platform entry on PSVersionTable.
    # Reading that missing entry under Set-StrictMode -Version 2.0 throws
    # before apply can write. OSVersion.Platform is Win32NT on 5.1 and on
    # PowerShell 7 for Windows.
    return ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT)
}

function Get-ChromaEdition {
    if ($env:CHROMA_EDITION -eq 'Desktop' -or $env:CHROMA_EDITION -eq 'Core') {
        return $env:CHROMA_EDITION
    }
    if ($PSVersionTable.PSEdition -eq 'Desktop') { return 'Desktop' }
    if ($PSVersionTable.PSVersion.Major -lt 6) { return 'Desktop' }
    return 'Core'
}

function Get-ChromaModuleManifestPath {
    return (Join-Path $script:ChromaModuleRoot 'Chroma.psd1')
}

function ConvertTo-ChromaJsonString {
    param([AllowNull()][string]$Value)
    if ($null -eq $Value) { return 'null' }
    $sb = New-Object System.Text.StringBuilder
    $null = $sb.Append('"')
    foreach ($ch in $Value.ToCharArray()) {
        $code = [int]$ch
        switch ($code) {
            34 { $null = $sb.Append('\"'); continue }
            92 { $null = $sb.Append('\\'); continue }
            8 { $null = $sb.Append('\b'); continue }
            12 { $null = $sb.Append('\f'); continue }
            10 { $null = $sb.Append('\n'); continue }
            13 { $null = $sb.Append('\r'); continue }
            9 { $null = $sb.Append('\t'); continue }
            default {
                if ($code -lt 32) {
                    $null = $sb.Append('\u')
                    $null = $sb.Append($code.ToString('x4'))
                }
                else {
                    $null = $sb.Append($ch)
                }
            }
        }
    }
    $null = $sb.Append('"')
    return $sb.ToString()
}

function Test-ChromaWholeNumber {
    param($Value)
    if ($Value -is [bool]) { return $false }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [int64]) { return $true }
    if ($Value -is [double] -or $Value -is [float] -or $Value -is [decimal]) {
        $d = [double]$Value
        if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $false }
        return $d -eq [math]::Truncate($d) -and $d -le [int64]::MaxValue -and $d -ge [int64]::MinValue
    }
    return $false
}

function ConvertTo-ChromaJsonNumber {
    param($Value)
    if (Test-ChromaWholeNumber $Value) {
        return ([int64]$Value).ToString([Globalization.CultureInfo]::InvariantCulture)
    }
    $d = [double]$Value
    return $d.ToString('G15', [Globalization.CultureInfo]::InvariantCulture)
}

function ConvertTo-ChromaRgb {
    param([Parameter(Mandatory = $true)][string]$Hex)
    $h = $Hex.Trim()
    if ($h.Length -eq 4) {
        $r = $h.Substring(1, 1) + $h.Substring(1, 1)
        $g = $h.Substring(2, 1) + $h.Substring(2, 1)
        $b = $h.Substring(3, 1) + $h.Substring(3, 1)
    }
    elseif ($h.Length -eq 7) {
        $r = $h.Substring(1, 2)
        $g = $h.Substring(3, 2)
        $b = $h.Substring(5, 2)
    }
    else {
        throw "Not a hex color: $Hex"
    }
    return @{
        R = [Convert]::ToInt32($r, 16)
        G = [Convert]::ToInt32($g, 16)
        B = [Convert]::ToInt32($b, 16)
    }
}

function Format-ChromaForeground {
    param([string]$Hex)
    $c = ConvertTo-ChromaRgb $Hex
    return ([string][char]27) + '[38;2;' + $c.R + ';' + $c.G + ';' + $c.B + 'm'
}

function Format-ChromaBackground {
    param([string]$Hex)
    $c = ConvertTo-ChromaRgb $Hex
    return ([string][char]27) + '[48;2;' + $c.R + ';' + $c.G + ';' + $c.B + 'm'
}

function ConvertTo-ChromaCanonicalHex {
    param([AllowNull()][string]$Hex)
    if ([string]::IsNullOrWhiteSpace($Hex)) { return '' }
    $h = $Hex.Trim()
    if ($h -notmatch '^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$') { return '' }
    if ($h.Length -eq 4) {
        $chars = $h.Substring(1).ToCharArray()
        $h = '#' + $chars[0] + $chars[0] + $chars[1] + $chars[1] + $chars[2] + $chars[2]
    }
    return $h.ToUpperInvariant()
}

function Get-ChromaAnsiSlotCode {
    param(
        [Parameter(Mandatory = $true)][string]$Slot,
        [switch]$Background
    )
    # Same 16-color order PSStyle uses: 30-37 / 90-97, and 40-47 / 100-107.
    $index = 0
    foreach ($name in $script:ChromaAnsiKeys) {
        if ($name -ceq $Slot) {
            if ($Background) {
                if ($index -lt 8) { return [string](40 + $index) }
                return [string](100 + $index - 8)
            }
            if ($index -lt 8) { return [string](30 + $index) }
            return [string](90 + $index - 8)
        }
        $index++
    }
    return ''
}

function Get-ChromaTrueColorBody {
    param(
        [string]$Hex,
        [switch]$Background
    )
    $c = ConvertTo-ChromaRgb $Hex
    $channel = '38'
    if ($Background) { $channel = '48' }
    return ($channel + ';2;' + $c.R + ';' + $c.G + ';' + $c.B)
}

function Get-ChromaPaletteSgr {
    param(
        $Palette,
        [string]$Hex,
        [switch]$Background
    )
    # A 16-color slot wins, so a foreground that is also black stays 30 rather than 39.
    $wanted = ConvertTo-ChromaCanonicalHex $Hex
    if ($wanted -and $Palette) {
        foreach ($name in $script:ChromaAnsiKeys) {
            $slotHex = ConvertTo-ChromaCanonicalHex ([string](Get-ChromaDictValue $Palette $name))
            if ($slotHex -and ($slotHex -ceq $wanted)) {
                $code = Get-ChromaAnsiSlotCode -Slot $name -Background:$Background
                if ($code) { return $code }
            }
        }
        # 39 is only a text color equal to colors.foreground.
        # 49 is only a fill equal to colors.background.
        # The other way around stays 24-bit: text that equals the background
        # is 38;2, and a fill that equals the foreground is 48;2.
        if ($Background) {
            $bgHex = ConvertTo-ChromaCanonicalHex ([string](Get-ChromaDictValue $Palette 'background'))
            if ($bgHex -and ($bgHex -ceq $wanted)) { return '49' }
        }
        else {
            $fgHex = ConvertTo-ChromaCanonicalHex ([string](Get-ChromaDictValue $Palette 'foreground'))
            if ($fgHex -and ($fgHex -ceq $wanted)) { return '39' }
        }
    }
    return (Get-ChromaTrueColorBody -Hex $Hex -Background:$Background)
}

function Format-ChromaPaletteColor {
    param(
        $Palette,
        [string]$Hex,
        [switch]$Background
    )
    return (Get-ChromaAnsiSequence (Get-ChromaPaletteSgr -Palette $Palette -Hex $Hex -Background:$Background))
}

function Get-ChromaRelativeLuminance {
    param($Rgb)
    $weights = @(0.2126, 0.7152, 0.0722)
    $channels = @([int]$Rgb.R, [int]$Rgb.G, [int]$Rgb.B)
    $sum = 0.0
    for ($i = 0; $i -lt 3; $i++) {
        $s = [double]$channels[$i] / 255.0
        $linear = 0.0
        if ($s -le 0.03928) {
            $linear = $s / 12.92
        }
        else {
            $linear = [Math]::Pow((($s + 0.055) / 1.055), 2.4)
        }
        $sum += $weights[$i] * $linear
    }
    return $sum
}

function Get-ChromaContrastRatio {
    param([string]$Foreground, [string]$Background)
    $first = Get-ChromaRelativeLuminance (ConvertTo-ChromaRgb $Foreground)
    $second = Get-ChromaRelativeLuminance (ConvertTo-ChromaRgb $Background)
    $lighter = $first
    $darker = $second
    if ($second -gt $first) {
        $lighter = $second
        $darker = $first
    }
    return ($lighter + 0.05) / ($darker + 0.05)
}

function Get-ChromaTickHex {
    param([string]$Hex)
    # Mid chips sit near 2:1 either way. Take the candidate that actually contrasts more.
    $dark = '#141414'
    $light = '#F5F5F5'
    $darkRatio = Get-ChromaContrastRatio -Foreground $dark -Background $Hex
    $lightRatio = Get-ChromaContrastRatio -Foreground $light -Background $Hex
    if ($darkRatio -gt $lightRatio) { return $dark }
    return $light
}

function Format-ChromaSwatch {
    param(
        $Colors,
        [switch]$Plain,
        [string]$RestoreBackground
    )
    # Swatches stay 24-bit on purpose. A chip shows the theme file's exact hex,
    # not the terminal's current palette slot.
    $esc = [string][char]27
    $tickChar = [string][char]0x258C
    $sb = New-Object System.Text.StringBuilder
    $index = 0
    foreach ($key in $script:ChromaAnsiKeys) {
        $hex = [string](Get-ChromaDictValue $Colors $key)
        if (-not $hex) { $hex = '#000000' }
        if ($Plain) {
            if ($index -eq 8) {
                $null = $sb.Append("`n")
            }
            elseif ($index -gt 0) {
                $null = $sb.Append(' ')
            }
            $null = $sb.Append($hex)
        }
        else {
            if ($index -gt 0) {
                if ($RestoreBackground) {
                    $null = $sb.Append((Format-ChromaBackground $RestoreBackground))
                }
                else {
                    $null = $sb.Append($esc + '[0m')
                }
                $gap = 1
                if ($key -ceq 'brightBlack') { $gap = 2 }
                $null = $sb.Append((' ' * $gap))
            }
            $rgb = ConvertTo-ChromaRgb $hex
            $tickRgb = ConvertTo-ChromaRgb (Get-ChromaTickHex $hex)
            $null = $sb.Append($esc + '[48;2;' + $rgb.R + ';' + $rgb.G + ';' + $rgb.B + 'm')
            $null = $sb.Append($esc + '[38;2;' + $tickRgb.R + ';' + $tickRgb.G + ';' + $tickRgb.B + 'm')
            $null = $sb.Append($tickChar + '  ')
        }
        $index++
    }
    if (-not $Plain) {
        if ($RestoreBackground) {
            $null = $sb.Append((Format-ChromaBackground $RestoreBackground))
        }
        else {
            $null = $sb.Append($esc + '[0m')
        }
    }
    return $sb.ToString()
}

function Get-ChromaDictValue {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.Specialized.OrderedDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    return $null
}

function Get-ChromaDictKeys {
    param($Object)
    if ($null -eq $Object) { return @() }
    if ($Object -is [System.Collections.Specialized.OrderedDictionary] -or $Object -is [System.Collections.IDictionary]) {
        return @($Object.Keys)
    }
    return @()
}

function Get-ChromaSchemeName {
    param([string]$DisplayName)
    return 'Chroma - ' + $DisplayName
}

function Test-ChromaBuiltInScheme {
    param([string]$Name)
    foreach ($builtIn in $script:ChromaBuiltInSchemes) {
        if ($builtIn -ceq $Name) { return $true }
    }
    return $false
}

function Get-ChromaSha256Text {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [bool]$Bom = $false
    )
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $content = $utf8.GetBytes($Text)
    if ($Bom) {
        $all = New-Object byte[] (3 + $content.Length)
        $all[0] = 0xEF
        $all[1] = 0xBB
        $all[2] = 0xBF
        [System.Array]::Copy($content, 0, $all, 3, $content.Length)
        $content = $all
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($content)
        return ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-ChromaSha256Bytes {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($Bytes)
        return ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-ChromaFileAccessMessage {
    param(
        [Parameter(Mandatory = $true)][string]$Action,
        [Parameter(Mandatory = $true)][string]$Path,
        $Exception
    )
    $because = 'the file could not be accessed'
    if (Test-ChromaAccessDeniedException $Exception) {
        $because = 'access was denied'
    }
    return ("Could not " + $Action + " '" + $Path + "' because " + $because + ". No changes were written.")
}

function Get-ChromaJoinedFullPath {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Parent,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Child
    )
    return [System.IO.Path]::GetFullPath((Join-Path $Parent $Child))
}

function Resolve-ChromaJoinedFullPath {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Parent,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Child
    )
    # Framework reports illegal paths as ArgumentException or
    # NotSupportedException, sometimes with no ParamName. Rewrite only that
    # failure so undo still treats every other exception as a bug.
    try {
        return (Get-ChromaJoinedFullPath -Parent $Parent -Child $Child)
    }
    catch {
        $current = $_.Exception
        $message = ''
        $matched = $false
        while ($current) {
            if ($current -is [System.ArgumentException] -or $current -is [System.NotSupportedException]) {
                $matched = $true
                if (-not $message -and $current.Message) { $message = [string]$current.Message }
            }
            $current = $current.InnerException
        }
        if (-not $matched) { throw }
        if (-not $message) { $message = 'The path is not valid.' }
        throw (New-Object System.ArgumentException $message, 'path')
    }
}

function Read-ChromaUtf8File {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        $missing = New-Object System.IO.FileNotFoundException ("File not found: " + $Path), $Path
        Set-ChromaExceptionOp -Exception $missing -Op 'read'
        Stop-Chroma 3 "File not found: $Path" -Exception $missing
    }
    # A directory passes Test-Path. ReadAllBytes then reports access denied.
    if (Test-Path -LiteralPath $Path -PathType Container) {
        $folder = New-Object System.IO.IOException ("Can't read '" + $Path + "' because it's a folder, not a file.")
        Set-ChromaExceptionOp -Exception $folder -Op 'read'
        Stop-Chroma 3 ("Can't read '" + $Path + "' because it's a folder, not a file.") -Exception $folder
    }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
    }
    catch {
        Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
        Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'read' -Path $Path -Exception $_.Exception) -Exception $_.Exception
    }
    if ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))) {
        Stop-Chroma 3 "File is UTF-16 and cannot be edited safely: $Path"
    }
    $bom = $false
    $offset = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $bom = $true
        $offset = 3
    }
    $enc = New-Object System.Text.UTF8Encoding $false, $true
    try {
        $text = $enc.GetString($bytes, $offset, $bytes.Length - $offset)
    }
    catch {
        Stop-Chroma 3 "File is not valid UTF-8: $Path"
    }
    return [pscustomobject]@{ Text = $text; Bom = $bom }
}

function Get-ChromaWindowsFinalPath {
    param([string]$Path)
    if (-not ('ChromaNativePath' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ChromaNativePath {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(IntPtr handle, StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr handle);
    public static string Final(string path) {
        IntPtr handle = CreateFileW(path, 0x80000000, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero);
        if (handle == new IntPtr(-1)) return null;
        try {
            StringBuilder sb = new StringBuilder(4096);
            uint n = GetFinalPathNameByHandleW(handle, sb, 4096, 0);
            if (n == 0 || n >= 4096) return null;
            string result = sb.ToString();
            if (result.StartsWith("\\\\?\\")) result = result.Substring(4);
            return result;
        }
        finally {
            CloseHandle(handle);
        }
    }
}
'@
    }
    try { return [ChromaNativePath]::Final($Path) }
    catch { return $null }
}

function Resolve-ChromaProviderPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    # File APIs use the process directory. Validate uses the caller location,
    # which Set-Location updates and the process directory does not. These
    # helpers are not cmdlets, so ExecutionContext is the same Path API.
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Resolve-ChromaThemeInputPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $provider = $null
        $drive = $null
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
        if ($provider.Name -ne 'FileSystem') { throw 'Theme paths must use the FileSystem provider.' }
        return $full
    }
    catch {
        Set-ChromaExceptionOp -Exception $_.Exception -Op 'read'
        Stop-Chroma 3 ("Could not resolve theme path '$Path'. Use a file path or a filesystem PSDrive. " + $_.Exception.Message) -Exception $_.Exception
    }
}

function Resolve-ChromaFileTarget {
    param([Parameter(Mandatory = $true)][string]$Path)
    # A caller may pass a PowerShell-relative path. .NET would resolve that
    # against the process directory.
    $Path = Resolve-ChromaProviderPath $Path
    # Test-Path -LiteralPath globs [ ] in a parent path on Windows PowerShell 5.1.
    if (-not ([System.IO.File]::Exists($Path) -or [System.IO.Directory]::Exists($Path))) { return $Path }
    $seen = @{}
    $current = $Path
    for ($hop = 0; $hop -lt 32; $hop++) {
        if ($seen.ContainsKey($current)) { return $current }
        $seen[$current] = $true
        $item = Get-Item -LiteralPath $current -Force
        # Cloud placeholders stay in place. Every other reparse point is followed.
        if (-not (Test-ChromaItemIsLink $item)) { return $current }
        $target = $null
        $targetProp = $item.PSObject.Properties['Target']
        if ($targetProp -and $targetProp.Value) {
            $target = [string]@($targetProp.Value)[0]
        }
        if (-not $target) {
            try {
                $resolved = [System.IO.File]::ResolveLinkTarget($current, $true)
                if ($resolved) { return $resolved.FullName }
            }
            catch { }
        }
        if (-not $target -and (Test-ChromaWindows)) {
            $target = Get-ChromaWindowsFinalPath $current
            if ($target -and ($target -ceq $item.FullName)) { return $current }
        }
        if (-not $target) { return $current }
        if (-not [System.IO.Path]::IsPathRooted($target)) {
            $parent = Split-Path -Parent $item.FullName
            if (-not $parent) { $parent = (Get-Location).Path }
            $target = Resolve-ChromaJoinedFullPath -Parent $parent -Child $target
        }
        if ($target -ceq $current) { return $current }
        $current = $target
    }
    return $current
}

function Assert-ChromaSettingsJsonC {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text
    )
    try {
        $null = Read-ChromaJsonCDocument $Text
    }
    catch {
        Stop-Chroma 3 ("Didn't change '" + $Path + "', because the edit would have left Windows Terminal unable to read it.") -Exception $_.Exception -Kind StrictJson
    }
}

function Write-ChromaUtf8File {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [bool]$Bom = $false
    )
    # Replace on a symlink swaps the link for a regular file. Write the target instead.
    # Resolve-ChromaFileTarget also turns a PowerShell-relative path into a full path.
    $Path = Resolve-ChromaFileTarget $Path
    $dir = Split-Path -Parent $Path
    if (-not $dir) { $dir = (Get-Location).Path }
    if (-not [System.IO.Directory]::Exists($dir)) {
        try {
            $null = [System.IO.Directory]::CreateDirectory($dir)
        }
        catch {
            Set-ChromaExceptionOp -Exception $_.Exception -Op 'write'
            Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'write' -Path $Path -Exception $_.Exception) -Exception $_.Exception
        }
    }
    if ([System.IO.File]::Exists($Path)) {
        $existingAttributes = [System.IO.File]::GetAttributes($Path)
        if (($existingAttributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
            $denied = New-Object System.UnauthorizedAccessException 'Access to the path is denied.'
            Set-ChromaExceptionOp -Exception $denied -Op 'write'
            Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'write' -Path $Path -Exception $denied) -Exception $denied
        }
        try {
            $probe = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
            $probe.Dispose()
        }
        catch {
            Set-ChromaExceptionOp -Exception $_.Exception -Op 'write'
            Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'write' -Path $Path -Exception $_.Exception) -Exception $_.Exception
        }
    }
    $temp = Join-Path $dir ('.chroma-' + [guid]::NewGuid().ToString('n') + '.tmp')
    $enc = New-Object System.Text.UTF8Encoding $Bom
    try {
        [System.IO.File]::WriteAllText($temp, $Text, $enc)
        if ([System.IO.File]::Exists($Path)) {
            # NullString passes a real null. An empty backup path makes Replace throw.
            [System.IO.File]::Replace($temp, $Path, [NullString]::Value)
        }
        else {
            [System.IO.File]::Move($temp, $Path)
        }
    }
    catch {
        if ([System.IO.File]::Exists($temp)) {
            try { [System.IO.File]::Delete($temp) } catch { }
        }
        $already = $_.Exception
        if ($already -and $already.Data -and $already.Data.Contains('ChromaExitCode')) { throw }
        Set-ChromaExceptionOp -Exception $already -Op 'write'
        Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'write' -Path $Path -Exception $already) -Exception $already
    }
}

function Backup-ChromaFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    # CHROMA_HOME, a settings path, and a profile path may all be relative.
    $Path = Resolve-ChromaProviderPath $Path
    if (-not [System.IO.File]::Exists($Path)) { return $null }
    $root = Resolve-ChromaProviderPath (Join-Path (Get-ChromaHome) 'backups')
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
    $name = [System.IO.Path]::GetFileName($Path)
    $dest = Join-Path $root ($stamp + '-' + $name)
    $i = 0
    while ([System.IO.File]::Exists($dest)) {
        $i++
        $dest = Join-Path $root ($stamp + '-' + $i + '-' + $name)
    }
    try {
        if (-not [System.IO.Directory]::Exists($root)) {
            $null = [System.IO.Directory]::CreateDirectory($root)
        }
        # File.Copy throws. Copy-Item did not, unless ErrorAction was Stop.
        [System.IO.File]::Copy($Path, $dest, $false)
    }
    catch {
        Set-ChromaExceptionOp -Exception $_.Exception -Op 'backup'
        Stop-Chroma 3 (Get-ChromaFileAccessMessage -Action 'write' -Path $Path -Exception $_.Exception) -Exception $_.Exception
    }
    return $dest
}

function Get-ChromaNewline {
    param([string]$Text)
    if ($Text -and $Text.Contains("`r`n")) { return "`r`n" }
    return "`n"
}

function Get-ChromaIndentUnit {
    param([string]$Text)
    if (-not $Text) { return '    ' }
    $match = [regex]::Match($Text, "(?:`r`n|`n)([ \t]+)[^ \t`r`n]")
    if ($match.Success -and $match.Groups[1].Value.Length -gt 0) {
        return $match.Groups[1].Value
    }
    return '    '
}

function Get-ChromaLineIndent {
    param([string]$Text, [int]$Index)
    if ($Index -lt 0) { $Index = 0 }
    if ($Index -gt $Text.Length) { $Index = $Text.Length }
    $lineStart = 0
    if ($Index -gt 0) {
        $nl = $Text.LastIndexOf("`n", $Index - 1)
        if ($nl -ge 0) { $lineStart = $nl + 1 }
    }
    $i = $lineStart
    $sb = New-Object System.Text.StringBuilder
    while ($i -lt $Text.Length) {
        $c = $Text[$i]
        if ($c -eq ' ' -or $c -eq "`t") {
            $null = $sb.Append($c)
            $i++
            continue
        }
        break
    }
    return $sb.ToString()
}

function Invoke-ChromaTextEdits {
    param(
        [AllowEmptyString()][string]$Text,
        [object[]]$Edits
    )
    $list = @($Edits | Where-Object { $null -ne $_ } | Sort-Object @{ Expression = { [int]$_.Start }; Descending = $true }, @{ Expression = { [int]$_.End }; Descending = $true })
    $result = $Text
    foreach ($edit in $list) {
        $start = [int]$edit.Start
        $end = [int]$edit.End
        if ($start -lt 0 -or $end -lt $start -or $end -gt $result.Length) {
            Stop-Chroma 3 "Internal error while editing JSONC (range $start-$end, length $($result.Length))."
        }
        $result = $result.Substring(0, $start) + [string]$edit.Text + $result.Substring($end)
    }
    return $result
}
