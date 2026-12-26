# Installs, updates, breaks and removes gas. It replaces the installed gas, so it runs only on a throwaway GitHub machine.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$New,
    [Parameter(Mandatory)][string]$NewVersion,
    [Parameter(Mandatory)][string]$Old,
    [Parameter(Mandatory)][string]$OldVersion,
    [string]$BuildRoot = 'C:\gas-build',
    [string]$Filter = ''
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("install-tests.ps1: $Message")
    exit 1
}

function Step([string]$Message) { Write-Host "==> $Message" }

if ($env:GITHUB_ACTIONS -ne 'true') { Fail 'this replaces the installed gas, so it runs only on a GitHub machine' }
if ($env:GAS_INSTALL_TESTS -ne '1') { Fail 'set GAS_INSTALL_TESTS=1' }

$hostsFile = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$hostsBefore = $null
$authority = $null
$testExit = 1
try {
    $repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).ProviderPath
    $New = (Resolve-Path -LiteralPath $New).ProviderPath
    $Old = (Resolve-Path -LiteralPath $Old).ProviderPath
    foreach ($file in (Join-Path $New "gas-$NewVersion-windows-x64.exe"), (Join-Path $Old "gas-$OldVersion-windows-x64.exe")) {
        if (-not (Test-Path -LiteralPath $file)) { Fail "missing $file" }
        $want = (Get-Content -LiteralPath "$file.sha256" -TotalCount 1).Split(' ')[0]
        if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $want) { Fail "$file does not match its checksum" }
    }
    New-Item -ItemType Directory -Force -Path $BuildRoot | Out-Null
    $BuildRoot = (Resolve-Path $BuildRoot).ProviderPath
    $artifacts = Join-Path $BuildRoot 'install-tests-artifacts'
    $out = Join-Path $BuildRoot 'install-tests'
    $cert = Join-Path $BuildRoot 'install-tests-cert'
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $out | Out-Null

    # Before the hosts file changes: the packages come from the internet.
    Step 'building the tests'
    $project = Join-Path $repo 'Windows\Gas.InstallTests\Gas.InstallTests.csproj'
    & dotnet build $project -c Release --artifacts-path $artifacts --nologo
    if ($LASTEXITCODE -ne 0) { Fail 'dotnet build failed' }

    Step 'standing in for GitHub'
    $bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
    & $bash (Join-Path $repo 'scripts\e2e\make-feed-cert.sh').Replace('\', '/') $cert.Replace('\', '/')
    if ($LASTEXITCODE -ne 0) { Fail 'the test certificate was not made' }
    $authority = (Import-Certificate -FilePath (Join-Path $cert 'ca.pem') -CertStoreLocation Cert:\LocalMachine\Root).Thumbprint
    $hostsBefore = [System.IO.File]::ReadAllText($hostsFile)
    $names = 'api.github.com', 'github.com', 'release-assets.githubusercontent.com', 'eu.i.posthog.com'
    [System.IO.File]::WriteAllText($hostsFile, $hostsBefore + "`r`n" + (($names | ForEach-Object { "127.0.0.1 $_" }) -join "`r`n") + "`r`n")
    Clear-DnsClientCache

    Step 'running the journeys'
    $env:GAS_INSTALL_NEW = $New
    $env:GAS_INSTALL_NEW_VERSION = $NewVersion
    $env:GAS_INSTALL_OLD = $Old
    $env:GAS_INSTALL_OLD_VERSION = $OldVersion
    $env:GAS_INSTALL_FEED = Join-Path $repo 'scripts\e2e\update-feed.py'
    $env:GAS_INSTALL_CERT = $cert
    $env:GAS_INSTALL_OUT = $out
    $testArgs = @('test', $project, '-c', 'Release', '--no-build', '--artifacts-path', $artifacts, '--nologo',
        '--logger', 'trx;LogFileName=install.trx', '--logger', 'console;verbosity=normal', '--results-directory', $out)
    if ($Filter) { $testArgs += @('--filter', "FullyQualifiedName~$Filter") }
    & dotnet @testArgs
    $testExit = $LASTEXITCODE

    $trx = Join-Path $out 'install.trx'
    if (-not (Test-Path -LiteralPath $trx)) { Fail 'the run left no report' }
    $counters = ([xml](Get-Content -Raw -LiteralPath $trx)).TestRun.ResultSummary.Counters
    if ([int]$counters.total -eq 0) { Fail "no journey matches '$Filter'" }
    if ($testExit -ne 0 -or $counters.passed -ne $counters.total) { Fail "$($counters.passed) of $($counters.total) journeys passed, see $out" }
    Write-Host "install-tests.ps1: $($counters.passed) of $($counters.total) journeys passed"
} catch {
    Fail $_.Exception.Message
} finally {
    if ($null -ne $hostsBefore) {
        [System.IO.File]::WriteAllText($hostsFile, $hostsBefore)
        Clear-DnsClientCache
    }
    if ($authority) { Remove-Item -LiteralPath "Cert:\LocalMachine\Root\$authority" -ErrorAction SilentlyContinue }
}
