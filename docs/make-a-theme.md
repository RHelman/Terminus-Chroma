# Make your own theme

This guide walks you through making a Chroma theme with your own colors, trying it, and sharing it. It takes about five minutes to read. For every field and rule, see [theme-format.md](theme-format.md). For every command and switch, see [cli.md](cli.md).

## What a theme is

A theme is one JSON file named `<slug>.tctheme.json`, for example `harbor-dusk.tctheme.json`. The slug is the theme's command-line name (more on that below).

Chroma is strict about the file:

- Strict JSON: no comments and no trailing commas.
- Saved as UTF-8 without a BOM. (A BOM is a few invisible bytes some editors put at the start of a file. Chroma refuses files that have one. UTF-16 files are refused too.)
- One theme per file. Unknown keys are errors, so a typo in a key name fails instead of being ignored.

A theme only holds data: colors, a few Windows Terminal appearance settings, and prompt colors. It can't run code.

## 1. Start from a copy

The easiest start is a copy of a theme that already works. Chroma ships two examples and eight bundled themes:

- `harbor-night` (dark) and `paper-lantern` (light) in `examples/`
- the bundled themes in `themes/<slug>/<slug>.tctheme.json`

All of them are already on `chroma list`, so you can look at them first with `chroma preview harbor-night` or `chroma preview paper-lantern`.

**If you have a clone of the repository,** they're in [`../examples/`](../examples/) and [`../themes/`](../themes/).

**If you installed from the PowerShell Gallery,** they're inside the installed module folder. This finds that folder, lists the theme files, and copies the light example into the current folder under a new name:

```powershell
$chroma = (Get-Module Chroma -ListAvailable | Sort-Object Version -Descending | Select-Object -First 1).ModuleBase
Get-ChildItem "$chroma\examples", "$chroma\themes" -Recurse -Filter *.tctheme.json
Copy-Item "$chroma\examples\paper-lantern.tctheme.json" .\harbor-dusk.tctheme.json
```

Tip: `paper-lantern` is the simplest starting point. If you're making a dark theme, `harbor-night` gives you dark colors to start from. `harbor-night` uses a background image from `examples/assets/`. If you copy it, copy the `assets` folder too, or delete the `backgroundImage` lines (see [Appearance](#5-appearance-optional)).

Always edit your own copy, not the files inside the module folder or the theme library.

## 2. Edit the metadata

Leave `"schemaVersion": "1.0"` at the top of the file as it is. It's required, and without it you'll get `Missing required property 'schemaVersion'`.

`metadata` describes the theme. This is a fragment of a theme file, not a whole file:

```json
"metadata": {
  "name": "Harbor Dusk",
  "slug": "harbor-dusk",
  "author": "Your Name",
  "version": "1.0.0",
  "description": "Dusky blue water with warm lamp-light accents.",
  "tone": "dark",
  "accentColor": "#F0B86E",
  "tags": ["dark", "calm"]
}
```

| Field | Required | What to put there |
| --- | --- | --- |
| `name` | yes | The label shown in `chroma list`, 1–64 characters. Windows Terminal gets a color scheme named `Chroma - <name>`. |
| `slug` | yes | The name you type in commands, like `chroma apply harbor-dusk`. See the rules below. |
| `author` | yes | You, 1–80 characters. |
| `version` | yes | Your own version of the theme, as three numbers like `1.0.0`. `1.0` isn't accepted. Bump it when you change things. |
| `description` | yes | One short sentence, up to 280 characters. |
| `tone` | yes | `dark` or `light`. See below. |
| `accentColor` | no | A color for gallery cards. It isn't written to your terminal colors. |
| `tags` | no | 1–8 different lowercase tags of up to 24 characters each, like `dark` or `high-contrast`. Leave the key out if you have none. |

**Slug rules.** Lowercase letters and digits, with single hyphens between words. 2 to 32 characters. `harbor-dusk` works. `Harbor Dusk`, `harbor_dusk`, `harbor-`, and `harbor--dusk` don't. Windows device names like `con`, `nul`, `aux`, `com1`, and `lpt1` aren't allowed either.

Pick a slug that's new. If you already imported a theme with the same slug, `chroma import` stops unless you pass `-Force`. If your slug matches a bundled theme or example, your imported copy takes its place on the list.

**Tone.** `chroma list` uses it to group themes, dark first. On Windows Terminal 1.16 or newer, apply also uses it to set the window's light or dark mode, which decides whether tab text is black (`light`) or white (`dark`). Use `-NoWindowTheme` with apply to skip that. Set `tone` to match your background, not the example you copied: `paper-lantern` is `light`, so change it if your theme is dark.

## 3. Pick your colors

