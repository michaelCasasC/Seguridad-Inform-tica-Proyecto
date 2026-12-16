param(
    [ValidateRange(0, 1440)]
    [int]$TtlMinutes = 120,

    [switch]$StopAfter,
    [switch]$SkipOpenBrowser
)

$ErrorActionPreference = 'Stop'

# Auto-relaunch in PowerShell 7 (pwsh) if invoked from Windows PowerShell 5.1
if ($PSVersionTable.PSVersion.Major -lt 7) {
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not $pwsh) {
        throw 'Se requiere PowerShell 7 (pwsh). Instálalo con: winget install Microsoft.PowerShell'
    }
    $forwardArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-TtlMinutes', $TtlMinutes)
    if ($StopAfter) { $forwardArgs += '-StopAfter' }
    if ($SkipOpenBrowser) { $forwardArgs += '-SkipOpenBrowser' }
    & $pwsh.Source @forwardArgs
    exit $LASTEXITCODE
}

$RepoRoot = $PSScriptRoot
$LabDir = Join-Path $RepoRoot 'lab'
$VenvDir = Join-Path $RepoRoot '.venv'
$VenvPython = Join-Path $VenvDir 'Scripts\python.exe'
$DashboardUrl = 'http://127.0.0.1:5000'
$GlobalTimer = [System.Diagnostics.Stopwatch]::StartNew()

function Write-StepLog {
    param(
        [string]$Message,
        [string]$Level = 'INFO'
    )
    $color = switch ($Level) {
        'PASS'  { 'Green' }
        'SKIP'  { 'DarkGray' }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red' }
        default { 'Cyan' }
    }
    Write-Host "  [$Level] " -ForegroundColor $color -NoNewline
    Write-Host $Message
}

function Invoke-OrchestratorStage {
    param(
        [int]$Number,
        [int]$Total,
        [string]$Title,
        [scriptblock]$Action
    )
    $stageTimer = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Host ""
    Write-Host ("  ================ [{0:D2}/{1:D2}] {2} ================" -f $Number, $Total, $Title) -ForegroundColor Cyan
    try {
        & $Action
        $sec = [math]::Round($stageTimer.Elapsed.TotalSeconds, 2)
        Write-StepLog "$Title completado en ${sec}s" 'PASS'
    }
    catch {
        Write-StepLog "$Title falló: $_" 'ERROR'
        throw
    }
    finally {
        $stageTimer.Stop()
    }
}

function Test-DashboardAlive {
    try {
        $resp = Invoke-WebRequest -Uri "$DashboardUrl/api/alertas" -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop
        return ($resp.StatusCode -eq 200)
    }
    catch {
        return $false
    }
}

function Get-LabVmStates {
    Push-Location $LabDir
    try {
        $raw = & vagrant status --machine-readable 2>$null
        $states = @{}
        foreach ($vm in @('gateway', 'victim', 'attacker')) {
            $line = $raw | Where-Object { $_ -match ",$vm,state," } | Select-Object -Last 1
            if ($line) {
                $states[$vm] = ($line -split ',')[3]
            }
            else {
                $states[$vm] = 'not_created'
            }
        }
        return $states
    }
    finally {
        Pop-Location
    }
}

