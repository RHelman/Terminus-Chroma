# Chroma palettes

Run `chroma` in PowerShell to browse and preview palettes. Use the arrow keys to move, Enter to apply, or Escape to cancel. `chroma list` shows the available palettes.

## Included with Chroma

All 11 palettes below are available after installation: nine bundled palettes and two included examples, Harbor Night and Paper Lantern. **Cosmic Candy is included by default and needs no import.** Linen and Machine Cult retain their original colors.

Use the command name in the table to preview or apply a palette:

```powershell
chroma preview cosmic-candy
chroma apply cosmic-candy
chroma undo
```

`chroma undo` restores your pre-Chroma colors, not the previous palette in a sequence.

| Palette | Command name | Style | Background | Look |
| --- | --- | --- | --- | --- |
| Cosmic Candy | `cosmic-candy` | dark | `#32132D` | Black-cherry soda with bubblegum commands, turquoise keywords, and lemon-drop strings. |
| Cyberpunk | `cyberpunk` | dark | `#050807` | Near-black glass with acid-green commands, electric yellow keywords, and cyan strings. |
| Ember | `ember` | dark | `#2B100C` | Smoked paprika and copper: a deep red-brown canvas with amber commands and coral keywords. |
| Glacier | `glacier` | light | `#DCEFFA` | Pale ice-blue glass with cobalt commands, violet keywords, and deep teal strings. |
| Linen | `linen` | light | `#F6F0E6` | Soft unbleached paper with ink-brown text and earthy accents. |
| Machine Cult | `machine-cult` | dark | `#160D0C` | Forge-red and tarnished chrome on oxidized iron, lit by old phosphor screens and brass warning lamps. |
| Moss | `moss` | light | `#DFE8D3` | A light sage notebook with forest-green commands, teal keywords, and blackberry strings. |
| Neon Arcade | `neon-arcade` | dark | `#140C42` | An electric violet arcade with lavender commands, turquoise keywords, and lemon-yellow strings. |
| Tidepool | `tidepool` | dark | `#063A3B` | Deep sea-green water with turquoise commands, mint keywords, and golden sand highlights. |
| Harbor Night | `harbor-night` | dark | `#10263F` | A steel-blue harbor after dusk with seafoam commands and cool blue navigation lights. |
| Paper Lantern | `paper-lantern` | light | `#FFF0D6` | Warm apricot paper with vermilion commands, plum keywords, and jade-green strings. |

## Optional import: Ink and Scroll

[Ink and Scroll](../custom-palettes/ink-and-scroll.tctheme.json) evokes old Japanese scrolls with golden parchment, ink-black commands, deep ochre strings, and vermilion-inspired red keywords. It is a light palette and stays separate from the default library.

From the repository folder, run these commands in PowerShell:

```powershell
chroma import .\custom-palettes\ink-and-scroll.tctheme.json
chroma apply ink-and-scroll
```

Import validates the file and adds it to your library; apply activates it. After importing, Ink and Scroll also appears in `chroma` and `chroma list`. See [extra palettes](../custom-palettes/README.md) for updating an imported copy and trying the deliberately invalid validation example.

## Preview and readability

Use `chroma preview <command-name>` to see the current colors in your terminal. Older images in `docs/previews` predate the palette refresh.

The included palettes and Ink and Scroll pass the repository's foreground, syntax, selection contrast, and ANSI color separation checks. To repeat them from the repository folder:

```powershell
python tools/design/check.py
python tools/design/check.py custom-palettes/ink-and-scroll.tctheme.json
```

To get the latest bundled palettes from a clone installation, run `git pull`, then `.\install.ps1`, and open a new PowerShell tab. Apply your palette again to use any updated colors. See [installation and updates](../docs/installation.md).
