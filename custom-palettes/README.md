# Extra palettes

These palettes are optional files in the checkout. Import one from PowerShell to add it to `chroma list` and the picker.

| File | Look |
| --- | --- |
| `ink-and-scroll.tctheme.json` | Golden aged parchment, ink-black commands, deep ochre strings, and vermilion-inspired red keywords. |

From the repository folder:

```powershell
chroma import .\custom-palettes\ink-and-scroll.tctheme.json
chroma apply ink-and-scroll
```

Cosmic Candy is bundled with Chroma and needs no import: run `chroma apply cosmic-candy`. Import validates automatically and does not apply the palette. To replace an already-imported copy after an update, add `-Force` to the import command. Run `chroma undo` to restore your pre-Chroma colors.

Ink and Scroll passes theme validation and the repository's contrast checks. To repeat the readability check:

```powershell
python tools/design/check.py custom-palettes/ink-and-scroll.tctheme.json
```

## Deliberately invalid example

`broken-candy.tctheme.json` is a validation demonstration, not a usable palette. It contains an invalid slug, a missing foreground color, and malformed color values. Run:

```powershell
chroma validate .\custom-palettes\broken-candy.tctheme.json
```

Validation reports the problems without changing your colors or importing the file. See [Make a palette](../docs/make-a-theme.md) to create a valid file of your own.
