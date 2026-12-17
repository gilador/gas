[CmdletBinding()]
param(
    [switch]$RemoveData,
    [string]$RunKeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
)

$ErrorActionPreference = 'Stop'

try {
    . (Join-Path $PSScriptRoot '_common.ps1')

    if (-not $env:LOCALAPPDATA -or -not $env:APPDATA) { throw 'LOCALAPPDATA or APPDATA is not set' }
    $target = Join-Path $env:LOCALAPPDATA 'Programs\gas'
    $shortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\gas.lnk'

    Stop-GasInstall $target

    if (Test-Path -LiteralPath $target) {
        Remove-Item -LiteralPath $target -Recurse -Force
        Write-Host "removed $target"
    } else {
        Write-Host "$target not present"
    }

    if (Test-Path -LiteralPath $shortcut) {
        Remove-Item -LiteralPath $shortcut -Force
        Write-Host "removed $shortcut"
    } else {
        Write-Host 'shortcut not present'
    }

    $runValue = $null
    if (Test-Path -LiteralPath $RunKeyPath) {
        $runValue = (Get-ItemProperty -LiteralPath $RunKeyPath -Name 'gas' -ErrorAction SilentlyContinue).gas
    }
    if ($runValue -and $runValue.Replace('"', '').StartsWith($target.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        Remove-ItemProperty -LiteralPath $RunKeyPath -Name 'gas'
        Write-Host 'removed the gas launch-at-login entry'
    } else {
        Write-Host 'no launch-at-login entry for this install'
    }

    if ($RemoveData) {
        $data = Join-Path $env:LOCALAPPDATA 'gas'
        if (Test-Path -LiteralPath $data) {
            Remove-Item -LiteralPath $data -Recurse -Force
            Write-Host "removed $data"
        } else {
            Write-Host "$data not present"
        }
    }
} catch {
    [Console]::Error.WriteLine("uninstall-local.ps1: $($_.Exception.Message)")
    exit 1
}
