param(
        [ValidateSet('menu','start','stop','snapshot','status','validate','extend')]
        [string]$Action = 'menu',

        [ValidateRange(0, 1440)]
        [int]$TtlMinutes = -1
    )

    $ErrorActionPreference = 'Stop'
    $env:VAGRANT_PREFER_SYSTEM_BIN = '0'

    Push-Location $PSScriptRoot

    try {
        . ./pipeline/common.ps1
        . ./pipeline/02-deploy.ps1
        . ./pipeline/04-configure.ps1
        . ./pipeline/06-validate.ps1
        . ./pipeline/07-snapshot.ps1

        function Start-LabMachines {
            foreach ($machine in $script:Machines) {
                $state = Get-MachineState $machine

                if ($state -eq 'running') {
                    Write-Log "$machine already running" 'SKIP'
                    continue
                }

                if ($state -eq 'not_created') {
                    throw "$machine not created. Run bootstrap.ps1"
                }

                Write-Log "Starting $machine"

                Invoke-Native vagrant @(
                    'up', $machine, '--no-provision'
                )

                if ((Get-MachineState $machine) -ne 'running') {
                    throw "Startup failed: $machine"
                }

                Write-Log "$machine started" 'PASS'
            }
        }

        function Stop-LabMachines {
            foreach ($machine in @('attacker','victim','gateway')) {
                $state = Get-MachineState $machine

                if ($state -in @('poweroff','not_created')) {
                    Write-Log "$machine already stopped" 'SKIP'
                    continue
                }

                Write-Log "Stopping $machine"

                Invoke-Native vagrant @('halt', $machine)

                if ((Get-MachineState $machine) -ne 'poweroff') {
                    throw "Shutdown failed: $machine"
                }

                Write-Log "$machine stopped" 'PASS'
            }
        }

        function Show-LabStatus {
            foreach ($machine in $script:Machines) {
                $state = Get-MachineState $machine

                $level = if ($state -eq 'running') {
                    'PASS'
                } else {
                    'WARN'
                }

                Write-Log "${machine}: $state" $level
            }
        }

        function Invoke-LabValidation {
            Test-Machines
            Show-Network
            Test-LocalDns
        }

        function Invoke-ManagerAction {
            param([string]$SelectedAction)

            $timer = [System.Diagnostics.Stopwatch]::StartNew()

            try {
                switch ($SelectedAction) {
                    'start' {
                        Start-LabMachines
                        Set-LabTtl -Minutes $TtlMinutes
                    }

                    'stop' {
                        Stop-LabMachines
                        Clear-LabTtl
                    }

                    'snapshot' {
                        Clear-ResidualMitigation
                        Invoke-LabValidation
                        Save-LabSnapshots
                    }

                    'status' {
                        Show-LabStatus
                        Show-LabTtlStatus
                    }

                    'validate' {
                        Invoke-LabValidation
                    }

                    'extend' {
                        $minutesToSet = if ($TtlMinutes -ge 0) {
                            $TtlMinutes
                        }
                        else {
                            Read-LabTtlPrompt -Label 'Extender auto-apagado en minutos'
                        }
                        Set-LabTtl -Minutes $minutesToSet -IsExtension
                    }
                }

                $seconds = [math]::Round(
                    $timer.Elapsed.TotalSeconds, 2
                )

                Write-Log "$SelectedAction completed in ${seconds}s" 'PASS'
            }
            finally {
                $timer.Stop()
            }
        }

        if ($Action -ne 'menu') {
            Invoke-ManagerAction $Action
            return
        }

        do {
            Clear-Host

            Write-Host ""
            Write-Host "  MITM LAB MANAGER" -ForegroundColor Cyan
            Write-Host "  Virtual Infrastructure Management" -ForegroundColor DarkGray
            Write-Host "  =====================================" -ForegroundColor DarkGray

            Write-Host "  [1] Iniciar máquinas" -ForegroundColor Green
            Write-Host "  [2] Detener máquinas" -ForegroundColor Red
            Write-Host "  [3] Crear snapshots" -ForegroundColor Magenta
            Write-Host "  [4] Consultar estado" -ForegroundColor Cyan
            Write-Host "  [5] Validar laboratorio" -ForegroundColor Yellow
            Write-Host "  [6] Extender TTL (auto-apagado)" -ForegroundColor Blue
            Write-Host "  [0] Salir" -ForegroundColor Gray

            Write-Host ""

            $option = Read-Host "  Selecciona una opción"

            $selected = switch ($option) {
                '1' { 'start' }
                '2' { 'stop' }
                '3' { 'snapshot' }
                '4' { 'status' }
                '5' { 'validate' }
                '6' { 'extend' }
                default { $null }
            }

            if ($option -eq '0') {
                break
            }

            if ($selected) {
                try {
                    Invoke-ManagerAction $selected
                }
                catch {
                    Write-Log $_.Exception.Message 'ERROR'
                }
            }
            else {
                Write-Log 'Invalid option' 'WARN'
            }

            Read-Host "  Presiona Enter para continuar"

        } while ($true)
    }
    finally {
        Pop-Location
    }