`colors` is your terminal's color scheme. Colors are `#RRGGBB` or the short `#RGB` (`#ABC` means `#AABBCC`). Color names, `rgb()`, and alpha (`#RRGGBBAA`) aren't allowed. The keys match Windows Terminal's, so you can paste the colors from a scheme in your Windows Terminal `settings.json`. Leave out the scheme's `name`, and keep `purple` and `brightPurple` (not `magenta`).

Programs you run don't pick arbitrary colors. They mostly pick from these 16 palette colors (the 8 normal ANSI colors plus 8 bright ones). So every one of them needs to be readable on your background, even the ones you don't think you use.

| Key | What it's used for |
| --- | --- |
| `background` | The terminal background. Required. |
| `foreground` | Normal text, and the prompt path and `>`. Required. |
| `cursorColor` | The cursor. Optional; Windows Terminal keeps its default if you leave it out. |
| `selectionBackground` | The highlight behind selected text. Optional. |
| `black` | ANSI color 0. On a dark theme this is usually close to the background. |
| `red` | ANSI 1. Modified files in the preview's `git status`, and the preview's error line when you don't set an `Error` prompt color. |
| `green` | ANSI 2. Staged files in the preview's `git status`, and executables in PowerShell 7.2+ listings. |
| `yellow` | ANSI 3. Warnings in PowerShell 7.2+. |
| `blue` | ANSI 4. Directories in PowerShell 7.2+ listings (bold). |
| `purple` | ANSI 5 (magenta). |
| `cyan` | ANSI 6. The git branch in the `pathAndBranch` prompt, symbolic links, and verbose messages. |
| `white` | ANSI 7. On a light theme this is usually close to the background. |
| `brightBlack` | ANSI 8. Debug messages in PowerShell 7.2+, and the preview's comments when you don't set a `Comment` color. |
| `brightRed` … `brightWhite` | ANSI 9–15. Brighter versions of the colors above. `brightRed` is the PowerShell 7.2+ error color when your theme doesn't set an `Error` prompt color. |

Every key above is required except `cursorColor` and `selectionBackground`.

## 4. Color the prompt (optional)

`prompt.psReadLine.colors` colors the command line as you type. Any token you leave out keeps whatever colors you have now. Values must be six-digit `#RRGGBB`. Fragment:

```json
"prompt": {
  "psReadLine": {
    "colors": {
      "Command": "#8AAEF5",
      "Parameter": "#7CD6C8",
      "String": "#ADEC9A",
      "Comment": "#7B87A0",
      "Error": "#EF8692",
      "Selection": "#2A3350"
    }
  },
  "layout": { "preset": "twoLine" }
}
```

The main tokens:

- `Command` (like `Get-ChildItem`), `Parameter` (like `-Path`), `String`, `Variable`, `Number`, `Operator`, `Keyword`, `Type`, `Member`, `Comment`, and `Default` (anything else).
- `Error` colors errors in what you type, and PowerShell 7.2+ error messages too.
- `Emphasis` (like a history search match), `ContinuationPrompt`, `InlinePrediction`, and `ListPrediction`.
- `Selection` and `ListPredictionSelected` are **background** colors: the selected text, and the selected row in the prediction list. Pick a color your text stays readable on.

**Reuse your palette.** Every token except `Selection` and `ListPredictionSelected` should use the exact same hex as one of your 16 palette colors or `foreground`. Then text already on screen changes with the palette when you switch themes, instead of keeping an old color. Chroma will still import a theme that doesn't do this, but the `check.py` design check in [Make it readable](#9-make-it-readable) fails any token that isn't a palette color.

`InlinePrediction`, `ListPrediction`, and `ListPredictionSelected` need PSReadLine 2.2.0 or newer. If yours is older, `chroma apply` warns, skips them, and suggests `Install-Module PSReadLine -Scope CurrentUser -Force`.

`layout.preset` picks the prompt shape:

| Preset | Looks like |
| --- | --- |
| `classic` | Location and `>` on one line |
| `twoLine` | Location on one line, `>` on the next |
| `pathAndBranch` | Location, then the git branch when you're in a repository, then `>` |

## 5. Appearance (optional)

`appearance` sets Windows Terminal profile settings. Leave out anything you want to keep as it is; Chroma only changes the keys you include. If you include `appearance`, it needs at least one key.

