function Set-KaliNetwork {
    $command = @"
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
"@

    $output = @(Invoke-Native vagrant @(
        'ssh', 'attacker', '-c', 'ip -c=never -4 -br addr show eth1'
    ))

    if ($output -match '192\.168\.56\.20/24') {
        Write-Log 'Kali internal address available' 'SKIP'
        return
    }

    Invoke-Retry 'Configure Kali network' {
        Invoke-Native vagrant @(
            'ssh', 'attacker', '-c', $command
        )
    }

    Write-Log 'Kali network configured' 'PASS'
}

function Set-LocalDns {
    $probe = 'dig @192.168.56.1 example.test +short +time=2 +tries=1'
    $result = @(& vagrant ssh gateway -c $probe 2>$null)
    $code = $LASTEXITCODE

    if ($code -eq 0 -and $result -contains '192.168.56.1') {
        Write-Log 'Local DNS already operational' 'SKIP'
        return
    }

    Write-Log 'Local DNS requires configuration' 'WARN'

    $command = @"
set -e

sudo mkdir -p /etc/dnsmasq.d

printf '%s\n' \
    'listen-address=192.168.56.1' \
    'bind-interfaces' \
    'no-resolv' \
    'no-hosts' \
    'address=/example.test/192.168.56.1' \
    | sudo tee /etc/dnsmasq.d/mitm-lab.conf >/dev/null

sudo dnsmasq --test
sudo systemctl enable dnsmasq
sudo systemctl restart dnsmasq
sudo systemctl is-active --quiet dnsmasq
"@

    Invoke-Retry 'Configure local DNS' {
        Invoke-Native vagrant @(
            'ssh', 'gateway', '-c', $command
        )
    }

    $result = @(Invoke-Native vagrant @(
        'ssh', 'gateway', '-c', $probe
    ))

    if ($result -notcontains '192.168.56.1') {
        throw 'Local DNS recovery validation failed'
    }

    Write-Log 'Local DNS recovered and verified' 'PASS'
}

function Invoke-Configuration {
    Set-KaliNetwork
    Set-LocalDns
}


