# Extra palettes

These palettes are optional files in the checkout. Import one from PowerShell to add it to `chroma list` and the picker.

| File | Look |
| --- | --- |
| `ink-and-scroll.tctheme.json` | Golden aged parchment, ink-black commands, deep ochre strings, and vermilion-inspired red keywords. |
| `cosmic-candy.tctheme.json` | Black-cherry background with bubblegum, turquoise, and lemon accents. |

From the repository folder:

```powershell
chroma import .\custom-palettes\ink-and-scroll.tctheme.json
chroma apply ink-and-scroll
```

For Cosmic Candy, substitute `cosmic-candy` in both commands. Import validates automatically and does not apply the palette. To replace an already-imported copy after an update, add `-Force` to the import command. Run `chroma undo` to restore your pre-Chroma colors.

Both palettes pass theme validation and the repository's contrast checks. To repeat the readability check:

```powershell
python tools/design/check.py custom-palettes/ink-and-scroll.tctheme.json custom-palettes/cosmic-candy.tctheme.json
```

## Deliberately invalid example

`broken-candy.tctheme.json` is a validation demonstration, not a usable palette. It contains an invalid slug, a missing foreground color, and malformed color values. Run:

```powershell
chroma validate .\custom-palettes\broken-candy.tctheme.json
```

Validation reports the problems without changing your colors or importing the file. See [Make a palette](../docs/make-a-theme.md) to create a valid file of your own.
