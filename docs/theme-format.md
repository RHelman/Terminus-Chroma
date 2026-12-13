# Palette file format

Chroma reads `.tctheme.json` files as data. The format version remains `1.0` so existing palettes continue to load. The [JSON schema](../schema/theme.schema.json) describes the complete validation rules.

## Required fields

- `schemaVersion`: the string `"1.0"`.
- `metadata`: palette identity, including name, slug, author, version, description, and light/dark tone. See the bundled palettes for examples.
- `colors`: background, foreground, cursor, selection, and all 16 ANSI colors.

Palette colors use `#RGB` or `#RRGGBB`. Chroma applies them as a Windows Terminal color scheme and derives PowerShell syntax colors from them. It never changes prompt functions, fonts, wallpaper, opacity, padding, cursor shape, or the global tab-bar theme.

## Optional syntax colors

The historical field `prompt.psReadLine.colors` allows individual syntax colors to override the palette-derived defaults. These values use six-digit `#RRGGBB`. The name `prompt` is retained for file compatibility; it does not enable prompt customization.

Supported keys include `Default`, `Command`, `Parameter`, `String`, `Keyword`, `Variable`, `Number`, `Type`, `Member`, `Operator`, `Comment`, `Error`, `Emphasis`, `ContinuationPrompt`, `Selection`, `InlinePrediction`, `ListPrediction`, and `ListPredictionSelected`.

Selection and ListPredictionSelected are background fills. The other keys color text. PSReadLine 2.0 or later supports the basic colors; prediction colors require 2.2 or later. PowerShell 7.2 and later also receive PSStyle formatting colors. User-customized PSStyle properties are preserved.

## Validation

Files must be strict UTF-8 JSON without a BOM, comments, trailing commas, duplicate keys, or unknown properties. Metadata cannot contain control characters or terminal escape sequences. Slugs use lowercase letters, digits, and single separating hyphens; reserved Windows device names are rejected.

The JSON readers reject nesting beyond 64 value levels to prevent excessive parser recursion. Normal theme files use only a few levels.

`$schema` is an optional editor hint using the versioned Chroma schema URL format. Chroma does not fetch it. Validation uses bundled rules.

```powershell
chroma validate .\my-palette.tctheme.json
chroma import .\my-palette.tctheme.json
```

## Older theme files

The v1 `appearance` and `prompt.layout` fields remain accepted and validated for compatibility, but apply ignores them. New palettes should omit them. Legacy image references still have to pass the existing local-asset validation when importing or validating an old file; remove the unused `appearance` block to make the palette self-contained.

Older saved undo records remain readable, including records for fonts, backgrounds, and window themes. Keeping these records separate from the palette format allows Chroma to restore changes made by earlier releases.
