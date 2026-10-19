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

The filename is not the identifier. `metadata.slug` is. `chroma import` reads the slug from the file and stores the theme at `$env:LOCALAPPDATA\Chroma\themes\<slug>`. Windows PowerShell 5.1 and PowerShell 7 share that directory. If the slug is already installed, import fails unless `-Force` is passed.

The extension is all lowercase. Windows filesystems do not distinguish `.tcTheme.json` from `.tctheme.json`, so mixed case would be easy to get wrong in docs and globs.

## Security model

An imported theme must never be able to run code. The schema is the first gate, and the module is the second.

What the schema allows is a closed set of objects. `additionalProperties` is `false` on every object, so a key this document does not list fails validation. There is no escape hatch for a script body, a `commandline`, an Oh My Posh URL, a PSReadLine script block, or a remote config.

`metadata.name`, `metadata.author`, and `metadata.description` are printable text. Apostrophes, colons, parentheses, and slashes are allowed. The module never interpolates theme strings into a script, a format operator, or `Invoke-Expression`. Every free-text field, and every other patterned string, rejects:

- ASCII controls U+0000–U+001F, including newline and ESC (U+001B)
- DEL and the C1 range U+007F–U+009F (U+009B is a CSI opener in Windows Terminal)
- Soft hyphen U+00AD and Mongolian vowel separator U+180E
- Zero-width and directional marks U+200B–U+200F
- Line separator U+2028 and paragraph separator U+2029
- Bidi overrides and isolates U+202A–U+202E and U+2066–U+2069
- Word joiner U+2060, Hangul filler U+3164, and BOM U+FEFF

That rejection is separate from `^` and `$`. In Python and .NET, `$` matches before a final newline, so a pattern alone would accept `"harbor\n"` or `"#ff0000\n"`.

`metadata.slug` is lowercase letters, digits, and single hyphens between segments, so it is safe as one command argument and as one path segment. Windows reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `LPT1`–`LPT9`) are rejected as slugs and as asset base names, in any case.

PSReadLine colors are `#RRGGBB` only. ANSI escapes, `` `e[31m ``, and ConsoleColor names fail validation. `Selection` and `ListPredictionSelected` are background colors. The theme still stores plain `#RRGGBB`. The module converts that hex into the background escape sequence. Themes never carry escape codes. Prompt layout is one of three preset ids. The words the user sees come from templates compiled into the module.

Background images are a relative path `assets/<name>.<ext>`. The extension is `png`, `jpg`, `jpeg`, or `gif`, in any case. Import lowercases the extension. URLs, `desktopWallpaper`, `ms-appdata` URIs, drive letters, backslashes, and `..` fail validation. Windows Terminal 1.24 stopped fetching web URLs for new background images; older builds still would. The schema does not leave that choice to the terminal.

JSON Schema cannot see duplicate keys (parsers disagree) and cannot see a path that the module builds by string concatenation. Import and apply must also:

1. Parse with a reader that rejects duplicate keys and a leading BOM.
2. Validate the document against this schema before writing anything.
3. Resolve `backgroundImage` lexically and require the file to stay inside that theme's `assets/` directory.
4. Emit the prompt and `Set-PSReadLineOption` from the built-in template. Hex colors are passed as data to the cmdlet, not concatenated into script text. Slugs may appear only as data that already matched the slug pattern.
5. Patch `settings.json` as JSONC. Apply must not reserialize the whole file, because that would drop comments and user formatting. After a successful apply, record a hash of the file and the list of keys Chroma wrote.

`chroma preview` and `chroma list` only read the theme. They do not write `settings.json`, the profile, or the current PSReadLine options.

## Top level

| Field | Required | Meaning |
| --- | --- | --- |
| `$schema` | no | Optional editor hint. When set, it is a versioned Chroma schema URL: `https://<host>/<path>/schema-vMAJOR.MINOR/schema/theme.schema.json`. A raw URL on `main` is rejected. Chroma does not fetch it. `schemaVersion` selects the rules. |
| `schemaVersion` | yes | Must be `"1.0"` for this schema. |
| `metadata` | yes | Name, slug, author, and tags. |
| `colors` | yes | The Windows Terminal color scheme. |
| `appearance` | no | Profile font, opacity, acrylic, background image, cursor, padding. |
| `prompt` | no | PSReadLine token colors and a prompt preset. |

