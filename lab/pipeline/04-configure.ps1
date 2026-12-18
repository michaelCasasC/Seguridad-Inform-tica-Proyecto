function Set-KaliNetwork {
    $command = @'
set -e

if ! nmcli -t -f NAME connection show | grep -qx mitm-lab; then
    sudo nmcli connection add type ethernet ifname eth1 con-name mitm-lab
fi

sudo nmcli connection modify mitm-lab \
    ipv4.method manual \
    ipv4.addresses 192.168.56.20/24 \
    ipv4.never-default yes \
    ipv6.method disabled \
    connection.autoconnect yes

sudo nmcli connection up mitm-lab
'@

    $output = Invoke-LabSsh -Machine 'attacker' -Command 'ip -c=never -4 -br addr show eth1'

    if ($output -match '192\.168\.56\.20/24') {
        Write-Log 'Kali internal address available' 'SKIP'
        return
    }

    Invoke-Retry 'Configure Kali network' {
        $null = Invoke-LabSsh -Machine 'attacker' -Command $command
    }

    Write-Log 'Kali network configured' 'PASS'
}

function Set-LocalDns {
    $probe = 'dig @192.168.56.1 example.test +short +time=2 +tries=1'
    $dnsHealthy = $false

    try {
        $probeResult = (Invoke-LabSsh -Machine 'gateway' -Command $probe -TimeoutSeconds 20) -split "`n"
        $serviceActive = Invoke-LabSsh -Machine 'gateway' -Command 'systemctl is-active dnsmasq' -TimeoutSeconds 15
        if ($serviceActive.Trim() -eq 'active' -and ($probeResult | ForEach-Object { $_.Trim() }) -contains '192.168.56.1') {
            $dnsHealthy = $true
        }
    }
    catch {
        $dnsHealthy = $false
    }

    if ($dnsHealthy) {
        Write-Log 'Local DNS already operational' 'SKIP'
        return
    }

    Write-Log 'Local DNS requires configuration or port recovery' 'WARN'

    $command = @'
set -e

free_port_53() {
    sudo systemctl stop dnsmasq 2>/dev/null || true
    sudo pkill -9 dnsmasq 2>/dev/null || true

    for pid in $(sudo ss -H -tulnp 'sport = :53' 2>/dev/null \
        | grep -E '(0\.0\.0\.0|\*|\[::\]|::|192\.168\.56\.1):53' \
        | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u); do
        comm=$(ps -p "$pid" -o comm= 2>/dev/null || true)
        if [ "$comm" = "systemd-resolve" ]; then
            sudo mkdir -p /etc/systemd/resolved.conf.d
            printf '[Resolve]\nDNSStubListener=no\n' | sudo tee /etc/systemd/resolved.conf.d/mitm-lab-nostub.conf >/dev/null
            sudo systemctl restart systemd-resolved 2>/dev/null || true
        elif [ -n "$pid" ]; then
            sudo kill -9 "$pid" 2>/dev/null || true
        fi
    done
}

# Ensure internal interface is up with 192.168.56.1/24
if ip link show enp0s8 >/dev/null 2>&1; then
    sudo ip link set enp0s8 up || true
    if ! ip -4 addr show dev enp0s8 | grep -q '192\.168\.56\.1/'; then
        sudo ip addr add 192.168.56.1/24 dev enp0s8 || true
    fi
fi

sudo mkdir -p /etc/dnsmasq.d

sudo tee /etc/dnsmasq.d/mitm-lab.conf >/dev/null <<'CONF'
interface=enp0s8
except-interface=lo
listen-address=192.168.56.1
bind-interfaces
no-resolv
no-hosts
address=/example.test/192.168.56.1
CONF

sudo dnsmasq --test
free_port_53
sudo systemctl enable dnsmasq

if ! sudo systemctl restart dnsmasq; then
    sudo mkdir -p /etc/systemd/resolved.conf.d
    printf '[Resolve]\nDNSStubListener=no\n' | sudo tee /etc/systemd/resolved.conf.d/mitm-lab-nostub.conf >/dev/null
    sudo systemctl restart systemd-resolved 2>/dev/null || true
    free_port_53
    sudo systemctl restart dnsmasq
fi

sudo systemctl is-active --quiet dnsmasq
'@

    Invoke-Retry 'Configure local DNS' {
        Invoke-FreeGuestPort -Machine 'gateway' -Port 53 -BindAddress '192.168.56.1'
        $null = Invoke-LabSsh -Machine 'gateway' -Command $command
    }

    $result = (Invoke-LabSsh -Machine 'gateway' -Command $probe -TimeoutSeconds 20) -split "`n" |
        ForEach-Object { $_.Trim() }

    if ($result -notcontains '192.168.56.1') {
        throw "Local DNS recovery validation failed (got: $($result -join ', '))"
    }

    Write-Log 'Local DNS recovered and verified' 'PASS'
}

