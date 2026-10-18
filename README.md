# Chroma

Chroma is a PowerShell module that makes it easy and fun to style PowerShell running inside Windows Terminal, and to create, import, and load themes. It runs in Windows PowerShell 5.1 and PowerShell 7. The classic console host (conhost) is out of scope.

The module is the product. A WinUI gallery may exist later as an optional companion over the same theme files. Sharing themes online is also later. Neither is part of the current work.

## What is in this repository

| Path | Purpose |
| --- | --- |
| [`install.ps1`](install.ps1) | Copies the module into the current user's module folders. No administrator |
| [`Chroma/`](Chroma/) | The PowerShell module (`Chroma.psd1`, commands, and the `chroma` proxy) |
| [`schema/theme.schema.json`](schema/theme.schema.json) | JSON Schema (draft 2020-12) for one theme |
| [`docs/theme-format.md`](docs/theme-format.md) | Field reference, Windows Terminal and PowerShell mapping, security model |
| [`docs/cli.md`](docs/cli.md) | Every command, switch, exit code, and `-Json` shape |
| [`themes/`](themes/) | Eight bundled starter themes. See [`themes/README.md`](themes/README.md) |
| [`docs/previews/`](docs/previews/) | Rendered previews of the starter themes and the retuned examples |
| [`examples/`](examples/) | A dark theme and a light theme that validate |
| [`tools/design/check.py`](tools/design/check.py) | Contrast and color-distance checks for bundled themes and examples |
| [`tests/fixtures/`](tests/fixtures/) | Extra valid and intentionally invalid documents |
| [`tests/Chroma.Tests.ps1`](tests/Chroma.Tests.ps1) | Pester 5 tests for the module |
| [`.github/workflows/validate-themes.yml`](.github/workflows/validate-themes.yml) | CI check for the schema and the contrast bars |
| [`.github/workflows/test-module.yml`](.github/workflows/test-module.yml) | Pester on Windows PowerShell 5.1, PowerShell 7, and Ubuntu |

## Install

### PowerShell Gallery

```powershell
Install-Module Chroma -Scope CurrentUser
```

`Install-PSResource Chroma -Scope CurrentUser` does the same install when PSResourceGet is the installer.

If Windows PowerShell 5.1 says running scripts is disabled, run this once, then open a new tab:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

Open a new tab, then run `chroma list` to pick a theme. After a Gallery install, PowerShell 7 does not need `chroma install`. Windows PowerShell 5.1 does not see a module that was installed only into the PowerShell 7 module folder. From PowerShell 7, run `chroma install` so Windows PowerShell 5.1 gets a copy.

To update a Gallery install, run `Update-PSResource Chroma` when PSResourceGet installed it, or `Update-Module Chroma` when PowerShellGet did. After updating, run `chroma install` again so Windows PowerShell 5.1 matches. `Update-Module` and `Update-PSResource` do not update each other's installs.

An `install.ps1` copy is not a Gallery install. Neither `Update-Module` nor `Update-PSResource` will update an `install.ps1` copy. Uninstall it, then install from the Gallery. `chroma uninstall` also removes the applied theme, so apply it again after reinstalling.

```powershell
chroma uninstall
Install-Module Chroma -Scope CurrentUser
chroma apply <slug>
```

Run `chroma uninstall` before `Uninstall-Module` or `Uninstall-PSResource`. Otherwise `settings.json` stays themed, and the profile line, Chroma's state, and Chroma's backups are left behind.

`chroma uninstall -RemoveBackups` deletes older backups and keeps the backups this uninstall just made. It prints `Deleted 1 backup.` or `Deleted N backups.` When some older backups were kept, the next line is `Kept 1 backup in '<path>'.` or `Kept N backups in '<path>'.` When every older backup was declined, it prints only the kept line. `There were no backups to delete.` means there were no older backups, and it is printed before the line for backups this uninstall just made. After those count lines, when this uninstall made backups, it prints `Also kept the backup this uninstall just made.` or `Also kept the N backups this uninstall just made.` when a kept-count line was just printed, and otherwise `Kept the backup this uninstall just made, in '<path>'.` or `Kept the N backups this uninstall just made, in '<path>'.` Without `-RemoveBackups`, uninstall keeps every backup and prints `Kept Chroma's backups of settings.json and your PowerShell profiles in '<path>'. Delete that folder if you don't need them.` It does not add a second line for backups this uninstall just made. When the backups folder is a link, that kept line says the path is a link to another location. `chroma uninstall -RemoveBackups -WhatIf` lists each backup and deletes nothing. When the backups folder is a link, `-RemoveBackups` leaves it untouched and prints `Didn't delete the backups in '<path>', because that folder is a link to another location.` When the Chroma home itself is the link, it names that home: `Didn't delete the backups in '<backups path>', because '<chroma home>' is a link to another location.`