Unknown top-level keys fail. A theme that only recolors the terminal can omit `appearance` and `prompt`.

## metadata

| Field | Required | Maps to |
| --- | --- | --- |
| `name` | yes | Label in `chroma list`. Apply writes the scheme as `Chroma - <name>`. 1–64 characters. |
| `slug` | yes | Command-line theme name. Not written to Windows Terminal. |
| `author` | yes | Shown in lists. 1–80 characters. Not written to Windows Terminal. |
| `version` | yes | The theme author's semver. Independent of `schemaVersion`. |
| `description` | yes | One short sentence, at most 280 characters. |
| `tone` | yes | `light` or `dark`. `chroma list` groups themes by this. On Windows Terminal 1.16 or newer, apply writes it as `window.applicationTheme`, which picks white tab text for `dark` and black tab text for `light`. `-NoWindowTheme` skips that. |
| `accentColor` | no | Gallery-card color. Same hex rules as scheme colors. Not written to the scheme. |
| `tags` | no | One to eight unique tags. Omit the property when empty. |

`name`, `author`, and `description` allow printable text, including apostrophes, colons, parentheses, and slashes (`Night: paper (soft)/ink`, `O'Brien`). They still reject the controls, bidi overrides, and invisible characters listed above. `description` is at most 280 characters.

The schema counts padding as part of the length. On import and apply, the module trims leading and trailing whitespace and the same invisible characters from `name`, `author`, and `description`. A value that is empty after that trim fails with keyword `minLength`. The trimmed text is what list shows and what apply uses in `Chroma - <name>`.

Font faces keep a tighter set: letters, digits, space, period, underscore, and hyphen.

`version` is `MAJOR.MINOR.PATCH`, with an optional prerelease (`-beta.1`) and build (`+exp.1`). Each numeric part is at most four digits and cannot be zero-padded.

### slug

`slug` is how a person names the theme in the shell:

```powershell
chroma apply harbor-night
chroma preview harbor-night
Set-ChromaTheme -Slug harbor-night
```

Pattern:

```text
^[a-z0-9]+(?:-[a-z0-9]+)*$
```

Length is 2 to 32 characters. Segments are lowercase letters and digits separated by a single hyphen. `harbor-night` is valid. `Harbor Night`, `harbor_night`, `ab-`, `a--b`, and the reserved names `con`, `prn`, `aux`, `nul`, `com1` through `com9`, and `lpt1` through `lpt9` are not. `com10` and `console` are valid slugs; they are not device names.

Tab completion lists slugs from the theme library. Display names can contain spaces and punctuation; slugs cannot, so completion and `chroma apply` stay unambiguous.

The module passes the slug as a bound parameter. It does not build a command line by concatenating it.

On apply, the Windows Terminal scheme name is `Chroma - <metadata.name>`, not the slug and not the display name alone. `chroma list` prints the slug and the display name. Chroma records the scheme names it creates. A later apply replaces a scheme only when that record says Chroma created it. Chroma never overwrites a built-in scheme (`Campbell`, and the other inbox schemes) or a scheme the user created. If the generated name is already taken by a scheme Chroma does not own, apply stops and leaves `settings.json` unchanged.

## colors

These keys match a Windows Terminal color scheme. Copy them from `settings.json` without renaming. Leave the scheme's `name` behind; Chroma writes `Chroma - <metadata.name>`. A pasted `name` inside `colors` fails validation.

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

On apply, Chroma writes a `schemes` entry whose properties are exactly the color keys present in the file, plus `name` set to `Chroma - <metadata.name>`. Omitted `cursorColor` or `selectionBackground` are omitted on the scheme, and Windows Terminal keeps its own default for that property. Required keys are always written.

`chroma list` prints the sixteen ANSI keys as a swatch strip, in this order: `black`, `red`, `green`, `yellow`, `blue`, `purple`, `cyan`, `white`, then the eight `bright*` keys in that same hue order. Each chip is three cells wide, with a one-cell gap and a wider gap before `brightBlack`. One cell is a tick, `#141414` or `#F5F5F5`, whichever contrasts more with that chip. `#RGB` is expanded by doubling digits before it is shown. Dark themes are listed before light themes. The swatch stays on the slug line when the row fits in the window, and moves to the next indented line when it does not. The description is indented under that and wraps on word boundaries.

