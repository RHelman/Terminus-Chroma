# Chroma theme format v1

A Chroma theme is one strict JSON document. The file extension is `.tctheme.json`. The schema is [`schema/theme.schema.json`](../schema/theme.schema.json) (JSON Schema draft 2020-12). `schemaVersion` is the exact string `"1.0"`.

Chroma is a PowerShell module. It runs in Windows PowerShell 5.1 and PowerShell 7 and styles PowerShell inside Windows Terminal. A theme file describes colors and appearance. The module turns that description into Windows Terminal settings and a fixed prompt template. The file is not a script.

Color keys and appearance keys use Windows Terminal's names and values, checked against `doc/cascadia/profiles.schema.json` on `microsoft/terminal` `main` (retrieved 2026-10-11) and the [color schemes](https://learn.microsoft.com/en-us/windows/terminal/customize-settings/color-schemes) and [appearance](https://learn.microsoft.com/en-us/windows/terminal/customize-settings/profile-appearance) articles. Where this format is tighter than Windows Terminal, the field text says so.

## File convention

| Rule | Value |
| --- | --- |
| Extension | `.tctheme.json` |
| Encoding | UTF-8 without a BOM |
| Syntax | Strict JSON. No comments, no trailing commas |
| Count | One theme per file |
| Recommended filename | `<slug>.tctheme.json` |
| Images | Optional `assets/` directory next to the theme file |

The filename is not the identifier. `metadata.slug` is. `chroma import` reads the slug from the file and stores the theme at `%USERPROFILE%\.chroma\themes\<slug>\`. Windows PowerShell 5.1 and PowerShell 7 share that directory.

The extension is all lowercase. Windows filesystems do not distinguish `.tcTheme.json` from `.tctheme.json`, so mixed case would be easy to get wrong in docs and globs.

## Security model

An imported theme must never be able to run code. The schema is the first gate, and the module is the second.

What the schema allows is a closed set of objects. `additionalProperties` is `false` on every object, so a key this document does not list fails validation. There is no escape hatch for a script body, a `commandline`, an Oh My Posh URL, a PSReadLine script block, or a remote config.

Free strings are limited to a character set that cannot break out of a PowerShell quoted string or a path: no `$`, backtick, quotes, `\`, `;`, `&`, `|`, parentheses, braces, or angle brackets. `metadata.slug` is only lowercase letters, digits, and hyphens, so it is safe as a single command argument and as one path segment.

PSReadLine colors are `#RRGGBB` only. ANSI escapes, `` `e[31m ``, and ConsoleColor names fail validation. Prompt layout is one of three preset ids. The words the user sees come from templates compiled into the module, not from the file.

Background images are a relative path `assets/<name>.<ext>` with a `png`, `jpg`, `jpeg`, or `gif` extension. URLs, `desktopWallpaper`, `ms-appdata` URIs, drive letters, backslashes, and `..` fail validation. Windows Terminal 1.24 stopped fetching web URLs for new background images; older builds still would. The schema does not leave that choice to the terminal.

JSON Schema cannot see duplicate keys (parsers disagree) and cannot see a path that the module builds by string concatenation. Import and apply must also:

1. Parse with a reader that rejects duplicate keys and a leading BOM.
2. Validate the document against this schema before writing anything.
3. Resolve `backgroundImage` lexically and require the file to stay inside that theme's `assets/` directory.
4. Emit the prompt and `Set-PSReadLineOption` from the built-in template. Hex colors are single-quoted. Slugs may appear only as data that already matched the slug pattern.
5. Patch `settings.json` as JSONC. The backup is a byte copy of the original file. Apply must not reserialize the whole file, because that would drop comments and user formatting.

`chroma preview` and `chroma list` only read the theme. They do not write `settings.json`, the profile, or the current PSReadLine options.

## Top level

| Field | Required | Meaning |
| --- | --- | --- |
| `$schema` | yes | The canonical schema URI. Must be exactly `https://raw.githubusercontent.com/RHelman/Terminus-Chroma/main/schema/theme.schema.json`. Chroma validates with its bundled schema even if that URL is unreachable. |
| `schemaVersion` | yes | Must be `"1.0"`. |
| `metadata` | yes | Name, slug, author, and tags. |
| `colors` | yes | The Windows Terminal color scheme. |
| `appearance` | no | Profile font, opacity, acrylic, background image, cursor, padding. |
| `prompt` | no | PSReadLine token colors and a prompt preset. |