try {
    Write-Host ""
    Write-Host "  PROYECTO MITM - ORQUESTADOR COMPLETO" -ForegroundColor Cyan
    Write-Host "  Dashboard + Laboratorio VMs + Deteccion + Mitigacion Activa" -ForegroundColor DarkGray
    Write-Host "  ============================================================" -ForegroundColor DarkGray

    # ETAPA 1: Entorno Python y Dashboard local
    Invoke-OrchestratorStage 1 4 'Entorno Python y Dashboard' {
        if (-not (Test-Path $VenvPython)) {
            Write-StepLog 'Creando entorno virtual .venv e instalando dependencias...'
            $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
            if ($pyLauncher) {
                & $pyLauncher.Source -m venv $VenvDir
            }
            else {
                & python -m venv $VenvDir
            }
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path $VenvPython)) {
                throw 'No se pudo crear .venv'
            }
            & $VenvPython -m pip install -q -r (Join-Path $RepoRoot 'requirements.txt')
            if ($LASTEXITCODE -ne 0) {
                throw 'Falló la instalación de requirements.txt'
            }
            Write-StepLog 'Entorno virtual preparado' 'PASS'
        }
        else {
            Write-StepLog 'Entorno virtual .venv disponible' 'SKIP'
        }

        if (Test-DashboardAlive) {
            Write-StepLog "Dashboard ya activo en $DashboardUrl" 'SKIP'
        }
        else {
            Write-StepLog "Iniciando dashboard Flask en $DashboardUrl..."
            Start-Process `
                -FilePath $VenvPython `
                -ArgumentList @('-m', 'dashboard.app') `
                -WorkingDirectory $RepoRoot `
                -WindowStyle Hidden | Out-Null

            $ready = $false
            for ($i = 1; $i -le 15; $i++) {
                Start-Sleep -Milliseconds 500
                if (Test-DashboardAlive) {
                    $ready = $true
                    break
                }
            }
            if (-not $ready) {
                throw "El dashboard no respondió en $DashboardUrl"
            }
            Write-StepLog "Dashboard iniciado en $DashboardUrl" 'PASS'
        }
    }

    # ETAPA 2: Infraestructura del Laboratorio (VMs)
    Invoke-OrchestratorStage 2 4 'Infraestructura del Laboratorio (VMs)' {
        $states = Get-LabVmStates
        $notCreated = @($states.GetEnumerator() | Where-Object { $_.Value -eq 'not_created' })
        $notRunning = @($states.GetEnumerator() | Where-Object { $_.Value -ne 'running' })

        if ($notCreated.Count -gt 0) {
            Write-StepLog 'VMs no creadas detectadas; ejecutando lab/bootstrap.ps1...'
            & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $LabDir 'bootstrap.ps1') -TtlMinutes $TtlMinutes
            if ($LASTEXITCODE -ne 0) { throw "bootstrap.ps1 devolvió código $LASTEXITCODE" }
        }
        elseif ($notRunning.Count -gt 0) {
            Write-StepLog 'Iniciando VMs detenidas con lab/manage.ps1...'
            & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $LabDir 'manage.ps1') -Action start -TtlMinutes $TtlMinutes
            if ($LASTEXITCODE -ne 0) { throw "manage.ps1 start devolvió código $LASTEXITCODE" }
        }
        else {
            Write-StepLog 'Las 3 VMs (gateway, victim, attacker) ya están en ejecución' 'SKIP'
        }
    }

    # ETAPA 3: Pipeline de Detección DNS y Mitigación Activa
    Invoke-OrchestratorStage 3 4 'Experimento MITM (Deteccion + Mitigacion Activa)' {
        & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $LabDir 'dns.ps1')
        if ($LASTEXITCODE -ne 0) {
            throw "lab/dns.ps1 devolvió código $LASTEXITCODE"
        }
    }

    # ETAPA 4: Verificación Final y Resumen
    Invoke-OrchestratorStage 4 4 'Verificacion Final y Resumen' {
        $rawJson = (Invoke-WebRequest -Uri "$DashboardUrl/api/alertas" -UseBasicParsing -TimeoutSec 5).Content
        $alertas = @($rawJson | ConvertFrom-Json)
        $total = $alertas.Count
        $dnsCount = @($alertas | Where-Object { $_.tipo -eq 'DNS_SPOOFING' }).Count
        $arpCount = @($alertas | Where-Object { $_.tipo -eq 'ARP_SPOOFING' }).Count
        $mitigadas = @($alertas | Where-Object { $_.mitigada -eq 1 }).Count

        if ($total -eq 0 -or $mitigadas -eq 0) {
            throw "Verificación incompleta en API: total=$total, mitigadas=$mitigadas"
        }

        Write-StepLog "API $DashboardUrl/api/alertas -> Total: $total | DNS: $dnsCount | ARP: $arpCount | Mitigadas: $mitigadas" 'PASS'
        Write-StepLog "Evidencias guardadas en lab/evidence/dns/" 'PASS'

        if (-not $SkipOpenBrowser) {
            try {
                Start-Process $DashboardUrl | Out-Null
                Write-StepLog "Dashboard abierto en el navegador ($DashboardUrl)" 'PASS'
            }
            catch {
                Write-StepLog "Abre manualmente $DashboardUrl en tu navegador" 'WARN'
            }
        }

        if ($StopAfter) {
            Write-StepLog 'Apagando VMs (-StopAfter)...'
            & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $LabDir 'manage.ps1') -Action stop
        }
    }

    Write-Host ""
    Write-Host "  ORQUESTACION COMPLETADA CON EXITO" -ForegroundColor Green
    Write-Host "  Dashboard: $DashboardUrl/" -ForegroundColor Cyan
}
catch {
    Write-Host ""
    Write-Host "  [ERROR] $_" -ForegroundColor Red
    Write-Host "  ORQUESTACION FALLIDA" -ForegroundColor Red
    exit 1
}
finally {
    $GlobalTimer.Stop()
    Write-Host "  Duracion total: $($GlobalTimer.Elapsed.ToString('hh\:mm\:ss'))" -ForegroundColor DarkGray
    Write-Host ""
}