## appearance

Optional. If the object is present it must contain at least one field. Each field that is present is written to the Windows Terminal profile. Each field that is absent is left as the user currently has it. Apply does not fill in Windows Terminal defaults for omitted fields.

By default, apply updates every PowerShell profile: the inbox profile named `Windows PowerShell` and the dynamic profile whose source is `Windows.Terminal.PowershellCore`, when that profile exists. `-CurrentOnly` limits the write to the profile for the edition that invoked `chroma` (Windows PowerShell 5.1 or PowerShell 7). It sets `colorScheme` on those profiles to `Chroma - <metadata.name>`. It does not create a profile and it does not change Command Prompt or WSL profiles.

| Theme field | Windows Terminal profile property | Accepted values |
| --- | --- | --- |
| `font.face` | `font.face` | Font family name, 1–64 characters: letters, digits, space, period, underscore, and hyphen |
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

The extension match is case-insensitive, so `assets/bg.PNG` is valid. `assets/harbor-glow.png` is valid. The following are not: `https://example.com/a.png`, `C:\art\a.png`, `desktopWallpaper`, `ms-appdata:///Local/a.png`, `assets/../secret.png`, `assets/a.png.exe`, and reserved base names such as `assets/aux.png` or `assets/AUX.PNG`.

Windows Terminal's documented image types for a background are `.jpg`, `.png`, and `.gif`. The schema also allows `.jpeg`.

Import copies the image into the theme library and rewrites the extension to lowercase (`bg.PNG` is stored as `bg.png`). Apply then copies that file next to the terminal's local state and points the profile at the copy. The theme file keeps the portable relative path. The copy destination (Store `ms-appdata:///Local/chroma/<slug>/...` versus the unpackaged settings directory) is chosen by the module for whichever Windows Terminal install it is editing. The theme never stores that absolute location.

`chroma import` refuses the theme when `backgroundImage` is set and the file is missing or resolves outside `assets/`.

The checked-in harbor image is an 8×8 placeholder so the example path resolves. A real theme ships its own picture.

## Window theme

The theme file has no window-theme field. On apply, when Windows Terminal is 1.16 or newer, Chroma derives one from `colors.background`, `colors.foreground`, and `metadata.tone` and writes it to the top-level `themes` array. The entry name is `Chroma - <metadata.name>`. The global `theme` key is set to that name.

| Windows Terminal key | Value |
| --- | --- |
| `tab.background` | `"terminalBackground"` |
| `tab.unfocusedBackground` | the same 8% mix as `tabRow.background`. This is the color of the other, inactive tabs |
| `tabRow.background` | background mixed 8% toward foreground, as `#RRGGBB` |
| `tabRow.unfocusedBackground` | background mixed 3% toward foreground, as `#RRGGBB`. This is the tab row while the window is unfocused |
| `window.applicationTheme` | `metadata.tone`. `dark` picks white tab text and `light` picks black tab text. `-NoWindowTheme` skips this |
| `window.useMica` | `false` |

Each channel is `(from * (100 - percent) + toward * percent + 50) / 100`, using integer division. Ember background `#1A1311` and foreground `#F1E3D3` mix to `#2B2421` at 8% (tab row and inactive tabs) and `#201917` at 3% (tab row of an unfocused window).

The tab row color applies to every Windows Terminal profile. Use `-NoWindowTheme` to leave it unchanged.

Chroma may set `theme` when the key is missing or names a built-in theme: `system`, `light`, `dark`, `legacySystem`, `legacyLight`, or `legacyDark`. A theme the user defined, including a light/dark pair instead of a name, is left unchanged and apply warns. The color scheme is still written. If `themes` already has `Chroma - <metadata.name>` and Chroma did not create that entry, the window theme is skipped with a warning. That does not fail the apply the way a scheme-name collision does. Chroma never replaces a `themes` entry it does not own.

