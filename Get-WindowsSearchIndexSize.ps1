<#
Script            : Get-WindowsSearchIndexSize
FileName          : Get-WindowsSearchIndexSize.ps1
Author            : Philippe Addelia
Created           : 2026-09-18 07:21 AM EDT
Modified          : 2026-12-10 10:27 AM EST
Preferred Location: Scripts\Diagnostics
Version           : 1.0.2
Purpose           : Reports the size of the Windows Search index database (Windows.edb) and
                     related files on the local computer, with a per-file breakdown.
                     v1.0.2 - When the DataDirectory registry value is set, append
                              Applications\Windows so only the index catalog is measured,
                              not the whole Search\Data folder. Matches Reset-WindowsSearchIndex.ps1.
#>

[CmdletBinding()]
param(
    # Override if your index data folder is not in the default location
    [string]$IndexPath
)

# Resolve the Windows Search index data folder.
# [ASSUMPTION] Default location on Windows 10/11 is:
#   $env:ProgramData\Microsoft\Search\Data\Applications\Windows
# [LOW CONFIDENCE] The registry override key below is not guaranteed present on every
# build; the script falls back to the standard default path when it is missing.
if (-not $IndexPath) {
    $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows Search'
    $dataDirectory = $null

    if (Test-Path -Path $regPath) {
        $regItem = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        if ($regItem.DataDirectory) {
            # DataDirectory points at Search\Data - the catalog lives two levels below it
            $dataDirectory = Join-Path -Path $regItem.DataDirectory -ChildPath 'Applications\Windows'
        }
    }

    if (-not $dataDirectory) {
        $dataDirectory = Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\Search\Data\Applications\Windows'
    }

    $IndexPath = $dataDirectory
}

Write-Host "Checking Windows Search index at: $($IndexPath)" -ForegroundColor Cyan

if (-not (Test-Path -Path $IndexPath)) {
    Write-Warning "Index folder not found at $($IndexPath). Run this script elevated (Run as Administrator) - the folder is normally restricted to admins - or pass -IndexPath if your index lives elsewhere."
    return
}

# Report the Windows Search service status - a stopped service can leave a stale index size
$searchService = Get-Service -Name 'WSearch' -ErrorAction SilentlyContinue
if ($searchService) {
    Write-Host "Windows Search service status: $($searchService.Status)" -ForegroundColor Cyan
}
else {
    Write-Warning "Could not find the Windows Search (WSearch) service on this computer."
}

# Gather all files under the index data folder
$indexFiles = Get-ChildItem -Path $IndexPath -Recurse -File -ErrorAction SilentlyContinue

if (-not $indexFiles) {
    Write-Warning "No index files found under $($IndexPath). Try running PowerShell elevated."
    return
}

# Build per-file detail, the main database file is normally Windows.edb
$fileDetails = foreach ($file in $indexFiles) {
    [PSCustomObject]@{
        FileName     = $file.Name
        SizeMB       = [Math]::Round($file.Length / 1MB, 2)
        LastModified = $file.LastWriteTime
        FullPath     = $file.FullName
    }
}

$totalBytes  = ($indexFiles | Measure-Object -Property Length -Sum).Sum
$totalSizeMB = [Math]::Round($totalBytes / 1MB, 2)
$totalSizeGB = [Math]::Round($totalBytes / 1GB, 3)

$edbFile = $fileDetails | Where-Object { $_.FileName -eq 'Windows.edb' }

Write-Host ""
Write-Host "=== Windows Search Index Summary ===" -ForegroundColor Green
if ($edbFile) {
    Write-Host "Windows.edb size  : $($edbFile.SizeMB) MB"
}
else {
    Write-Warning "Windows.edb was not found in $($IndexPath). It may be named differently, still rebuilding, or indexing may be disabled."
}
Write-Host "Total folder size : $($totalSizeMB) MB ($($totalSizeGB) GB)"
Write-Host "File count        : $($indexFiles.Count)"
Write-Host ""

# Tabular detail, largest files first
$fileDetails | Sort-Object -Property SizeMB -Descending | Format-Table -AutoSize