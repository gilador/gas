# Clicks through the Windows journeys in docs/e2e-journeys.md, all of them or those a filter such as J02 names.
[CmdletBinding()]
param(
    [string]$BuildRoot = 'C:\gas-build',
    [string]$Filter = '',
    [switch]$BuildOnly
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("e2e.ps1: $Message")
    exit 1
}

function Step([string]$Message) { Write-Host "==> $Message" }

function Invoke-Native([scriptblock]$Command) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Command } finally { $ErrorActionPreference = $saved }
}

function Assert-Native([string]$What) {
    if ($LASTEXITCODE -ne 0) { Fail "$What failed (exit code $LASTEXITCODE)" }
}

try {
    $repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).ProviderPath
    foreach ($tool in 'swift', 'dotnet') {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { Fail "$tool.exe is not on PATH" }
    }
    # On a locked screen no click reaches gas, and every test fails at its first wait.
    if (-not $BuildOnly) {
        $session = (Get-Process -Id $PID).SessionId
        if (Get-Process -Name 'LogonUI' -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session }) {
            Fail 'the screen is locked. Unlock it and leave the mouse and keyboard alone while the tests run'
        }
    }

    New-Item -ItemType Directory -Force -Path $BuildRoot | Out-Null
    $BuildRoot = (Resolve-Path $BuildRoot).ProviderPath
    $swiftScratch = Join-Path $BuildRoot 'swift'
    $artifacts = Join-Path $BuildRoot 'e2e-artifacts'
    $tmpDir = Join-Path $BuildRoot 'tmp'
    $out = Join-Path $BuildRoot 'e2e'
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $tmpDir, $out | Out-Null

    $names = 'TMP', 'TEMP', 'GAS_E2E_APP', 'GAS_E2E_ENGINE', 'GAS_E2E_OUT'
    $saved = @{}
    foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
    Push-Location $repo
    try {
        $env:TMP = $tmpDir
        $env:TEMP = $tmpDir

        Step 'building gas-engine (debug)'
        Invoke-Native { & swift build --product gas-engine --scratch-path $swiftScratch }
        Assert-Native 'swift build'
        $binOut = Invoke-Native { & swift build --product gas-engine --scratch-path $swiftScratch --show-bin-path 2>$null }
        Assert-Native 'swift build --show-bin-path'
        $binPath = (@($binOut | Where-Object { $_ -is [string] }) | Select-Object -Last 1).Trim()
        $env:GAS_E2E_ENGINE = Join-Path $binPath 'gas-engine.exe'
        if (-not (Test-Path -LiteralPath $env:GAS_E2E_ENGINE)) { Fail "no gas-engine.exe in $binPath" }

        Step 'building Gas.exe (debug)'
        Invoke-Native { & dotnet build 'Windows\Gas\Gas.csproj' -c Debug --artifacts-path $artifacts --nologo }
        Assert-Native 'dotnet build'
        $env:GAS_E2E_APP = Join-Path $artifacts 'bin\Gas\debug\Gas.exe'
        if (-not (Test-Path -LiteralPath $env:GAS_E2E_APP)) { Fail "no Gas.exe at $env:GAS_E2E_APP" }

        Step 'building the tests'
        Invoke-Native { & dotnet build 'Windows\Gas.E2E\Gas.E2E.csproj' -c Debug --artifacts-path $artifacts --nologo }
        Assert-Native 'dotnet build Gas.E2E'
        if ($BuildOnly) { exit 0 }

        Step 'running the journeys: leave the mouse and keyboard alone'
        $env:GAS_E2E_OUT = $out
        $testArgs = @('test', 'Windows\Gas.E2E\Gas.E2E.csproj', '-c', 'Debug', '--no-build', '--artifacts-path', $artifacts,
            '--nologo', '--logger', 'trx;LogFileName=windows.trx', '--logger', 'console;verbosity=normal', '--results-directory', $out)
        if ($Filter) { $testArgs += @('--filter', "FullyQualifiedName~$Filter") }
        Invoke-Native { & dotnet @testArgs }
        $testExit = $LASTEXITCODE
    } finally {
        foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Pop-Location
    }

    $trx = Join-Path $out 'windows.trx'
    if (-not (Test-Path -LiteralPath $trx)) { Fail $(if ($Filter) { "no test matches '$Filter'" } else { 'the run left no report' }) }
    $counters = ([xml](Get-Content -Raw -LiteralPath $trx)).TestRun.ResultSummary.Counters
    if ([int]$counters.total -eq 0) { Fail "no test matches '$Filter'" }
    if ($testExit -ne 0 -or $counters.passed -ne $counters.total) { Fail "$($counters.passed) of $($counters.total) tests passed, see $out" }
    Write-Host "e2e.ps1: $($counters.passed) of $($counters.total) tests passed"
} catch {
    Fail $_.Exception.Message
}
