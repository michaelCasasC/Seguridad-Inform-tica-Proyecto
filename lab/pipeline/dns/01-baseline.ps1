function Invoke-DnsBaseline {
    foreach ($machine in $script:Machines) {
        $state = Get-MachineState $machine
        if ($state -ne 'running') {
            throw "$machine is not running ($state). Run .\bootstrap.ps1 first."
        }
    }

    # Ensure clean state before baseline (idempotent if a previous run or manual attack was left running)
    $attackerCleanCmd = @'
sudo systemctl stop mitm-dns-attack.service 2>/dev/null || true
sudo systemctl reset-failed mitm-dns-attack.service 2>/dev/null || true
sudo pkill -9 -x bettercap 2>/dev/null || true
sudo pkill -9 -x arpspoof 2>/dev/null || true
sudo sysctl -w net.ipv4.ip_forward=0 >/dev/null 2>&1 || true
'@
    $null = Invoke-LabSsh -Machine 'attacker' -Command $attackerCleanCmd -TimeoutSeconds 35

    $gatewayCleanCmd = @'
sudo ip neigh flush dev enp0s8 2>/dev/null || true
if ! sudo systemctl is-active --quiet dnsmasq; then
    sudo systemctl restart dnsmasq
fi
'@
    $null = Invoke-LabSsh -Machine 'gateway' -Command $gatewayCleanCmd -TimeoutSeconds 35

    $victimBaselineCmd = @'
sudo systemctl stop mitm-dns-sensor.service 2>/dev/null || true
sudo systemctl reset-failed mitm-dns-sensor.service 2>/dev/null || true
sudo systemctl stop mitm-mitigator.service 2>/dev/null || true
sudo systemctl reset-failed mitm-mitigator.service 2>/dev/null || true
if command -v iptables >/dev/null 2>&1; then
    for chain in INPUT FORWARD OUTPUT; do
        while true; do
            line=$(sudo iptables -S "$chain" 2>/dev/null | grep -F 'proyecto-mitm' | head -n 1 || true)
            [ -z "$line" ] && break
            del_rule=$(printf '%s\n' "$line" | sed 's/^-A /-D /')
            eval "sudo iptables $del_rule"
        done
    done
fi
sudo ip neigh del 192.168.56.1 dev enp0s8 2>/dev/null || true
sudo ip neigh flush dev enp0s8 2>/dev/null || true
if command -v resolvectl >/dev/null 2>&1; then
    sudo resolvectl dns enp0s8 192.168.56.1 2>/dev/null || true
    sudo resolvectl domain enp0s8 '~example.test' 2>/dev/null || true
fi

dig_out=""
for attempt in 1 2 3; do
    ping -c 1 -W 2 192.168.56.1 >/dev/null 2>&1 || true
    dig_out=$(dig @192.168.56.1 example.test +short +time=2 +tries=1 2>/dev/null | tr -d '\r' || true)
    if printf '%s\n' "$dig_out" | grep -q '192\.168\.56\.1'; then
        break
    fi
    sleep 2
done

printf '===DIG===\n%s\n===NSLOOKUP===\n' "$dig_out"
nslookup example.test 192.168.56.1 2>&1 || true
printf '\n===NEIGH===\n'
ip neigh show dev enp0s8 2>/dev/null || true
'@
    $rawOut = Invoke-LabSsh -Machine 'victim' -Command $victimBaselineCmd -TimeoutSeconds 45

    $digOut = ''
    $nslookupOut = ''
    $neighOut = ''
    if ($rawOut -match '(?s)===DIG===\s*(.*?)\s*===NSLOOKUP===\s*(.*?)\s*===NEIGH===\s*(.*)$') {
        $digOut = $Matches[1].Trim()
        $nslookupOut = $Matches[2].Trim()
        $neighOut = $Matches[3].Trim()
    }

    if ($digOut -notmatch '192\.168\.56\.1') {
        throw "Baseline DNS check failed on victim (expected 192.168.56.1, got: '$digOut'; neigh: $neighOut)"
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
