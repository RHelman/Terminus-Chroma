# Chroma palettes

Run `chroma` to compare palettes on screen. Each has a different background and lead syntax colors. Linen and Machine Cult retain their original palettes.

| Palette | Style | Background | Look |
| --- | --- | --- | --- |
| Cyberpunk | dark | `#050807` | Near-black glass with acid-green commands, electric yellow keywords, and cyan strings. |
| Ember | dark | `#2B100C` | Smoked paprika and copper: a deep red-brown canvas with amber commands and coral keywords. |
| Glacier | light | `#DCEFFA` | Pale ice-blue glass with cobalt commands, violet keywords, and deep teal strings. |
| Linen | light | `#F6F0E6` | Soft unbleached paper with ink-brown text and earthy accents. |
| Machine Cult | dark | `#160D0C` | Forge-red and tarnished chrome on oxidized iron, lit by old phosphor screens and brass warning lamps. |
| Moss | light | `#DFE8D3` | A light sage notebook with forest-green commands, teal keywords, and blackberry strings. |
| Neon Arcade | dark | `#140C42` | An electric violet arcade with lavender commands, turquoise keywords, and lemon-yellow strings. |
| Tidepool | dark | `#063A3B` | Deep sea-green water with turquoise commands, mint keywords, and golden sand highlights. |
| Harbor Night | dark | `#10263F` | A steel-blue harbor after dusk with seafoam commands and cool blue navigation lights. |
| Paper Lantern | light | `#FFF0D6` | Warm apricot paper with vermilion commands, plum keywords, and jade-green strings. |

All palettes are checked for readable foreground, syntax, and selection colors, plus ANSI color separation. Run `python tools/design/check.py` to repeat the checks.

Older images in `docs/previews` predate this refresh; use `chroma preview <slug>` for the current appearance.

For optional Cosmic Candy and Ink and Scroll palettes, see [custom palettes](../custom-palettes/README.md). Import them before using them in the picker.
