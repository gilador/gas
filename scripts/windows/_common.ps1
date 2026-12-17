function Stop-GasInstall([string]$Target) {
    $targetPrefix = $Target.TrimEnd('\') + '\'
    $inTarget = {
        param($p)
        try { $path = $p.Path } catch { $path = $null }
        $path -and $path.StartsWith($targetPrefix, [StringComparison]::OrdinalIgnoreCase)
    }
    $ui = @(Get-Process -Name 'Gas' -ErrorAction SilentlyContinue | Where-Object { & $inTarget $_ })
    if ($ui.Count -gt 0) {
        try {
            $evt = [System.Threading.EventWaitHandle]::OpenExisting('Local\gas.ui.quit')
            try { [void]$evt.Set() } finally { $evt.Dispose() }
            Write-Host 'asked the running gas to quit'
        } catch [System.Threading.WaitHandleCannotBeOpenedException] {
            Write-Host 'gas is running but has no quit event'
        }
        $deadline = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $deadline -and ($ui | Where-Object { -not $_.HasExited })) {
            Start-Sleep -Milliseconds 200
        }
    }
    $left = @(Get-Process -Name 'Gas', 'gas-engine' -ErrorAction SilentlyContinue | Where-Object { & $inTarget $_ })
    foreach ($p in $left) {
        Write-Host "stopping $($p.ProcessName) (pid $($p.Id))"
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        [void]$p.WaitForExit(5000)
    }
}

function Get-GasVersion([string]$Repo) {
    $path = Join-Path $Repo 'project.yml'
    if (-not (Test-Path -LiteralPath $path)) { throw "no project.yml in $Repo" }
    $found = @([regex]::Matches((Get-Content -Raw -LiteralPath $path), 'MARKETING_VERSION:\s*"([^"]*)"') | ForEach-Object { $_.Groups[1].Value })
    if ($found.Count -eq 0) { throw "no MARKETING_VERSION in $path" }
    if (@($found | Select-Object -Unique).Count -ne 1) { throw "the MARKETING_VERSION entries in $path differ: $($found -join ', ')" }
    if ($found[0] -notmatch '^\d+(\.\d+){1,3}$') { throw "bad MARKETING_VERSION '$($found[0])' in $path" }
    return $found[0]
}
