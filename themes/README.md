# Terminus-Chroma starter themes

Eight original starter themes in theme format v1.0 (`schemaVersion` `"1.0"`). Apply with `chroma apply <slug>`.

![overview](../docs/previews/overview.png)

Every theme passes `check-jsonschema` 0.38.2 against [`schema/theme.schema.json`](../schema/theme.schema.json) (draft 2020-12) and these bars (WCAG 2.x contrast vs background):

- foreground >= 7:1; red, green, yellow, blue, purple, cyan and bright variants >= 4.5:1 (plus `white` on dark, `black` on light). `black` on dark themes and `white` on light themes stay exempt; they are background slots
- brightBlack >= 4.5:1. Comment, InlinePrediction, and ContinuationPrompt also require 4.5:1 against the terminal background, the same bar as every other PSReadLine text token
- each PSReadLine foreground token equals one of the 16 ANSI palette colors or `colors.foreground`, so a numbered SGR can recolor text already on screen. `Selection` and `ListPredictionSelected` may stay off the palette. A token that cannot clear 4.5:1 on any of those colors is listed in `PALETTE_TOKEN_EXCEPTIONS` in [`tools/design/check.py`](../tools/design/check.py)
- PSReadLine `Selection` and `ListPredictionSelected` are BACKGROUND colors: >= 1.3:1 from the terminal background, with the foreground and every main token >= 4.5:1 on them. Muted tokens on those backgrounds are advisory at 3:1
- terminal `selectionBackground` keeps the foreground >= 4.5:1; cursor >= 3:1
- window tab row: the active tab (terminal background) against the row mixed 8% toward the foreground is >= 1.15:1, and that same 8% mix is the inactive-tab color, so an active tab against an inactive tab is also >= 1.15:1. Tab text on the row is >= 4.5:1. Tab text is `#000000` when `metadata.tone` is light and `#FFFFFF` when it is dark, matching Windows Terminal `Tab.cpp`
- red vs green: dE >= 40 normal, >= 20 deuteranopia, >= 15 protanopia (Machado 2009); bright vs normal dE >= 12; hue slots dE >= 20 apart

| Theme | Slug | Tone | Background | Foreground | fg | Min ANSI | brightBlack | Selection bg (vs bg / fg on it / min token) | ListPredictionSelected bg (vs bg / fg / min token) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Ember | `ember` | dark | `#1A1311` | `#F1E3D3` | 14.56 | 5.18 (red) | 4.51 | `#3F2A1E` 1.36 / 10.68 / 5.44 | `#38302C` 1.42 / 10.24 / 5.22 |
| Tidepool | `tidepool` | dark | `#0A1E24` | `#D3ECEC` | 13.87 | 5.47 (red) | 4.55 | `#133840` 1.36 / 10.18 / 5.62 | `#1C3949` 1.41 / 9.81 / 5.42 |
| Moss | `moss` | dark | `#171C17` | `#D8DCCD` | 12.38 | 5.53 (red) | 4.51 | `#2D3528` 1.36 / 9.11 / 4.96 | `#2D373A` 1.42 / 8.75 / 4.76 |
| Neon Arcade | `neon-arcade` | dark | `#0E0B1A` | `#F0EAFF` | 16.57 | 5.97 (red) | 4.53 | `#431A44` 1.36 / 12.19 / 5.01 | `#1D2D4C` 1.42 / 11.70 / 4.81 |
| Cyberpunk | `cyberpunk` | dark | `#0A0C13` | `#D9E0EA` | 14.70 | 5.97 (red) | 4.52 | `#421D38` 1.36 / 10.79 / 4.58 | `#102F36` 1.38 / 10.66 / 4.52 |
| Machine Cult | `machine-cult` | dark | `#160D0C` | `#E4DFD8` | 14.44 | 4.99 (red) | 4.63 | `#47201B` 1.36 / 10.63 / 5.53 | `#352628` 1.33 / 10.86 / 5.64 |
| Linen | `linen` | light | `#F6F0E6` | `#2E2620` | 13.10 | 4.71 (brightYellow) | 4.50 | `#E7CBBA` 1.36 / 9.65 / 5.54 | `#DCCCAC` 1.40 / 9.39 / 5.39 |
| Glacier | `glacier` | light | `#F2F7FA` | `#1A2733` | 14.08 | 4.70 (brightCyan) | 4.52 | `#C1D8ED` 1.36 / 10.36 / 5.52 | `#C1D5E6` 1.40 / 10.08 / 5.37 |