Unknown top-level keys fail. A theme that only recolors the terminal can omit `appearance` and `prompt`.

## metadata

| Field | Required | Maps to |
| --- | --- | --- |
| `name` | yes | Windows Terminal color scheme `name`, and the label in `chroma list`. 1–64 characters. |
| `slug` | yes | Command-line theme name. Not written to Windows Terminal. |
| `author` | yes | Shown in lists. 1–80 characters. Not written to Windows Terminal. |
| `version` | yes | The theme author's semver. Independent of `schemaVersion`. |
| `description` | yes | One short sentence, at most 280 characters. |
| `tone` | yes | `light` or `dark`. Grouping only. |
| `accentColor` | no | Gallery-card color. Same hex rules as scheme colors. Not written to the scheme. |
| `tags` | no | One to eight unique tags. Omit the property when empty. |

`name`, `author`, and font faces use this pattern:

```text
^[A-Za-z0-9](?:[A-Za-z0-9 ._-]*[A-Za-z0-9])?$
```

`description` may also contain spaces and `.,!?_+-`.

`version` is `MAJOR.MINOR.PATCH`, with an optional prerelease (`-beta.1`) and build (`+exp.1`). Each numeric part is at most four digits and cannot be zero-padded.

### slug

`slug` is how a person names the theme in the shell:

```powershell
chroma apply harbor-night
chroma preview harbor-night
Set-ChromaTheme -Slug harbor-night
```

Pattern, exactly:

```text
^[a-z0-9][a-z0-9-]{1,31}$
```

That is 2 to 32 characters, starting with a lowercase letter or digit. `harbor-night` is valid. `Harbor Night`, `harbor_night`, and `h` are not.

Tab completion lists slugs from the theme library. Display names can contain spaces; slugs cannot, so completion and `chroma apply` stay unambiguous.

The module passes the slug as a bound parameter. It does not build a command line by concatenating it.

On apply, the Windows Terminal scheme name is `metadata.name`, not the slug. `chroma list` prints both. Two themes may share a display name only if their slugs differ; the scheme name in `settings.json` is still `metadata.name`, so authors should keep display names unique. Apply replaces an existing scheme with the same `name` and otherwise appends one.

## colors

These keys match a Windows Terminal color scheme. Copy them from `settings.json` without renaming. Leave the scheme's `name` behind; Chroma takes the name from `metadata.name`. A pasted `name` inside `colors` fails validation.

| Key | Required | Windows Terminal property |
| --- | --- | --- |
| `background` | yes | `background` |
| `foreground` | yes | `foreground` |
| `cursorColor` | no | `cursorColor` |
| `selectionBackground` | no | `selectionBackground` |
| `black` | yes | ANSI black |
| `red` | yes | ANSI red |
| `green` | yes | ANSI green |
| `yellow` | yes | ANSI yellow |
| `blue` | yes | ANSI blue |
| `purple` | yes | ANSI purple (the Windows Terminal key is `purple`, not `magenta`) |
| `cyan` | yes | ANSI cyan |
| `white` | yes | ANSI white |
| `brightBlack` | yes | ANSI bright black |
| `brightRed` | yes | ANSI bright red |
| `brightGreen` | yes | ANSI bright green |
| `brightYellow` | yes | ANSI bright yellow |
| `brightBlue` | yes | ANSI bright blue |
| `brightPurple` | yes | ANSI bright purple |
| `brightCyan` | yes | ANSI bright cyan |
| `brightWhite` | yes | ANSI bright white |

Hex form, same as Windows Terminal's `Color` definition:

```text
^#[A-Fa-f0-9]{3}(?:[A-Fa-f0-9]{3})?$
```

`#RGB` and `#RRGGBB` are valid. `#RGB` doubles each digit, so `#ABC` is `#AABBCC`. `#RRGGBBAA`, `rgb()`, and color names such as `red` are rejected. Letter case in the hex digits does not matter.

On apply, Chroma writes a `schemes` entry whose properties are exactly the color keys present in the file, plus `name` set from `metadata.name`. Omitted `cursorColor` or `selectionBackground` are omitted on the scheme, and Windows Terminal keeps its own default for that property. Required keys are always written.

