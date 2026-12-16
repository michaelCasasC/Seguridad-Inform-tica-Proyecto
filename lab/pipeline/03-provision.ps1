function Test-MachinePackages {
    param([string]$Machine)

    $packages = $script:Packages[$Machine] -join ' '
    $command = "dpkg -s $packages"

    try {
        $output = (Invoke-LabSsh -Machine $Machine -Command $command -TimeoutSeconds 30) -split "`n"
    }
    catch {
        return $false
    }

    $installed = @(
        $output | Where-Object {
            $_.Trim() -eq 'Status: install ok installed'
        }
    ).Count

    return ($installed -eq $script:Packages[$Machine].Count)
}

function Disable-TemporaryIsolation {
    param([string]$Machine)

    $cmd = @'
if systemctl is-active --quiet mitm-isolation.service 2>/dev/null || sudo -n nft list table inet mitm_isolation >/dev/null 2>&1; then
    sudo -n systemctl stop mitm-isolation.service 2>/dev/null || true
    sudo -n nft delete table inet mitm_isolation 2>/dev/null || true
    echo ISOLATION_PAUSED
fi
'@
    try {
        $res = Invoke-LabSsh -Machine $Machine -Command $cmd -TimeoutSeconds 30
        if ($res -match 'ISOLATION_PAUSED') {
            Write-Log "Temporarily paused isolation on $Machine for provisioning" 'WARN'
        }
    }
    catch {
        Write-Log "Could not check isolation on $Machine before provisioning: $_" 'WARN'
    }
}

function Invoke-Provisioning {
    foreach ($machine in $script:Machines) {

        if (Test-MachinePackages $machine) {
            Write-Log "$machine dependencies installed" 'SKIP'
            continue
        }

        Disable-TemporaryIsolation -Machine $machine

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