| Key | Allowed values |
| --- | --- |
| `font.face` | A font family name, like `"Cascadia Mono"`. Letters, digits, spaces, `.`, `_`, `-` |
| `font.size` | Points, 1 to 128 |
| `font.weight` | `thin`, `extra-light`, `light`, `semi-light`, `normal`, `medium`, `semi-bold`, `bold`, `extra-bold`, `black`, `extra-black`, or a whole number from 100 to 990 |
| `opacity` | Whole number 0–100. `100` is solid |
| `useAcrylic` | `true` or `false` |
| `cursorShape` | `bar`, `vintage`, `underscore`, `filledBox`, `emptyBox`, `doubleUnderscore` |
| `cursorHeight` | Whole number 1–100. Only with `"cursorShape": "vintage"` |
| `padding` | A whole number 0–200, or a string like `"8, 8"` or `"12, 8, 12, 8"` |
| `intenseTextStyle` | `none`, `bold`, `bright`, `all` |
| `backgroundImage` | `assets/<file>` with a `png`, `jpg`, `jpeg`, or `gif` extension |
| `backgroundImageStretchMode` | `none`, `fill`, `uniform`, `uniformToFill` |
| `backgroundImageOpacity` | A number from 0 to 1, like `0.2` |
| `backgroundImageAlignment` | `center`, `left`, `top`, `right`, `bottom`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight` |

**Background images.** Put the image in a folder named `assets` next to your theme file, and point at it with a relative path. Keep the file name simple: letters, digits, `-`, and `_`.

```text
harbor-dusk.tctheme.json
assets/
  dusk.png
```

```json
"backgroundImage": "assets/dusk.png"
```

That fragment goes inside `appearance`. URLs, full paths like `C:\...`, and `..` aren't allowed. The three `backgroundImage...` settings only work together with `backgroundImage`.

## 6. Add the `$schema` line

Keep this line at the top of your file (both examples already have it):

```json
"$schema": "https://raw.githubusercontent.com/RHelman/Terminus-Chroma/schema-v1.0/schema/theme.schema.json",
```

Editors that read `$schema`, like VS Code, can use it to suggest keys and flag mistakes as you type. Chroma itself never downloads it; it checks your file with the schema built into the module. The line is optional.

## 7. Check it

Run:

```powershell
chroma validate .\harbor-dusk.tctheme.json
```

It checks the encoding, duplicate keys, every schema rule, and that a background image exists inside `assets/`. When the file is good, you'll see:

```text
'C:\themes\harbor-dusk.tctheme.json' is a valid theme.
```

When something's wrong, you get the JSON path and the rule that failed, for example:

```text
chroma: Theme is not valid. $.metadata.slug pattern: Value does not match the required pattern.
```

Here `$.metadata.slug` means "the `slug` key inside `metadata`". Fix it and run `chroma validate` again.

## 8. Try it

`chroma preview` and `chroma apply` take a slug, not a file, so import your theme first:

1. Import it into your theme library:

   ```powershell
   chroma import .\harbor-dusk.tctheme.json
   ```

   You'll see `Imported harbor-dusk to <folder>`.

2. Preview it. This paints a sample session in your colors without changing anything. Its footer shows your background and foreground hex and the contrast between them.

   ```powershell
   chroma preview harbor-dusk
   ```

   Preview doesn't show the font, opacity, cursor, or background image. Those show up after you apply.

3. Apply it:

   ```powershell
   chroma apply harbor-dusk
   ```

   If you're in PowerShell 7, the first apply may also say `Windows PowerShell 5.1 tabs won't get this theme's prompt colors until you run chroma install.` Your PowerShell 7 tabs are fine. Run `chroma install` once if you also use 5.1.

   `chroma harbor-dusk` does the same thing. Add `-WhatIf` to see what it would change without writing anything. The tab row color applies to every Windows Terminal profile; add `-NoWindowTheme` if you'd rather leave it alone.

4. Check what's active:

   ```powershell
   chroma current
   ```

   It prints the slug, name, and tone, like `harbor-dusk  Harbor Dusk  dark`.

5. Go back to how things were before you applied any Chroma theme:

   ```powershell
   chroma undo
   ```

   Undo restores your settings, but leaves the copy of any background image in the `chroma\<slug>` folder next to Windows Terminal's `settings.json`. You can delete that folder.

**After you edit your file,** import it again with `-Force`, then apply again:

```powershell
chroma import .\harbor-dusk.tctheme.json -Force
chroma apply harbor-dusk
```

`-Force` replaces the copy in your library and keeps a backup of the old one. Import never changes your original file.

## 9. Make it readable

Chroma doesn't check contrast when you import or apply. Only the schema rules are enforced. Still, here are the targets every bundled theme and example meets, and they're good ones to aim for:

- `foreground` at least **7:1** against `background`.
- The other palette colors at least **4.5:1** against `background`. (`black` on a dark theme, `white` on a light theme, and `brightWhite` on either are exceptions, because they can sit close to the background.)
- Prompt colors at least 4.5:1 too, including `Comment` and `InlinePrediction`.
- `red` and `green` clearly different, including for people with red-green color blindness.

`chroma preview` shows the foreground-to-background contrast in its footer. For the other colors, any online WCAG contrast checker works.

**If you have a clone,** you can run the same check the bundled themes use on your own file. It needs Python 3 and prints `PASS`, or `FAIL:` with the reasons:

```bash
python3 tools/design/check.py path/to/harbor-dusk.tctheme.json
```

## 10. Share it

Send the one `.tctheme.json` file. If it uses a background image, send its `assets/` folder too, next to the file. The other person runs:

```powershell
chroma import .\harbor-dusk.tctheme.json
chroma apply harbor-dusk
```

Imported themes live in `$env:LOCALAPPDATA\Chroma\themes\<slug>`. Windows PowerShell 5.1 and PowerShell 7 share that folder. `chroma uninstall` keeps them, and tells you where they are. To delete them too, use `chroma uninstall -RemoveThemes`.

## Troubleshooting

- **`chroma: Theme is not valid.` …** The rest of the line names the key and the rule that failed. Run `chroma validate <file>` while you fix it.
- **`chroma: Theme file starts with a UTF-8 BOM: <path>`** or **`chroma: Theme file must be UTF-8 without a BOM: <path>`.** Save the file again as UTF-8 without a BOM. UTF-16 isn't accepted either.
- **`Skipped theme file '<path>' because it isn't saved as UTF-8 without a BOM.`** You may see this in `chroma list` if a file inside your theme library was edited and saved with the wrong encoding. Fix your own copy, then run `chroma import <file> -Force`.
- **`Skipped theme file '<path>' because it isn't a valid theme. For details, run:`** followed by `chroma validate '<path>'`. Run that command to see what's wrong.
- **`chroma: Theme 'harbor-dusk' is already installed. Use -Force to replace it.`** You already imported that slug. Add `-Force` to replace it, or pick a new slug.
- **`chroma: Theme 'harbor-dusk' was not found.`** Import the file first, and check the slug's spelling. `chroma preview` and `chroma apply` take the slug, not the file name.
- **`chroma: backgroundImage file was not found: assets/<file>`.** Put the image in the `assets` folder next to your theme file, with the same name.
- **Windows PowerShell 5.1 says running scripts is disabled.** Run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once, then open a new tab.
- **`chroma: Theme files are strict JSON and cannot contain comments.`** or **`… cannot contain trailing commas.`** Remove the `//` or `/* */` comment, or the comma after the last item in a list or object.
- **`chroma: Unescaped control character in JSON string.`** Usually a missing closing quote, so the string runs onto the next line.
- **`chroma: Duplicate key '<key>'.`** The same key appears twice in one object. Keep one.

