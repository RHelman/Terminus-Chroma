# Chroma

Chroma is a PowerShell module that makes it easy and fun to style PowerShell running inside Windows Terminal, and to create, import, and load themes. It runs in Windows PowerShell 5.1 and PowerShell 7. The classic console host (conhost) is out of scope.

The module is the product. A WinUI gallery may exist later as an optional companion over the same theme files. Sharing themes online is also later. Neither is part of the current work.

## What is in this repository

This repository holds the theme format and a starter pack of bundled themes. The module itself is not in this repository yet.

| Path | Purpose |
| --- | --- |
| [`schema/theme.schema.json`](schema/theme.schema.json) | JSON Schema (draft 2020-12) for one theme |
| [`docs/theme-format.md`](docs/theme-format.md) | Field reference, Windows Terminal and PowerShell mapping, security model |
| [`themes/`](themes/) | Seven bundled starter themes. See [`themes/README.md`](themes/README.md) |
| [`docs/previews/`](docs/previews/) | Rendered previews of the starter themes and the retuned examples |
| [`examples/`](examples/) | A dark theme and a light theme that validate |
| [`tools/design/check.py`](tools/design/check.py) | Contrast and color-distance checks for bundled themes and examples |
| [`tests/fixtures/`](tests/fixtures/) | Extra valid and intentionally invalid documents |
| [`.github/workflows/validate-themes.yml`](.github/workflows/validate-themes.yml) | CI check for the schema and the contrast bars |

A theme is one strict JSON file (no comments, no trailing commas) with the extension `.tctheme.json`. The command-line name is `metadata.slug`, for example `harbor-night`.

## Architecture

Chroma is a PowerShell script module (`CompatiblePSEditions` Desktop and Core, `PowerShellVersion` 5.1). Both editions share one theme library at `$env:LOCALAPPDATA\Chroma\themes\<slug>`. Theme files are data. Import validates them against the schema and never runs their contents. Import fails when the slug is already installed, unless `-Force` is passed.

Apply writes Windows Terminal `settings.json` in place, so JSONC comments and user edits survive, and writes every PowerShell profile (5.1 and 7). `-CurrentOnly` limits that write to the edition that ran the command. The scheme name is `Chroma - <metadata.name>`. Chroma only replaces schemes it created. It never overwrites built-ins such as Campbell, or a scheme the user created. Windows Terminal reloads `settings.json` on its own when the file changes. Chroma also updates PSReadLine colors and the prompt function in the session that ran the command, so the theme shows up without opening a new tab. Theme strings are never interpolated into script.

`chroma undo` (`Restore-ChromaTheme`) reverts only the keys Chroma wrote. If `settings.json` has changed since apply, a hash check warns and Undo leaves the user's edits in place instead of restoring a whole-file backup.

Preview and list only read the theme. They do not change `settings.json` or the profile.

## Roadmap

1. **Theme format v1** (this change). Schema, spec, examples, and CI.
2. **Chroma module.** The commands below, including tab completion on slugs, `-WhatIf`, and `-Json`.
3. **Later, out of scope.** An optional WinUI gallery, and sharing themes online.

## Commands

Tab completion offers installed slugs (`metadata.slug`), not display names.

| Command | Cmdlet | What it does |
| --- | --- | --- |
| `chroma list` | `Get-ChromaTheme` | Prints each installed theme with a 16-color swatch strip |
| `chroma preview <slug>` | `Show-ChromaTheme` | Renders a sample prompt, a sample `git status` (staged paths green, modified unstaged paths red), and a sample error line in the theme's colors. Does not apply |
| `chroma apply <slug>` | `Set-ChromaTheme` | Writes the scheme and every PowerShell profile. `-CurrentOnly` writes only the current edition. Updates PSReadLine and the prompt in this session |
| `chroma import <file>` | `Import-ChromaTheme` | Validates a `.tctheme.json` and copies it, plus any `assets/` directory, into the theme library. `-Force` replaces an existing slug |
| `chroma undo` | `Restore-ChromaTheme` | Reverts only the keys Chroma wrote. A hash mismatch warns and keeps later user edits |
| `Test-ChromaTheme -Path <file>` | `Test-ChromaTheme` | Schema check used by import and apply. Authors can run it on a file before import |

`Set-ChromaTheme`, `Import-ChromaTheme`, and `Restore-ChromaTheme` support `-WhatIf`. A dry run writes nothing and returns exit code 0.

`-Json` prints one JSON document and no ANSI color. `chroma` sets `$LASTEXITCODE` and returns. It does not call `exit`, because that would close the terminal. From a script:

```powershell
chroma apply harbor-night -Json
if ($LASTEXITCODE -ne 0) { throw "chroma failed: $LASTEXITCODE" }
```

| Exit code | Meaning |
| --- | --- |
| 0 | Success, including `-WhatIf` |
| 1 | Unknown command, unknown slug, or bad arguments |
| 2 | The theme failed schema validation |
| 3 | Could not read or write `settings.json`, the PowerShell profile, or the theme library |

Errors are short and go to the error stream. With `-Json`, stdout is a single object such as `{ "ok": false, "code": 2, "error": "..." }`.

## Check the schema locally

```bash
pip install "check-jsonschema==0.38.2"
bash scripts/validate-themes.sh
```

That command validates every file under `themes/` and `examples/` against the schema, and checks those same files against the contrast bars.

The field-by-field contract is in [docs/theme-format.md](docs/theme-format.md).
