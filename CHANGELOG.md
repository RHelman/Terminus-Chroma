# Changelog

## Unreleased

- Read back PSReadLine colors after apply/startup so failed or partial setters do not lose undo ownership; retain recovery candidates when readback is unavailable.
- Keep per-file ownership accurate after a partially successful rollback, and allow undo/uninstall to finish when PSReadLine is no longer available.
- Serialize apply, undo, startup, import, install, and uninstall transactions across processes; reject stale startup ownership writes.
- Track PSReadLine baselines separately for Windows PowerShell and PowerShell 7, including first startup in another edition.
- Keep failed session restores retryable, report failure accurately, and prevent uninstall or another edition from discarding pending recovery.
- Preserve recovery records after an unsuccessful apply rollback and avoid overwriting files changed after planning.
- Bound JSON parser nesting and clarify how to resolve an existing scheme with no ownership record.
- Add state recovery and cross-process regression tests to CI.

- `chroma` opens the palette picker; default apply targets the current PowerShell edition.
- Apply changes only Terminal palette and PowerShell output/syntax colors. Prompt ownership, Git calls, font/background changes, and global window-theme writes are removed.
- Picker uses a temporary screen and always restores it on exit.
- Earlier profile records survive scope narrowing; startup respects the selected editions.
- Undo preserves later PSReadLine edits when an applied-color snapshot is available.
- Legacy theme files and saved undo records remain supported.

- Refresh palette variety while retaining Linen and Machine Cult's colors.
- Bundle Cosmic Candy, add the optional Ink and Scroll palette and a clearly labeled invalid validation example.
- Simplify doctor and current output, clarify pre-Chroma restoration, and keep optional prediction-color upgrade guidance in doctor.
- Document remembered profiles, PowerShell-only commands, updates, and custom palette imports.

- Recognize custom PowerShell Terminal profiles by their executable, including quoted paths.
- Resolve import and validation paths consistently and return structured path errors.
- Reject incompatible command switches and extra help arguments; support JSON help.
- Add a welcoming bare command, `chroma doctor`, and an interactive `chroma pick`.
- Add scope names and theme/profile tab completion.
- Strengthen standalone QA exit codes and isolate permission tests from the checkout.
- Simplify onboarding and document package preparation and publication.

## 1.0.0

First release of Chroma for Windows PowerShell 5.1 and PowerShell 7.

- Style PowerShell inside Windows Terminal. List, preview, apply, import, undo, check the current theme, and validate themes from `chroma`.
- Eight bundled themes and two examples ship inside the module.
- Install from the PowerShell Gallery with `Install-Module Chroma -Scope CurrentUser` or `Install-PSResource Chroma -Scope CurrentUser`, or install from a clone with `install.ps1`.
- `chroma uninstall` restores the terminal before the module is removed. Run it before `Uninstall-Module` or `Uninstall-PSResource`. It keeps Chroma's backups unless `-RemoveBackups` is set. With `-RemoveBackups` it deletes older backups and always keeps backups this uninstall just made. It prints `Deleted 1 backup.` or `Deleted N backups.`, then `Kept 1 backup in '<path>'.` or `Kept N backups in '<path>'.` when older backups remain. `There were no backups to delete.` means there were no older backups. Backups this uninstall just made are announced after those lines.