`chroma list` prints the sixteen ANSI keys as a swatch strip, in this order: `black`, `red`, `green`, `yellow`, `blue`, `purple`, `cyan`, `white`, then the eight `bright*` keys in that same hue order. Each cell is a true-color background. `#RGB` is expanded by doubling digits before it is shown.

## appearance

Optional. If the object is present it must contain at least one field. Each field that is present is written to the Windows Terminal profile. Each field that is absent is left as the user currently has it. Apply does not fill in Windows Terminal defaults for omitted fields.

v1 updates the inbox profile named `Windows PowerShell` and the dynamic profile whose source is `Windows.Terminal.PowershellCore`, when that profile exists. It sets `colorScheme` on those profiles to `metadata.name`. It does not create a profile and it does not change Command Prompt or WSL profiles.

| Theme field | Windows Terminal profile property | Accepted values |
| --- | --- | --- |
| `font.face` | `font.face` | Font family name, 1–64 characters, same character set as `metadata.name` |
| `font.size` | `font.size` | Number of points, from 1 to 128 inclusive. Windows Terminal's own minimum is 1; the cap at 128 is a Chroma limit |
| `font.weight` | `font.weight` | `thin`, `extra-light`, `light`, `semi-light`, `normal`, `medium`, `semi-bold`, `bold`, `extra-bold`, `black`, `extra-black`, or an integer from 100 to 990 |
| `opacity` | `opacity` | Integer 0–100, percent opaque. `100` is solid |
| `useAcrylic` | `useAcrylic` | `true` or `false` |
| `backgroundImage` | `backgroundImage` | Bundle-relative path, rewritten at apply time |
| `backgroundImageStretchMode` | `backgroundImageStretchMode` | `none`, `fill`, `uniform`, `uniformToFill` |
| `backgroundImageOpacity` | `backgroundImageOpacity` | Number from 0 to 1 |
| `backgroundImageAlignment` | `backgroundImageAlignment` | `center`, `left`, `top`, `right`, `bottom`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight` |
| `cursorShape` | `cursorShape` | `bar`, `vintage`, `underscore`, `filledBox`, `emptyBox`, `doubleUnderscore` |
| `cursorHeight` | `cursorHeight` | Integer 1–100. Allowed only when `cursorShape` is `vintage` |
| `padding` | `padding` | Integer 0–200, or a string of 1, 2, or 4 such integers |
| `intenseTextStyle` | `intenseTextStyle` | `none`, `bold`, `bright`, `all` |

`font` is the Windows Terminal 1.10+ object. Chroma does not write the deprecated `fontFace`, `fontSize`, or `fontWeight` keys. OpenType `font.features` and `font.axes` are not part of v1.

`opacity` is an integer because the appearance article defines it as an integer percent. The machine-readable `profiles.schema.json` types it as a number. Themes store the integer the article describes.

Padding strings use Windows Terminal's three forms: `"8"`, `"8, 8"`, and `"12, 8, 12, 8"`. A single space after a comma is optional (`"8,8"` is valid). Three components, decimals, and negatives are rejected. Windows Terminal's own pattern is looser; Chroma keeps padding inside 0–200.

`cursorHeight` without `cursorShape: "vintage"` fails validation. Windows Terminal would ignore the height for other shapes.

`backgroundImageStretchMode`, `backgroundImageOpacity`, and `backgroundImageAlignment` require `backgroundImage`.

### Background image

The theme value is a relative path:

```text
^assets/[A-Za-z0-9][A-Za-z0-9_-]{0,48}\.(png|jpg|jpeg|gif)$
```

`assets/harbor-glow.png` is valid. The following are not: `https://example.com/a.png`, `C:\art\a.png`, `desktopWallpaper`, `ms-appdata:///Local/a.png`, `assets/../secret.png`, `assets/a.png.exe`.

Windows Terminal's documented image types for a background are `.jpg`, `.png`, and `.gif`. The schema also allows `.jpeg`.

Apply copies the file next to the terminal's local state and points the profile at the copy. The theme file keeps the portable relative path. The copy destination (Store `ms-appdata:///Local/chroma/<slug>/...` versus the unpackaged settings directory) is chosen by the module for whichever Windows Terminal install it is editing. The theme never stores that absolute location.

