# Chroma command reference

Chroma is a PowerShell module for Windows PowerShell 5.1 and PowerShell 7. It styles PowerShell inside Windows Terminal. The classic console host is out of scope.

`chroma` is a proxy. It dispatches one subcommand and returns. It does not call `exit`. It sets `$LASTEXITCODE`. From `pwsh -Command` or `powershell -Command`, the process exit code stays 0 unless the script ends with `exit $LASTEXITCODE`.

```powershell
chroma apply ember -Json
if ($LASTEXITCODE -ne 0) { throw "chroma failed: $LASTEXITCODE" }
exit $LASTEXITCODE
```

Approved cmdlets do the same work. `chroma` is the short form.

| Command | Cmdlet |
| --- | --- |
| `chroma list` | `Get-ChromaTheme` |
| `chroma current` | `Get-ChromaCurrentTheme` |
| `chroma preview <slug>` | `Show-ChromaTheme` |
| `chroma apply <slug>` | `Set-ChromaTheme` |
| `chroma import <file>` | `Import-ChromaTheme` |
| `chroma install` | `Install-ChromaModule` |
| `chroma uninstall` | `Uninstall-ChromaModule` |
| `chroma undo` | `Restore-ChromaTheme` |
| `chroma validate <file>` | `Test-ChromaTheme` |

`chroma` with no command, and `chroma help`, print usage. A missing command is a usage error and exits 2. `help` exits 0.

A theme slug in place of a command applies that theme. `chroma linen` is `chroma apply linen`. `-Json`, `-WhatIf`, `-Force`, `-CurrentOnly`, `-NoWindowTheme`, `-Profiles`, and `-AllProfiles` pass through. An argument that is neither a command nor a theme exits 2. A name within two edits of a command or theme keeps the unknown-command text and names that match, for example `Did you mean chroma apply linen?` When nothing is that close, the line is `chroma: Unknown command 'xyzzy'. Run chroma help to see commands.` with the typed name in place of `xyzzy`, and there is no suggestion. On Windows PowerShell 5.1 that error is one line, with no CategoryInfo or FullyQualifiedErrorId trailer. A missing required argument and an extra argument are the same usage error and also exit 2. `$LASTEXITCODE` stays 2, the code in the table below. An unknown slug, such as `chroma apply missing-theme`, stays 1.

## Switches

| Switch | Commands | Effect |
| --- | --- | --- |
| `-Json` | all | One JSON document on the success stream. No ANSI color sequences. |
| `-WhatIf` | apply, import, install, uninstall, undo | Plan the change, write nothing, exit 0 when the plan is valid. |
| `-Uninstall` | install | Deprecated. `chroma install -Uninstall` warns and runs `chroma uninstall`. `install.ps1 -Uninstall` is the supported script form. |
| `-Confirm` | apply, import, install, uninstall, undo | Prompt before writing. |
| `-Force` | import, apply | Import: replace an installed slug. Without it, a collision exits 1. Apply: write the scheme even when `settings.json` has no PowerShell profile. |
| `-CurrentOnly` | apply | Update only the Windows Terminal profile and `$PROFILE` for the edition that is running. The tab row color still applies to every profile. |
| `-NoWindowTheme` | apply | Skip the Windows Terminal window theme. The color scheme is still written. |
| `-Profiles <name>` | apply | Also set the color scheme on these Windows Terminal profiles. Names match without regard to case. A name that matches nothing is a usage error and exits 2. The next apply keeps this set unless `-Profiles` or `-AllProfiles` is passed again. |
| `-AllProfiles` | apply | Also set the color scheme on every profile listed in `settings.json`, including dynamic profiles and hidden profiles. |
| `-RemoveThemes` | uninstall | Also delete imported themes under the Chroma home `themes` folder. Without it, uninstall keeps that folder. |
| `-RemoveBackups` | uninstall | Delete older backup files Chroma wrote under the Chroma home `backups` folder, and keep backups this uninstall just made. Other files there are left in place. It prints `Deleted 1 backup.` or `Deleted N backups.`, and `Kept 1 backup in '<path>'.` or `Kept N backups in '<path>'.` when some remain. Declining every backup prints only the kept line. `There were no backups to delete.` means there were no older backups, and it is printed before the line for backups this uninstall just made. That line is `Also kept the backup this uninstall just made.` or `Also kept the N backups this uninstall just made.` when a kept-count line was just printed, and otherwise `Kept the backup this uninstall just made, in '<path>'.` or `Kept the N backups this uninstall just made, in '<path>'.` A plain uninstall does not add that line. Without the switch, uninstall keeps that folder and prints where it is. When the backups folder is a link, the kept line says that path is a link. When that folder or the Chroma home is a link, `-RemoveBackups` does not follow it and says so. `-WhatIf` lists each backup it would delete, or the refusal line and no backups when the folder is a link. `-Confirm` asks once for the uninstall, then once per backup file. |

`-WhatIf` on an unknown slug, a schema failure, or a scheme name Chroma does not own still returns that error code. It does not turn a bad request into success.

When `Set-ChromaTheme`, `Restore-ChromaTheme`, or `Uninstall-ChromaModule` cannot restore an entry, it tries every entry and then writes one non-terminating error. The message is the first `chroma:` failure line. The retry line is `ErrorDetails.RecommendedAction`. PowerShell 7's default view hides that property, so print `$err.ErrorDetails.RecommendedAction`. `$?` is false and `$LASTEXITCODE` is 3. `-ErrorAction Stop` makes that record terminating, so `try/catch` can catch it. `Set-ChromaTheme` writes nothing when one tab fails. Other direct failures still throw terminating errors. An unknown slug does. So do `Test-ChromaTheme` and `Import-ChromaTheme` on a missing file. `chroma` sets `$LASTEXITCODE` and writes one `chroma:` line that includes the retry line. A failed per-tab undo through `chroma` adds 0 `$Error` records, while other errors add 1. On PowerShell 7 that line is a non-terminating error, so `2>$null` silences it and `2>&1` captures it, from the console and from a script file. `-ErrorAction SilentlyContinue`, `-ErrorAction Ignore`, and `$ErrorActionPreference = 'SilentlyContinue'` suppress that line the same way other cmdlets do. `-ErrorVariable` receives that one record and no internal exceptions. `-ErrorAction Ignore` does not add the record. `-ErrorAction Stop` and `$ErrorActionPreference = 'Stop'` do not throw. `chroma` prints that same one `chroma:` line, returns, and keeps the exit code. Exit codes stay the same. Chroma does not change `$ErrorView`. On Windows PowerShell 5.1, an error-stream record appends `CategoryInfo` and `FullyQualifiedErrorId`, so Chroma writes that same line to the host error output instead. Unknown commands and close matches use this path too. A cleanup failure is the multi-line exception to the one-line chroma: rule. The message keeps `Already done:` and each finished step on its own line. With `-Json`, `chroma` writes the error document and does not write to the error stream.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success, including a valid `-WhatIf` |
| 1 | Unknown slug, slug already installed, the generated scheme name belongs to someone else, or `settings.json` has no PowerShell profile (unless `-Force`) |
| 2 | Unknown command, missing command, missing required argument, extra argument, or the theme file failed validation, including duplicate keys, a BOM, or an asset that will not stay inside `assets/` |
| 3 | `settings.json`, the profile, the theme library, or a module install folder could not be read or written. UTF-16 `settings.json` is refused. `install.ps1` exits 3 on the same I/O errors. `chroma current` exits 3 when Chroma's saved state cannot be read or is not valid. The message is `chroma: Can't read Chroma's saved state in '<path>', so the current theme is unknown.` |