### From a clone

From a clone of this repository, install copies Chroma into your Documents module folders for Windows PowerShell 5.1 and PowerShell 7. Documents is `[Environment]::GetFolderPath('MyDocuments')`, so a OneDrive or redirected Documents folder is used. No administrator is required. `chroma install` does the same copy.

```powershell
.\install.ps1
```

Open a new tab, then run `chroma list` to pick a theme.

To update a clone after you have already installed:

```powershell
git pull
.\install.ps1
```

`install.ps1` always copies from this repository. A clone counts only when `.git` sits directly beside `install.ps1` and `Chroma/`. A `.git` farther up, such as a dotfiles repository, does not. That copy, and a `chroma install` from that repository root, records `.chroma-copied-from.json` with kind `git`, so the update hint is `git pull` and `.\install.ps1` even though the installed folder has no `.git` directory. A copy of a Gallery install records that source's kind and edition. Kind `psresourceget` says `To update, open <edition> and run Update-PSResource Chroma, then chroma install.` Kind `powershellget` uses `Update-Module`. Kind `gallery` names both tools. `<edition>` is `PowerShell 7` when the marker says `Core` and `Windows PowerShell 5.1` when it says `Desktop`. The Gallery folder you copied from still says `Update-PSResource` or `Update-Module`, because its `PSGetModuleInfo.xml` is still there. Only a copy whose source is unknown says to get the latest Chroma the same way you got this copy, then run `chroma install`. `chroma install` does not write over an edition that already holds a recognized Gallery install, including a different version folder in that module directory. It leaves that edition as it is and tells you to open it and run `Update-PSResource Chroma` or `Update-Module Chroma`. That left-alone line is for the other edition. `chroma install` from a session that loaded the installed module does not delete that copy. It keeps the `(running copy)` note and that copy's own update line: `Update-PSResource` or `Update-Module` when the folder has Gallery metadata, `git pull` and `.\install.ps1` for a repository root, or the same-way line when the source is unknown. `.\install.ps1 -WhatIf` prints the copy and writes nothing. A failed copy exits 3 and leaves the previous install in place.

`chroma uninstall`, or `.\install.ps1 -Uninstall`, undoes the theme and then removes the installed module. The profile line goes with the theme, so a new tab does not look for Chroma. Imported themes stay in the theme library. When a theme was applied, it finishes with `Chroma and its theme are gone. Your terminal is back to how it was.` When the terminal was already back to how it was, it finishes with `Chroma is uninstalled. Your terminal was already back to how it was, so its settings weren't changed.` That covers a theme that was never applied and a theme that was undone earlier. Declining the uninstall prompt prints `Didn't uninstall Chroma. Nothing was changed.` and changes nothing. When imported themes were kept, the next line tells you where they are and how to delete them with `chroma uninstall -RemoveThemes`. `chroma undo` only removes the theme. Chroma stays installed. `chroma install -Uninstall` is deprecated. Use `chroma uninstall`.

The manifest is ready for the PowerShell Gallery (`PowerShellVersion` 5.1, editions Desktop and Core). To load the theme in every new session, `chroma apply` writes one marked line into the PowerShell profile. That line imports the module and calls `Import-ChromaSession`. When Chroma is on `PSModulePath`, the line is `Import-Module Chroma`. When this checkout is not on `PSModulePath`, apply keeps a path import and suggests `.\install.ps1` or `chroma install`. When that write is the Windows PowerShell 5.1 profile and Windows PowerShell 5.1 cannot load Chroma by name from its Documents, Program Files, or Windows PowerShell module folder, apply prints a reminder. The reminder stays quiet when this session is already Windows PowerShell 5.1, and when an AllUsers copy is installed. Chroma shows this reminder once, and again after `chroma undo` or `chroma uninstall`.

Windows PowerShell 5.1 and PowerShell 7 share the theme library at `$env:LOCALAPPDATA\Chroma\themes\<slug>`.