function Set-VictimDns {
    $probe = 'dig example.test +short +time=2 +tries=1'
    $alreadyConfigured = $false

    try {
        $res = (Invoke-LabSsh -Machine 'victim' -Command $probe -TimeoutSeconds 20) -split "`n" |
            ForEach-Object { $_.Trim() }
        $hasDropIn = Invoke-LabSsh -Machine 'victim' -Command 'test -f /etc/systemd/resolved.conf.d/mitm-lab-victim.conf && echo YES || echo NO' -TimeoutSeconds 15
        if ($hasDropIn.Trim() -eq 'YES' -and $res -contains '192.168.56.1') {
            $alreadyConfigured = $true
        }
    }
    catch {
        $alreadyConfigured = $false
    }

    if ($alreadyConfigured) {
        Write-Log 'Victim DNS routing already configured' 'SKIP'
        return
    }

    $command = @'
set -e

sudo mkdir -p /etc/systemd/resolved.conf.d
sudo tee /etc/systemd/resolved.conf.d/mitm-lab-victim.conf >/dev/null <<'CONF'
[Resolve]
Cache=no
CONF

sudo systemctl restart systemd-resolved
sudo resolvectl dns enp0s8 192.168.56.1
sudo resolvectl domain enp0s8 '~example.test'
sudo resolvectl flush-caches

sudo tee /etc/systemd/system/mitm-victim-dns.service >/dev/null <<'UNIT'
[Unit]
Description=MITM Lab Victim DNS Routing
After=network-online.target systemd-resolved.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/resolvectl dns enp0s8 192.168.56.1
ExecStart=/usr/bin/resolvectl domain enp0s8 ~example.test
ExecStart=/usr/bin/resolvectl flush-caches
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable mitm-victim-dns.service
sudo systemctl restart mitm-victim-dns.service
'@

    Invoke-Retry 'Configure victim DNS' {
        $null = Invoke-LabSsh -Machine 'victim' -Command $command
    }

    $check = (Invoke-LabSsh -Machine 'victim' -Command $probe -TimeoutSeconds 20) -split "`n" |
        ForEach-Object { $_.Trim() }

    if ($check -notcontains '192.168.56.1') {
        throw "Victim DNS validation failed (got: $($check -join ', '))"
    }

    Write-Log 'Victim DNS configured (example.test -> 192.168.56.1, Cache=no)' 'PASS'
}

function Clear-ResidualMitigation {
    $cmd = @'
set -e
if ! command -v iptables >/dev/null 2>&1; then
    echo CLEAN
    exit 0
fi

removed=0
for chain in INPUT FORWARD OUTPUT; do
    while true; do
        line=$(sudo iptables -S "$chain" 2>/dev/null | grep -F 'proyecto-mitm' | head -n 1 || true)
        if [ -z "$line" ]; then
            break
        fi
        del_rule=$(printf '%s\n' "$line" | sed 's/^-A /-D /')
        # shellcheck disable=SC2086
        eval "sudo iptables $del_rule"
        removed=$((removed + 1))
    done
done

if [ "$removed" -gt 0 ]; then
    sudo ip neigh flush dev enp0s8 2>/dev/null || true
    echo "CLEARED:$removed"
else
    echo CLEAN
fi
'@

    $res = Invoke-LabSsh -Machine 'victim' -Command $cmd -TimeoutSeconds 25
    if ($res -match 'CLEARED:(\d+)') {
        Write-Log "Cleared $($Matches[1]) residual proyecto-mitm iptables rule(s) on victim" 'PASS'
    }
    else {
        Write-Log 'No residual mitigation rules on victim' 'SKIP'
    }
}

function Invoke-Configuration {
    Clear-ResidualMitigation
    Set-KaliNetwork
    Set-LocalDns
    Set-VictimDns
}
