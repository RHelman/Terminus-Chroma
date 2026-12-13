# Chroma

Pick a palette, apply it to Windows Terminal and PowerShell's output colors, and restore your previous settings whenever you like.

[Explore the palette styles](themes/README.md).

## A look at the palettes

**Linen** — warm paper, dark ink, and earthy accents. Apply with `chroma apply linen`.

![Linen in Windows Terminal with a warm paper background, PowerShell syntax colors, and palette swatches](docs/previews/linen-current.png)

**Cyberpunk** — a dark backdrop with electric neon accents. Apply with `chroma apply cyberpunk`.

![Cyberpunk in Windows Terminal with a near-black background, neon PowerShell syntax colors, and palette swatches](docs/previews/cyberpunk-current.png)

Screenshots show `chroma preview` in Windows Terminal. The red `Get-Nope` line is a sample of error coloring, not a failed installation. Chroma colors your terminal and PowerShell text; your prompt and window styling remain yours. Run `chroma` to preview all current palettes.

## Start here

Open a PowerShell tab in **Windows Terminal**, then install from [PowerShell Gallery](https://www.powershellgallery.com/packages/Chroma):

```powershell
Install-Module Chroma -Repository PSGallery -Scope CurrentUser
chroma
```

Use the arrow keys to browse, **Enter** to apply, or **Escape** to cancel. The picker previews colors without changing your settings.

No Git checkout or administrator access is needed. Windows PowerShell 5.1 may first ask to install the NuGet provider and approve PSGallery; see [installation](docs/installation.md). If you prefer installing from source, run `.\install.ps1` from this checkout.

Already know the palette you want?

```powershell
chroma apply ember
chroma undo
```

That's the everyday workflow. `chroma list` shows all palettes; `chroma preview linen` shows one without applying it.

## What changes

Chroma applies a Windows Terminal color scheme to profiles for the PowerShell edition you're using. It also colors PowerShell syntax, errors, warnings, and formatted output. Windows PowerShell 5.1 and PowerShell 7 are supported; formatting colors use PSStyle where available.

Your prompt, Git integration, fonts, wallpaper, opacity, padding, and tab bar remain yours. Chroma never runs Git to draw your prompt.

Chroma backs up changed files and adds one startup line to your PowerShell profile to load the output colors in new sessions. `chroma undo` restores your pre-Chroma colors while preserving later edits to Terminal settings. It returns to the saved starting point, not the last palette you picked or factory defaults. It also restores owned session colors and removes the startup line. Chroma itself stays installed.

## A few useful extras

```powershell
chroma apply ember -WhatIf              # Preview the changes
chroma apply ember -Scope BothEditions  # Include both PowerShell editions
chroma apply ember -Profiles 'Git Bash' # Also color another Terminal profile
chroma import .\my-palette.tctheme.json
chroma doctor                          # Diagnose setup problems
chroma uninstall                       # Restore settings and remove Chroma
```

Additional profiles selected with `-Profiles` stay selected on later applies. Run `chroma undo` before returning to PowerShell-only styling. The classic console and Git Bash's separate mintty window are outside the supported scope.

Run all `chroma` commands in PowerShell. Command Prompt and Bash tabs inside Windows Terminal can receive the palette, but do not gain the `chroma` command or PowerShell syntax highlighting. See [using other profiles](docs/cli.md#other-terminal-profiles).

Run `chroma help` for the command list. For extra palettes, including Ink and Scroll's golden parchment and red ink, see [custom palettes](custom-palettes/README.md).

To update a clone installation, run `git pull` yourself, then `.\install.ps1`, and open a new terminal tab. A new tab also drops any prompt function installed by an older Chroma release.

Older theme files still load. Their appearance and prompt-layout fields are ignored; their palette and optional syntax colors are used. Previous saved settings remain undoable.

## Reference

- [Commands](docs/cli.md)
- [Installation and removal](docs/installation.md)
- [Make a palette](docs/make-a-theme.md)
- [Theme format](docs/theme-format.md)
- [Publishing](docs/publishing.md)

Run the PowerShell tests with Pester 5.7.1:

```powershell
Invoke-Pester .\tests\Palette.Tests.ps1
Invoke-Pester .\tests\State.Tests.ps1
Invoke-Pester .\tests\Chroma.Tests.ps1
```