<details>
<summary>The whole Harbor Dusk file</summary>

This is the complete file the fragments above come from. It passes `chroma validate` and the contrast check.

```json
{
  "$schema": "https://raw.githubusercontent.com/RHelman/Terminus-Chroma/schema-v1.0/schema/theme.schema.json",
  "schemaVersion": "1.0",
  "metadata": {
    "name": "Harbor Dusk",
    "slug": "harbor-dusk",
    "author": "Your Name",
    "version": "1.0.0",
    "description": "Dusky blue water with warm lamp-light accents.",
    "tone": "dark",
    "accentColor": "#F0B86E",
    "tags": ["dark", "calm"]
  },
  "colors": {
    "background": "#161B2B",
    "foreground": "#DCE3EE",
    "cursorColor": "#F0B86E",
    "selectionBackground": "#2A3350",
    "black": "#161B2B",
    "red": "#F07178",
    "green": "#ADEC9A",
    "yellow": "#F0B86E",
    "blue": "#8AAEF5",
    "purple": "#C79BEB",
    "cyan": "#7CD6C8",
    "white": "#CBD3E0",
    "brightBlack": "#7B87A0",
    "brightRed": "#EF8692",
    "brightGreen": "#C3F0B2",
    "brightYellow": "#FFD9A0",
    "brightBlue": "#B2CBFF",
    "brightPurple": "#E0C2F7",
    "brightCyan": "#B4F5EA",
    "brightWhite": "#F5F8FC"
  },
  "appearance": {
    "font": { "face": "Cascadia Mono", "size": 12, "weight": "normal" },
    "cursorShape": "bar",
    "padding": 8
  },
  "prompt": {
    "psReadLine": {
      "colors": {
        "Command": "#8AAEF5",
        "Parameter": "#7CD6C8",
        "String": "#ADEC9A",
        "Variable": "#C79BEB",
        "Number": "#F0B86E",
        "Keyword": "#C79BEB",
        "Comment": "#7B87A0",
        "Error": "#EF8692",
        "Default": "#DCE3EE",
        "Selection": "#2A3350",
        "ListPredictionSelected": "#283249"
      }
    },
    "layout": { "preset": "twoLine" }
  }
}
```

</details>
