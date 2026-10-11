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
| `chroma preview <slug>` | `Show-ChromaTheme` |
| `chroma apply <slug>` | `Set-ChromaTheme` |
| `chroma import <file>` | `Import-ChromaTheme` |
| `chroma undo` | `Restore-ChromaTheme` |
| `chroma validate <file>` | `Test-ChromaTheme` |

`chroma` with no command, and `chroma help`, print usage. A missing command exits 1. `help` exits 0.

## Switches

| Switch | Commands | Effect |
| --- | --- | --- |
| `-Json` | all | One JSON document on the success stream. No ANSI color sequences. |
| `-WhatIf` | apply, import, undo | Plan the change, write nothing, exit 0 when the plan is valid. |
| `-Confirm` | apply, import, undo | Prompt before writing. |
| `-Force` | import | Replace an installed slug. Without it, a collision exits 1. |
| `-CurrentOnly` | apply | Update only the Windows Terminal profile and `$PROFILE` for the edition that is running. |

`-WhatIf` on an unknown slug, a schema failure, or a scheme name Chroma does not own still returns that error code. It does not turn a bad request into success.

Direct cmdlets (`Set-ChromaTheme`, `Import-ChromaTheme`, `Restore-ChromaTheme`, `Test-ChromaTheme`) throw a terminating error on failure. `chroma` catches that error, sets `$LASTEXITCODE`, and writes a non-terminating error. With `-Json`, `chroma` writes the error document and does not write to the error stream.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success, including a valid `-WhatIf` |
| 1 | Unknown command, unknown slug, extra argument, slug already installed, or the generated scheme name belongs to someone else |
| 2 | The theme file failed validation, including duplicate keys, a BOM, or an asset that will not stay inside `assets/` |
| 3 | `settings.json`, the profile, or the theme library could not be read or written. UTF-16 `settings.json` is refused. |

## Where themes come from

Later sources replace earlier ones when the slug matches.

1. `examples/*.tctheme.json` (`source` is `example`)
2. `themes/<slug>/<slug>.tctheme.json` (`source` is `bundled`)
3. The user library (`source` is `installed`)

The library is `$env:CHROMA_HOME\themes` when `CHROMA_HOME` is set, otherwise `$env:LOCALAPPDATA\Chroma\themes`, otherwise `~/.local/share/Chroma/themes`. `CHROMA_THEMES_PATH` and `CHROMA_EXAMPLES_PATH` override the bundled and example directories. Tests set these variables so they never touch a real Windows Terminal profile.

An installed theme wins over a bundled theme with the same slug. Apply does not require a previous import. Bundled themes and examples are already on the list.

## chroma list

Prints each theme. The human listing is a record per theme. `Get-ChromaTheme` returns those records, including a 16-color truecolor swatch in the order black, red, green, yellow, blue, purple, cyan, white, then the bright variants in that hue order. `#RGB` is expanded by doubling digits.

`chroma list` takes no extra argument.

```json
{
  "ok": true,
  "code": 0,
  "themes": [
    {
      "slug": "ember",
      "name": "Ember",
      "author": "Terminus-Chroma",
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

## chroma preview

`chroma preview <slug>` paints three canned samples. It does not apply the theme, run `git`, or run a failing command. The sample location is `C:\src\chroma`. `pathAndBranch` uses the canned branch `main`.

1. A prompt in the theme preset, or `classic` when the theme has no preset. Foreground on background.
2. A git status sample. Staged paths use `green`. Modified, unstaged paths use `red`.
3. An error line. The color is `prompt.psReadLine.colors.Error` when that key is set, otherwise `red`.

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
      "text": "The term 'Get-Nope' is not recognized as a name of a cmdlet, function, script file, or executable program.",
      "color": "#FF8A78"
    }
  }
}
```

Without `-Json`, the same samples are written with truecolor ANSI. Unknown slug:

```json
{ "ok": false, "code": 1, "error": "Theme 'missing' was not found." }
```

## chroma apply

`chroma apply <slug>` writes a Windows Terminal color scheme named `Chroma - <metadata.name>` and points PowerShell profiles at it. It also updates PSReadLine colors and the prompt in the current session.

Settings files, when they exist:

- `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json`
- `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json`
- `%LOCALAPPDATA%\Microsoft\Windows Terminal\settings.json`

`CHROMA_SETTINGS_PATH` selects one file, which is how tests avoid the real terminal. The edit keeps comments, trailing commas, and user formatting. Chroma does not round-trip the file through `ConvertFrom-Json`.

Chroma creates or replaces only schemes it owns. Built-in schemes stay untouched. A user scheme whose name is exactly `Chroma - <metadata.name>` stops the apply. `settings.json` and the profile are left as they were, and no backup is written.

