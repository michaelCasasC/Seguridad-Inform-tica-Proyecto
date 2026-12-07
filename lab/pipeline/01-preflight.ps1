$env:VAGRANT_PREFER_SYSTEM_BIN = '0'

function Test-Dependencies {
    $virtualBoxPath = 'C:\Program Files\Oracle\VirtualBox'
    $virtualBoxExe = Join-Path $virtualBoxPath 'VBoxManage.exe'

    if (-not (Get-Command VBoxManage -ErrorAction SilentlyContinue)) {
        if (Test-Path $virtualBoxExe) {
            $env:Path += ";$virtualBoxPath"
            Write-Log 'VirtualBox PATH recovered' 'PASS'
        }
    }

    foreach ($command in @('vagrant', 'VBoxManage')) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
            throw "Missing dependency: $command"
        }

        Write-Log "$command available" 'PASS'
    }
}

function Test-Resources {
    $system = Get-CimInstance Win32_OperatingSystem
    $free = [math]::Round($system.FreePhysicalMemory / 1MB, 2)

    Write-Log "Available memory: $free GB"

    if ($free -lt 2) {
        Write-Log 'Low available memory' 'WARN'
    }
}

