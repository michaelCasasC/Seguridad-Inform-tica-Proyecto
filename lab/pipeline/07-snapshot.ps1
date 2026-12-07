function Test-LabSnapshot {
        param(
            [string]$Machine,
            [string]$Name
        )

        $output = & VBoxManage snapshot "mitm-lab-$Machine" list --machinereadable 2>&1
        $code = $LASTEXITCODE
        $text = $output -join "`n"

        if ($text -match '(?i)does not have any snapshots|no snapshots') {
            return $false
        }

        if ($code -ne 0) {
            throw "Snapshot query failed: $Machine - $text"
        }

        $escaped = [regex]::Escape($Name)

        return ($text -match "(?m)^SnapshotName(?:-[\d-]+)?=`"$escaped`"$")
    }

function Save-LabSnapshots {
        $name = 'clean-baseline'

        foreach ($machine in $script:Machines) {
            Write-Log "Checking snapshot: $machine"

            if ((Get-MachineState $machine) -ne 'running') {
                throw "Machine not running: $machine"
            }

            if (Test-LabSnapshot -Machine $machine -Name $name) {
                Write-Log "$machine snapshot already exists" 'SKIP'
                continue
            }

            Write-Log "Creating snapshot: $machine"

            Invoke-Native VBoxManage @(
                'snapshot',
                "mitm-lab-$machine",
                'take',
                $name,
                '--description=Validated MITM laboratory baseline',
                '--live'
            )

            if (!(Test-LabSnapshot -Machine $machine -Name $name)) {
                throw "Snapshot verification failed: $machine"
            }

            Write-Log "$machine snapshot verified" 'PASS'
        }
    }

