# Commands

## Everyday use

| Command | What it does |
| --- | --- |
| `chroma` | Open the palette picker in an interactive terminal |
| `chroma apply ember` | Apply a palette to the current PowerShell edition |
| `chroma undo` | Restore pre-Chroma colors; keep Chroma installed |
| `chroma list` | List palettes |
| `chroma preview ember` | Preview colors without changing anything |

`chroma pick` also opens the picker. Arrow keys browse; Enter applies; Escape cancels. On supported terminals the picker uses a temporary screen, leaving your scrollback intact. Your prompt function is never replaced and Chroma does not query Git.

Without an interactive terminal, `chroma` prints short instructions. `chroma -Json` returns status and suggested commands. `pick -Json` returns a usage error because scripts should use `list` and `apply` instead.

## Apply options

The default is `-Scope CurrentEdition`. `-Scope BothEditions` includes Windows PowerShell 5.1 and PowerShell 7. `-Profiles 'Git Bash','Command Prompt'` adds named Windows Terminal profiles. `-Scope AllProfiles` includes every listed profile, including hidden profiles. Every selected profile receives only a color scheme.

Additional profile selections are remembered. To clear them, undo before applying another palette. Narrowing from both PowerShell editions to the current edition retains the earlier startup-line records for undo; startup loading is limited to the selected edition.

`-WhatIf` describes changes without writing them; `-Confirm` asks before writing. `-Force` allows adding a scheme when no matching PowerShell profile exists. These options are also available on `chroma pick`.

For compatibility, `-CurrentOnly`, `-AllProfiles`, `-KeepPrompt`, and `-NoWindowTheme` remain accepted. Prompts and global window styling are always left alone, including when the last two switches are explicitly false. New scripts should use `-Scope` instead of the legacy scope switches.

## Other Terminal profiles

Run Chroma from PowerShell, even when styling Command Prompt or Bash:

```powershell
chroma apply ember -Profiles 'Command Prompt'
```

This colors both your current PowerShell edition and the named Terminal profile. The extra profile remains selected on future applies. To stop including it, run `chroma undo`, then pick a palette again without `-Profiles`. There is no separate remove-profile command.

Use the profile name shown in Windows Terminal's new-tab dropdown or Settings sidebar. If Git Bash is not listed, add it as a Terminal profile first. A separate Git Bash/mintty window cannot be styled by Chroma.

The Terminal scheme supplies the background, default text, cursor, selection, and ANSI palette. Programs that use ANSI colors use those palette slots; programs that specify their own RGB colors may keep those colors. PowerShell additionally gets syntax highlighting while typing and supported output colors. Command Prompt and Bash do not get those PowerShell features, and typing `chroma` inside them is not supported.

If a tab stays light after undo, check **Windows Terminal Settings → that profile → Appearance → Color scheme**. A profile's own scheme overrides the global default on the Color schemes page.

## Restore

Undo returns to the saved settings from before Chroma first applied a palette. Switching palettes does not create a stack of previous themes. The saved settings may include your own custom colors; they are not necessarily PowerShell or Windows Terminal defaults. Undo covers all profiles still tracked by Chroma and clears remembered additional profiles.

Undo restores settings owned by Chroma, preserves later edits to Terminal settings, removes Chroma's startup lines, and restores session colors. PSReadLine and PSStyle colors changed after apply are preserved when an ownership snapshot is available. Old saved state remains supported, including changes to fonts, wallpaper, and window themes made by previous versions.

Restore affects the current PowerShell session and saved files. Other already-open PowerShell sessions keep their in-memory colors until restarted. If a file cannot be restored, the remaining work stays recorded for another `chroma undo` attempt.

Windows PowerShell and PowerShell 7 keep separate original syntax-color snapshots. If restoring session colors fails, Chroma keeps the recovery information and reports failure. Retry `chroma undo` in the same PowerShell edition before applying another palette or uninstalling. If a compatible PSReadLine module is no longer available, undo skips its session colors with a warning and can finish; restart other open tabs to clear their session colors. A failed apply whose rollback cannot finish also keeps its recovery records for undo, tracking separately which files rolled back successfully.

Chroma serializes its operations so two terminal tabs cannot replace each other's saved state. If another operation holds the lock for more than 30 seconds, the command reports that it is busy; wait for that operation and retry. Changes detected in a settings or profile file after planning stop apply rather than overwriting that file.

If a syntax-color change fails partway through, undo uses the colors that were actually applied. When Chroma cannot read those colors back, it keeps recovery information; another apply must resolve that readback or you must run `chroma undo` first.

## Setup and palette files

- `chroma current`: show a labeled palette name and light/dark style, followed by commands to change or undo it. `-Json` retains the structured slug, name, and tone.
- `chroma doctor`: show a short setup summary and any action needed. Use `chroma doctor -Json` for paths, all Terminal profiles, installed versions, and update instructions.
- `chroma import <file>`: validate and copy a palette into your library. Use `-Force` to replace it.
- `chroma validate <file>`: validate a palette without importing it.
- `chroma install`: install the module into the user's PowerShell module folders.
- `chroma uninstall`: undo and remove the installed module. Imported palettes and backups are retained by default.
- `chroma uninstall -RemoveThemes`: also remove imported palettes.
- `chroma uninstall -RemoveBackups`: remove older backups; retain backups made during this uninstall.
- `chroma help`: show command help.

## Scripts

Use `-Json` for structured results. Successful commands return `ok: true`; failures include `ok: false`, `code`, and `error`. Preview JSON contains color samples rather than a generated prompt or Git status. Apply results identify the files affected and backups made. Some compatibility fields remain in apply results: `keepPrompt` is always true and each entry in `windowTheme.results` has `written: false`.

Exit codes are 0 for success, 1 for a missing palette or conflicting scheme, 2 for usage or validation errors, and 3 for file access errors. `chroma` sets `$LASTEXITCODE` without exiting your shell. When launching PowerShell as a subprocess, use `exit $LASTEXITCODE` if the process exit status matters.