`chroma import` refuses the theme when `backgroundImage` is set and the file is missing or resolves outside `assets/`.

The checked-in harbor image is an 8×8 placeholder so the example path resolves. A real theme ships its own picture.

## prompt

Optional. If present, it contains `psReadLine`, `layout`, or both. Any other key fails. That includes `script`, `command`, `template`, `ohMyPosh`, and any URL.

### psReadLine.colors

Copied into `Set-PSReadLineOption -Colors` for the keys that are present. Other tokens are left alone. Values are `#RRGGBB` (six digits, not three). PSReadLine's documented RGB form is six digits, and a shorter pattern is easier to confuse with an escape sequence.

Allowed keys, matching `Set-PSReadLineOption` in PSReadLine 2.2:

| Key | What it colors |
| --- | --- |
| `ContinuationPrompt` | The continuation prompt |
| `Emphasis` | Emphasis, such as a history search match |
| `Error` | Error tokens and the error color in the prompt |
| `Selection` | Menu selection or selected text |
| `Default` | The default token |
| `Comment` | Comments |
| `Keyword` | Keywords |
| `String` | Strings |
| `Operator` | Operators |
| `Variable` | Variables |
| `Command` | Commands |
| `Parameter` | Parameters |
| `Type` | Type names |
| `Number` | Numbers |
| `Member` | Member names |
| `InlinePrediction` | Inline prediction text |
| `ListPrediction` | The list-prediction marker and source name |
| `ListPredictionSelected` | The selected list-prediction row |

v1 stores a foreground hex color only. A token that needs a background as well (often `ListPredictionSelected`) waits for a later schema version. The later shape, if we add one, will still be structured fields, not an ANSI string.

The module writes those colors two ways:

- Into the current session, by calling `Set-PSReadLineOption` directly, so the change is immediate.
- Into the Chroma region of `$PROFILE`, so a new session loads them. The profile text is generated from the template. The only theme bytes that land in that text are six-digit hex colors in single quotes, and the slug inside the sentinel comment.

Windows PowerShell 5.1 can be running an old PSReadLine that does not accept `#RRGGBB`. The module will require a PSReadLine version that does. The minimum build is left to the module change.

Handlers are not representable: `AddToHistoryHandler`, `CommandValidationHandler`, `ViModeChangeHandler`, `PromptText`, and `PredictionSource` are outside this object on purpose. Prediction plugins can load code, so v1 does not set `PredictionSource`.

### layout.preset

| Preset | What the template renders |
| --- | --- |
| `classic` | Current location and `>` on one line |
| `twoLine` | Current location on the first line, `>` on the second |
| `pathAndBranch` | Current location, then the git branch name when the location is inside a work tree, then `>` |

The branch name comes from a fixed git invocation inside the module, not from the theme. If git is unavailable or the directory is not a work tree, the template omits the branch. The theme cannot replace that command or the prompt character.

Apply updates the prompt function in the current session and writes the same function into the Chroma region of `$PROFILE` for the edition that invoked `chroma`, and into the other edition's `$PROFILE` when that file exists, so Windows PowerShell and PowerShell 7 agree the next time they start. The region is delimited by sentinel comments that include the slug:

```powershell
# chroma:begin harbor-night
# chroma:end
```

`chroma undo` removes that region and restores the previous prompt function in the current session.

## How commands use the file

| Command | Reads | Writes |
| --- | --- | --- |
| `chroma list` | `slug`, `name`, `tone`, and the 16 ANSI colors for the swatch | Nothing |
| `chroma preview <slug>` | `colors`, and `prompt` when choosing sample colors | Nothing |
| `chroma apply <slug>` | The whole document | Backup, `settings.json`, `$PROFILE`, current-session PSReadLine and prompt |
| `chroma import <file>` | The whole document and `assets/` | The theme library, after validation |
| `chroma undo` | The last backup | Restores `settings.json`, the profile region, and the previous session colors |
| `Test-ChromaTheme` | The document | Nothing |

`chroma list` with `-Json` returns the same records, including hex colors, and does not print ANSI.

`chroma preview` paints three canned samples. It does not run `git status` and it does not run a failing command.

