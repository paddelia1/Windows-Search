<#
Script            : Reset-WindowsSearchIndex
FileName          : Reset-WindowsSearchIndex.ps1
Author            : Philippe Addelia
Created           : 2026-09-18 07:30 AM EDT
Modified          : 2026-12-10 10:27 AM EST
Preferred Location: Scripts\Diagnostics
Version           : 1.1.1
Purpose           : Excludes OneDrive and common system folders from the Windows Search index via the
                     "Prevent indexing certain paths" registry policy, then clears the existing index
                     catalog and forces the Windows Search service to rebuild it from scratch.
                     Must be run from an elevated PowerShell session.
                     v1.1 - dropped the CSearchManager COM approach (ISearchManager/ISearchCrawlScopeManager
                            are vtable-only interfaces, not late-bindable from PowerShell without a
                            compiled interop assembly) in favor of the registry-backed indexing policy.
                     v1.1.1 - -Force now also suppresses the ShouldProcess confirmation prompts
                              (ConfirmImpact High), so -Force alone runs unattended.
                            - The "type YES" prompt is skipped under -WhatIf, so a dry run no
                              longer stops for input.
#>

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    # Extra folders to exclude beyond OneDrive and the built-in system folder list
    [string[]]$AdditionalExcludePaths = @(),

    # Only configure the exclusion scope rules - do not clear or rebuild the index.
    # Run with this switch first to confirm the exclusion step completes cleanly.
    [switch]$SkipRebuild,

    # Only clear and rebuild the index - do not touch the exclusion scope rules
    [switch]$SkipExclusions,

    # Skip the interactive "type YES" confirmation before the destructive rebuild step
    [switch]$Force
)

#region Elevation check
$currentPrincipal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "This script must be run from an elevated PowerShell session (Run as Administrator)."
}
#endregion

#region Prompt behavior
# ConfirmImpact = 'High' makes ShouldProcess prompt by default. -Force means unattended,
# so suppress those prompts too. An explicit -Confirm on the command line still wins.
if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) {
    $ConfirmPreference = 'None'
}
#endregion

#region Resolve folders to exclude
$excludeFolders = New-Object -TypeName System.Collections.Generic.List[string]

# OneDrive sync roots - personal, and business/commercial if signed in to one
foreach ($oneDriveVar in @('OneDrive', 'OneDriveCommercial', 'OneDriveConsumer')) {
    $path = [Environment]::GetEnvironmentVariable($oneDriveVar)
    if ($path -and (Test-Path -Path $path)) {
        $excludeFolders.Add($path)
    }
}

# Common system folders - not user content, no reason to index them
# [ASSUMPTION] adjust this list if you have other system/build/cache folders you want excluded
$systemDrive = $env:SystemDrive
$candidateSystemFolders = @(
    (Join-Path $systemDrive 'Windows'),
    (Join-Path $systemDrive 'Program Files'),
    (Join-Path $systemDrive 'Program Files (x86)'),
    (Join-Path $systemDrive 'ProgramData'),
    (Join-Path $systemDrive '$Recycle.Bin'),
    (Join-Path $systemDrive 'System Volume Information')
)
foreach ($folder in $candidateSystemFolders) {
    if (Test-Path -Path $folder) {
        $excludeFolders.Add($folder)
    }
}

foreach ($extra in $AdditionalExcludePaths) {
    if (Test-Path -Path $extra) {
        $excludeFolders.Add($extra)
    }
    else {
        Write-Warning "Additional exclude path not found, skipping: $($extra)"
    }
}

$excludeFolders = $excludeFolders | Select-Object -Unique
#endregion

