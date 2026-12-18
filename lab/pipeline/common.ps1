$script:Machines = @('gateway', 'victim', 'attacker')

$script:Packages = @{
    gateway = @(
        'dnsmasq',
        'iproute2',
        'tcpdump',
        'dnsutils'
    )
    victim = @(
        'python3',
        'python3-pip',
        'python3-venv',
        'python3-scapy',
        'dnsutils',
        'tcpdump',
        'iproute2',
        'iputils-ping'
    )
    attacker = @(
        'iproute2',
        'iputils-ping',
        'tcpdump',
        'bind9-dnsutils',
        'python3',
        'python3-scapy',
        'dsniff',
        'bettercap'
    )
}

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = 'INFO'
    )

    $color = switch ($Level) {
        'PASS'  { 'Green' }
        'SKIP'  { 'DarkGray' }
        'WARN'  { 'Yellow' }
        'RETRY' { 'Magenta' }
        'ERROR' { 'Red' }
        default { 'Cyan' }
    }

    Write-Host "  [$Level] " -ForegroundColor $color -NoNewline
    Write-Host $Message
}

function Invoke-Stage {
    param(
        [int]$Number,
        [int]$Total,
        [string]$Name,
        [scriptblock]$Action
    )

    $timer = [System.Diagnostics.Stopwatch]::StartNew()

    Write-Host ""
    Write-Host ("  [{0:D2}/{1:D2}] {2}" -f $Number, $Total, $Name) -ForegroundColor Cyan
    Write-Host "  ----------------------------------------" -ForegroundColor DarkGray

    try {
        & $Action
        $seconds = [math]::Round($timer.Elapsed.TotalSeconds, 2)
        Write-Log "$Name completed in ${seconds}s" 'PASS'
    }
    catch {
        Write-Log "$Name failed" 'ERROR'
        throw
    }
    finally {
        $timer.Stop()
    }
}

function Invoke-Native {
    param(
        [string]$Executable,
        [string[]]$Arguments
    )

    & $Executable @Arguments

    if ($LASTEXITCODE -ne 0) {
        throw "$Executable returned exit code $LASTEXITCODE"
    }
}

