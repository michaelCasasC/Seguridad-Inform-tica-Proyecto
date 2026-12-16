#Requires -Version 7.0

$ErrorActionPreference = 'Stop'

function Main {
    Push-Location $PSScriptRoot
    $script:LabRoot = $PSScriptRoot
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $attackStarted = $false

    try {
        . "$PSScriptRoot/pipeline/common.ps1"
        . "$PSScriptRoot/pipeline/01-preflight.ps1"
        . "$PSScriptRoot/pipeline/02-deploy.ps1"

        Sync-SessionPath

        Get-ChildItem "$PSScriptRoot/pipeline/dns" -Filter '0*.ps1' |
            Sort-Object Name |
            ForEach-Object {
                . $_.FullName
            }

        try { Clear-Host } catch {}

        Write-Host "`n  MITM LAB - DNS EXPERIMENT" -ForegroundColor Cyan
        Write-Host "  DNS Spoofing & Detection Pipeline v1.0.0" -ForegroundColor DarkGray
        Write-Host "  ========================================" -ForegroundColor DarkGray

        Invoke-Stage 1 6 'Baseline DNS' {
            Invoke-DnsBaseline
        }

        Invoke-Stage 2 6 'Sync Detector & Mitigator' {
            Sync-DnsDetector
        }

        Invoke-Stage 3 6 'Attack & Sensor' {
            $attackStarted = $true
            Start-DnsAttackAndSensor
        }

        Invoke-Stage 4 6 'Capture Evidence' {
            Invoke-DnsCapture
        }

        Invoke-Stage 5 6 'Active Mitigation' {
            Invoke-DnsMitigation
        }

        Invoke-Stage 6 6 'Cleanup & Verify' {
            Invoke-DnsCleanupAndVerify
            $attackStarted = $false
        }

        Write-Host "`n  DNS EXPERIMENT COMPLETED" -ForegroundColor Green
        Write-Log 'Evidences available in lab/evidence/dns/' 'PASS'
    }
    catch {
        Write-Host "`n  [ERROR] $_" -ForegroundColor Red
        Write-Host "  DNS PIPELINE FAILED" -ForegroundColor Red
        throw
    }
    finally {
        if ($attackStarted) {
            Write-Log 'Ensuring attack and sensor are stopped after failure...' 'WARN'
            try { Stop-DnsExperiment } catch {}
        }
        $timer.Stop()
        Write-Host "`n  Duration: $($timer.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Cyan
        Pop-Location
    }
}

Main
