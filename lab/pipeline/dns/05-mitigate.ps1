function Invoke-DnsMitigation {
    $gatewayMac = (Invoke-LabSsh -Machine 'gateway' -Command 'cat /sys/class/net/enp0s8/address' -TimeoutSeconds 35).Trim().ToLower()
    if ($gatewayMac -notmatch '^[0-9a-f]{2}(:[0-9a-f]{2}){5}$') {
        throw "Could not read valid gateway MAC from enp0s8 (got: '$gatewayMac')"
    }
    Write-Log "Legitimate gateway MAC verified: $gatewayMac" 'PASS'

    $mitigateCmd = @"
set -e
sudo systemctl stop mitm-dns-sensor.service 2>/dev/null || true
sudo systemctl reset-failed mitm-dns-sensor.service 2>/dev/null || true
sudo systemctl stop mitm-mitigator.service 2>/dev/null || true
sudo systemctl reset-failed mitm-mitigator.service 2>/dev/null || true
sudo rm -f /tmp/mitm-dns-lab/mitigator.log /tmp/mitm-dns-lab/mitigacion/alertas.db

sudo systemd-run --unit=mitm-mitigator \
    --working-directory=/tmp/mitm-dns-lab \
    --setenv=PYTHONPATH=/tmp/mitm-dns-lab \
    --setenv=MITM_MITIGACION_AUTOMATICA=1 \
    --setenv=MITM_INTERFAZ=enp0s8 \
    --setenv=MITM_IP_GATEWAY=192.168.56.1 \
    --setenv=MITM_MAC_GATEWAY=$gatewayMac \
    --property=StandardOutput=file:/tmp/mitm-dns-lab/mitigator.log \
    --property=StandardError=file:/tmp/mitm-dns-lab/mitigator.log \
    /usr/bin/python3 -u /tmp/mitm-dns-lab/main.py --interfaz enp0s8 --ip-gateway 192.168.56.1 --mac-gateway $gatewayMac

sleep 2
sudo systemctl is-active --quiet mitm-mitigator.service

mitigated=0
for i in 1 2 3 4 5 6 7 8 9 10; do
    has_ipt=`$(sudo iptables -S INPUT 2>/dev/null | grep -F 'proyecto-mitm' || true)
    has_arp=`$(ip neigh show 192.168.56.1 dev enp0s8 2>/dev/null | grep -i "$gatewayMac" | grep -i 'PERMANENT' || true)
    if [ -n "`$has_ipt" ] && [ -n "`$has_arp" ]; then
        mitigated=1
        break
    fi
    sleep 2
done

printf '===SERVICE===\n'
systemctl is-active mitm-mitigator.service || true
printf '===ARP===\n'
ip neigh show 192.168.56.1 dev enp0s8 2>/dev/null || true
printf '===IPTABLES===\n'
sudo iptables -S INPUT 2>/dev/null | grep -F 'proyecto-mitm' || true
printf '===ALERTS_JSON===\n'
python3 - <<'PY'
import json, os, sqlite3
db = '/tmp/mitm-dns-lab/mitigacion/alertas.db'
if os.path.exists(db):
    c = sqlite3.connect(db)
    c.row_factory = sqlite3.Row
    rows = [dict(r) for r in c.execute('SELECT * FROM alertas ORDER BY id ASC').fetchall()]
    print(json.dumps(rows, ensure_ascii=False))
else:
    print('[]')
PY
printf '===MITIGATED===\n%s\n' "`$mitigated"
"@

    $rawOut = Invoke-LabSsh -Machine 'victim' -Command $mitigateCmd -TimeoutSeconds 60

    $arpOut = ''
    $iptOut = ''
    $alertsJsonRaw = '[]'
    $mitigatedFlag = '0'

    if ($rawOut -match '(?s)===ARP===\s*(.*?)\s*===IPTABLES===\s*(.*?)\s*===ALERTS_JSON===\s*(.*?)\s*===MITIGATED===\s*(\d+)') {
        $arpOut = $Matches[1].Trim()
        $iptOut = $Matches[2].Trim()
        $alertsJsonRaw = $Matches[3].Trim()
        $mitigatedFlag = $Matches[4].Trim()
    }

    if ($mitigatedFlag -ne '1') {
        $mitLog = Invoke-LabSsh -Machine 'victim' -Command 'cat /tmp/mitm-dns-lab/mitigator.log 2>/dev/null || true' -TimeoutSeconds 30
        throw "Active mitigation did not trigger on victim while attack was running. ARP='$arpOut' IPTABLES='$iptOut' LOG='$mitLog'"
    }

    Write-Log "Static ARP fixed on victim: $arpOut" 'PASS'
    Write-Log "Attacker MAC blocked via iptables: $iptOut" 'PASS'

    # Persist mitigated alert(s) to local SQLite DB (and victim mitm-prototype DB if present)
    $repoRoot = Split-Path $script:LabRoot -Parent
    $venvPy = Join-Path $repoRoot '.venv\Scripts\python.exe'
    $pyExe = $null
    if (Test-Path $venvPy) {
        $pyExe = $venvPy
    }
    else {
        $hostPy = Get-Command python -ErrorAction SilentlyContinue
        if ($hostPy -and $hostPy.Source -notmatch 'WindowsApps') {
            $pyExe = $hostPy.Source
        }
    }

    $alertsB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($alertsJsonRaw))

    if ($pyExe -and $alertsJsonRaw -ne '[]') {
        $dbScript = @"
import base64, json, sys
sys.path.insert(0, r'$repoRoot')
from mitigacion.base_datos import crear_tablas, guardar_alerta, marcar_mitigada

crear_tablas()
rows = json.loads(base64.b64decode('$alertsB64').decode('utf-8'))
# Save the first mitigated alert (or first alert) so the dashboard stays concise and accurate
mitigadas = [r for r in rows if r.get('mitigada') == 1]
seleccion = mitigadas[:1] if mitigadas else rows[:1]
ids = []
for row in seleccion:
    payload = {
        'id': row['id_alerta'],
        'timestamp': row['timestamp'],
        'tipo': row['tipo'],
        'ip_victima': row['ip_victima'],
        'mac_atacante': row['mac_atacante'],
        'riesgo': row['riesgo'],
        'detalle': row['detalle'],
    }
    rid = guardar_alerta(payload)
    if row.get('mitigada') == 1:
        marcar_mitigada(rid)
    ids.append(rid)
print('SAVED_MITIGATED_IDS:' + ','.join(str(i) for i in ids))
"@
        $dbOut = (& $pyExe -c $dbScript 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0 -or $dbOut -notmatch 'SAVED_MITIGATED_IDS:(\d+(?:,\d+)*)') {
            throw "Failed to save mitigated alert to local mitigacion/alertas.db: $dbOut"
        }
        Write-Log "Mitigated alert persisted to local mitigacion/alertas.db (IDs: $($Matches[1]))" 'PASS'
    }

    $victimSyncCmd = @"
