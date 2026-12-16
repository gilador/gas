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
