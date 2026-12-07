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
        'dnsutils',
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

function Test-Dependencies {
    $virtualBoxPath = 'C:\Program Files\Oracle\VirtualBox'
    $virtualBoxExe = Join-Path $virtualBoxPath 'VBoxManage.exe'

    if (-not (Get-Command VBoxManage -ErrorAction SilentlyContinue)) {
        if (Test-Path $virtualBoxExe) {
            $env:Path += ";$virtualBoxPath"
            Write-Log 'VirtualBox PATH recovered' 'PASS'
        }
    }

    foreach ($command in @('vagrant', 'VBoxManage')) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
            throw "Missing dependency: $command"
        }

        Write-Log "$command available" 'PASS'
    }
}


function Test-Resources {
    $system = Get-CimInstance Win32_OperatingSystem
    $free = [math]::Round($system.FreePhysicalMemory / 1MB, 2)

    Write-Log "Available memory: $free GB"

    if ($free -lt 2) {
        Write-Log 'Low available memory' 'WARN'
    }
}

function Get-MachineState {
    param([string]$Machine)

    $output = @(Invoke-Native vagrant @(
        'status',
        $Machine,
        '--machine-readable'
    ))

    $line = $output |
        Where-Object { $_ -match ",$Machine,state," } |
        Select-Object -Last 1

    if (-not $line) {
        throw "Unable to determine state: $Machine"
    }

    return ($line -split ',')[3]
}

function Start-Lab {
    foreach ($machine in $script:Machines) {
        $state = Get-MachineState $machine

        if ($state -eq 'running') {
            Write-Log "$machine already running" 'SKIP'
            continue
        }

        Invoke-Retry "Start $machine" {
            Invoke-Native vagrant @(
                'up',
                $machine,
                '--provider=virtualbox',
                '--no-provision'
            )
        }

        Write-Log "$machine running" 'PASS'
    }
}

function Test-MachinePackages {
    param([string]$Machine)

    $packages = $script:Packages[$Machine] -join ' '
    $command = "dpkg -s $packages"

    $output = @(& vagrant ssh $Machine -c $command 2>$null)
    $code = $LASTEXITCODE

    if ($code -ne 0) {
        return $false
    }

    $installed = @(
        $output | Where-Object {
            $_.Trim() -eq 'Status: install ok installed'
        }
    ).Count

    return ($installed -eq $script:Packages[$Machine].Count)
}

function Invoke-Provisioning {
    foreach ($machine in $script:Machines) {

        if (Test-MachinePackages $machine) {
            Write-Log "$machine dependencies installed" 'SKIP'
            continue
        }

        Invoke-Retry "Provision $machine" {
            Invoke-Native vagrant @(
                'provision',
                $machine
            )
        }

        if (-not (Test-MachinePackages $machine)) {
            throw "Dependency verification failed: $machine"
        }

        Write-Log "$machine provisioned" 'PASS'
    }
}

function Test-Machines {
    foreach ($machine in $script:Machines) {
        if ((Get-MachineState $machine) -ne 'running') {
            throw "Machine not running: $machine"
        }

        Invoke-Retry "SSH $machine" {
            Invoke-Native vagrant @(
                'ssh',
                $machine,
                '-c',
                'true'
            )
        }

        Write-Log "$machine verified" 'PASS'
    }
}

function Show-Network {
    foreach ($machine in $script:Machines) {
        Write-Log "Interfaces: $machine"

        Invoke-Native vagrant @(
            'ssh',
            $machine,
            '-c',
            'ip -br addr'
        )
    }
}