## Usage

```powershell
chroma list
chroma preview ember
chroma apply ember
chroma apply ember -Profiles 'Git Bash','Command Prompt'
chroma apply ember -AllProfiles
chroma linen
chroma import .\my-theme.tctheme.json
chroma undo
chroma uninstall
chroma validate .\my-theme.tctheme.json
```

`chroma linen` applies that theme. A bare slug is `chroma apply` when the name is a theme, and the same switches pass through. A name within two edits of a command or theme exits 2 and suggests that match, for example `Did you mean chroma apply linen?` When nothing is that close, the line is `chroma: Unknown command 'xyzzy'. Run chroma help to see commands.` On Windows PowerShell 5.1 that error is one line, without the CategoryInfo trailer.

`chroma apply ember -WhatIf` prints the plan and writes nothing. `chroma apply ember -Json` prints one JSON document and no ANSI color. `chroma` sets `$LASTEXITCODE` and returns. It does not call `exit`, because that would close the terminal.

```powershell
chroma apply harbor-night -Json
if ($LASTEXITCODE -ne 0) { throw "chroma failed: $LASTEXITCODE" }
```

From `pwsh -Command`, the process exit code stays 0 unless the script ends with `exit $LASTEXITCODE`.

The field contract is in [docs/theme-format.md](docs/theme-format.md). Every switch and JSON shape is in [docs/cli.md](docs/cli.md).

A theme is one strict JSON file (no comments, no trailing commas) with the extension `.tctheme.json`. The command-line name is `metadata.slug`, for example `harbor-night`.

New to themes? [Make your own theme](docs/make-a-theme.md) walks you through it in five minutes.

## Architecture

Chroma is a PowerShell script module (`CompatiblePSEditions` Desktop and Core, `PowerShellVersion` 5.1). Both editions share one theme library at `$env:LOCALAPPDATA\Chroma\themes\<slug>`. Theme files are data. Import validates them against the schema and never runs their contents. Import fails when the slug is already installed, unless `-Force` is passed.

Apply writes Windows Terminal `settings.json` in place, so JSONC comments and user edits survive, and writes every PowerShell profile (5.1 and 7). `-CurrentOnly` limits that write to the edition that ran the command. The scheme name is `Chroma - <metadata.name>`. By default that scheme is selected on the PowerShell profiles only. `-Profiles` names other Windows Terminal profiles, matched without regard to case, and `-AllProfiles` covers every profile listed in `settings.json`, including dynamic profiles from Git for Windows, WSL, and Azure, and profiles that are hidden. Those profiles get the color scheme only: the 16 colors, background, foreground, and cursor. They do not get the prompt, PSReadLine colors, or PSStyle. `profiles.defaults` is left unchanged, and the PowerShell profiles stay out of that extra set. The next apply updates that same set unless `-Profiles` or `-AllProfiles` is given again. `chroma undo` is the only way back to PowerShell-only. The previous `colorScheme` values live in `files[].entries`, not in `extraProfiles`. `chroma undo` and uninstall put each profile's previous `colorScheme` back, or remove the key when it was absent. A profile whose `colorScheme` changed later is left alone. Git Bash's own mintty window, outside Windows Terminal, is not supported yet. On Windows Terminal 1.16 or newer it also writes a window theme of that name and selects it with the global `theme` key. The tab row color applies to every Windows Terminal profile. Use `-NoWindowTheme` to leave it unchanged. If the terminal version cannot be confirmed, the window theme is skipped and is not guessed. That warning tells you to pass `-NoWindowTheme` to silence it. Chroma only replaces schemes and window themes it created. It never overwrites built-ins such as Campbell, or a scheme the user created. Windows Terminal reloads `settings.json` on its own when the file changes. Chroma also updates PSReadLine colors and the prompt function in the session that ran the command, so the theme shows up without opening a new tab. On PowerShell 7.2 and newer, apply sets PSStyle formatting colors to indexed ANSI sequences that follow the active Windows Terminal scheme. Directories are bold blue with no background. Table headers are bold in the scheme foreground. Error formatting uses the theme's PSReadLine `Error` color. Apply changes a PSStyle property only while that property still holds PowerShell's default value. `chroma undo` restores the recorded originals, including after a theme switch. Windows PowerShell 5.1 has no PSStyle variable, so apply skips that step. Theme strings are never interpolated into script.

