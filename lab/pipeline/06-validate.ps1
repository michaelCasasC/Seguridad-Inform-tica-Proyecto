function Test-Machines {
    foreach ($machine in $script:Machines) {
        if ((Get-MachineState $machine) -ne 'running') {
            throw "Machine not running: $machine"
        }

        Invoke-Retry "SSH $machine" {
            Invoke-Native vagrant @(
                'ssh', $machine, '-c', 'true'
            )
        }

        Write-Log "$machine verified" 'PASS'
    }
}

function Show-Network {
    $expected = @{
        gateway  = '192.168.56.1/24'
        victim   = '192.168.56.10/24'
        attacker = '192.168.56.20/24'
    }

    foreach ($machine in $script:Machines) {
        $output = @(Invoke-Native vagrant @(
            'ssh', $machine, '-c', 'ip -c=never -4 -br addr'
        ))

        $address = [regex]::Escape($expected[$machine])

        if ($output -notmatch $address -and
            -not ($output -match $address)) {
            throw "Invalid internal address: $machine"
        }

        Write-Log "$machine address verified" 'PASS'
    }
}

function Test-LocalDns {
    foreach ($machine in @('victim', 'attacker')) {
        $output = @(Invoke-Native vagrant @(
            'ssh', $machine, '-c',
            'dig @192.168.56.1 example.test +short +time=2 +tries=1'
        ))

        if ($output -notcontains '192.168.56.1') {
            throw "DNS validation failed: $machine"
        }

        Write-Log "$machine DNS verified" 'PASS'
    }
}

