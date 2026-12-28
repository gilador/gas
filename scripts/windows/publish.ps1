[CmdletBinding()]
param(
    [string]$Tag,
    [switch]$DryRun,
    [switch]$UseExistingBuild,
    [string]$BuildRoot = 'C:\gas-build'
)

$ErrorActionPreference = 'Stop'
$script:Problems = 0
$script:Skipped = 0

function Fail([string]$Message) {
    [Console]::Error.WriteLine("publish.ps1: $Message")
    exit 1
}

function Step([string]$Message) { Write-Host "==> $Message" }

function Invoke-Native([scriptblock]$Command) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Command } finally { $ErrorActionPreference = $saved }
}

function Check([string]$Name, [scriptblock]$Body) {
    try {
        $detail = & $Body
    } catch {
        $message = $_.Exception.Message
        if (-not $DryRun) { Fail $message }
        $script:Problems++
        Write-Host "[would fail] $Name : $message"
        return $false
    }
    $suffix = ''
    if ($detail) { $suffix = " : $detail" }
    Write-Host "[ok]         $Name$suffix"
    return $true
}

function Skip([string]$Name, [string]$Why) {
    $script:Skipped++
    Write-Host "[skipped]    $Name : $Why"
}

function Find-Gh {
    if ($env:GAS_GH) {
        if (Test-Path -LiteralPath $env:GAS_GH) { return (Resolve-Path -LiteralPath $env:GAS_GH).ProviderPath }
        throw "GAS_GH points to $env:GAS_GH, which does not exist"
    }
    $onPath = Get-Command 'gh.exe' -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    $default = 'C:\gas-build\tools\gh\bin\gh.exe'
    if (Test-Path -LiteralPath $default) { return $default }
    throw 'gh not found: set GAS_GH, put gh.exe on PATH, or install it at C:\gas-build\tools\gh\bin'
}

function Get-Remote([string]$Repo) {
    $lines = Invoke-Native { & git -C $Repo ls-remote origin 2>$null }
    if ($LASTEXITCODE -ne 0) { throw 'git ls-remote origin failed' }
    $map = @{}
    foreach ($line in @($lines)) {
        $parts = ([string]$line) -split "\s+"
        if ($parts.Count -ge 2) { $map[$parts[1]] = $parts[0] }
    }
    return $map
}

function Get-Release([string]$Gh, [string]$Slug, [string]$Name) {
    $json = Invoke-Native { & $Gh api "repos/$Slug/releases/tags/$Name" 2>$null }
    if ($LASTEXITCODE -ne 0) { return $null }
    return (($json -join "`n") | ConvertFrom-Json)
}

function Get-FileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