PowerShell profiles are the inbox profile named `Windows PowerShell` (or its well-known guid) and the profile whose source is `Windows.Terminal.PowershellCore`, when those entries already exist. Apply does not create a profile entry and does not change Command Prompt or WSL. If neither PowerShell profile is present, the scheme is still written and apply warns.

`-CurrentOnly` uses Windows PowerShell when the session is desktop (`PSEdition Desktop`, Windows PowerShell 5.1, or `CHROMA_EDITION=Desktop`). Otherwise it uses PowerShell 7.

The profile file gets one line:

```powershell
Import-Module -Name '<Chroma.psd1>'; Import-ChromaSession # chroma:active
```

`CHROMA_PROFILE_DESKTOP` and `CHROMA_PROFILE_CORE` override the two profile paths.

Appearance keys that the theme sets are written onto those profiles. Omitted keys are left alone. A background image is copied next to the terminal state. Packaged installs get `ms-appdata:///Local/chroma/<slug>/<file>`. Unpackaged installs get an absolute path under the settings directory. Remote URLs are never written.

PSReadLine `#RRGGBB` needs version 2.0.0. Prediction colors need 2.2.0. Older versions warn and skip those keys. `Selection` and `ListPredictionSelected` are sent as background sequences (`e[48;2;R;G;Bm`). The Windows Terminal scheme is still applied.

Prompt presets are `classic`, `twoLine`, and `pathAndBranch`. The templates live in the module. `pathAndBranch` reads the branch with a fixed `git rev-parse` and restores `$LASTEXITCODE`.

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
  "backups": ["C:\\Users\\me\\AppData\\Local\\Chroma\\backups\\20261011T120000000Z-settings.json"],
  "warnings": []
}
```

`-WhatIf` returns `whatIf: true`, a `plan` array, and does not include `settings` or `backups`. Missing `settings.json` is code 3.

## chroma import

`chroma import <file>` validates a theme and copies it to `<library>/<slug>/<slug>.tctheme.json` as UTF-8 without a BOM. Any `assets/` directory beside the file is copied with image extensions lowercased, and `backgroundImage` in the installed copy uses that lowercase name. The source file is not modified. Two assets that collapse to the same lowercased name fail with code 2.

A slug that is already installed fails with code 1 unless `-Force`. `-Force` backs up the previous theme file, replaces the directory, and reports `backup` in the JSON.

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

`chroma undo` reverts only the keys Chroma wrote on the last apply, then clears that record. A second undo is code 1, `Nothing to undo`.

Apply stores a hash of each file it wrote. When the current hash differs, undo warns and still reverts a key whose raw JSON text is exactly what Chroma wrote. A key the user changed is left in place and listed under `conflicts`. Unrelated edits, including edits inside other schemes, stay. The profile line is removed only when it still equals the recorded line.

Undo also restores the PSReadLine colors captured at apply, when that snapshot exists, and resets the prompt in this session. Profile lines above the Chroma line come back on the next new session.

```json
{
  "ok": true,
  "code": 0,
  "whatIf": false,
  "hashMismatch": false,
  "reverted": ["Chroma - Ember", "colorScheme"],
  "conflicts": [],
  "warnings": []
}
```

## chroma validate

`chroma validate <file>` checks one theme file: UTF-8 without a BOM, no duplicate keys, the schema rules, and, when `backgroundImage` is set, that the asset stays inside `assets/` and exists. `$schema` is not fetched.

```json
{ "ok": true, "code": 0, "valid": true, "path": "C:\\src\\ember.tctheme.json" }
```

```json
{
  "ok": false,
  "code": 2,
  "error": "Theme is not valid.",
  "valid": false,
  "errors": [
    { "path": "$.metadata.slug", "keyword": "pattern", "message": "Value does not match the required pattern." }
  ]
}
```

`errors` is omitted when the failure is a parse error, a BOM, or a missing file. Parse and BOM failures are code 2. A missing file is code 3.

Display names are trimmed before the empty check. A name that is only whitespace or invisible characters fails at `$.metadata.name` with keyword `minLength`.

## Tab completion

`Set-ChromaTheme -Slug`, `Show-ChromaTheme -Slug`, and `chroma apply` / `chroma preview` complete slugs. Completion offers `metadata.slug`, not the display name.

## State and environment

State is `CHROMA_STATE_PATH`, or `state.json` under the Chroma home. It records the active slug, owned scheme names, the files Chroma wrote, the hash and raw text of each value, and the previous PSReadLine colors. The profile line does not contain the slug.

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
