[CmdletBinding()]
param(
    [string]$Source = 'C:\gas-build\dist\gas',
    [string]$Version,
    [string]$OutDir,
    [switch]$TestBuild
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("make-installer.ps1: $Message")
    exit 1
}

function Find-Iscc {
    if ($env:GAS_ISCC) {
        if (Test-Path -LiteralPath $env:GAS_ISCC) { return (Resolve-Path -LiteralPath $env:GAS_ISCC).ProviderPath }
        Fail "GAS_ISCC points to $env:GAS_ISCC, which does not exist"
    }
    $onPath = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    $default = 'C:\gas-build\tools\InnoSetup\ISCC.exe'
    if (Test-Path -LiteralPath $default) { return $default }
    Fail 'Inno Setup compiler not found: set GAS_ISCC, put ISCC.exe on PATH, or install it at C:\gas-build\tools\InnoSetup'
}

try {
    $repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).ProviderPath

    if (-not $Version) {
        $propsPath = Join-Path $repo 'Windows\Directory.Build.props'
        $versionMatch = [regex]::Match((Get-Content -Raw -LiteralPath $propsPath), '<Version>\s*([^<\s]+)\s*</Version>')
        if (-not $versionMatch.Success) { Fail "no <Version> in $propsPath" }
        $Version = $versionMatch.Groups[1].Value
    }
    if ($Version -notmatch '^\d+(\.\d+){1,3}$') { Fail "bad version '$Version'" }

    if (-not (Test-Path -LiteralPath (Join-Path $Source 'Gas.exe'))) { Fail "no Gas.exe in $Source (run build.ps1 first)" }
    $Source = (Resolve-Path -LiteralPath $Source).ProviderPath.TrimEnd('\')
    if (-not $OutDir) { $OutDir = Split-Path -Parent $Source }
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $OutDir = (Resolve-Path -LiteralPath $OutDir).ProviderPath.TrimEnd('\')

    $iscc = Find-Iscc
    $script = Join-Path $repo 'Windows\Installer\gas.iss'
    $isccArgs = @("/DAppVersion=$Version", "/DSourceDir=$Source", "/DOutputDir=$OutDir", '/Q')
    if ($TestBuild) { $isccArgs += '/DTestBuild=1' }
    $isccArgs += $script

    Write-Host "==> compiling the installer with $iscc"
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $iscc @isccArgs } finally { $ErrorActionPreference = $saved }
    if ($LASTEXITCODE -ne 0) { Fail "ISCC failed (exit code $LASTEXITCODE)" }

    $suffix = ''
    if ($TestBuild) { $suffix = '-installer-test' }
    $name = "gas-$Version-windows-x64$suffix.exe"
    $installer = Join-Path $OutDir $name
    if (-not (Test-Path -LiteralPath $installer)) { Fail "$installer was not written" }

    $hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
    $line = "$hash  $name`n"
    [System.IO.File]::WriteAllText("$installer.sha256", $line, (New-Object System.Text.UTF8Encoding($false)))
    $size = (Get-Item -LiteralPath $installer).Length

    Write-Host "installer: $installer"
    Write-Host ("size: {0:N0} bytes" -f $size)
    Write-Host "sha256: $hash"
} catch {
    Fail $_.Exception.Message
}