## Where themes come from

Later sources replace earlier ones when the slug matches.

1. `examples/*.tctheme.json` (`source` is `example`)
2. `themes/<slug>/<slug>.tctheme.json` (`source` is `bundled`)
3. The user library (`source` is `installed`)

The library is `$env:CHROMA_HOME\themes` when `CHROMA_HOME` is set, otherwise `$env:LOCALAPPDATA\Chroma\themes`, otherwise `~/.local/share/Chroma/themes`. `CHROMA_THEMES_PATH` and `CHROMA_EXAMPLES_PATH` override the bundled and example directories. Tests set these variables so they never touch a real Windows Terminal profile.

An installed theme wins over a bundled theme with the same slug. Apply does not require a previous import. Bundled themes and examples are already on the list.

## chroma list

`chroma list` prints one entry per theme, dark themes first and then light themes, sorted by slug inside each group. The entry is a marker, the slug, the name, the tone, and the 16-color swatch. When that row would be wider than the window, the swatch moves to the next line, indented two spaces. The description is indented under that and wraps on word boundaries. `*` marks the active theme. Property names are not colored.

```text
  ember           Ember           dark  [16 chips]
  Warm charcoal with amber and coral accents, like a fire burning low.

  glacier         Glacier         light [16 chips]
  Crisp cool white with slate ink and clear ice-blue accents.
```

Each chip is 3 cells wide with a 1-cell gap. The gap before `brightBlack` is two cells. One cell of each chip is a tick. The tick is `#141414` or `#F5F5F5`, whichever has higher contrast against that chip, so a black chip and a white chip both stay visible. The order is black, red, green, yellow, blue, purple, cyan, white, then the bright variants in that hue order. `#RGB` is expanded by doubling digits.

`Get-ChromaTheme` returns the same records as objects. Those objects, and `chroma list -Json`, contain hex colors and no escape sequences. The default format view prints the same slug, name, tone, and description layout and hides `Document`, `Path`, and the color dictionary.

When `[Console]::IsOutputRedirected` is true, the command is piped (`chroma list | Select-String ember`, or `chroma list > themes.txt`), or `$env:NO_COLOR` is set, the listing is plain text. Plain chips are hex codes, two rows of eight. Escape sequences are built with `[char]27`. Plain rows follow the same width rule: the swatch drops to the next indented line when the slug row would exceed the window.

`chroma list` takes no extra argument. It does not change Windows Terminal profiles. To put the color scheme on Git Bash, Command Prompt, WSL, or another profile, use `chroma apply -Profiles` or `chroma apply -AllProfiles`. Those profiles get the 16 colors, background, foreground, and cursor only, not the prompt, PSReadLine, or PSStyle. Git Bash's own mintty window, outside Windows Terminal, is not supported yet.

When the catalog is empty, `chroma list` exits 0 and prints `No themes found in '<themes folder>'. Reinstall Chroma to get the bundled themes back.` `-Json` is an empty `themes` array plus that sentence in `warnings`.

A theme file that starts with a UTF-8 BOM, is UTF-16 (with or without a BOM), or is not valid UTF-8 is skipped with `Skipped theme file '<path>' because it isn't saved as UTF-8 without a BOM.` The raw sentence is printed only with `-Verbose`. That skip is not an invalid-theme warning. `-Json` includes the skip line in `warnings`.

```json
{
  "ok": true,
  "code": 0,
  "themes": [
    {
      "slug": "ember",
      "name": "Ember",
      "author": "Rael Helman",
      "version": "1.0.0",
      "description": "Warm charcoal with amber and coral accents, like a fire burning low.",
      "tone": "dark",
      "source": "bundled",
      "path": "C:\\src\\Chroma\\themes\\ember\\ember.tctheme.json",
      "preset": "pathAndBranch",
      "scheme": "Chroma - Ember",
      "colors": { "background": "#1A1311", "foreground": "#F1E3D3" }
    }
  ]
}
```

`colors` includes every scheme color the file defines. List does not write `settings.json`, the profile, or PSReadLine options.

## chroma current

`chroma current` (`Get-ChromaCurrentTheme`) reads the active slug from Chroma's saved state, the same value `chroma list` marks with `*`. It prints one line: the slug, the display name, and the tone, separated by two spaces, with no swatch.

```text
ember  Ember  dark
```

The name and tone come from that theme's file. An installed copy is used before the bundled theme, and the bundled theme before an example. `chroma current` parses that one file. It does not hash or parse the rest of the catalog. It does not write the state file, `settings.json`, or the profile. The line has no escape sequences, including when `NO_COLOR` is set or the command is piped.