try {
    $repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).ProviderPath
    . (Join-Path $PSScriptRoot '_common.ps1')

    if ($UseExistingBuild -and -not $DryRun) { Fail '-UseExistingBuild is only allowed together with -DryRun' }
    if (-not $DryRun -and -not $Tag) { Fail 'give the release tag, for example: publish.ps1 -Tag v1.0.39' }
    if ($Tag -and $Tag -notmatch '^v\d+(\.\d+){1,3}$') { Fail "bad tag '$Tag' (expected like v1.0.39)" }
    if (-not (Get-Command 'git' -ErrorAction SilentlyContinue)) { Fail 'git.exe is not on PATH' }
    if (-not (Test-Path -LiteralPath $BuildRoot)) { New-Item -ItemType Directory -Force -Path $BuildRoot | Out-Null }
    $BuildRoot = (Resolve-Path -LiteralPath $BuildRoot).ProviderPath
    $distRoot = Join-Path $BuildRoot 'dist'

    if ($DryRun) { Step 'dry run: nothing is uploaded, tagged, committed or pushed' } else { Step "publishing the Windows files of $Tag" }

    $script:gh = $null
    $script:signedIn = $false
    $script:slug = $null
    $script:remote = $null
    $script:tagCommit = $null
    $script:release = $null

    [void](Check 'gh found' { $script:gh = Find-Gh; $script:gh })

    if ($script:gh) {
        $script:signedIn = Check 'gh signed in' {
            Invoke-Native { & $script:gh auth status *> $null }
            if ($LASTEXITCODE -ne 0) { throw 'gh is not signed in (run: gh auth login)' }
            'yes'
        }
    } else {
        Skip 'gh signed in' 'gh was not found'
    }

    [void](Check 'origin is a GitHub repo' {
        $url = Invoke-Native { & git -C $repo remote get-url origin 2>$null }
        if ($LASTEXITCODE -ne 0 -or -not $url) { throw 'git has no remote named origin' }
        $m = [regex]::Match(([string]$url).Trim(), 'github\.com[:/]+([^/]+)/([^/]+?)(\.git)?/?$')
        if (-not $m.Success) { throw 'origin is not a github.com repository' }
        $script:slug = $m.Groups[1].Value + '/' + $m.Groups[2].Value
        $script:slug
    })

    if ($script:signedIn -and $script:slug) {
        [void](Check 'gh user is an admin of the repo' {
            $admin = Invoke-Native { & $script:gh api "repos/$script:slug" --jq .permissions.admin 2>$null }
            if ($LASTEXITCODE -ne 0) { throw "gh could not read $script:slug" }
            if (([string]$admin).Trim() -ne 'true') { throw "the signed-in gh user is not an admin of $script:slug; only repo admins release" }
            'admin'
        })
    } else {
        Skip 'gh user is an admin of the repo' 'needs gh signed in and the origin repo'
    }

    [void](Check 'working tree is clean' {
        $status = Invoke-Native { & git -C $repo status --porcelain }
        if ($LASTEXITCODE -ne 0) { throw 'git status failed' }
        if ($status) { throw 'the working tree has uncommitted or untracked files; commit, stash or remove them first' }
        'clean'
    })

    if (-not $DryRun) {
        [void](Check 'tags fetched' {
            Invoke-Native { & git -C $repo fetch --tags origin *> $null }
            if ($LASTEXITCODE -ne 0) { throw 'git fetch --tags origin failed' }
            'done'
        })
    }

    $headOk = Check 'origin refs read' { $script:remote = Get-Remote $repo; "$($script:remote.Count) refs" }

    if ($DryRun) {
        if ($headOk) {
            [void](Check 'HEAD is pushed to origin' {
                $head = (Invoke-Native { & git -C $repo rev-parse HEAD }).Trim()
                if ($script:remote.Values -contains $head) { return 'HEAD is an origin ref' }
                foreach ($sha in $script:remote.Values) {
                    Invoke-Native { & git -C $repo merge-base --is-ancestor $head $sha *> $null }
                    if ($LASTEXITCODE -eq 0) { return 'HEAD is contained in an origin ref' }
                }
                throw 'HEAD is not on origin; push the branch first'
            })
        } else {
            Skip 'HEAD is pushed to origin' 'origin refs could not be read'
        }
    }

    $projectVersion = $null
    try { $projectVersion = Get-GasVersion $repo } catch { $projectVersion = $null }
    $tagVersion = $null
    if ($Tag) { $tagVersion = $Tag.Substring(1) }

    if ($Tag) {
        if ($headOk) {
            [void](Check "tag $Tag exists on origin" {
                $peeled = $script:remote["refs/tags/$Tag^{}"]
                $plain = $script:remote["refs/tags/$Tag"]
                if ($peeled) { $script:tagCommit = $peeled } elseif ($plain) { $script:tagCommit = $plain }
                if (-not $script:tagCommit) { throw "the tag $Tag does not exist on origin (the Mac release creates it first)" }
                $script:tagCommit.Substring(0, 7)
            })
        } else {
            Skip "tag $Tag exists on origin" 'origin refs could not be read'
        }

        if ($script:tagCommit) {
            [void](Check 'HEAD is the tag commit' {
                $head = (Invoke-Native { & git -C $repo rev-parse HEAD }).Trim()
                if ($head -ne $script:tagCommit) { throw "HEAD ($($head.Substring(0, 7))) is not the commit of $Tag ($($script:tagCommit.Substring(0, 7))); run: git checkout $Tag" }
                $head.Substring(0, 7)
            })
        } else {
            Skip 'HEAD is the tag commit' 'the tag was not found'
        }

        [void](Check "project.yml version equals $tagVersion" {
            $v = Get-GasVersion $repo
            if ($v -ne $tagVersion) { throw "project.yml has version $v, the tag is $Tag; check the tag out first" }
            $v
        })

        if ($script:signedIn -and $script:slug) {
            [void](Check "GitHub release $Tag is published without Windows files" {
                $rel = Get-Release $script:gh $script:slug $Tag
                if (-not $rel) { throw "no published release for $Tag on $script:slug (a draft does not count); the Mac release comes first" }
                if ($rel.draft) { throw "the release $Tag is a draft" }
                $names = @($rel.assets | ForEach-Object { $_.name })
                foreach ($want in "gas-$tagVersion-windows-x64.exe", "gas-$tagVersion-windows-x64.exe.sha256") {
                    if ($names -contains $want) { throw "the release already has $want; assets are never overwritten" }
                }
                "$($names.Count) assets, no Windows files yet"
            })
        } else {
            Skip "GitHub release $Tag" 'needs gh signed in and the origin repo'
        }
    } else {
        Skip 'tag, HEAD-equals-tag, version and release checks' 'no -Tag given'
    }

    $expectVersion = $tagVersion
    if (-not $expectVersion) { $expectVersion = $projectVersion }
    $installerName = $null
    if ($expectVersion) { $installerName = "gas-$expectVersion-windows-x64.exe" }
    $installer = $null
    if ($installerName) { $installer = Join-Path $distRoot $installerName }

    $built = $true
    if ($UseExistingBuild) {
        Skip 'build.ps1' 'dry run with -UseExistingBuild'
    } else {
        Step 'building with build.ps1 (tests, app, zip, installer)'
        if (-not $DryRun) { $env:GAS_OFFICIAL_RELEASE = '1' }
        $psExe = Join-Path $PSHOME 'powershell.exe'
        $buildScript = Join-Path $PSScriptRoot 'build.ps1'
        Invoke-Native { & $psExe -NoProfile -ExecutionPolicy Bypass -File $buildScript -BuildRoot $BuildRoot }
        if ($LASTEXITCODE -ne 0) {
            $built = $false
            if ($DryRun) {
                $script:Problems++
                Write-Host "[would fail] build.ps1 : exit code $LASTEXITCODE"
            } else {
                Fail "build.ps1 failed (exit code $LASTEXITCODE)"
            }
        } else {
            Write-Host '[ok]         build.ps1'
        }
    }

    if ($built -and $installer) {
        [void](Check 'installer matches its .sha256 file' {
            if (-not (Test-Path -LiteralPath $installer)) {
                $others = @(Get-ChildItem -LiteralPath $distRoot -Filter 'gas-*-windows-x64.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
                $hint = 'none found'
                if ($others.Count -gt 0) { $hint = 'found ' + ($others -join ', ') }
                throw "$installerName is not in $distRoot ($hint)"
            }
            $shaFile = "$installer.sha256"
            if (-not (Test-Path -LiteralPath $shaFile)) { throw "$installerName.sha256 is missing" }
            $m = [regex]::Match((Get-Content -Raw -LiteralPath $shaFile).Trim(), '^([0-9a-fA-F]{64})\s+\*?(.+)$')
            if (-not $m.Success) { throw "$installerName.sha256 is not '<sha256>  <name>'" }
            if ($m.Groups[2].Value.Trim() -ne $installerName) { throw "$installerName.sha256 names $($m.Groups[2].Value.Trim())" }
            $actual = Get-FileSha256 $installer
            if ($actual -ne $m.Groups[1].Value.ToLowerInvariant()) { throw "the SHA-256 of $installerName does not match its .sha256 file" }
            $actual.Substring(0, 12) + '...'
        })
    } elseif (-not $installer) {
        Skip 'installer matches its .sha256 file' 'no version known (project.yml unreadable)'
    } else {
        Skip 'installer matches its .sha256 file' 'the build did not run or failed'
    }

    if ($DryRun) {
        $note = ''
        if ($script:Skipped -gt 0) { $note = " ($($script:Skipped) check(s) skipped)" }
        if ($script:Problems -gt 0) {
            Write-Host "dry run: a real run would FAIL, $($script:Problems) problem(s)$note"
        } else {
            Write-Host "dry run: a real run would pass the checks made$note"
        }
        exit 0
    }

    $shaPath = "$installer.sha256"
    Step "uploading to $Tag"
    Invoke-Native { & $script:gh release upload $Tag $installer $shaPath --repo $script:slug }
    if ($LASTEXITCODE -ne 0) { Fail "gh release upload failed (exit code $LASTEXITCODE); check the release page before trying again" }

    Step 'reading the release back'
    $after = Get-Release $script:gh $script:slug $Tag
    if (-not $after) { Fail "uploaded, but the release $Tag could not be read back" }
    foreach ($file in $installer, $shaPath) {
        $name = Split-Path -Leaf $file
        $asset = @($after.assets | Where-Object { $_.name -eq $name }) | Select-Object -First 1
        if (-not $asset) { Fail "uploaded, but $name is not listed on the release" }
        $expected = (Get-Item -LiteralPath $file).Length
        if ([int64]$asset.size -ne $expected) { Fail "$name is listed with $($asset.size) bytes, expected $expected" }
        Write-Host "$name  $($asset.size) bytes"
        Write-Host "  $($asset.browser_download_url)"
    }
    Write-Host "done: the Windows files are on release $Tag"
} catch {
    Fail $_.Exception.Message
}