`chroma undo` (`Restore-ChromaTheme`) reverts only the keys Chroma wrote. If `settings.json` has changed since apply, a hash check warns and Undo leaves the user's edits in place instead of restoring a whole-file backup.

Preview and list only read the theme. They do not change `settings.json` or the profile.

## Roadmap

1. **Theme format v1.** Schema, spec, examples, and CI.
2. **Chroma module.** The commands below, including tab completion on slugs, `-WhatIf`, and `-Json`.
3. **Later, out of scope.** An optional WinUI gallery, and sharing themes online.

## Commands

Tab completion offers installed slugs (`metadata.slug`), not display names.

| Command | Cmdlet | What it does |
| --- | --- | --- |
| `chroma list` | `Get-ChromaTheme` | Prints each theme on one line (slug, name, tone, 16-color swatch) with the description underneath. Dark themes come first |
| `chroma current` | `Get-ChromaCurrentTheme` | Shows which theme is applied |
| `chroma preview <slug>` | `Show-ChromaTheme` | Renders a tokenized sample session on the theme background, then a 16-color swatch. Does not apply |
| `chroma apply <slug>` | `Set-ChromaTheme` | Writes the scheme, a global window theme on Windows Terminal 1.16 or newer, and every PowerShell profile. `-CurrentOnly` writes only the current edition's profile. The tab row color applies to every profile. Use `-NoWindowTheme` to leave it unchanged. `-Profiles` and `-AllProfiles` also select the color scheme on other Windows Terminal profiles. Those profiles get the 16 colors, background, foreground, and cursor, not the prompt, PSReadLine, or PSStyle. `chroma <slug>` does the same when the slug is a theme. Updates PSReadLine, PSStyle formatting colors on PowerShell 7.2 and newer, and the prompt in this session |
| `chroma import <file>` | `Import-ChromaTheme` | Validates a `.tctheme.json` and copies it, plus any `assets/` directory, into the theme library. `-Force` replaces an existing slug |
| `chroma install` | `Install-ChromaModule` | Copies Chroma into the user module folders for Windows PowerShell 5.1 and PowerShell 7. Names only the editions it wrote. Leaves a Gallery install of the other edition as it is |
| `chroma uninstall` | `Uninstall-ChromaModule` | Undoes the theme, then removes both installed copies and Chroma's state. Keeps imported themes unless `-RemoveThemes` is set. Keeps backups of `settings.json` and your profiles unless `-RemoveBackups` is set. `-RemoveBackups` still keeps backups this uninstall just made. `install.ps1 -Uninstall` does the same theme and module removal. Does not delete the repository |
| `chroma undo` | `Restore-ChromaTheme` | Reverts only the keys Chroma wrote. Chroma stays installed. A hash mismatch warns and keeps later user edits. If Chroma is not on `PSModulePath`, undo warns before removing the profile line |
| `chroma validate <file>` | `Test-ChromaTheme` | Checks a theme file and explains what's wrong |
| `chroma help` | `chroma` | Lists every command |

`Set-ChromaTheme`, `Import-ChromaTheme`, `Install-ChromaModule`, `Uninstall-ChromaModule`, and `Restore-ChromaTheme` support `-WhatIf`. A dry run writes nothing and returns exit code 0.

`-Json` prints one JSON document and no ANSI color. Without `-Json`, a failure is one `chroma:` line on the error stream. On PowerShell 7, `2>$null` silences that line and `2>&1` captures it, and Chroma leaves `$ErrorView` unchanged. With `-Json`, stdout is a single object such as `{ "ok": false, "code": 2, "error": "..." }` and the error stream is left empty. Exit codes and the success documents are listed in [docs/cli.md](docs/cli.md).

| Exit code | Meaning |
| --- | --- |
| 0 | Success, including `-WhatIf` |
| 1 | Unknown slug, or no PowerShell profile in Windows Terminal |
| 2 | Unknown command, usage error, or the theme failed schema validation |
| 3 | Could not read or write `settings.json`, the PowerShell profile, or the theme library |

## Check the schema locally

```bash
pip install "check-jsonschema==0.38.2"
bash scripts/validate-themes.sh
```

That command validates every file under `themes/` and `examples/` against the schema, and checks those same files against the contrast bars.

The field-by-field contract is in [docs/theme-format.md](docs/theme-format.md).