`settings.json` does not record the Windows Terminal version. Chroma reads the install that owns that file, and Stable and Preview are never mixed. A packaged install is checked in this order: the current user's package registrations under `HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages` (the subkey is the package full name, `Microsoft.WindowsTerminal_<version>_<arch>__8wekyb3d8bbwe` or the Preview package; while an update is registered, more than one version of the same kind may be listed, and Chroma uses the highest when every one is 1.16 or newer, or treats the registry result as unknown when any is older), then the running `WindowsTerminal` process when its executable path belongs to that same package, then the package folder under `%ProgramFiles%\WindowsApps` when that directory can be listed, then `Get-AppxPackage`. On PowerShell 7 the `Get-AppxPackage` call is a `powershell.exe -NoProfile` child process, because the compatibility layer can stall. Windows PowerShell 5.1 calls `Get-AppxPackage` directly. The wait is eight seconds. An unpackaged install uses the file version of `WindowsTerminal.exe` or `wt.exe`, and ignores the Store alias under `WindowsApps`. A confirmed version of 1.16 or newer is cached in Chroma's state for that settings file and install kind, and reused for seven days. An unknown or older result is not cached. A later detection that succeeds with a different version replaces the cache entry. If the version cannot be confirmed, or it is older than 1.16, the window theme is skipped. Chroma does not guess. The skip says why, and says to pass `-NoWindowTheme` to silence it. `CHROMA_WT_VERSION` is an explicit `Major.Minor.Build` or `Major.Minor.Build.Revision` override. An unparseable value does not fall through to detection, and the override is not cached.

Undo uses the same per-key record as the color scheme. The value from before the first apply survives a later theme switch. If `theme` was missing, undo removes the key. It does not write `"dark"`. A Chroma-owned `themes` entry that the new theme does not use is removed. When Chroma created the `themes` property and it is empty afterward, the property is removed. User-defined theme entries stay.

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
| `Selection` | Menu selection or selected text. Stored as `#RRGGBB`. The module applies it as a background color. |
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
| `ListPredictionSelected` | The selected list-prediction row. Stored as `#RRGGBB`. The module applies it as a background color. |

Every token value in the file is `#RRGGBB`. `Selection` and `ListPredictionSelected` are background colors. The module turns those hex values into escape sequences when it calls `Set-PSReadLineOption`. The other tokens are foreground colors. The theme file never contains an escape sequence.

When the hex equals one of the 16 palette colors, the comparison is case-insensitive and `#RGB` is expanded to `#RRGGBB`. The sequence is then an indexed SGR code, `30`–`37` or `90`–`97` for foreground and `40`–`47` or `100`–`107` for a background token that hits a slot. A palette slot wins over the default colors. A text color that is not one of those 16 but equals `colors.foreground` is `ESC[39m`. A fill that is not one of those 16 but equals `colors.background` is `ESC[49m`. A text color that equals the background stays `38;2`, and a fill that equals the foreground stays `48;2`. The prompt path and the `>` are text and both use that foreground sequence. `Selection` and `ListPredictionSelected` are fills and follow the fill rule. Any other hex stays 24-bit, including an imported theme whose tokens are not palette colors. Previews and swatches stay 24-bit so they show the file's exact hex. Both Windows PowerShell 5.1 and pwsh emit these sequences. PSStyle `Formatting.Error` and `Formatting.ErrorAccent` are text and use the same text rule.

A foreground token should reuse one of that theme's sixteen ANSI palette colors, or `colors.foreground`, with the same hex (letter case does not matter). The module can then emit a numbered SGR code for the matching slot, so text already on screen follows the new palette when the user switches themes instead of staying on a one-off hex from the previous theme. `Selection` and `ListPredictionSelected` are backgrounds and may stay off the palette. A foreground token that cannot reach 4.5:1 against the terminal background on any palette color or the foreground is an exception, listed in [`tools/design/check.py`](../tools/design/check.py).

The module writes those colors two ways:

- Into the current session, by calling `Set-PSReadLineOption` directly, so the change is immediate.
- Into the next session, by the single marked profile line, which calls `Import-ChromaSession`. That command reads the active theme from state and applies the built-in template. Theme text is not interpolated into the profile.

