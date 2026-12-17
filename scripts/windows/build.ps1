[CmdletBinding()]
param(
    [string]$BuildRoot = 'C:\gas-build',
    [string]$Configuration = 'Release',
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("build.ps1: $Message")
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
    if (-not $env:SDKROOT -or -not (Test-Path -LiteralPath $env:SDKROOT)) { Fail 'SDKROOT is not set to the Swift Windows SDK' }

    $propsPath = Join-Path $repo 'Windows\Directory.Build.props'
    $versionMatch = [regex]::Match((Get-Content -Raw -LiteralPath $propsPath), '<Version>\s*([^<\s]+)\s*</Version>')
    if (-not $versionMatch.Success) { Fail "no <Version> in $propsPath" }
    $version = $versionMatch.Groups[1].Value

    New-Item -ItemType Directory -Force -Path $BuildRoot | Out-Null
    $BuildRoot = (Resolve-Path $BuildRoot).ProviderPath
    $swiftScratch = Join-Path $BuildRoot 'swift'
    $pkgArtifacts = Join-Path $BuildRoot 'pkg-artifacts'
    $tmpDir = Join-Path $BuildRoot 'tmp'
    $staticLibs = Join-Path $BuildRoot 'staticlibs'
    $distRoot = Join-Path $BuildRoot 'dist'
    $dist = Join-Path $distRoot 'gas'
    New-Item -ItemType Directory -Force -Path $tmpDir, $staticLibs | Out-Null

    Push-Location $repo
    try {
        if (-not $SkipTests) {
            $oldTmp = $env:TMP
            $oldTemp = $env:TEMP
            $env:TMP = $tmpDir
            $env:TEMP = $tmpDir
            try {
                Step 'swift test'
                Invoke-Native { & swift test --scratch-path $swiftScratch }
                Assert-Native 'swift test'
                Step 'dotnet test'
                Invoke-Native { & dotnet test 'Windows\Gas.sln' --artifacts-path $pkgArtifacts }
                Assert-Native 'dotnet test'
            } finally {
                $env:TMP = $oldTmp
                $env:TEMP = $oldTemp
            }
        }

        Step 'building gas-engine (release, static Swift runtime)'
        $sdkStatic = Join-Path $env:SDKROOT 'usr\lib\swift_static\windows\x86_64'
        $libcurl = Join-Path $sdkStatic 'libcurl.lib'
        if (-not (Test-Path -LiteralPath $libcurl)) { Fail "missing $libcurl" }
        Copy-Item -LiteralPath $libcurl -Destination (Join-Path $staticLibs 'curl.lib') -Force
        $swiftArgs = @(
            '-c', 'release', '--product', 'gas-engine', '--scratch-path', $swiftScratch,
            '--static-swift-stdlib',
            '-Xlinker', "/LIBPATH:$staticLibs",
            '-Xlinker', "/LIBPATH:$sdkStatic",
            '-Xlinker', 'zlibstatic.lib',
            '-Xlinker', 'brotlidec.lib',
            '-Xlinker', 'brotlicommon.lib'
        )
        Invoke-Native { & swift build @swiftArgs }
        Assert-Native 'swift build'
        $binOut = Invoke-Native { & swift build @swiftArgs --show-bin-path 2>$null }
        $binPath = (@($binOut | Where-Object { $_ -is [string] }) | Select-Object -Last 1).Trim()
        Assert-Native 'swift build --show-bin-path'
        $engine = Join-Path $binPath 'gas-engine.exe'
        if (-not (Test-Path -LiteralPath $engine)) {
            $found = Get-ChildItem -LiteralPath $swiftScratch -Recurse -Filter 'gas-engine.exe' -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -match '[\\/]release[\\/]' } |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if (-not $found) { Fail "gas-engine.exe not found under $swiftScratch" }
            $engine = $found.FullName
        }
        Write-Host "engine: $engine"

        $strayPlist = Join-Path $repo 'Info.plist'
        if (Test-Path -LiteralPath $strayPlist) {
            $tracked = Invoke-Native { & git ls-files Info.plist }
            Assert-Native 'git ls-files'
            if (-not $tracked) {
                Remove-Item -LiteralPath $strayPlist -Force
                Write-Host 'removed stray untracked Info.plist from the repo root'
            }
        }

        Step 'publishing Gas.exe'
        if (Test-Path -LiteralPath $dist) { Remove-Item -LiteralPath $dist -Recurse -Force }
        Invoke-Native { & dotnet publish 'Windows\Gas\Gas.csproj' -c $Configuration -r win-x64 --self-contained true --artifacts-path $pkgArtifacts -o $dist }
        Assert-Native 'dotnet publish'
        if (-not (Test-Path -LiteralPath (Join-Path $dist 'Gas.exe'))) { Fail "Gas.exe missing from $dist" }
    } finally {
        Pop-Location
    }

    Step 'adding gas-engine.exe and the VC++ runtime'
    Copy-Item -LiteralPath $engine -Destination (Join-Path $dist 'gas-engine.exe') -Force

    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) { Fail "vswhere.exe not found at $vswhere" }
    $vsPath = (Invoke-Native { & $vswhere -products '*' -latest -property installationPath } | Select-Object -First 1)
    Assert-Native 'vswhere'
    if (-not $vsPath) { Fail 'vswhere found no Visual Studio installation' }
    $redistRoot = Join-Path $vsPath.Trim() 'VC\Redist\MSVC'
    $crtDir = $null
    if (Test-Path -LiteralPath $redistRoot) {
        $versions = Get-ChildItem -LiteralPath $redistRoot -Directory |
            Where-Object { $_.Name -match '^\d+(\.\d+)+$' } |
            Sort-Object { [version]$_.Name } -Descending
        foreach ($v in $versions) {
            $crtDir = Get-ChildItem -LiteralPath (Join-Path $v.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($crtDir) { break }
        }
    }
    if (-not $crtDir) { Fail "VC++ redist CRT folder (x64\Microsoft.VC*.CRT) not found under $redistRoot" }
    foreach ($name in 'VCRUNTIME140.dll', 'MSVCP140.dll', 'VCRUNTIME140_1.dll') {
        $src = Join-Path $crtDir.FullName $name
        if (-not (Test-Path -LiteralPath $src)) {
            if ($name -eq 'VCRUNTIME140_1.dll') { Write-Host "skipped $name (not in redist)"; continue }
            Fail "$name not found in $($crtDir.FullName)"
        }
        $dst = Join-Path $dist $name
        if (Test-Path -LiteralPath $dst) {
            Write-Host "kept existing $name from publish (not overwritten)"
            continue
        }
        Copy-Item -LiteralPath $src -Destination $dst
        Write-Host "copied $name from $($crtDir.FullName)"
    }

    Step 'verifying gas-engine.exe with a minimal PATH'
    $checkDir = Join-Path $tmpDir 'build-check'
    if (Test-Path -LiteralPath $checkDir) { Remove-Item -LiteralPath $checkDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $checkDir | Out-Null
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $dist 'gas-engine.exe'
    $psi.Arguments = "--state-dir `"$checkDir`" --app-version $version"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.EnvironmentVariables['PATH'] = 'C:\Windows\System32'
    $psi.EnvironmentVariables['GAS_DEBUG_DEMO'] = '1'
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $proc.StandardInput.Close()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(30000)) {
            $proc.Kill()
            Fail 'gas-engine.exe did not exit within 30 s with empty stdin'
        }
        $proc.WaitForExit()
        $stdout = $outTask.Result
        $exitCode = $proc.ExitCode
    } finally {
        if (-not $proc.HasExited) { $proc.Kill() }
        $proc.Dispose()
    }
    if ($exitCode -ne 0) { Fail "gas-engine.exe verification exited with code $exitCode" }
    $firstLine = ($stdout -split "`r?`n" | Select-Object -First 1)
    if (-not $firstLine -or $firstLine -notmatch '"type"\s*:\s*"hello"') { Fail 'gas-engine.exe first stdout line is not a hello message' }
    Write-Host "engine ok: $firstLine"

    Step 'zipping'
    $zip = Join-Path $distRoot "gas-$version-windows-x64.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($dist, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    $size = (Get-Item -LiteralPath $zip).Length

    Write-Host "dist: $dist"
    Write-Host "zip: $zip"
    Write-Host ("size: {0:N0} bytes" -f $size)
    Write-Host "sha256: $hash"

    Step 'building the installer'
    Invoke-Native { & (Join-Path $PSScriptRoot 'make-installer.ps1') -Source $dist -Version $version -OutDir $distRoot }
    Assert-Native 'make-installer.ps1'
} catch {
    Fail $_.Exception.Message
}
