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