`#RRGGBB` token colors need PSReadLine 2.0.0 or newer. `InlinePrediction`, `ListPrediction`, and `ListPredictionSelected` need PSReadLine 2.2.0 or newer. `chroma apply` warns when those prediction keys are skipped and points at `Install-Module PSReadLine -Scope CurrentUser -Force`. `Import-ChromaSession` skips them without a warning. The Windows Terminal scheme is still written.

Handlers are not representable: `AddToHistoryHandler`, `CommandValidationHandler`, `ViModeChangeHandler`, `PromptText`, and `PredictionSource` are outside this object on purpose. Prediction plugins can load code, so v1 does not set `PredictionSource`.

### layout.preset

| Preset | What the template renders |
| --- | --- |
| `classic` | Current location and `>` on one line |
| `twoLine` | Current location on the first line, `>` on the second |
| `pathAndBranch` | Current location, then the git branch name when the location is inside a work tree, then `>` |

The branch name comes from a fixed git invocation inside the module, not from the theme. If git is unavailable or the directory is not a work tree, the template omits the branch. The theme cannot replace that command or the prompt character.

### Formatting colors

PowerShell 7.2 and newer color directory listings and tables with PSStyle. Apply sets those properties in the current session, and `Import-ChromaSession` sets them in a new session. Windows PowerShell 5.1 has no PSStyle variable. Apply skips the step and does not error.

The sequences are indexed ANSI colors from fixed module code, built with `[char]27`, so they follow the active Windows Terminal scheme. The theme file has no PSStyle key. `FileInfo.Extension` stays as the user left it.

| Property | Sequence |
| --- | --- |
| `FileInfo.Directory` | Bold blue `ESC[1;34m`, no background |
| `FileInfo.SymbolicLink` | Cyan `ESC[36m` |
| `FileInfo.Executable` | Green `ESC[32m` |
| `Formatting.TableHeader` | Bold scheme foreground `ESC[1;39m` |
| `Formatting.FormatAccent` | Bold blue `ESC[1;34m` |
| `Formatting.Warning` | Yellow `ESC[33m` |
| `Formatting.Verbose` | Cyan `ESC[36m` |
| `Formatting.Debug` | Bright black `ESC[90m` |
| `Formatting.Error` and `Formatting.ErrorAccent` | `prompt.psReadLine.colors.Error` as text: an indexed code, or `ESC[39m` when it equals `colors.foreground` and is not a slot. A match on `colors.background` stays `ESC[38;2;R;G;Bm`. Bright red `ESC[91m` when that color is absent or not hex |

Apply writes a property only while its current value is still PowerShell's default, or still a sequence Chroma wrote. The originals are stored in Chroma's state and survive a later theme switch. `chroma undo` writes those originals back when the live value is still the one Chroma set. The error sequence is built from the validated `#RRGGBB` digits. Theme text is not interpolated into script.

Apply updates the prompt function in the current session. By default it also writes exactly one marked line into `$PROFILE` for both Windows PowerShell 5.1 and PowerShell 7, so a new session of either edition loads the active theme from Chroma's state file. `-CurrentOnly` writes only the `$PROFILE` of the edition that invoked `chroma`. The line imports this module and calls `Import-ChromaSession`. The slug and the colors stay in state. Theme text is not part of the profile script:

```powershell
if (Import-Module Chroma -PassThru -ErrorAction SilentlyContinue) { Import-ChromaSession } # chroma:active
```

If `Chroma` is not on `PSModulePath`, the line uses the absolute path of `Chroma.psd1` inside the same `if (Import-Module -Name '...' -PassThru -ErrorAction SilentlyContinue)` guard. A missing module does not call `Import-ChromaSession` and does not fail the prompt. Apply replaces an older marked line and updates the recorded line and hash so undo can remove it.

A later apply replaces that line. It does not add a second one. `chroma undo` (`Restore-ChromaTheme`) removes the line when it still matches the line Chroma wrote, and restores the previous prompt function in the current session. If the user has edited the line, undo leaves it and warns.

## How commands use the file

