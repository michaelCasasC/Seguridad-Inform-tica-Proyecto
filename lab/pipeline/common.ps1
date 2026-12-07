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
        $info.FileName = (Get-Command vagrant.exe -ErrorAction Stop).Source
        $info.WorkingDirectory = (Get-Location).Path
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.CreateNoWindow = $true

        $arguments = @(
            'ssh', $Machine, '-c',
            ($Command -replace "`r`n", "`n"),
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
                throw "SSH failed: $Machine - $($stderr.Result)"
            }

            return $stdout.Result.Trim()
        }
        finally {
            $process.Dispose()
        }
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

