# Changelog

## 1.0.0

First release of Chroma for Windows PowerShell 5.1 and PowerShell 7.

- Style PowerShell inside Windows Terminal. List, preview, apply, import, undo, check the current theme, and validate themes from `chroma`.
- Eight bundled themes and two examples ship inside the module.
- Install from the PowerShell Gallery with `Install-Module Chroma -Scope CurrentUser` or `Install-PSResource Chroma -Scope CurrentUser`, or install from a clone with `install.ps1`.
- `chroma uninstall` restores the terminal before the module is removed. Run it before `Uninstall-Module` or `Uninstall-PSResource`. It keeps Chroma's backups unless `-RemoveBackups` is set. With `-RemoveBackups` it deletes older backups and always keeps backups this uninstall just made. It prints `Deleted 1 backup.` or `Deleted N backups.`, then `Kept 1 backup in '<path>'.` or `Kept N backups in '<path>'.` when older backups remain. `There were no backups to delete.` means there were no older backups. Backups this uninstall just made are announced after those lines.