if [ -f /home/vagrant/mitm-prototype/mitigacion/base_datos.py ]; then
    python3 - <<'PY'
import base64, json, sys
sys.path.insert(0, '/home/vagrant/mitm-prototype')
from mitigacion.base_datos import crear_tablas, guardar_alerta, marcar_mitigada
crear_tablas()
rows = json.loads(base64.b64decode('$alertsB64').decode('utf-8'))
mitigadas = [r for r in rows if r.get('mitigada') == 1]
seleccion = mitigadas[:1] if mitigadas else rows[:1]
ids = []
for row in seleccion:
    payload = {
        'id': row['id_alerta'],
        'timestamp': row['timestamp'],
        'tipo': row['tipo'],
        'ip_victima': row['ip_victima'],
        'mac_atacante': row['mac_atacante'],
        'riesgo': row['riesgo'],
        'detalle': row['detalle'],
    }
    rid = guardar_alerta(payload)
    if row.get('mitigada') == 1:
        marcar_mitigada(rid)
    ids.append(rid)
print('VICTIM_MITIGATED_IDS:' + ','.join(str(i) for i in ids))
PY
fi
"@
    try {
        $vOut = Invoke-LabSsh -Machine 'victim' -Command $victimSyncCmd -TimeoutSeconds 35
        if ($vOut -match 'VICTIM_MITIGATED_IDS:(\d+(?:,\d+)*)') {
            Write-Log "Mitigated alert also persisted to victim mitm-prototype DB (IDs: $($Matches[1]))" 'PASS'
        }
    }
    catch {
        Write-Log "Skipping victim mitm-prototype DB sync: $_" 'WARN'
    }

    $evidenceDir = Join-Path $script:LabRoot 'evidence\dns'
    New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null

    $content = @"
=== EVIDENCIA 04: MITIGACION ACTIVA EN VICTIMA ===
Fecha: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Maquina: victim (192.168.56.10)
Servicio: mitm-mitigator.service (MITM_MITIGACION_AUTOMATICA=1)
Gateway legitimo: 192.168.56.1 ($gatewayMac)

--- Tabla ARP estatica (ip neigh show 192.168.56.1 dev enp0s8) ---
$arpOut

--- Regla de bloqueo iptables (proyecto-mitm) ---
$iptOut

--- Alertas registradas por el mitigador ---
$alertsJsonRaw
"@

    $content | Set-Content -Path (Join-Path $evidenceDir '04-mitigacion-activa.txt') -Encoding UTF8
    Write-Log 'Evidence saved: evidence/dns/04-mitigacion-activa.txt' 'PASS'
}
