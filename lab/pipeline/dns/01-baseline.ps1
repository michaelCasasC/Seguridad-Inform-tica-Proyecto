function Invoke-DnsBaseline {
    foreach ($machine in $script:Machines) {
        $state = Get-MachineState $machine
        if ($state -ne 'running') {
            throw "$machine is not running ($state). Run .\bootstrap.ps1 first."
        }
    }

    # Ensure clean state before baseline (idempotent if a previous run was interrupted)
    $null = Invoke-LabSsh -Machine 'attacker' -Command 'sudo systemctl stop mitm-dns-attack.service 2>/dev/null || true; sudo systemctl reset-failed mitm-dns-attack.service 2>/dev/null || true' -TimeoutSeconds 20
    $null = Invoke-LabSsh -Machine 'victim' -Command 'sudo systemctl stop mitm-dns-sensor.service 2>/dev/null || true; sudo systemctl reset-failed mitm-dns-sensor.service 2>/dev/null || true; sudo ip neigh flush dev enp0s8 2>/dev/null || true; ping -c 1 -W 2 192.168.56.1 >/dev/null 2>&1 || true' -TimeoutSeconds 20

    $digOut = (Invoke-LabSsh -Machine 'victim' -Command 'dig @192.168.56.1 example.test +short +time=2 +tries=1' -TimeoutSeconds 20).Trim()
    $nslookupOut = Invoke-LabSsh -Machine 'victim' -Command 'nslookup example.test || true' -TimeoutSeconds 20

    if ($digOut -notmatch '192\.168\.56\.1') {
        throw "Baseline DNS check failed on victim (expected 192.168.56.1, got: $digOut)"
    }

    $evidenceDir = Join-Path $script:LabRoot 'evidence\dns'
    New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null

    $content = @"
=== EVIDENCIA 01: DNS LEGITIMO (ANTES DEL ATAQUE) ===
Fecha: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Maquina: victim (192.168.56.10)
Servidor DNS: gateway (192.168.56.1)

--- dig @192.168.56.1 example.test +short ---
$digOut

--- nslookup example.test ---
$nslookupOut
"@

    $filePath = Join-Path $evidenceDir '01-dns-legitimo.txt'
    $content | Set-Content -Path $filePath -Encoding UTF8

    Write-Log "Baseline DNS verified: example.test -> $digOut" 'PASS'
    Write-Log "Evidence saved: evidence/dns/01-dns-legitimo.txt" 'PASS'
}
