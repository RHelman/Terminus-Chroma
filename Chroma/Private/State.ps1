# A named mutex protects the complete transaction across PowerShell processes.
# Mutexes are recursive on the owning thread, so uninstall can call undo safely.
function Enter-ChromaStateLock {
    param([int]$TimeoutMilliseconds = 30000)
    $path = Resolve-ChromaFileTarget (Get-ChromaStatePath)
    if ($env:OS -eq 'Windows_NT') { $path = $path.ToUpperInvariant() }
    $name = 'Chroma-State-' + (Get-ChromaSha256Text -Text $path -Bom $false)
    $mutex = New-Object System.Threading.Mutex($false, $name)
    try {
        $acquired = $false
        try { $acquired = $mutex.WaitOne($TimeoutMilliseconds) }
        catch [System.Threading.AbandonedMutexException] { $acquired = $true }
        if (-not $acquired) {
            Stop-Chroma 3 'Another Chroma operation is still running. Wait for it to finish and try again.'
        }
        return $mutex
    }
    catch { $mutex.Dispose(); throw }
}

function Exit-ChromaStateLock {
    param($Mutex)
    if ($null -eq $Mutex) { return }
    try { $Mutex.ReleaseMutex() } finally { $Mutex.Dispose() }
}

function Test-ChromaPendingSessionRestore {
    param($State)
    return [bool](Get-ChromaDictValue $State 'sessionRestorePending')
}

function Assert-ChromaPlanUnchanged {
    param([string]$Path, [bool]$Existed, [AllowNull()][string]$Text, [bool]$Bom)
    $exists = Test-Path -LiteralPath $Path
    $same = ($exists -eq $Existed)
    if ($same -and $exists) {
        $current = Read-ChromaUtf8File $Path
        $same = ($current.Text -ceq $Text -and $current.Bom -eq $Bom)
    }
    if (-not $same) {
        Stop-Chroma 3 ("The file '" + $Path + "' changed while Chroma was preparing the operation. Retry the command.")
    }
}
