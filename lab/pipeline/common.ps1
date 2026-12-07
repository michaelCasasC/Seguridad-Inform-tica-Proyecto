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
        'python3-scapy'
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