#region Configure the path-exclusion policy
if (-not $SkipExclusions) {
    Write-Host "=== Configuring Windows Search exclusion scope ===" -ForegroundColor Green
    Write-Host "Folders to exclude:" -ForegroundColor Cyan
    $excludeFolders | ForEach-Object { Write-Host "  $($_)" }
    Write-Host ""

    # ISearchManager / ISearchCrawlScopeManager are plain vtable (IUnknown-only) COM interfaces,
    # not IDispatch-based, so PowerShell's late-bound method calls on a bare CreateInstance()
    # object cannot resolve method names like GetCatalog - that requires a compiled interop
    # assembly (Microsoft.Search.Interop.dll), which is not present on a typical machine.
    # Instead this uses the "Prevent indexing certain paths" Windows Search policy directly -
    # the same registry-backed mechanism Group Policy's search.admx uses under Administrative
    # Templates > Windows Components > Search. Writing it here works on every edition, including
    # Home, which has no gpedit.msc UI to set it through.
    $policyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
    $listKey   = Join-Path -Path $policyKey -ChildPath 'PreventIndexingCertainPaths'

    if ($PSCmdlet.ShouldProcess($listKey, "Write Windows Search path-exclusion policy")) {
        if (-not (Test-Path -Path $policyKey)) {
            New-Item -Path $policyKey -Force | Out-Null
        }
        # Enables the policy (mirrors what Group Policy sets when you enable it in gpedit.msc)
        Set-ItemProperty -Path $policyKey -Name 'PreventIndexingCertainPaths' -Value 1 -Type DWord -Force

        if (-not (Test-Path -Path $listKey)) {
            New-Item -Path $listKey -Force | Out-Null
        }

        foreach ($folder in $excludeFolders) {
            $normalized = $folder.TrimEnd('\')
            # ADMX list entries with no valuePrefix store value NAME == value DATA == the path itself
            try {
                Set-ItemProperty -Path $listKey -Name $normalized -Value $normalized -Type String -Force -ErrorAction Stop
                Write-Host "Excluded: $($normalized)" -ForegroundColor Yellow
            }
            catch {
                Write-Warning "Could not write exclusion for $($normalized): $($_.Exception.Message)"
            }
        }
    }

    Write-Host "Exclusion policy written to the registry. It takes effect the next time the Windows Search service starts, which the rebuild step below does." -ForegroundColor Green
    Write-Host "Review it any time in Registry Editor at: $($listKey)" -ForegroundColor Green
    Write-Host ""
}
#endregion

#region Clear and rebuild the index
if (-not $SkipRebuild) {
    Write-Host "=== Rebuilding Windows Search index ===" -ForegroundColor Green

    # Resolve the same catalog folder logic used by Get-WindowsSearchIndexSize.ps1
    $regPath = 'HKLM:\SOFTWARE\Microsoft\Windows Search'
    $dataDirectory = $null
    if (Test-Path -Path $regPath) {
        $regItem = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        if ($regItem.DataDirectory) {
            $dataDirectory = $regItem.DataDirectory
        }
    }
    if (-not $dataDirectory) {
        $dataDirectory = Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\Search\Data'
    }

    # [LOW CONFIDENCE] On some builds the on-disk database is Windows.edb, on newer Windows 11
    # builds it may be named Windows.db - this deletes the whole catalog folder either way,
    # which is the supported manual rebuild method regardless of the exact file name inside it.
    $catalogFolder = Join-Path -Path $dataDirectory -ChildPath 'Applications\Windows'

    if (-not (Test-Path -Path $catalogFolder)) {
        Write-Warning "Catalog folder not found at $($catalogFolder). There may be nothing to clear - the service will build a fresh index on next start."
    }

    # Skip the YES prompt for -Force, and for -WhatIf since nothing is deleted in a dry run
    if (-not $Force -and -not $WhatIfPreference) {
        $confirmation = Read-Host "This stops Windows Search, deletes the existing index catalog at '$($catalogFolder)', and forces a full rebuild. Rebuilding can take anywhere from minutes to a few hours depending on how much content you have, and search results will be incomplete until it finishes. Type YES to continue"
        if ($confirmation -ne 'YES') {
            Write-Host "Rebuild cancelled." -ForegroundColor Yellow
            return
        }
    }

    if ($PSCmdlet.ShouldProcess($catalogFolder, "Stop WSearch, delete index catalog, restart WSearch")) {
        try {
            Write-Host "Stopping Windows Search service..." -ForegroundColor Cyan
            Stop-Service -Name 'WSearch' -Force -ErrorAction Stop

            if (Test-Path -Path $catalogFolder) {
                Write-Host "Deleting index catalog: $($catalogFolder)" -ForegroundColor Cyan
                Remove-Item -Path $catalogFolder -Recurse -Force -ErrorAction Stop
            }
        }
        finally {
            # Always try to bring the service back up, even if the delete step failed partway
            Write-Host "Starting Windows Search service..." -ForegroundColor Cyan
            Start-Service -Name 'WSearch' -ErrorAction SilentlyContinue
        }

        Write-Host "Rebuild triggered. Indexing now runs in the background - check progress in Control Panel > Indexing Options." -ForegroundColor Green
    }
}
#endregion