## Ember (`ember`)

A warm, low-lit charcoal with amber and coral, like a fire burning down.

- dark; layout `pathAndBranch`; Cascadia Code 12pt; cursor `filledBox`
- bg `#1A1311`, fg `#F1E3D3`: **14.56:1**; min ANSI **5.18:1** (red)
- Red/green dE 87 normal, 24 deuteranopia, 36 protanopia
- [`ember/ember.tctheme.json`](ember/ember.tctheme.json), [`docs/previews/ember.png`](../docs/previews/ember.png)

## Tidepool (`tidepool`)

Deep teal ocean water with sea-glass greens and coral, cool and focused.

- dark; layout `twoLine`; Cascadia Mono 12pt; cursor `bar`
- bg `#0A1E24`, fg `#D3ECEC`: **13.87:1**; min ANSI **5.47:1** (red)
- Red/green dE 92 normal, 27 deuteranopia, 32 protanopia
- [`tidepool/tidepool.tctheme.json`](tidepool/tidepool.tctheme.json), [`docs/previews/tidepool.png`](../docs/previews/tidepool.png)

## Moss (`moss`)

Calm, muted forest greens and lichen tones for long, quiet sessions.

- dark; layout `classic`; Cascadia Mono 12pt; cursor `underscore`
- bg `#171C17`, fg `#D8DCCD`: **12.38:1**; min ANSI **5.53:1** (red)
- Red/green dE 60 normal, 23 deuteranopia, 26 protanopia
- [`moss/moss.tctheme.json`](moss/moss.tctheme.json), [`docs/previews/moss.png`](../docs/previews/moss.png)

## Neon Arcade (`neon-arcade`)

Bold retro arcade neon on deep indigo, loud but still easy to read.

- dark; layout `pathAndBranch`; Cascadia Code 13pt; cursor `vintage`
- bg `#0E0B1A`, fg `#F0EAFF`: **16.57:1**; min ANSI **5.97:1** (red)
- Red/green dE 131 normal, 28 deuteranopia, 45 protanopia
- [`neon-arcade/neon-arcade.tctheme.json`](neon-arcade/neon-arcade.tctheme.json), [`docs/previews/neon-arcade.png`](../docs/previews/neon-arcade.png)

## Cyberpunk (`cyberpunk`)

A gritty high-tech city at night: rain-slick chrome on cold blue-black, cut with electric yellow, hot magenta, acid cyan and toxic green.

- dark; layout `pathAndBranch`; Cascadia Code 12pt; cursor `filledBox`
- bg `#0A0C13`, fg `#D9E0EA`: **14.70:1**; min ANSI **5.97:1** (red)
- Red/green dE 127 normal, 27 deuteranopia, 70 protanopia
- [`cyberpunk/cyberpunk.tctheme.json`](cyberpunk/cyberpunk.tctheme.json), [`docs/previews/cyberpunk.png`](../docs/previews/cyberpunk.png)

## Machine Cult (`machine-cult`)

Forge-red and tarnished chrome on oxidized iron, lit by old phosphor screens and brass warning lamps.

- dark; layout `twoLine`; Cascadia Mono 12pt; cursor `vintage`
- bg `#160D0C`, fg `#E4DFD8`: **14.44:1**; min ANSI **4.99:1** (red)
- Red/green dE 101 normal, 23 deuteranopia, 37 protanopia
- [`machine-cult/machine-cult.tctheme.json`](machine-cult/machine-cult.tctheme.json), [`docs/previews/machine-cult.png`](../docs/previews/machine-cult.png)

## Linen (`linen`)

Soft, warm unbleached paper with ink-brown text and earthy accents.

- light; layout `twoLine`; Cascadia Mono 12pt; cursor `bar`
- bg `#F6F0E6`, fg `#2E2620`: **13.10:1**; min ANSI **4.71:1** (brightYellow)
- Red/green dE 85 normal, 31 deuteranopia, 16 protanopia
- [`linen/linen.tctheme.json`](linen/linen.tctheme.json), [`docs/previews/linen.png`](../docs/previews/linen.png)

## Glacier (`glacier`)

Crisp, cool near-white with slate ink and clear ice-blue accents.

