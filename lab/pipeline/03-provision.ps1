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
