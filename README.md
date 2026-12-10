# Windows-Search

PowerShell scripts to inspect and rebuild the Windows Search index database (`Windows.edb`) on Windows 10/11.

| Script | Version | Purpose |
|---|---|---|
| `Get-WindowsSearchIndexSize.ps1` | 1.0.2 | Reports the size of the index database and its related files, largest first. Read-only. |
| `Reset-WindowsSearchIndex.ps1` | 1.1.1 | Excludes OneDrive and system folders from indexing, then deletes the index catalog and forces a full rebuild. |

## Requirements

- Windows 10 or 11 with the Windows Search (`WSearch`) service
- Windows PowerShell 5.1 or PowerShell 7+
- An elevated session (Run as Administrator). The index folder is admin-only, and the reset script writes to `HKLM`.
- No additional modules

## Getting started

```powershell
git clone https://github.com/paddelia1/Windows-Search.git
Set-Location -Path .\Windows-Search

# Files downloaded as a ZIP are marked as coming from the internet - unblock them once
Get-ChildItem -Path . -Filter *.ps1 | Unblock-File
```

If your execution policy blocks local scripts, run them for the current session only:

```powershell
Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process
```

## Get-WindowsSearchIndexSize.ps1

Finds the index folder (`<DataDirectory>\Applications\Windows` when the `DataDirectory` registry value is set, otherwise the default `%ProgramData%\Microsoft\Search\Data\Applications\Windows`), shows the `WSearch` service status, and lists every file in the folder with its size.

| Parameter | Description |
|---|---|
| `-IndexPath` | Index folder to inspect. Use it only if your index is not in the default location. |

```powershell
# Default location
.\Get-WindowsSearchIndexSize.ps1

# Index moved to another drive
.\Get-WindowsSearchIndexSize.ps1 -IndexPath 'D:\SearchData\Applications\Windows'
```

## Reset-WindowsSearchIndex.ps1

Works in two steps. Each step can be run on its own.

1. **Exclusions** - writes the *Prevent indexing certain paths* policy to `HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search\PreventIndexingCertainPaths`. This is the same setting Group Policy uses, and it also works on Windows Home. By default the script excludes:
   - OneDrive sync folders (personal and business)
   - `C:\Windows`, `C:\Program Files`, `C:\Program Files (x86)`, `C:\ProgramData`, `C:\$Recycle.Bin`, `C:\System Volume Information`
2. **Rebuild** - stops `WSearch`, deletes the catalog folder `<DataDirectory>\Applications\Windows`, and starts the service again, even if the delete failed. Windows then rebuilds the index in the background.

| Parameter | Description |
|---|---|
| `-SkipRebuild` | Writes the exclusions only. Does not touch the index. |
| `-SkipExclusions` | Clears and rebuilds the index only. Does not touch the exclusion policy. |
| `-AdditionalExcludePaths` | Extra folders to exclude. Paths that don't exist are skipped with a warning. |
| `-Force` | Runs without prompts: skips the "type YES" prompt and the PowerShell confirmation prompts. Passing `-Confirm` explicitly still brings those back. |
| `-WhatIf` | Shows what would change without changing anything. Never prompts. |

### Recommended sequence

```powershell
# 1. Record the current index size
.\Get-WindowsSearchIndexSize.ps1

# 2. Dry run - nothing is written or deleted
.\Reset-WindowsSearchIndex.ps1 -WhatIf

# 3. Write the exclusions only and check that the step finishes cleanly
.\Reset-WindowsSearchIndex.ps1 -SkipRebuild

# 4. Clear and rebuild the index
.\Reset-WindowsSearchIndex.ps1 -SkipExclusions

# 5. When indexing has finished, compare the size
.\Get-WindowsSearchIndexSize.ps1
```

### Other examples

```powershell
# Both steps in one run, interactive
.\Reset-WindowsSearchIndex.ps1

# Exclude extra folders as well
.\Reset-WindowsSearchIndex.ps1 -SkipRebuild -AdditionalExcludePaths 'C:\Users\phili\source', 'D:\Backups'

# Unattended, for example from a scheduled task - no prompts
.\Reset-WindowsSearchIndex.ps1 -Force

# Start an elevated session from a normal one and run the script
Start-Process -FilePath powershell.exe -Verb RunAs -ArgumentList '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "$PWD\Reset-WindowsSearchIndex.ps1"
```

### Checking progress

You can follow the rebuild in **Control Panel > Indexing Options**. Depending on how much content is indexed, it can take from a few minutes to a few hours, and search results stay incomplete until it finishes.

```powershell
Get-Service -Name WSearch
```

### Reviewing or undoing the exclusions

```powershell
# List the current exclusions
Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search\PreventIndexingCertainPaths'

# Remove one exclusion
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search\PreventIndexingCertainPaths' -Name 'D:\Backups'

# Remove the whole policy (only this value - other Windows Search policies stay as they are)
Remove-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search\PreventIndexingCertainPaths' -Recurse
Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' -Name 'PreventIndexingCertainPaths'

# Policy changes take effect when the service restarts
Restart-Service -Name WSearch
```

## Notes

- On some Windows 11 builds the database is named `Windows.db` instead of `Windows.edb`. The reset script deletes the whole catalog folder, so it works either way. The size script warns if it can't find `Windows.edb`, but still lists every file in the folder.
- If you type anything other than `YES` at the rebuild prompt, the rebuild is cancelled. Exclusions written earlier in the same run stay in place.

## License

See [LICENSE](LICENSE).