- light; layout `pathAndBranch`; Cascadia Code 12pt; cursor `bar`
- bg `#F2F7FA`, fg `#1A2733`: **14.08:1**; min ANSI **4.70:1** (brightCyan)
- Red/green dE 88 normal, 32 deuteranopia, 17 protanopia
- [`glacier/glacier.tctheme.json`](glacier/glacier.tctheme.json), [`docs/previews/glacier.png`](../docs/previews/glacier.png)

## Retuned repo examples

[`examples/harbor-night.tctheme.json`](../examples/harbor-night.tctheme.json) and [`examples/paper-lantern.tctheme.json`](../examples/paper-lantern.tctheme.json) are the repo examples with only colors changed (names, slugs, metadata, appearance, and layout left as they were). The changes are a minimal CIELAB adjustment that meets the bars above.
![before and after](../docs/previews/examples-before-after.png)

### Harbor Night

| Key | Before | After |
| --- | --- | --- |
| colors.green | `#A6E3A1` | `#ADEC9A` |
| colors.yellow | `#F5D08B` | `#F0C67C` |
| colors.cyan | `#7EE0C6` | `#7CE0C6` |
| colors.white | `#D6E2F0` | `#CDDCEC` |
| colors.brightBlack | `#5C6B82` | `#6E7E95` |
| colors.brightRed | `#FF8B92` | `#EF8692` |
| colors.brightCyan | `#A6F0DE` | `#AAF1E0` |
| psReadLine.ContinuationPrompt | `#5C6B82` | `#6E7E95` |
| psReadLine.Comment | `#5C6B82` | `#6E7E95` |
| psReadLine.InlinePrediction | `#5C6B82` | `#6E7E95` |
| psReadLine.String | `#A6E3A1` | `#ADEC9A` |
| psReadLine.Operator | `#F5D08B` | `#F0C67C` |
| psReadLine.Parameter | `#7EE0C6` | `#7CE0C6` |
| psReadLine.Number | `#F5D08B` | `#F0C67C` |
| psReadLine.Member | `#A6F0DE` | `#AAF1E0` |
| psReadLine.ListPrediction | `#7EE0C6` | `#7CE0C6` |
| psReadLine.ListPredictionSelected | `#82AAFF` | `#1B2F37` |

### Paper Lantern

| Key | Before | After |
| --- | --- | --- |
| colors.green | `#1F7A4D` | `#156B46` |
| colors.yellow | `#A15C07` | `#914D00` |
| colors.purple | `#7A3E9D` | `#743898` |
| colors.cyan | `#0F6E6E` | `#13666A` |
| colors.white | `#F4EDE3` | `#E6DCCC` |
| colors.brightRed | `#D94A38` | `#C34A25` |
| colors.brightGreen | `#2E9A62` | `#068250` |
| colors.brightYellow | `#C4841D` | `#9D6601` |
| colors.brightPurple | `#9A5BB8` | `#9657B4` |
| colors.brightCyan | `#1A8A8A` | `#037F7A` |
| psReadLine.Selection | `(absent)` | `#EED3C0` |
| psReadLine.Keyword | `#7A3E9D` | `#743898` |
| psReadLine.String | `#1F7A4D` | `#156B46` |
| psReadLine.Operator | `#A15C07` | `#914D00` |
| psReadLine.Parameter | `#0F6E6E` | `#13666A` |
| psReadLine.Number | `#A15C07` | `#914D00` |
| psReadLine.ListPredictionSelected | `(absent)` | `#E8D6BD` |

## Notes

- Dark themes use `brightRed` for the PSReadLine `Error` token (plain `red` is too close to 4.5:1 to survive a 1.3:1 selection background). On Linen and Glacier, Emphasis, Operator, Variable, Type, and Member use the normal hue slot (`yellow`, `blue`, `red`, `purple`, `cyan`). The bright slots of those hues stay above 4.5:1 on the terminal background, but they fall under 4.5:1 on the selection backgrounds, so they cannot be main-token colors.
- Harbor Night keeps its original `Selection` background `#1E2A40` (exactly 1.30:1). brightBlack comments are 3.48:1 on that selection and 3.37:1 on `ListPredictionSelected`. The 3:1 figure for muted tokens on a selection background is advisory.
- No background images on the starter themes. Harbor Night still ships `examples/assets/harbor-glow.png`. Contrast checks live in [`tools/design/check.py`](../tools/design/check.py). CI runs that checker on every bundled theme and example. Preview rendering is not part of CI.