1. A sample prompt in the layout preset (or `classic` when the theme has no preset), using `foreground` on `background`, with token colors from `prompt.psReadLine.colors` when those keys exist.
2. A sample `git status` listing. Branch text uses `green`. A modified path uses `yellow`.
3. A sample error line. The text uses `prompt.psReadLine.colors.Error` when set, and `red` otherwise.

Preview does not change the font, opacity, acrylic, or background image. Those are Windows Terminal profile settings and show up after `chroma apply`, when Windows Terminal reloads `settings.json`.

`-WhatIf` on apply, import, and undo prints the intended copy, JSONC patch, and profile region, then writes nothing.

## Versioning and forward compatibility

`schemaVersion` is an exact match, not a range. A 1.0 consumer rejects every other value. Unknown properties are errors in 1.0. Chroma does not ignore unknown keys: an ignored key is a place for a future file to hide behavior from an older module.

Adding an optional field is a new `schemaVersion`, because `additionalProperties: false` makes old documents unable to carry the new field and still validate as 1.0. After the module ships, `schema/theme.schema.json` stays the 1.0 contract. A 1.1 document would name a new schema and a new `schemaVersion`. While the module has not shipped, review can still change this file; the version string stays `"1.0"` until something writes it.

`metadata.version` is the theme's own version. The module stores it and shows it. It does not decide whether the file loads.

## How to make a theme

1. Copy [`examples/harbor-night.tctheme.json`](../examples/harbor-night.tctheme.json) or [`examples/paper-lantern.tctheme.json`](../examples/paper-lantern.tctheme.json) to `<slug>.tctheme.json`.
2. Set `metadata.slug` to the command name you want (`harbor-night`). Set `metadata.name` to the label Windows Terminal should show.
3. Set `tone`, `author`, `version`, and `description`. Add `accentColor` and `tags` if you want them on a card.
4. Fill `colors`. You can paste the color properties from a Windows Terminal scheme. Drop the scheme `name`. Keep `purple` and `brightPurple`; do not rename them to magenta.
5. Add `appearance` for the font, opacity, cursor, and padding you want. Leave out any setting the user should keep.
6. For a background, put a PNG, JPG, or GIF in `assets/` next to the theme and set `backgroundImage` to `assets/<file>.png`. Set stretch, opacity, and alignment only together with that path.
7. Optionally add `prompt.psReadLine.colors` (six-digit hex) and `prompt.layout.preset` (`classic`, `twoLine`, or `pathAndBranch`).
8. Validate the file:

```bash
pip install "check-jsonschema==0.38.2"
python3 -m check_jsonschema --schemafile schema/theme.schema.json harbor-night.tctheme.json
```

`bash scripts/validate-themes.sh` checks the themes in this repository. Once the module exists, the same check is `Test-ChromaTheme -Path .\harbor-night.tctheme.json`, then `chroma import`, `chroma preview`, and `chroma apply`.

## Validation in this repository

| Path | Expected result |
| --- | --- |
| `examples/*.tctheme.json` | Valid. Filename stem equals `metadata.slug`. A declared `backgroundImage` exists on disk |
| `tests/fixtures/valid/*.json` | Valid, including a colors-only document with no `appearance` and no `prompt` |
| `tests/fixtures/invalid/*.json` | Invalid. Each file is well-formed JSON and breaks one rule |

The invalid set covers a script property on `prompt`, an Oh My Posh config, a prompt format string, an ANSI PSReadLine color, a bad hex color, an unknown top-level key, an unknown color key (`magenta`), a remote background URL, a `..` background path, and a slug that is not a command name.

CI runs [`.github/workflows/validate-themes.yml`](../.github/workflows/validate-themes.yml), which installs `check-jsonschema` 0.38.2 and runs `scripts/validate-themes.sh`. The script also checks this schema against the draft 2020-12 metaschema.

## Deferred

v1 does not include these. They are omitted on purpose, not forgotten.

- The Chroma module, the WinUI gallery, and online sharing.
- conhost, Command Prompt profiles, and WSL profiles.
- Raw PowerShell, script blocks, Oh My Posh, and remote theme URLs.
- PSReadLine ANSI colors, ConsoleColor names, and prediction plugins.
- Font OpenType features and axes, `unfocusedAppearance`, `adjustIndistinguishableColors`, pixel shaders, and the retro terminal effect.
- Alpha in hex colors.
- Arbitrary prompt text or a user-supplied segment list.
