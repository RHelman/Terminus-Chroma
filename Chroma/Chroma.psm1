$script:ChromaModuleRoot = $PSScriptRoot

Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Private') -Filter '*.ps1' | ForEach-Object {
    . $_.FullName
}
Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Public') -Filter '*.ps1' | ForEach-Object {
    . $_.FullName
}

Export-ModuleMember -Function @(
        'Get-ChromaTheme',
        'Get-ChromaCurrentTheme',
    'Set-ChromaTheme',
    'Show-ChromaTheme',
    'Import-ChromaTheme',
    'Restore-ChromaTheme',
    'Test-ChromaTheme',
        'Import-ChromaSession',
        'Invoke-ChromaPrompt',
        'Install-ChromaModule',
        'Uninstall-ChromaModule',
        'chroma'
)
