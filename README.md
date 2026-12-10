# Windows-Search
Scripts to manage Windows search database
What the reset script does:

It excludes OneDrive and the usual system folders from indexing, using the "Prevent indexing certain paths" registry policy.
It then clears the index catalog and makes the Windows Search service rebuild it from scratch.
It has to be run from an elevated session.
Switch	Effect
-SkipRebuild	Only sets the exclusions. The header says to run this first.
-SkipExclusions	Only clears and rebuilds the index.
-AdditionalExcludePaths	Adds more folders to exclude.
-Force	Skips the "type YES" prompt before the rebuild.
-WhatIf	Supported, since the script uses SupportsShouldProcess.
powershell
# Elevated session
C:\Scripts\Reset-WindowsSearchIndex.ps1 -SkipRebuild   # exclusions only, check it finishes cleanly
C:\Scripts\Reset-WindowsSearchIndex.ps1 -SkipExclusions   # then clear and rebuild