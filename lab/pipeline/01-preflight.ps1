$env:VAGRANT_PREFER_SYSTEM_BIN = '0'

function Sync-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $knownDirs = @(
        'C:\Program Files\Oracle\VirtualBox',
        'C:\HashiCorp\Vagrant\bin',
        'C:\Program Files\Vagrant\bin'
    )

    $parts = @()
    foreach ($segment in @($machinePath, $userPath, $env:Path)) {
        if ($segment) {
            $parts += ($segment -split ';' | Where-Object { $_ -and $_.Trim() })
        }
    }

    foreach ($dir in $knownDirs) {
        if (Test-Path $dir) {
            $parts += $dir
        }
    }

    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $unique = foreach ($p in $parts) {
        $trimmed = $p.Trim()
        if ($seen.Add($trimmed)) { $trimmed }
    }

    $env:Path = $unique -join ';'
}

function Install-Vagrant {
    Write-Log 'Vagrant not found. Attempting automatic installation via PowerShell...' 'WARN'

    $installed = $false

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Log 'Installing HashiCorp Vagrant using winget...'
        try {
            & winget install --id Hashicorp.Vagrant -e --accept-package-agreements --accept-source-agreements --silent
            if ($LASTEXITCODE -eq 0) {
                $installed = $true
            }
            else {
                Write-Log "winget exited with code $LASTEXITCODE" 'WARN'
            }
        }
        catch {
            Write-Log "winget installation failed: $_" 'WARN'
        }
    }

    if (-not $installed -and (Get-Command choco -ErrorAction SilentlyContinue)) {
        Write-Log 'Trying Chocolatey to install Vagrant...' 'WARN'
        try {
            & choco install vagrant -y --no-progress
            if ($LASTEXITCODE -eq 0) {
                $installed = $true
            }
            else {
                Write-Log "choco exited with code $LASTEXITCODE" 'WARN'
            }
        }
        catch {
            Write-Log "Chocolatey installation failed: $_" 'WARN'
        }
    }

    Sync-SessionPath

    if (Get-Command vagrant -ErrorAction SilentlyContinue) {
        Write-Log 'Vagrant installed and available in PATH' 'PASS'
        return
    }

    Write-Log 'No se pudo instalar Vagrant automaticamente desde PowerShell.' 'ERROR'
    Write-Log 'Por favor instala Vagrant manualmente:' 'WARN'
    Write-Log '  1) Descarga desde: https://developer.hashicorp.com/vagrant/install' 'WARN'
    Write-Log '     o ejecuta en PowerShell como Administrador: winget install --id Hashicorp.Vagrant -e' 'WARN'
    Write-Log '  2) Reinicia la terminal (o el equipo si el instalador lo solicita) y vuelve a ejecutar .\bootstrap.ps1' 'WARN'

    throw 'Missing dependency: vagrant (manual installation required)'
}

function Test-Dependencies {
    Sync-SessionPath

    if (-not (Get-Command VBoxManage -ErrorAction SilentlyContinue)) {
        Write-Log 'VirtualBox (VBoxManage) no esta instalado.' 'ERROR'
        Write-Log 'Instalalo manualmente con: winget install --id Oracle.VirtualBox -e' 'WARN'
        throw 'Missing dependency: VBoxManage'
    }
    Write-Log 'VBoxManage available' 'PASS'

    if (-not (Get-Command vagrant -ErrorAction SilentlyContinue)) {
        Install-Vagrant
    }
    else {
        Write-Log 'vagrant available' 'PASS'
    }
}

function Test-Resources {
    try {
        $system = Get-CimInstance Win32_OperatingSystem
        $free = [math]::Round($system.FreePhysicalMemory / 1MB, 2)

        Write-Log "Available memory: $free GB"

        if ($free -lt 2) {
            Write-Log 'Low available memory' 'WARN'
        }
    }
    catch {
        Write-Log "Unable to query host memory (continuing): $_" 'WARN'
    }
}

