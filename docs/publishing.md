# Package and publish Chroma

Chroma is a PowerShell module. Distribute it through PowerShell Gallery so users can install it with `Install-PSResource` or `Install-Module`.

[Chroma 1.0.0 is published](https://www.powershellgallery.com/packages/Chroma/1.0.0). Future package releases need a higher manifest version; pushing to GitHub does not update the Gallery package.

## Prepare a release

1. Check that the Gallery package name `Chroma` is available or owned by your Gallery account. If another publisher owns it, choose a distinct module name and update the manifest, module folder, imports, tests, and instructions consistently before publishing. Do not assume the name is available because it appears in the README.
2. Set `ModuleVersion` in `Chroma/Chroma.psd1`, update its release notes and `CHANGELOG.md`, and use a new version for each published release. Keep `1.0.0` only if this is the first publication of that version.
3. Run the full tests in Windows PowerShell 5.1 and PowerShell 7, plus the schema checks. CI also covers Ubuntu and Windows discovery.

```powershell
Import-Module Pester -RequiredVersion 5.7.1
Invoke-Pester .\tests\Chroma.Tests.ps1
Invoke-Pester .\tests\Palette.Tests.ps1
Invoke-Pester .\tests\State.Tests.ps1
.\tests\nupkg-smoke.ps1
```

Run the schema checks with Python and Bash:

```bash
pip install "check-jsonschema==0.38.2"
bash scripts/validate-themes.sh
```

Stage the distributable module:

```powershell
pwsh -NoProfile -File .\tools\build.ps1
Test-ModuleManifest .\out\Chroma\Chroma.psd1
```

The staging script includes the module, nine bundled themes, both examples, their assets, and the license. Publish **`out/Chroma`**, which contains everything the installed module needs. Publishing the source `Chroma/` folder directly would omit the theme folders beside it.

The files in `custom-palettes/` are optional checkout examples and are not bundled in the package. `broken-candy.tctheme.json` is deliberately invalid for demonstrating validation errors.

`tests/nupkg-smoke.ps1` builds a package in a temporary filesystem repository, installs it into an isolated folder, and checks theme discovery, apply/undo, and copying to the other edition. It does not publish to the public Gallery.

## Publish

For your first release, sign in at [PowerShell Gallery](https://www.powershellgallery.com/) and create your Gallery profile. In your account's **API Keys** page, create a key with permission to push new packages (or new packages and updates) and the package glob pattern `Chroma`. Choose an expiration appropriate to your release. Copy the key when it is created; the Gallery does not display it again later.

After the release checks above pass, run this from the checkout in **PowerShell 7.2 or newer**, with PSResourceGet installed:

```powershell
.\tools\publish.ps1 -WhatIf  # Build and check the destination without publishing
.\tools\publish.ps1          # Build, prompt privately for the key, and publish
```

If your current window is **Windows PowerShell 5.1**, launch the helper with `pwsh` instead. This uses your installed PowerShell 7; Chroma itself still supports Windows PowerShell 5.1.

```powershell
pwsh -NoProfile -File .\tools\publish.ps1 -WhatIf
pwsh -NoProfile -File .\tools\publish.ps1
```

Paste the key only at the hidden local prompt. Do not paste it into chat, a script, or a command argument. The helper checks that PSGallery points to the official service. `-WhatIf` still builds the local staging folder but does not request a key or publish anything.

The manual equivalent for an environment that already supplies a release secret is:

Create a PowerShell Gallery account and an API key for the package. Keep the key in a secret store or a release environment variable, outside the repository and command history. After reviewing the staged release, run this explicitly from PowerShell 7 with PSResourceGet installed:

```powershell
Publish-PSResource -Path .\out\Chroma `
    -Repository PSGallery `
    -ApiKey $env:PSGALLERY_API_KEY
```

The [Gallery publishing requirements](https://learn.microsoft.com/en-us/powershell/scripting/gallery/how-to/publishing-packages/publishing-a-package?view=powershell-7.2) and [Publish-PSResource reference](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.psresourceget/publish-psresource) describe account, metadata, and API-key requirements.

## Verify the published package

In a fresh test user or clean test environment:

```powershell
Install-PSResource Chroma -Scope CurrentUser
Import-Module Chroma
chroma doctor
chroma list
chroma preview ember
chroma apply ember -Scope CurrentEdition
chroma undo
```

Test Windows PowerShell 5.1 installation with `Install-Module Chroma -Scope CurrentUser`. If a theme is applied, run `chroma uninstall` before removing the package with its package manager so the theme and profile hook are restored first.

For updates, use the same package manager that installed the module. `chroma doctor` reports the appropriate update command, including the source edition for a copied installation. Reopen PowerShell after updating to load the new module version.
