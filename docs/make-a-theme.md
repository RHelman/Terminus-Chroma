# Make a palette

Copy a bundled `.tctheme.json` file, change its name and slug under `metadata`, then edit `colors`. Start with a palette whose light or dark background is close to what you want.

```powershell
Copy-Item .\themes\ember\ember.tctheme.json .\my-palette.tctheme.json
# Edit the copied file, including metadata.name and metadata.slug.
chroma validate .\my-palette.tctheme.json
chroma import .\my-palette.tctheme.json
chroma preview my-palette
chroma apply my-palette
chroma undo
```

The file needs `schemaVersion: "1.0"`, metadata, and the color palette. Use UTF-8 strict JSON without a BOM, comments, or trailing commas. The slug is the name used in commands and must contain lowercase letters, digits, and single separating hyphens.

`colors` contains the background, foreground, cursor and selection colors, plus the 16 ANSI colors. Choose readable foreground/background pairs and distinguish error, warning, and success colors. `metadata.tone` labels the palette as light or dark.

PowerShell syntax colors are derived from the palette automatically. For finer control, the compatible v1 field `prompt.psReadLine.colors` can override individual syntax colors. Despite its historical name, this field does not change your prompt function. You may omit `prompt` entirely.

Appearance fields and prompt layouts in older files are accepted for compatibility but ignored when applying a palette. New palettes should omit them. A palette is data and cannot contain executable code.

See [the format reference](theme-format.md) for validation rules and [the schema](../schema/theme.schema.json) for editor support.