When no theme is applied, before the first apply or after `chroma undo`, it prints `No Chroma theme is applied. Run chroma list to pick one.` and exits 0. When the saved slug's file is no longer installed, it prints the slug plus ` (its theme file is no longer installed)`, for example `ember (its theme file is no longer installed)`, and exits 0. When that file is still there but cannot be read, it prints `ember (its theme file couldn't be read)` and exits 0. A UTF-8 BOM, UTF-16, or any other encoding skip uses that same short sentence. When the file does not parse, or it fails the schema, it prints `ember (its theme file isn't a valid theme)` and exits 0. Neither line includes a name or a tone. `-Verbose` prints the raw read error or the parser or schema text.

`-Json` is `ok`, `slug`, `name`, and `tone`. With nothing applied, `slug`, `name`, and `tone` are null. A missing theme file keeps the slug, sets `name` and `tone` to null, and adds that same sentence to `warnings`. A file that exists but cannot be read or is not a valid theme keeps the slug, sets `name` and `tone` to null, and adds `Skipped theme file '<path>' because it couldn't be read.` or `Skipped theme file '<path>' because it isn't a valid theme. For details, run chroma validate '<path>'.` `chroma list` uses `Skipped theme file '<path>' because access was denied.` when that file cannot be read because access was denied, and `Skipped theme folder '<path>' because access was denied.` when the theme folder cannot be listed. An encoding skip, including a UTF-8 BOM, UTF-16 with or without a BOM, or invalid UTF-8, uses `Skipped theme file '<path>' because it isn't saved as UTF-8 without a BOM.` and does not include the raw detail.

`chroma current -Verbose`, when Windows PowerShell 5.1 and PowerShell 7 have different Chroma versions installed beside the same state, also prints `Windows PowerShell 5.1 has Chroma <a> and PowerShell 7 has Chroma <b>. To match them, run chroma install from PowerShell 7.` A missing build or revision counts as 0, so `1.0` and `1.0.0` are the same version. `-Json` puts that sentence in `warnings`. The exit code stays 0.

```json
{ "ok": true, "slug": "ember", "name": "Ember", "tone": "dark" }
```

```json
{ "ok": true, "slug": null, "name": null, "tone": null }
```

A state file that cannot be read, or that is not strict JSON, prints `chroma: Can't read Chroma's saved state in '<path>', so the current theme is unknown.` and exits 3. A saved slug that is not a theme id (lowercase letters, digits, and single hyphens), including an escape sequence or a path, is the same unreadable state. An empty `activeSlug`, or a value that is not text, such as a number, is the same unreadable state. A missing `activeSlug`, or a JSON null, means no theme is applied. `chroma current` does not print that value and does not build a path from it. `-Json` uses that same line as `error`. An extra argument is a usage error and exits 2.

## chroma preview

`chroma preview <slug>` paints a canned session in the theme's colors. It does not apply the theme, run `git`, or run a failing command. The painted location is `C:\dev\terminus-chroma`. `pathAndBranch` uses the canned branch `main`.

Every sample line is painted with the theme background. A line wider than the window is split into pieces narrower than the window. Each piece restores the theme background, erases to the end of the line, and resets, so a selection or list-prediction background stops at its text and the next prompt does not keep the theme background.

The prompt uses the theme foreground for `PS`, the path, the brackets, and `>`. `pathAndBranch` shows the branch in cyan with a space before the chevron: `[main] >`. Directory mode bits (`d----`, `-a---`) use `brightBlack`. Preview does not emit SGR 39. A command line is tokenized with `prompt.psReadLine.colors`. A token the theme omits (Paper Lantern has no `InlinePrediction`) falls back to a palette slot: command to blue, parameter to cyan, string to green, variable to purple, operator to foreground, number to yellow, comment and inline prediction to brightBlack, and error to red. The sample also includes a comment, a git status (staged in green, modified in red), a short directory listing, a selection of the theme slug, a list-prediction row for `chroma preview <slug>`, and this error line, which fits in 80 columns:

```text
Get-Nope : The term 'Get-Nope' is not recognized.
```

The footer is the display name, `chroma apply <slug>`, the tone, the background hex, the foreground hex, and the contrast ratio. A footer wider than the window continues on the next painted row, breaking on word boundaries so every word stays whole and no footer row is wider than the window. Under that are labeled chips (slot name and hex), wrapped so the row stays within the window, and the preview ends with the 16-color swatch strip. When the window is at least 64 columns, the colored strip is one row of sixteen chips. A narrower window splits it into two rows of eight, the normal colors and then the bright colors, each 32 cells wide. Below 32 columns each of those rows is cut at the window edge.

Plain output follows the same rules as `chroma list`: a redirected stream, a pipeline, or `NO_COLOR` prints the text with no escape sequences. At 63 columns or more, the plain swatch is two rows of eight hex colors, the normal slots and then the bright slots, so neither row wraps in an 80-column window. Below 63 columns it prints four hex codes per row, in this order: normal 0-3, normal 4-7, bright 0-3, bright 4-7. Below 32 columns that text is cut at the window edge.

```json
{
  "ok": true,
  "code": 0,
  "slug": "ember",
  "name": "Ember",
  "tone": "dark",
  "preset": "pathAndBranch",
  "scheme": "Chroma - Ember",
  "samples": {
    "prompt": {
      "preset": "pathAndBranch",
      "lines": ["C:\\src\\chroma main >"],
      "foreground": "#F1E3D3",
      "background": "#1A1311"
    },
    "gitStatus": [
      { "path": "src/Ready.ps1", "state": "staged", "color": "#A8DC8F" },
      { "path": "src/Theme.ps1", "state": "unstaged", "color": "#E55B4C" }
    ],
    "error": {
      "text": "Get-Nope : The term 'Get-Nope' is not recognized.",
      "color": "#FF8A78"
    }
  }
}
```

Without `-Json`, the same samples are written with truecolor ANSI. Unknown slug:

```json
{ "ok": false, "code": 1, "error": "chroma: Theme 'missing' was not found." }
```

## chroma apply

`chroma apply <slug>` writes a Windows Terminal color scheme named `Chroma - <metadata.name>` and points PowerShell profiles at it. It also updates PSReadLine colors, PSStyle formatting colors on PowerShell 7.2 and newer, and the prompt in the current session.

Settings files, when they exist:

- `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json`
- `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json`
- `%LOCALAPPDATA%\Microsoft\Windows Terminal\settings.json`

`CHROMA_SETTINGS_PATH` selects one file, which is how tests avoid the real terminal. The edit keeps comments, trailing commas, and user formatting. A new key is inserted after an end-of-line comment, and the comma is placed before that comment. Chroma does not round-trip the file through `ConvertFrom-Json`. Before it writes `settings.json`, it parses the result again. If that text is not valid JSONC, it writes nothing and exits 3 with `chroma: Didn't change '<path>', because the edit would have left Windows Terminal unable to read it.` If that path is a folder, or any recorded settings file is now a folder, apply, undo, and uninstall exit 3 and report `chroma: Can't read '<path>' because it's a folder, not a file.` Apply stops before it writes, and the saved state is left unchanged.

Chroma creates or replaces only schemes it owns. Built-in schemes stay untouched. A user scheme whose name is exactly `Chroma - <metadata.name>` stops the apply. `settings.json` and the profile are left as they were, and no backup is written.

PowerShell profiles are the inbox profile named `Windows PowerShell` (or its well-known guid) and the profile whose source is `Windows.Terminal.PowershellCore`, when those entries already exist. Apply does not create a profile entry. By default it does not change Command Prompt, Git Bash, WSL, or any other profile. If neither PowerShell profile is present, apply writes nothing and exits 1, unless `-Profiles` or `-AllProfiles` selected another profile. `-Force` still writes the color scheme and adds a warning.

`-Profiles` sets `colorScheme` on the named profiles in addition to the PowerShell profiles. Matching ignores case, so `git bash` selects `Git Bash`. Chroma remembers the settings file each extra tab was picked from. `-Profiles` keeps saved tabs from a settings file that is not found this session but is still on disk, so switching back re-themes them, and undo or uninstall restores them. A later apply matches that tab by guid inside that file, so renaming it keeps the theme and undo restores the renamed tab. When one settings file lists two tabs with the same guid, Chroma tracks each tab by its position in that file, and by guid plus name when the position no longer matches, so apply and undo update every tab they touched. A profile in another file that shares the guid and uses a different name stays as it is, and Chroma does not mention it. Saved state from an older version has no file. Chroma themes that name in each settings file where the name matches, then remembers that file. It does not follow the guid into a different tab or a different file. `-AllProfiles` still themes every profile in each file, including dynamic profiles that have a `source` (Git for Windows, WSL, and Azure Cloud Shell) and profiles with `"hidden": true`. A name has to match in one settings file. Stable and Preview are searched together, and the available-profile list names each profile once, in the order of the first file it appears in. `profiles.defaults` is never changed. PowerShell profiles are not part of this extra set, so `-CurrentOnly` still limits the PowerShell edition. A background image, font, opacity, acrylic, and cursor shape stay on the PowerShell profiles. Other shells get the color scheme only, which is the 16 colors, background, foreground, and cursor color. They do not get the PowerShell prompt, PSReadLine colors, or PSStyle. Git Bash's own mintty window, outside Windows Terminal, is not supported yet.

A `-Profiles` name that matches nothing is a usage error and exits 2. The message lists the profiles listed in `settings.json` and, when the typed name is within two edits of one of them, suggests that name. Passing `-Profiles` and `-AllProfiles` together is the same usage error. Chroma remembers which extra profiles the next apply updates (`extraProfiles`). The `colorScheme` each had before is `priorText` on that profile's entry in `files[].entries`, not in `extraProfiles`. The next apply updates that same set. Pass `-Profiles` or `-AllProfiles` again to replace the set. Applying without those switches keeps it. `chroma undo` is the only way back to PowerShell-only. A profile that has since been removed is left out, including a hand-deleted duplicate that shared its guid with a tab that is still there. With one settings file, that apply prints only `Profile '<tab>' is no longer in settings.json, so this apply left it out.` When more than one settings file is in play, the line names the app: `Profile '<tab>' is no longer in Windows Terminal's settings.json, so this apply left it out.` or `Profile '<tab>' is no longer in Windows Terminal Preview's settings.json, so this apply left it out.` A path Chroma cannot tie to either app keeps the one-file wording. The tab is dropped from the saved set, so the next apply says nothing about it, and undo has nothing to restore for it. A profile whose settings file is missing from disk is left out as well, and that file is left unchanged. A recorded file that is still on disk is restored, including when this session's settings path no longer points at it. Apply prints `Profile '<tab>' was in Windows Terminal's settings.json, which is no longer there, so this apply left it out.` or `Profile '<tab>' was in Windows Terminal Preview's settings.json, which is no longer there, so this apply left it out.` Undo prints the same line ending in `so undo left it out.` Uninstall prints it ending in `so uninstall left it out.` A path Chroma cannot tie to either app, such as `CHROMA_SETTINGS_PATH`, keeps `Profile '<tab>' was in a settings.json that's no longer there, so this apply left it out.` with those same undo and uninstall endings. Each line is printed once, and the tab is dropped. A recorded file that is still on disk is left in the saved state when this session's discovery does not return it, and that apply does not say the file is gone. A recorded path that is now a folder stops that apply before anything is written. The saved state is left unchanged, and apply exits 3 with `chroma: Can't read '<path>' because it's a folder, not a file.` A record is dropped only when the path is not on disk at all. `chroma undo` and uninstall restore each saved value, or remove the key when it was absent. If that profile's `colorScheme` was edited after apply, the tab is left as it is. With one settings file, or a path Chroma cannot tie to either app, that line is `Left the '<tab>' tab's colors as they are, because they were changed after Chroma set them.` When more than one settings file is in play, the line names the app: `Left the '<tab>' tab in Windows Terminal as it is, because its colors were changed after Chroma set them.` or `Left the '<tab>' tab in Windows Terminal Preview as it is, because its colors were changed after Chroma set them.` Undo and uninstall print that same first line. Switching themes does the same and drops that tab from the saved set. Plain text then prints:

```
To theme it again, run:
  chroma apply moss -Profiles 'Git Bash'
```

The command is on its own line, indented two spaces, and is not wrapped. `-Json` keeps the hint as one string: `To theme it again, run: chroma apply moss -Profiles 'Git Bash'`.

`-CurrentOnly` uses Windows PowerShell when the session is desktop (`PSEdition Desktop`, Windows PowerShell 5.1, or `CHROMA_EDITION=Desktop`). Otherwise it uses PowerShell 7. The tab row color still applies to every profile.

On Windows Terminal 1.16 or newer, apply also writes a window theme named `Chroma - <metadata.name>` and sets the global `theme` key to it. The tab row color applies to every Windows Terminal profile. Use `-NoWindowTheme` to leave it unchanged. That skip is not a warning.

`settings.json` does not record the Windows Terminal version. Chroma reads the install that owns the settings file. Stable (`Microsoft.WindowsTerminal`) and Preview (`Microsoft.WindowsTerminalPreview`) are detected separately, so one install's version is never used for the other.

A packaged install is checked in this order:

1. The current user's package registrations at `HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages`. Each subkey is a package full name, `Name_Version_Architecture_ResourceId_PublisherId`. This key does not require an administrator. Listing `%ProgramFiles%\WindowsApps` does, and a normal install cannot read it. While an update is registered, the same install kind may list more than one version. If every listed version is 1.16 or newer, Chroma uses the highest. If any listed version is older than 1.16, that registry result is unknown.
2. A running `WindowsTerminal` process, using `FileVersionInfo` of its executable path, when that path belongs to the same package as the settings file. Access errors are ignored.
3. The package folder name under `%ProgramFiles%\WindowsApps`, when that directory can be listed. `AppxManifest.xml` Identity Version must agree when the manifest can be read.
4. `Get-AppxPackage`, with an eight-second timeout. PowerShell 7 starts `powershell.exe -NoProfile` for this call. The compatibility layer can run longer than the timeout, so PowerShell 7 does not call `Get-AppxPackage` in-process. Windows PowerShell 5.1 calls it directly.

An unpackaged install uses the file version of `WindowsTerminal.exe` or `wt.exe`, and ignores the Store alias under `WindowsApps`.

A confirmed version of 1.16 or newer is stored in Chroma's state as `terminalVersions`, keyed by the settings path and the install kind (`stable`, `preview`, or `unpackaged`), with the source that produced it. Later applies reuse that entry for seven days. An unknown result is not stored, and neither is a version older than 1.16, so installing or upgrading Windows Terminal is picked up on the next apply. When a fresh detection succeeds with a different version, the cache entry is replaced. `chroma undo` keeps the cache.

When the version cannot be confirmed, apply skips the window theme, warns, and does not guess. The warning tells you to pass `-NoWindowTheme` to silence it. The color scheme is still written. `-Json` includes `version` and `source` on each `windowTheme.results` entry when detection succeeded. `CHROMA_WT_VERSION` overrides detection. It must be `Major.Minor.Build` or `Major.Minor.Build.Revision`. An unparseable value does not fall through to detection, and that override is not cached.

The global `theme` key is replaced when it is missing, a built-in (`system`, `light`, `dark`, `legacySystem`, `legacyLight`, `legacyDark`), or a Chroma theme this install owns. A theme name the user defined, or a value that is not a theme name, is left unchanged and apply warns. If `themes` already contains `Chroma - <metadata.name>` and Chroma did not create that entry, the window theme is skipped with a warning. That skip does not fail the apply the way a scheme-name collision does. Chroma never overwrites a theme entry it does not own.

The profile file gets one line. When `Chroma` is already on `PSModulePath` the line uses the module name, so moving the install does not break the next session. When it is not, the line uses the absolute path of `Chroma.psd1`, and apply prints one tip: run `.\install.ps1` or `chroma install`. A folder under `Modules\Chroma` counts when its name parses as a `[version]`, the same rule PowerShell uses, and that folder contains `Chroma.psd1`. `Modules\Chroma\Chroma.psd1` counts too. Nothing else counts. A leftover `.1.0.0.bak-*` folder, a `.tmp-*` folder, or a folder such as `old`, does not count even when it still holds a manifest, so apply keeps the path import and undo still warns. The install self-check resolves every directory in the path, including a symlinked `Modules` folder, so the running copy is recognized when this session imported it through the real target. `-PassThru` with `-ErrorAction SilentlyContinue` means a missing module does not run `Import-ChromaSession` and does not write an error.

`chroma install` and `install.ps1` copy this module into `<Documents>\WindowsPowerShell\Modules\Chroma\<version>` and `<Documents>\PowerShell\Modules\Chroma\<version>`. Documents is `[Environment]::GetFolderPath('MyDocuments')`. The version folder comes from `Chroma.psd1`. Bundled themes are copied inside that folder. The copy does not need an administrator. The new folder is staged beside the current one and swapped in only after `Chroma.psd1` and the themes are present. `install.ps1` always copies from the repository. `chroma install`, when this session loaded the installed copy, leaves that copy in place and names only the editions it wrote. The running copy is called out separately, for example `Installed for Windows PowerShell 5.1. PowerShell 7 already has version 1.0.0 (running copy).` The edition name comes from the path that was requested, so a symlinked `Modules` folder still counts as Windows PowerShell or PowerShell 7. The update line is chosen in this order. Recognized `PSGetModuleInfo.xml` beside the running manifest: `PSRepositoryItemInfo` or `PackageManagementProvider` says `To update, run Update-Module Chroma.` Otherwise `PSResourceGet.UtilClasses` says `To update, run Update-PSResource Chroma.` The bare name `PSResourceGet` does not. A link, reparse point, directory, FIFO, or other non-file is not opened. A hard link is a regular file and is read. A regular file is opened read-only, shared, and only the first 64 KB is used. `Import-Clixml` is not used. XML that is present but unrecognized, oversized, linked, or unreadable says `To update, run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module.` Otherwise `.chroma-copied-from.json` is read the same way, capped at 4 KB. `ConvertFrom-Json` is the only parser, `kind` is accepted only as a JSON string, and the marker is never dot-sourced. `psresourceget` says `To update, open <edition> and run Update-PSResource Chroma, then chroma install.` `powershellget` says `To update, open <edition> and run Update-Module Chroma, then chroma install.` `gallery` says `To update, open <edition> and run Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module, then chroma install.` `<edition>` is `PowerShell 7` when the marker's `edition` is `Core`, and `Windows PowerShell 5.1` when it is `Desktop`. `git` says to run `git pull` in the Terminus-Chroma folder and then `.\install.ps1`. `other`, or an unknown, malformed, non-string, linked, or oversized marker, says `To update, get the latest Chroma the same way you got this copy, then run chroma install.` With no XML and no marker, a repository root, meaning `.git` directly beside `install.ps1` and `Chroma/`, says to run `git pull` and then `.\install.ps1`. A `.git` farther up does not. Anything else uses that same-way line. `install.ps1`, and `chroma install` from a git checkout or a git marker, write `.chroma-copied-from.json` with kind `git` into every edition folder they write, including the current edition. An optional `source` string is the clone path for display only and is never executed. `chroma install` writes kind `psresourceget` or `powershellget` when the source has recognized XML, and the marker records this session's edition, so the copy says to open that edition and run `Update-PSResource Chroma` or `Update-Module Chroma`, then `chroma install`. The source folder still has that XML, so its own update line stays `Update-PSResource` or `Update-Module`. XML that is present but unrecognized is kind `gallery`, and that copy names both tools. Anything else that is not git is kind `other`, and only that unknown source says to get the latest Chroma the same way you got this copy. An edition that is not the running copy, and whose module folder already holds recognized Gallery XML in any version folder, is left byte-identical. The running copy keeps its `(running copy)` note and its own update line. The line is `Left <edition>'s copy of Chroma as it is, because it was installed from the PowerShell Gallery. To update it, open <edition> and run <update command>.` The update command is `Update-PSResource Chroma`, `Update-Module Chroma`, or `Update-PSResource Chroma, or Update-Module Chroma if you installed it with Install-Module`. `-Json` also puts that line in `warnings`. Copying a Gallery install into the other edition does not copy `PSGetModuleInfo.xml` or any `InstalledScriptInfos`. The marker is not in the built package. Neither `Update-Module` nor `Update-PSResource` updates an `install.ps1` copy, and they do not update each other's installs. After either Gallery update, run `chroma install` again so Windows PowerShell 5.1 matches. A finished install says to open a new tab and run `chroma list`. A failed copy or folder write stops at the first error, names that path, leaves the previous install in place, and exits 3. `install.ps1` exits 3 for the same I/O errors.

When apply writes a Windows PowerShell 5.1 profile line and Windows PowerShell 5.1 cannot load Chroma by name, it prints `Windows PowerShell 5.1 tabs won't get this theme's prompt colors until you run chroma install.` The search is Documents\WindowsPowerShell\Modules, `$env:ProgramFiles\WindowsPowerShell\Modules`, and `$env:windir\System32\WindowsPowerShell\v1.0\Modules` (`$env:SystemRoot` when `windir` is unset). A `Chroma.psd1` in that folder, or in a version subfolder, counts. The reminder stays quiet inside Windows PowerShell 5.1 itself. Chroma shows this reminder once, and again after `chroma undo` or `chroma uninstall`. The fact that the line was shown is stored in the state file until undo or uninstall replaces that state. `-Json` puts the sentence in `warnings`. The exit code does not change.

`chroma uninstall` (`Uninstall-ChromaModule`) undoes the applied theme first, including the window theme, PSReadLine and PSStyle state, and the profile line. If nothing was applied, that step is skipped. It then removes the installed module folders for both editions. The repository checkout is never deleted. Removing the copy this session loaded is safe, because the session keeps it in memory, and uninstall says so. Chroma's state file is removed only after the undo succeeds. If `settings.json` is a folder, uninstall stops with exit code 3 and reports `chroma: Can't read '<path>' because it's a folder, not a file.` `chroma uninstall -WhatIf` stops with that same error and exit code 3, and it does not print a plan. If the undo cannot restore a file, for example because `settings.json` cannot be read, or because Chroma couldn't read it as JSON, undo fails and uninstall stops with exit code 3. The error is `Could not restore '<path>' because it could not be read.` or `Could not restore '<path>' because Chroma couldn't read it as JSON.` Uninstall adds `The installed module was left in place.` `chroma undo` does not. The module folders and the state file stay. If one tab or color scheme cannot be restored, uninstall prints the same per-entry errors as `chroma undo`, except the retry line is `chroma: Run chroma uninstall again to retry it.`, and it does not print the success line. Running uninstall again prints those errors again and exits 3. An unparseable `settings.json` warns once: `Left settings.json unchanged because Chroma couldn't read it as JSON.` That warning is also in `-Json` `warnings`. Imported themes in the Chroma home `themes` folder are kept. When a theme was undone, uninstall then prints `Chroma and its theme are gone. Your terminal is back to how it was.` When the terminal was already back to how it was, it prints `Chroma is uninstalled. Your terminal was already back to how it was, so its settings weren't changed.` That covers a theme that was never applied and a theme that was undone earlier. When themes were kept, it also prints `Your N imported themes are still in <path>. Reinstall anytime to use them, or run chroma uninstall -RemoveThemes to delete them too.` One theme uses the singular. `-RemoveThemes` deletes that folder too, and `-Json` reports `keptThemes`, `themesPath`, and `removedThemes`. Settings backups under the Chroma home `backups` folder are kept. Uninstall then prints `Kept Chroma's backups of settings.json and your PowerShell profiles in '<path>'. Delete that folder if you don't need them.` When the backups folder is a link, a plain uninstall prints `Kept Chroma's backups of settings.json and your PowerShell profiles in '<path>', which is a link to another location.` `-RemoveBackups` deletes only the older regular files in that folder whose names match the backups Chroma writes, except files the user declined. Backups this uninstall just made are kept and are not counted in Deleted or Kept. Prompts happen before any change: one `ShouldProcess` for the uninstall, then one per backup. Declining the uninstall prints `Didn't uninstall Chroma. Nothing was changed.` and changes nothing. With `-Json` that is `ok` true, `cancelled` true, and that sentence in `messages`. `[A] Yes to All` stops further backup prompts. Internal file operations do not prompt. A host that cannot prompt, or a prompt that runs out of input on the uninstall prompt, is a decline of the uninstall and changes nothing. Running out of input during the per-backup prompts declines the remaining backups. The uninstall finishes and prints the normal kept line, with no extra wording about the end of input. Undo has already succeeded before the deletes, so deleting the backups that were approved is intended. Declining every prompted backup deletes none of them. The backups this uninstall just made are not in that prompt and are not deleted. Declining every older backup prints only `Kept 1 backup in '<path>'.` or `Kept N backups in '<path>'.` and then the line for backups this uninstall just made. Approving at least one deletes every older matching file that was not declined. It then prints `Deleted 1 backup.` or `Deleted N backups.`, and the kept line when any remain. `There were no backups to delete.` means there were no older backups, and it is printed before the line for backups this uninstall just made. Any other file is left in place, and `-WhatIf` does not list it. After the deletes, an empty backups folder is removed, and never through a link. `-Json` puts these lines in `messages` and adds `removedBackups`, an object with `count` and a `paths` array, when the backups were not refused because of a link. When the backups folder itself is a link, `-RemoveBackups` does not follow it. Uninstall finishes, the backups stay, and it prints `Didn't delete the backups in '<path>', because that folder is a link to another location.` When the Chroma home is the link, it prints `Didn't delete the backups in '<backups path>', because '<chroma home>' is a link to another location.` Those refusal lines have no `chroma:` prefix. In `-Json` they are in `messages` and in `warnings`, and the exit code is unchanged. `-WhatIf` prints the same line and lists no backups. The count line is not printed in that link case. `install.ps1 -Uninstall` does the same theme and module removal and accepts `-RemoveThemes`. `chroma install -Uninstall` is deprecated and warns before doing that same uninstall. During uninstall, the undo warning that says to run `chroma install` first is not printed. `chroma undo` is unchanged: it removes only the theme, and Chroma stays installed. When Chroma is not on `PSModulePath`, `chroma undo` still warns before it removes the profile line.

`chroma undo` removes the profile line. When Chroma is not on `PSModulePath`, undo warns first: new tabs will not know `chroma` until you run `chroma install` or import `Chroma.psd1` by its full path. When Chroma is installed, undo ends by confirming that the theme is removed and `chroma` is still available in new tabs. If restoring one tab throws an I/O or JSON error, undo still restores the others, prints `chroma: Couldn't restore the '<tab>' tab, so it was left as it is.`, then `chroma: Run chroma undo again to retry it.`, and exits 3. A tab whose name is missing, empty, or a placeholder such as `profile` prints `chroma: Couldn't restore a tab, so it was left as it is.` A color scheme that cannot be removed prints `chroma: Couldn't remove the '<scheme>' color scheme, so it was left in settings.json.` A scheme with that same kind of name prints `chroma: Couldn't remove a color scheme, so it was left in settings.json.` A named window theme prints `chroma: Couldn't remove the '<name>' window theme, so it was left in settings.json.` A window theme with no name prints `chroma: Couldn't remove Chroma's window theme, so it was left in settings.json.` Calling `Restore-ChromaTheme`, `Set-ChromaTheme`, or `Uninstall-ChromaModule` directly writes one error whose message is the first of those lines. The retry line is that record's recommended action. `-ErrorAction Stop` can catch it, and `$?` is false. `chroma undo`, `chroma apply`, and `chroma uninstall` still print the retry line in that same error and do not add a record to `$Error`. `-Json` keeps those errors, including the retry line, and any warnings from the undo. That tab and the scheme it still names stay in the saved state, so `chroma current` still shows the applied theme. `-Verbose` prints the raw error. A programming error is not turned into that line.

```powershell
if (Import-Module Chroma -PassThru -ErrorAction SilentlyContinue) { Import-ChromaSession } # chroma:active
```

A later apply replaces an older marked line, including `Import-Module Chroma -ErrorAction SilentlyContinue; Import-ChromaSession # chroma:active`, and records the new line and file hash. Undo removes the line only when both still match that record.

When apply creates a profile file, the state file records `created`, the file's hash, `size` in bytes, and `writtenAt` (the UTC last-write time in ticks) after the write. A later apply keeps that creation record and records the new hash, size, and `writtenAt`, so undo after a theme switch still deletes the file when the latest write is intact. Undo deletes that file only when `created` is true, the size and last-write ticks still match, the hash matches, and removing Chroma's line leaves the file empty or only a BOM. State from before that record, and a file the user wrote to even when it is empty now, is never deleted. The line is removed and the file stays.

A new Windows PowerShell profile is created as UTF-8 with a BOM. An existing profile keeps the BOM it already had. Writes go to a temporary file in the same directory and then replace the target. If a write fails, Chroma restores the files it already changed, deletes images copied for that apply, removes a new state file, and exits 3. The message says that no changes were written.

Switching themes does not forget the original terminal. Apply restores the previous theme's keys in memory first, then writes the new theme on top of that original baseline. If that restore cannot update a tab, apply writes nothing and prints `chroma: Couldn't update the '<tab>' tab, so it still has the previous theme.` and `chroma: Run chroma apply <slug> again to retry it.`, then exits 3. A tab whose name is missing, empty, or a placeholder such as `profile` prints `chroma: Couldn't update a tab, so it still has the previous theme.` A refused settings write leaves no Chroma backup. `chroma undo` after `ember` then `cyberpunk` puts back the settings, profile, PSReadLine colors, PSStyle formatting colors, and window theme from before the first apply. A Chroma window-theme entry left behind by the earlier theme is removed. If `theme` was missing before Chroma, undo removes the key. It does not write `"dark"`.

`CHROMA_PROFILE_DESKTOP` and `CHROMA_PROFILE_CORE` override the two profile paths.

Appearance keys that the theme sets are written onto those profiles. Omitted keys are left alone. A background image is copied next to the terminal state. Packaged installs get `ms-appdata:///Local/chroma/<slug>/<file>`. Unpackaged installs get an absolute path under the settings directory. Remote URLs are never written.

PSReadLine `#RRGGBB` needs version 2.0.0. Prediction colors need 2.2.0. `chroma apply` warns, skips the keys that version cannot set, and tells you to run `Install-Module PSReadLine -Scope CurrentUser -Force`. `Import-ChromaSession` skips those keys without a warning, so a new tab stays quiet. When a token hex matches one of the theme's 16 palette colors, the match is case-insensitive and `#RGB` is expanded to `#RRGGBB`, and the sequence is an indexed SGR code: `30`–`37` or `90`–`97` for foreground, and `40`–`47` or `100`–`107` for a background token that hits a slot. A slot wins over the default colors. A text color that is not one of those 16 but equals `colors.foreground` is `ESC[39m`. A fill that is not one of those 16 but equals `colors.background` is `ESC[49m`. A text color that equals the background stays 24-bit `38;2`, and a fill that equals the foreground stays 24-bit `48;2`. `Selection` and `ListPredictionSelected` are fills, so they follow the fill rule. Any other hex stays 24-bit, including an imported theme whose tokens are not palette colors. Previews and swatches stay 24-bit so they show the file's exact hex. The same sequences are used on Windows PowerShell 5.1 and on pwsh. The Windows Terminal scheme is still applied.

Prompt presets are `classic`, `twoLine`, and `pathAndBranch`. The templates live in the module. `pathAndBranch` reads the branch with a fixed `git rev-parse`. If `$LASTEXITCODE` was unset, it is removed again; otherwise the previous value is restored. If the themed prompt throws, the function returns `PS <location>> ` with no color instead of letting PowerShell replace it with bare `PS>`. The prompt path and the `>` both use the foreground sequence, and the branch color (`cyan`) is text and uses the same rule: an indexed code when the hex is a palette slot, `ESC[39m` when it equals `colors.foreground` and is not a slot, and 24-bit otherwise. A prompt color that equals `colors.background` stays `38;2`.

Human-readable messages and warnings from apply, undo, install, and uninstall wrap on word boundaries to the host's window width. A backticked span stays whole, and so does a command such as `Install-Module PSReadLine -Scope CurrentUser -Force`. A token longer than the width is placed on its own line. When the host does not report a width, the text is not wrapped. `-Json` is not wrapped.

When apply changes `metadata.tone` from the theme recorded in state (`activeSlug`), it prints `Tip: run cls to clear text drawn in the previous theme's colors.` `-Json` adds `clearTip` with that sentence and does not print the line. The tip is omitted when the tone stays the same, and on the first apply.

On PowerShell 7.2 and newer, apply also sets PSStyle formatting colors in the current session. `Import-ChromaSession` sets them again when a new session loads the profile line. The sequences are indexed ANSI colors, built in the module with `[char]27`, so they track the Windows Terminal scheme that apply just selected. The theme file has no PSStyle keys. `FileInfo.Extension` is left as it is.

| Property | Sequence | What it colors |
| --- | --- | --- |
| `FileInfo.Directory` | `ESC[1;34m` | Directories. Bold blue, no background |
| `FileInfo.SymbolicLink` | `ESC[36m` | Symbolic links. Cyan |
| `FileInfo.Executable` | `ESC[32m` | Executables. Green |
| `Formatting.TableHeader` | `ESC[1;39m` | Table headers. Bold scheme foreground |
| `Formatting.FormatAccent` | `ESC[1;34m` | Format accents. Bold blue |
| `Formatting.Warning` | `ESC[33m` | Warning messages. Yellow |
| `Formatting.Error`, `Formatting.ErrorAccent` | indexed or `ESC[39m` | The theme's PSReadLine `Error` color. Error is text, so a palette slot is an indexed code and a match on `colors.foreground` is `ESC[39m`. A match on `colors.background` stays `ESC[38;2;R;G;Bm`. Bright red `ESC[91m` when that color is absent or not hex |
| `Formatting.Verbose` | `ESC[36m` | Verbose messages. Cyan |
| `Formatting.Debug` | `ESC[90m` | Debug messages. Bright black |

Apply reads each property and writes a new sequence only when the current value is still PowerShell's default, or still a sequence Chroma itself wrote. A customization is left in place and listed under `psStyle.unchanged`. The first values Chroma replaces are stored in state as `psStylePrevious`. A later apply keeps those originals and updates `psStyleApplied`. `chroma undo` writes the originals back when the live value is still the one Chroma wrote.

Windows PowerShell 5.1 and PowerShell 7.0 and 7.1 have no PSStyle variable. Apply skips the step, records nothing new, and does not write an error. `-Json` reports `"supported": false`.

`-WhatIf` lists each PSStyle change in `plan` (`PSStyle FileInfo.Directory -> 1;34`, or `PSStyle FileInfo.Directory unchanged`) and includes the `psStyle` object. It does not change the live values.

A timestamped backup is written under the Chroma home `backups` directory before each file write.

```json
{
  "ok": true,
  "code": 0,
  "whatIf": false,
  "slug": "ember",
  "name": "Ember",
  "scheme": "Chroma - Ember",
  "settings": ["C:\\Users\\me\\AppData\\Local\\Microsoft\\Windows Terminal\\settings.json"],
  "profiles": ["C:\\Users\\me\\Documents\\PowerShell\\Microsoft.PowerShell_profile.ps1"],
  "extraProfiles": ["Git Bash", "Command Prompt"],
  "backups": ["C:\\Users\\me\\AppData\\Local\\Chroma\\backups\\20261011T120000000Z-settings.json"],
  "windowTheme": {
    "scope": "The tab row color applies to every Windows Terminal profile. Use -NoWindowTheme to leave it unchanged.",
    "results": [
      { "settings": "C:\\Users\\me\\AppData\\Local\\Microsoft\\Windows Terminal\\settings.json", "written": true, "name": "Chroma - Ember", "version": "1.21.3231.0", "source": "registry" }
    ]
  },
  "psStyle": {
    "supported": true,
    "set": [
      { "name": "FileInfo.Directory", "sgr": "1;34" },
      { "name": "FileInfo.SymbolicLink", "sgr": "36" },
      { "name": "FileInfo.Executable", "sgr": "32" },
      { "name": "Formatting.TableHeader", "sgr": "1;39" },
      { "name": "Formatting.FormatAccent", "sgr": "1;34" },
      { "name": "Formatting.Warning", "sgr": "33" },
      { "name": "Formatting.Error", "sgr": "91" },
      { "name": "Formatting.ErrorAccent", "sgr": "91" },
      { "name": "Formatting.Verbose", "sgr": "36" },
      { "name": "Formatting.Debug", "sgr": "90" }
    ],
    "unchanged": []
  },
  "warnings": []
}
```

`-WhatIf` returns `whatIf: true`, a `plan` array, a `windowTheme` object, a `psStyle` object, and does not include `settings` or `backups`. The plan states the window-theme scope, or the reason it was skipped, and names each extra profile that would receive the color scheme. Missing `settings.json` is code 3. The `sgr` field is the ANSI parameter list without the ESC character, so `-Json` stays free of color sequences. `extraProfiles` lists the profiles that received only the color scheme on this apply. It is empty when apply did not opt in to other profiles.

A skipped window theme sets `written` to false and adds `reason`. Version skips and skips caused by a user theme are also listed in `warnings`. `-NoWindowTheme` is a `reason` only. It is not a warning. A theme file that could not be read because access was denied warns `Skipped theme file '<path>' because access was denied.` A theme folder that could not be listed warns `Skipped theme folder '<path>' because access was denied.` Any other theme file that could not be read warns `Skipped theme file '<path>' because it couldn't be read.` Each of those lines is added to `warnings`. `chroma preview` and `chroma apply` of that theme exit 3 with `chroma: Can't read theme '<slug>' because access was denied.` An asset that could not be read warns `Skipped theme file '<theme path>' because its file '<asset path>' couldn't be read.` A theme file that is not valid JSON, including every strict-parser error, or that fails the schema, warns `Skipped theme file '<path>' because it isn't a valid theme. For details, run:` and, on the next line, `chroma validate '<path>'`. `-Json` warnings keep one line and use the same words as that hint: `Skipped theme file '<path>' because it isn't a valid theme. For details, run chroma validate '<path>'.` The path in that command is escaped the same way as a re-theme hint, so a quote in the path stays inside the quotes. `chroma validate '<path>'` prints the parse or schema detail. `-Verbose` prints the read error or that same detail behind either line. A theme file with a UTF-8 BOM, UTF-16 bytes with or without a BOM, or invalid UTF-8 warns `Skipped theme file '<path>' because it isn't saved as UTF-8 without a BOM.` and adds that line to `warnings`. A missing `backgroundImage` warns `Skipped theme file <path>: <detail>` and adds that line to `warnings`. A theme file that could not be read adds its skip line to `warnings` as well. Warnings do not add a second `chroma:` prefix. `chroma list -Json` includes that `warnings` array when a theme file was skipped.

## chroma import

`chroma import <file>` validates a theme and copies it to `<library>/<slug>/<slug>.tctheme.json` as UTF-8 without a BOM. Any `assets/` directory beside the file is copied with image extensions lowercased, and `backgroundImage` in the installed copy uses that lowercase name. The source file is not modified. Two assets that collapse to the same lowercased name fail with code 2.

A slug that is already installed fails with code 1 unless `-Force`. `-Force` backs up the previous theme file, writes the replacement beside it, and swaps the folders. It reports `backup` in the JSON. Once that swap has put the new folder in place, a failure to delete the old copy keeps the new theme, exits 0, and warns `Imported <slug>, but couldn't delete the old copy in '<path>'. You can delete that folder.` That warning is also in `-Json` `warnings`. If the swap does not finish and the old folder cannot be renamed back, import exits 3 with `Couldn't replace theme '<slug>' or put the old copy back. The old copy is in '<path>'. To get it back, rename that folder to '<slug>'.` A staging path that already exists, including a dangling link, is refused before the installed theme is moved.

```json
{
  "ok": true,
  "code": 0,
  "whatIf": false,
  "slug": "bg-png",
  "destination": "C:\\Users\\me\\AppData\\Local\\Chroma\\themes\\bg-png"
}
```

`-WhatIf` adds `"plan": ["Copy theme '...' to ..."]` and does not create the directory.

## chroma undo

`chroma undo` reverts the keys Chroma wrote, back to the setup from before the first apply in this undo record, then clears that record. A second undo is code 1, `Nothing to undo`. Applying theme A and then theme B does not make B's undo stop on A. Keys only A set, such as a background image, acrylic, or a window theme, are removed too. If the global `theme` key was missing before Chroma, undo removes it. A Chroma-owned `themes` entry is removed. When Chroma created the `themes` property and that was its only entry, the property is removed. A theme the user defined is left in place.

Apply stores a hash of each file it wrote. When the current hash differs, undo warns and still reverts a key whose raw JSON text is exactly what Chroma wrote. A key the user changed is left in place and listed under `conflicts`. Unrelated edits, including edits inside other schemes, stay. The profile line is removed only when it still equals the recorded line.

Undo also restores `colorScheme` on each extra profile Chroma changed. The value from before the first apply in this record is written back. A key that was absent is removed. A value the user changed after apply is left in place and named under `conflicts`. Undo also restores the PSReadLine colors captured at apply, when that snapshot exists, restores PSStyle properties from `psStylePrevious` when the live value is still the one Chroma wrote, and resets the prompt in this session. A PSStyle property the user changed after apply is left as they set it. Profile lines above the Chroma line come back on the next new session. On a host without PSStyle, undo skips that restore and still clears the record.

```json
{
  "ok": true,
  "code": 0,
  "whatIf": false,
  "hashMismatch": false,
  "reverted": ["Chroma - Ember", "colorScheme"],
  "conflicts": [],
  "warnings": [],
  "psStyle": {
    "supported": true,
    "restored": ["FileInfo.Directory", "Formatting.TableHeader", "Formatting.Error"]
  }
}
```

`restored` lists every PSStyle property whose recorded original was written back. The example above is shortened; a full undo lists each property Chroma had claimed.

## chroma validate

`chroma validate <file>` checks one theme file: UTF-8 without a BOM, no duplicate keys, the schema rules, and, when `backgroundImage` is set, that the asset stays inside `assets/` and exists. A file that passes prints `'<path>' is a valid theme.` and exits 0. That path, and the `-Json` `path`, is the full path from the current location, so `.\file.tctheme.json` is not left relative. `$schema` is not fetched. A theme file or an asset that cannot be read exits 3 with `chroma: Can't read '<path>'.` The .NET error is written only with `-Verbose`. Applying that theme still says access was denied and that nothing was written.

```json
{ "ok": true, "code": 0, "valid": true, "path": "C:\\src\\ember.tctheme.json" }
```

```json
{
  "ok": false,
  "code": 2,
  "error": "chroma: Theme is not valid.",
  "valid": false,
  "errors": [
    { "path": "$.metadata.slug", "keyword": "pattern", "message": "Value does not match the required pattern." }
  ]
}
```

`errors` is omitted when the failure is a parse error, a BOM, or a missing file. Parse and BOM failures are code 2. A missing file is code 3.

Display names are trimmed before the empty check. A name that is only whitespace or invisible characters fails at `$.metadata.name` with keyword `minLength`.

## Tab completion

`Set-ChromaTheme -Slug`, `Show-ChromaTheme -Slug`, and `chroma apply` / `chroma preview` complete slugs. Completion offers `metadata.slug`, not the display name. `chroma` completes command names, including `current`.

## State and environment

State is `CHROMA_STATE_PATH`, or `state.json` under the Chroma home. It records the active slug, owned scheme names, owned window-theme names, the files Chroma wrote, the hash and raw text of each value, the extra Windows Terminal profiles the next apply updates (`extraProfiles`, including the settings file each one was picked from), the previous PSReadLine colors, the previous PSStyle sequences (`psStylePrevious`) plus the sequences Chroma last wrote (`psStyleApplied`), and `terminalVersions`. The `colorScheme` an extra profile had before Chroma changed it is `priorText` on that profile's entry in `files[].entries`, not a field of `extraProfiles`. That list caches a confirmed Windows Terminal version of 1.16 or newer for each settings file and install kind. The first PSStyle snapshot is kept when a later apply switches themes. The profile line does not contain the slug or any PSStyle assignment. New sessions pick up formatting colors when `Import-ChromaSession` reads that state. `chroma undo` clears the apply record and keeps `terminalVersions`.

| Variable | Use |
| --- | --- |
| `CHROMA_HOME` | Theme library, backups, and the default state directory |
| `CHROMA_STATE_PATH` | State file |
| `CHROMA_SETTINGS_PATH` | One `settings.json` instead of the Windows Terminal search |
| `CHROMA_PROFILE_DESKTOP` | Windows PowerShell profile path |
| `CHROMA_PROFILE_CORE` | PowerShell 7 profile path |
| `CHROMA_EDITION` | `Desktop` or `Core`, for `-CurrentOnly` |
| `CHROMA_THEMES_PATH` | Bundled themes directory |
| `CHROMA_EXAMPLES_PATH` | Examples directory |
| `CHROMA_WT_VERSION` | Windows Terminal version override for the window theme. `Major.Minor.Build` or `Major.Minor.Build.Revision`. An unparseable value skips the window theme and is not guessed |