| Command | Reads | Writes |
| --- | --- | --- |
| `chroma list` | `slug`, `name`, `tone`, and the 16 ANSI colors for the swatch | Nothing |
| `chroma preview <slug>` | `colors`, and `prompt` when choosing sample colors | Nothing |
| `chroma apply <slug>` | The whole document | `settings.json` (scheme, profile keys, and a global window theme on Windows Terminal 1.16 or newer), `$PROFILE` for every PowerShell edition unless `-CurrentOnly`, current-session PSReadLine, PSStyle formatting colors on PowerShell 7.2 and newer, and the prompt. The tab row color applies to every profile. Use `-NoWindowTheme` to leave it unchanged |
| `chroma import <file>` | The whole document and `assets/` | The theme library, after validation. Fails when the slug exists unless `-Force` |
| `chroma undo` | The record of keys Chroma wrote, and the post-apply hash | Reverts only those keys, the profile region, the previous session colors, and the recorded PSStyle values |
| `Test-ChromaTheme` | The document | Nothing |

`chroma list` with `-Json` returns the same records, including hex colors, and does not print ANSI.

`chroma preview` paints a canned session. It does not run `git status` and it does not run a failing command. Each sample line uses the theme background and then resets.

1. A sample prompt in the layout preset (or `classic` when the theme has no preset). `PS`, the path, the brackets, and `>` use `foreground`. The branch uses `cyan`. `pathAndBranch` is `[main] >`.
2. A tokenized command. Token colors come from `prompt.psReadLine.colors`. A missing token falls back to a palette slot, so a theme that omits `InlinePrediction` still previews that token in `brightBlack`.
3. A sample `git status` listing. Staged paths use `green`. Modified, unstaged paths use `red`. Directory mode bits use `brightBlack`.
4. A selection of the current theme slug, and a list-prediction row for `chroma preview <slug>`. Those backgrounds cover only their text.
5. A short error line that fits in 80 columns. The text uses `prompt.psReadLine.colors.Error` when set, and `red` otherwise.

Preview does not use SGR 39. Lines wider than the window are split on spaces, so a hex color or a slug stays intact, and each piece restores the theme background before erase-in-line. The footer wraps on word boundaries, so each word stays whole and no footer row is wider than the window. The preview ends with a footer, labeled chips, and the 16-color swatch. A colored swatch in a window narrower than 64 columns is two rows of eight chips, 32 cells each. A plain swatch in a window narrower than 63 columns is four hex codes per row: normal 0-3, normal 4-7, bright 0-3, then bright 4-7. Below 32 columns those rows are cut at the window edge. Redirected output, a pipeline, and `NO_COLOR` print the same text with no escape sequences.

Preview does not change the font, opacity, acrylic, or background image. Those are Windows Terminal profile settings and show up after `chroma apply`, when Windows Terminal reloads `settings.json`.

`-WhatIf` on apply, import, and undo prints the intended copy, JSONC patch, and profile region, then writes nothing.

### Undo

`Restore-ChromaTheme` (`chroma undo`) does not replace `settings.json` with a backup of the whole file. It reverts only the keys Chroma wrote: the scheme entry it created, the window theme and global `theme` key it set, the profile appearance keys it set, and the one marked line in `$PROFILE`. If `theme` was missing before Chroma, undo removes the key.

Apply records a hash of `settings.json` after the write. Undo compares the current file to that hash. When they differ, someone edited the file after apply. Undo warns and does not wipe those edits. It reverts a Chroma key only when the current value is still the value Chroma wrote. When the user has changed that key, Undo leaves the user's value and reports the conflict.

## Versioning and forward compatibility

`schemaVersion` is an exact match, not a range. A 1.0 consumer rejects every other value. Unknown properties are errors in 1.0. Chroma does not ignore unknown keys: an ignored key is a place for a future file to hide behavior from an older module.

`$schema` does not select the rules. It is an optional URL for editors. A 1.0 document may omit it, or set a versioned URL such as `https://raw.githubusercontent.com/RHelman/Terminus-Chroma/schema-v1.0/schema/theme.schema.json`. The host and repository can change. The path must contain `schema-vMAJOR.MINOR`. A URL pinned to the `main` branch is not valid.

Once the module ships, tag the accepted 1.0 schema as `schema-v1.0` and stop editing that tagged file. Later additive changes use a new `schemaVersion` and a new tag. While the module has not shipped, review can still change this file; the version string stays `"1.0"`.

`metadata.version` is the theme's own version. The module stores it and shows it. It does not decide whether the file loads.

## How to make a theme