function Invoke-Retry {
    param(
        [string]$Name,
        [scriptblock]$Action,
        [int]$Attempts = 3
    )

    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            & $Action
            return
        }
        catch {
            if ($attempt -eq $Attempts) {
                throw
            }

            Write-Log "$Name failed. Attempt $attempt/$Attempts" 'RETRY'
            Start-Sleep -Seconds (5 * $attempt)
        }
    }
}



    function Invoke-LabSsh {
        param(
            [string]$Machine,
            [string]$Command,
            [int]$TimeoutSeconds = 90
        )

        $info = [System.Diagnostics.ProcessStartInfo]::new()
        $info.FileName = (Get-Command vagrant -ErrorAction Stop).Source
        $info.WorkingDirectory = (Get-Location).Path
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.CreateNoWindow = $true

        $normalizedCommand = ($Command -replace "`r`n", "`n") -replace "`r", ''

        $arguments = @(
            'ssh', $Machine, '-c',
            $normalizedCommand,
            '--', '-T',
            '-o', 'ConnectTimeout=10',
            '-o', 'ServerAliveInterval=5',
            '-o', 'ServerAliveCountMax=2',
            '-o', 'BatchMode=yes'
        )

        foreach ($argument in $arguments) {
            $info.ArgumentList.Add($argument)
        }

        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo = $info

        try {
            [void]$process.Start()

            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()

            if (!$process.WaitForExit($TimeoutSeconds * 1000)) {
                $process.Kill($true)
                throw "SSH timeout: $Machine"
            }

            $tasks = [System.Threading.Tasks.Task[]]@($stdout, $stderr)

            if (![System.Threading.Tasks.Task]::WaitAll($tasks, 5000)) {
                throw "SSH output timeout: $Machine"
            }

            if ($process.ExitCode -ne 0) {
                $errDetail = $stderr.Result.Trim()
                if (-not $errDetail) {
                    $errDetail = $stdout.Result.Trim()
                }
                throw "SSH failed ($Machine, exit=$($process.ExitCode)): $errDetail"
            }

            return $stdout.Result.Trim()
        }
        finally {
            $process.Dispose()
        }
    }

    function Invoke-FreeGuestPort {
        param(
            [string]$Machine,
            [int]$Port,
            [string]$BindAddress = ''
        )

        $addrFilter = if ($BindAddress) {
            $escaped = [regex]::Escape($BindAddress)
            "(0\.0\.0\.0|\*|\[::\]|::$|$escaped):$Port"
        }
        else {
            ":$Port\b"
        }

        $cmd = @"
set -e
for pid in `$(sudo ss -H -tulnp "sport = :$Port" 2>/dev/null | grep -E '$addrFilter' | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u); do
    comm=`$(ps -p "`$pid" -o comm= 2>/dev/null || true)
    if [ "$Port" = "53" ] && [ "`$comm" = "systemd-resolve" ]; then
        sudo mkdir -p /etc/systemd/resolved.conf.d
        printf '[Resolve]\nDNSStubListener=no\n' | sudo tee /etc/systemd/resolved.conf.d/mitm-lab-nostub.conf >/dev/null
        sudo systemctl restart systemd-resolved 2>/dev/null || true
    elif [ -n "`$pid" ]; then
        sudo kill -9 "`$pid" 2>/dev/null || true
    fi
done
if command -v fuser >/dev/null 2>&1 && [ "$Port" != "53" ]; then
    sudo fuser -k ${Port}/tcp ${Port}/udp 2>/dev/null || true
fi
"@
        $null = Invoke-LabSsh -Machine $Machine -Command $cmd
    }

    function Test-LabIsolation {
        param(
            [string]$Machine,
            [string]$Interface
        )

        $command = 'if systemctl is-active --quiet mitm-isolation.service && systemctl is-enabled --quiet mitm-isolation.service; then sudo -n nft -s list table inet mitm_isolation || echo PENDING; else echo PENDING; fi'

        $actual = Invoke-LabSsh -Machine $Machine -Command $command

        $expected = @"
table inet mitm_isolation {
    chain output {
        type filter hook output priority filter; policy accept;
        oifname "$Interface" meta nfproto ipv4 tcp sport 22 ct state established accept
        oifname "$Interface" meta nfproto ipv4 tcp sport 5000 ct state established accept
        oifname "$Interface" meta nfproto ipv4 udp sport 68 udp dport 67 accept
        oifname "$Interface" counter drop
    }
    chain forward {
        type filter hook forward priority filter; policy drop;
    }
}
"@

        $actual = $actual -replace 'counter packets \d+ bytes \d+', 'counter'

        return (($actual -replace '\s+', '') -eq
                ($expected -replace '\s+', ''))
    }

    $script:TtlTaskName = 'MITM-Lab-AutoShutdown'

    function Get-LabTtlStatePath {
        return (Join-Path (Get-Location).Path '.lab-ttl.json')
    }

    function Get-LabDefaultTtl {
        $yamlPath = Join-Path (Get-Location).Path 'config\network.yaml'
        if (Test-Path $yamlPath) {
            $match = Select-String -Path $yamlPath -Pattern '^\s*ttl_minutes\s*:\s*(\d+)' | Select-Object -First 1
            if ($match) {
                return [int]$match.Matches[0].Groups[1].Value
            }
        }
        return 120
    }

    function Clear-LabTtl {
        param([switch]$Silent)

        try {
            $existing = Get-ScheduledTask -TaskName $script:TtlTaskName -ErrorAction SilentlyContinue
            if ($existing) {
                Unregister-ScheduledTask -TaskName $script:TtlTaskName -Confirm:$false -ErrorAction SilentlyContinue
            }
        }
        catch {
            if (-not $Silent) {
                Write-Log "Could not unregister scheduled task: $_" 'WARN'
            }
        }

        $statePath = Get-LabTtlStatePath
        if (Test-Path $statePath) {
            try {
                $state = Get-Content $statePath -Raw | ConvertFrom-Json
                if ($state.mode -eq 'guest-shutdown') {
                    foreach ($machine in $script:Machines) {
                        try {
                            $null = Invoke-LabSsh -Machine $machine -Command 'sudo shutdown -c 2>/dev/null || true' -TimeoutSeconds 15
                        }
                        catch {}
                    }
                }
            }
            catch {}
            Remove-Item $statePath -Force -ErrorAction SilentlyContinue
        }

        if (-not $Silent) {
            Write-Log 'Auto-shutdown TTL cleared' 'PASS'
        }
    }

    function Set-LabTtl {
        param(
            [int]$Minutes = -1,
            [switch]$IsExtension
        )

        if ($Minutes -lt 0) {
            $Minutes = Get-LabDefaultTtl
        }

        if ($Minutes -eq 0) {
            Clear-LabTtl -Silent
            Write-Log 'Auto-shutdown TTL disabled (0 minutes)' 'WARN'
            return
        }

        $now = Get-Date
        $expiresAt = $now.AddMinutes($Minutes)
        $labDir = (Get-Location).Path
        $manageScript = Join-Path $labDir 'manage.ps1'
        $pwshExe = (Get-Command pwsh -ErrorAction SilentlyContinue).Source
        if (-not $pwshExe) {
            $pwshExe = 'pwsh.exe'
        }

        $statePath = Get-LabTtlStatePath
        $extensions = 0
        if ($IsExtension -and (Test-Path $statePath)) {
            try {
                $prev = Get-Content $statePath -Raw | ConvertFrom-Json
                $extensions = [int]$prev.extensions + 1
            }
            catch {
                $extensions = 1
            }
        }

        $mode = 'scheduled-task'
        try {
            $action = New-ScheduledTaskAction `
                -Execute $pwshExe `
                -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$manageScript`" -Action stop" `
                -WorkingDirectory $labDir

            $trigger = New-ScheduledTaskTrigger -Once -At $expiresAt

            $settings = New-ScheduledTaskSettingsSet `
                -AllowStartIfOnBatteries `
                -DontStopIfGoingOnBatteries `
                -StartWhenAvailable `
                -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

            $null = Register-ScheduledTask `
                -TaskName $script:TtlTaskName `
                -Action $action `
                -Trigger $trigger `
                -Settings $settings `
                -Description "Auto-shutdown MITM Lab VMs after TTL ($Minutes min)" `
                -Force `
                -ErrorAction Stop
        }
        catch {
            Write-Log "Task Scheduler unavailable on this host ($_); falling back to guest VM shutdown" 'WARN'
            $mode = 'guest-shutdown'
            foreach ($machine in $script:Machines) {
                try {
                    $null = Invoke-LabSsh -Machine $machine -Command "sudo shutdown -c 2>/dev/null || true; sudo shutdown -h +$Minutes 'MITM Lab TTL expired'" -TimeoutSeconds 20
                }
                catch {
                    Write-Log "Could not schedule guest shutdown on ${machine}: $_" 'WARN'
                }
            }
        }

        $stateObj = [ordered]@{
            host        = $env:COMPUTERNAME
            ttl_minutes = $Minutes
            mode        = $mode
            updated_at  = $now.ToString('o')
            expires_at  = $expiresAt.ToString('o')
            extensions  = $extensions
        }
        $stateObj | ConvertTo-Json | Set-Content -Path $statePath -Encoding UTF8

        Write-Log "Auto-shutdown TTL set to ${Minutes}m (expires at $($expiresAt.ToString('HH:mm:ss')), mode: $mode)" 'PASS'
    }

    function Read-LabTtlPrompt {
        param(
            [int]$DefaultMinutes = -1,
            [string]$Label = 'Auto-apagado de VMs en minutos'
        )

        if ($DefaultMinutes -lt 0) {
            $DefaultMinutes = Get-LabDefaultTtl
        }

        if ([Console]::IsInputRedirected) {
            return $DefaultMinutes
        }

        while ($true) {
            $raw = Read-Host "  $Label [Enter = $DefaultMinutes, 0 = desactivar]"
            if ([string]::IsNullOrWhiteSpace($raw)) {
                return $DefaultMinutes
            }

            $parsed = 0
            if ([int]::TryParse($raw.Trim(), [ref]$parsed) -and $parsed -ge 0 -and $parsed -le 1440) {
                return $parsed
            }

            Write-Log 'Ingresa un numero entre 0 y 1440 (o presiona Enter para usar el valor por defecto).' 'WARN'
        }
    }

    function Show-LabTtlStatus {
        $statePath = Get-LabTtlStatePath
        if (-not (Test-Path $statePath)) {
            Write-Log 'Auto-shutdown TTL: not scheduled' 'WARN'
            return
        }

        try {
            $state = Get-Content $statePath -Raw | ConvertFrom-Json
            $expiresAt = if ($state.expires_at -is [DateTime]) {
                $state.expires_at
            }
            else {
                [DateTime]::Parse($state.expires_at, [System.Globalization.CultureInfo]::InvariantCulture)
            }
            $remaining = $expiresAt - (Get-Date)

            if ($remaining.TotalSeconds -le 0) {
                Write-Log "Auto-shutdown TTL expired at $($expiresAt.ToString('yyyy-MM-dd HH:mm:ss')) (mode: $($state.mode))" 'WARN'
            }
            else {
                $mins = [math]::Ceiling($remaining.TotalMinutes)
                Write-Log "Auto-shutdown TTL: ${mins}m remaining (at $($expiresAt.ToString('HH:mm:ss')), mode: $($state.mode), extensions: $($state.extensions))" 'PASS'
            }
        }
        catch {
            Write-Log "Unable to read TTL state: $_" 'WARN'
        }
    }

    function Format-LabDuration {
        param([double]$Seconds)
        $ts = [TimeSpan]::FromSeconds([math]::Max(0, [math]::Round($Seconds)))
        return $ts.ToString('hh\:mm\:ss')
    }

    function Get-LabHistoryPath {
        return (Join-Path (Get-Location).Path '.lab-history.json')
    }

    function Get-LabRunHistory {
        $path = Get-LabHistoryPath
        if (-not (Test-Path $path)) {
            return $null
        }
        try {
            return (Get-Content $path -Raw | ConvertFrom-Json)
        }
        catch {
            return $null
        }
    }

    function Show-LabRunEstimate {
        $history = Get-LabRunHistory
        if (-not $history -or -not $history.runs -or $history.runs.Count -eq 0) {
            Write-Log 'Tiempo estimado: primera ejecucion en este equipo (sin historico previo)' 'INFO'
            return $null
        }

        $lastSec = [double]$history.last_seconds
        $avgSec  = [double]$history.avg_seconds
        $maxSec  = [double]$history.max_seconds
        $count   = [int]$history.runs.Count

        Write-Log ("Ultimo encendido: {0} | Promedio ({1} runs): {2} | Max: {3}" -f `
            (Format-LabDuration $lastSec), $count, (Format-LabDuration $avgSec), (Format-LabDuration $maxSec)) 'INFO'

        return $history
    }

    function Save-LabRunHistory {
        param(
            [double]$CurrentSeconds,
            [object]$PreviousHistory
        )

        $maxEntries = 20
        $runs = @()

        if ($PreviousHistory -and $PreviousHistory.runs) {
            $runs = @($PreviousHistory.runs | ForEach-Object { [double]$_ })
        }

        $runs += [math]::Round($CurrentSeconds, 2)
        if ($runs.Count -gt $maxEntries) {
            $runs = @($runs | Select-Object -Last $maxEntries)
        }

        $avgSec = [math]::Round((($runs | Measure-Object -Average).Average), 2)
        $maxSec = [math]::Round((($runs | Measure-Object -Maximum).Maximum), 2)
        $minSec = [math]::Round((($runs | Measure-Object -Minimum).Minimum), 2)

        $record = [ordered]@{
            host         = $env:COMPUTERNAME
            updated_at   = (Get-Date).ToString('o')
            last_seconds = [math]::Round($CurrentSeconds, 2)
            avg_seconds  = $avgSec
            max_seconds  = $maxSec
            min_seconds  = $minSec
            runs         = $runs
        }

        $record | ConvertTo-Json | Set-Content -Path (Get-LabHistoryPath) -Encoding UTF8

        $curFmt = Format-LabDuration $CurrentSeconds
        $avgFmt = Format-LabDuration $avgSec

        Write-Host ""
        Write-Host "  Duracion actual:   $curFmt" -ForegroundColor Cyan

        if ($PreviousHistory -and $null -ne $PreviousHistory.last_seconds) {
            $prevSec = [double]$PreviousHistory.last_seconds
            $prevAvg = [double]$PreviousHistory.avg_seconds
            $prevFmt = Format-LabDuration $prevSec
            $prevAvgFmt = Format-LabDuration $prevAvg
            $delta = $CurrentSeconds - $prevSec
            $sign = if ($delta -ge 0) { '+' } else { '-' }
            $deltaFmt = "$sign$(Format-LabDuration ([math]::Abs($delta)))"
            $deltaColor = if ($delta -le 0) { 'Green' } else { 'Yellow' }

            Write-Host "  Duracion anterior: $prevFmt (diferencia: $deltaFmt)" -ForegroundColor $deltaColor
            Write-Host "  Promedio anterior: $prevAvgFmt -> Promedio actual: $avgFmt ($($runs.Count) runs)" -ForegroundColor DarkGray
        }
        else {
            Write-Host "  Duracion anterior: N/A (primera ejecucion registrada)" -ForegroundColor DarkGray
            Write-Host "  Promedio actual:   $avgFmt (1 run)" -ForegroundColor DarkGray
        }
    }

