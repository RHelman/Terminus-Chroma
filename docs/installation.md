# Install, update, and remove Chroma

## PowerShell Gallery release

[Chroma is available on PowerShell Gallery](https://www.powershellgallery.com/packages/Chroma). Open a PowerShell tab in Windows Terminal and install directly, without downloading the repository:

```powershell
Install-Module Chroma -Repository PSGallery -Scope CurrentUser
chroma
```

With PSResourceGet installed, the alternative is `Install-PSResource Chroma -Repository PSGallery -Scope CurrentUser`. Use the package manager from the PowerShell edition where you want Chroma available. No administrator is required for a current-user installation. Windows Terminal is still required for terminal palette changes.

On Windows PowerShell 5.1, a first Gallery installation may ask to install the NuGet provider. Answer `Y` to continue. A subsequent untrusted-repository prompt naming `PSGallery` asks permission to install from that repository; answer `Y` to approve this installation. These are package-manager setup prompts, not Chroma errors.

The classic standalone PowerShell console is not Windows Terminal. Applying there can update Terminal's saved settings without changing that console's background. Open Windows Terminal to use the full palette.

For a Gallery-installed copy, update with `Update-Module Chroma` or `Update-PSResource Chroma`, matching the package manager used to install it, then open a new tab. These commands do not update a copy installed from a checkout; use the checkout update steps below for that copy.

## Install from this checkout

```powershell
.\install.ps1
chroma
```

The installer copies Chroma into the current user's module folders for Windows PowerShell 5.1 and PowerShell 7. No administrator is required. It uses the Windows Documents location, including OneDrive and redirected Documents folders.

Run `chroma` to browse palettes. Apply changes the colors for the PowerShell edition you're using. Use `chroma apply ember -Scope BothEditions` to include both editions. New sessions load the output colors through one marked startup line in your PowerShell profile.

## Update

From your checkout:

```powershell
git pull
.\install.ps1
```

Open a new terminal tab afterward. This loads the updated module and removes any in-memory prompt function left by an older Chroma release. Applying a new palette restores tracked non-color settings from older releases; `chroma undo` also understands their saved state.

You do not need to uninstall first. If an update changes a palette you already use, apply that palette again to write its new colors.

`chroma doctor` shows a short setup summary and any action needed. `chroma doctor -Json` includes the loaded module location, installed versions, Terminal profiles, and update guidance. If a copy came from the Gallery, its update guidance uses the appropriate package manager. The clone installer leaves recognized Gallery installations alone and explains how to update them.

## Restore or uninstall

```powershell
chroma undo       # Restore settings; keep the module available
chroma uninstall  # Restore settings and remove installed module copies
```

Imported palettes and backups are kept by default. Add `-RemoveThemes` to uninstall to remove imported palettes. Add `-RemoveBackups` to remove older backups; backups made during that uninstall are retained. Linked backup folders are left alone.

Use `-WhatIf` to see the planned changes or `-Confirm` to approve them interactively. If a restore fails, Chroma reports what remains so you can retry. It preserves later edits to Terminal settings instead of replacing the entire settings file.

## Optional command suggestion colors

PSReadLine handles editing and syntax colors while you type in PowerShell. Its prediction feature can show suggested command text. Coloring those suggestions requires PSReadLine 2.2 or later; Chroma skips unsupported prediction colors while applying the rest of the palette normally.

Run `chroma doctor` to check your setup. If it recommends an upgrade, run this in PowerShell and open a new tab afterward:

```powershell
Install-Module PSReadLine -Scope CurrentUser -Force
```

This upgrades PSReadLine; it does not by itself enable predictions or guarantee suggestions in every PowerShell host.

## Locations

- PowerShell 7 module: `<Documents>\PowerShell\Modules\Chroma\<version>`
- Windows PowerShell module: `<Documents>\WindowsPowerShell\Modules\Chroma\<version>`
- Shared palette library: `$env:LOCALAPPDATA\Chroma\themes`

`chroma doctor -Json` includes the actual paths on your machine. Profile startup uses the installed module by name when discoverable, or the checkout path when working directly from an uninstalled clone.

## Publishing

Maintainers can use the package-build, smoke-test, and private-key-prompt publishing scripts; see [publishing](publishing.md). Publishing a new release is separate from pushing source changes to GitHub.
