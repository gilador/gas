[CmdletBinding()]
param(
    [string]$Source = 'C:\gas-build\dist\gas',
    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'

try {
    . (Join-Path $PSScriptRoot '_common.ps1')

    if (-not (Test-Path -LiteralPath (Join-Path $Source 'Gas.exe'))) { throw "no Gas.exe in $Source (run build.ps1 first)" }
    if (-not $env:LOCALAPPDATA -or -not $env:APPDATA) { throw 'LOCALAPPDATA or APPDATA is not set' }
    $Source = (Resolve-Path -LiteralPath $Source).ProviderPath
    $target = Join-Path $env:LOCALAPPDATA 'Programs\gas'
    $programs = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    $shortcut = Join-Path $programs 'gas.lnk'

    Stop-GasInstall $target

    if (Test-Path -LiteralPath $target) {
        Remove-Item -LiteralPath $target -Recurse -Force
        Write-Host "removed old $target"
    }
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item -Path (Join-Path $Source '*') -Destination $target -Recurse -Force
    Write-Host "copied $Source to $target"

    New-Item -ItemType Directory -Force -Path $programs | Out-Null
    $exe = Join-Path $target 'Gas.exe'
    $shell = New-Object -ComObject WScript.Shell
    try {
        $link = $shell.CreateShortcut($shortcut)
        $link.TargetPath = $exe
        $link.WorkingDirectory = $target
        $link.Save()
    } finally {
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
    Write-Host "created shortcut $shortcut"

    if ($NoStart) {
        Write-Host 'not starting gas (-NoStart)'
    } else {
        Start-Process -FilePath $exe -WorkingDirectory $target
        Write-Host 'started gas'
    }
} catch {
    [Console]::Error.WriteLine("install-local.ps1: $($_.Exception.Message)")
    exit 1
}
