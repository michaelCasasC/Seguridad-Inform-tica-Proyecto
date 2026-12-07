#Requires -Version 7.0

$ErrorActionPreference = 'Stop'

function Main {
    Push-Location $PSScriptRoot
    $timer = [System.Diagnostics.Stopwatch]::StartNew()

    try {
        . "$PSScriptRoot/pipeline/common.ps1"

        Get-ChildItem "$PSScriptRoot/pipeline" -Filter '0*.ps1' |
            Sort-Object Name |
            ForEach-Object {
                . $_.FullName
            }

        Clear-Host

        Write-Host "`n  MITM LAB" -ForegroundColor Cyan
        Write-Host "  Infrastructure Pipeline v1.4.0" -ForegroundColor DarkGray
        Write-Host "  ========================================" -ForegroundColor DarkGray

        Invoke-Stage 1 7 'Preflight' {
            Test-Dependencies
            Test-Resources
            Invoke-Native vagrant @('validate')
        }

        Invoke-Stage 2 7 'Deploy' {
            Start-Lab
        }

        Invoke-Stage 3 7 'Provision' {
            Test-Machines
            Invoke-Provisioning
        }

        Invoke-Stage 4 7 'Configure' { Invoke-Configuration }
        Invoke-Stage 5 7 'Isolate' { Enable-Isolation }

        Invoke-Stage 6 7 'Validate' {
            Test-Machines
            Show-Network
            Test-LocalDns
        }

        Invoke-Stage 7 7 'Snapshot' { Save-LabSnapshots }

        Write-Host "`n  INFRASTRUCTURE DEPLOYED" -ForegroundColor Green
        Write-Log 'Security testing disabled' 'WARN'
    }
    catch {
        Write-Host "`n  [ERROR] $_" -ForegroundColor Red
        Write-Host "  PIPELINE FAILED" -ForegroundColor Red
        throw
    }
    finally {
        $timer.Stop()
        Write-Host "`n  Duration: $($timer.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Cyan
        Pop-Location
    }
}

Main