1. Copy [`examples/harbor-night.tctheme.json`](../examples/harbor-night.tctheme.json) or [`examples/paper-lantern.tctheme.json`](../examples/paper-lantern.tctheme.json) to `<slug>.tctheme.json`.
2. Set `metadata.slug` to the command name you want (`harbor-night`). Set `metadata.name` to the label people should see. Apply stores the scheme as `Chroma - <name>`.
3. Set `tone`, `author`, `version`, and `description`. Add `accentColor` and `tags` if you want them on a card.
4. Fill `colors`. You can paste the color properties from a Windows Terminal scheme. Drop the scheme `name`. Keep `purple` and `brightPurple`; do not rename them to magenta.
5. Add `appearance` for the font, opacity, cursor, and padding you want. Leave out any setting the user should keep.
6. For a background, put a PNG, JPG, or GIF in `assets/` next to the theme and set `backgroundImage` to `assets/<file>.png`. The extension may be any case (`bg.PNG`). Import lowercases it. Do not use a reserved device name such as `aux.png`. Set stretch, opacity, and alignment only together with that path.
7. Optionally add `prompt.psReadLine.colors` (six-digit hex) and `prompt.layout.preset` (`classic`, `twoLine`, or `pathAndBranch`).
8. Validate the file:

```bash
pip install "check-jsonschema==0.38.2"
python3 -m check_jsonschema --schemafile schema/theme.schema.json harbor-night.tctheme.json
```

`bash scripts/validate-themes.sh` checks the themes in this repository. The same check in the module is `Test-ChromaTheme -Path .\harbor-night.tctheme.json`, then `chroma import`, `chroma preview`, and `chroma apply`.

## Validation in this repository

| Path | Expected result |
| --- | --- |
| `themes/<slug>/<slug>.tctheme.json` | Valid bundled themes. Directory name and filename stem equal `metadata.slug`. A declared `backgroundImage` exists on disk. Contrast bars in [`tools/design/check.py`](../tools/design/check.py) pass |
| `examples/*.tctheme.json` | Valid. Filename stem equals `metadata.slug`. A declared `backgroundImage` exists on disk. The same contrast bars pass |
| `tests/fixtures/valid/*.json` | Valid, including a colors-only document with no `appearance` and no `prompt`. Fixtures are schema-only; they are not contrast-checked |
| `tests/fixtures/invalid/*.json` | Invalid. Each file is well-formed JSON and fails for the reason in [`expected-failures.json`](../tests/fixtures/expected-failures.json): a JSON path and a schema keyword |

The invalid set covers a script property on `prompt`, an Oh My Posh config, a prompt format string, an ANSI PSReadLine color, a bad hex color, unknown keys, a remote background URL, a `..` background path, a slug that is not a command name, trailing and doubled hyphens, reserved device names (`con`, `nul`, `aux`, `com1`, `lpt9`, `assets/aux.png`), a trailing newline in a slug, a name, and a color, and description text containing ESC (`\u001b`), U+009B, a bidi override, a zero-width space, U+2028, U+2029, U+2060, U+FEFF, U+00AD, U+180E, and U+3164. `tests/fixtures/valid/uppercase-extension.json` accepts `assets/bg.PNG` and punctuation in the display name.

CI runs [`.github/workflows/validate-themes.yml`](../.github/workflows/validate-themes.yml), which installs `check-jsonschema` 0.38.2 and runs `scripts/validate-themes.sh`. The script checks this schema against the draft 2020-12 metaschema, validates every bundled theme and example, and runs `tools/design/check.py` so those files also meet the contrast bars. Render previews are not part of CI.

## Deferred

v1 does not include these. They are omitted on purpose, not forgotten.

- The WinUI gallery and online sharing. The module is `Chroma/` in this repository. Command details are in [cli.md](cli.md).
- conhost, Command Prompt profiles, and WSL profiles.
- Raw PowerShell, script blocks, Oh My Posh, and remote theme URLs.
- PSReadLine ANSI colors, ConsoleColor names, and prediction plugins.
- Font OpenType features and axes, `unfocusedAppearance`, `adjustIndistinguishableColors`, pixel shaders, and the retro terminal effect.
- Alpha in hex colors.
- Arbitrary prompt text or a user-supplied segment list.
