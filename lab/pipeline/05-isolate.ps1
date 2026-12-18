function Enable-Isolation {
    $interfaces = @{
        gateway  = 'enp0s3'
        victim   = 'enp0s3'
        attacker = 'eth0'
    }

    foreach ($machine in $script:Machines) {
        $nic = $interfaces[$machine]

        Write-Log "Configuring isolation: $machine"

        $command = @"
set -e

if ! command -v nft >/dev/null 2>&1; then
    sudo apt-get install -y --no-install-recommends nftables
fi

sudo mkdir -p /etc/mitm-lab

sudo tee /etc/mitm-lab/isolation.nft >/dev/null <<'RULES'
table inet mitm_isolation {
    chain output {
        type filter hook output priority filter; policy accept;
        oifname "$nic" meta nfproto ipv4 tcp sport 22 ct state established accept
        oifname "$nic" meta nfproto ipv4 tcp sport 5000 ct state established accept
        oifname "$nic" meta nfproto ipv4 udp sport 68 udp dport 67 accept
        oifname "$nic" counter drop
    }

    chain forward {
        type filter hook forward priority filter; policy drop;
    }
}
RULES

sudo tee /etc/mitm-lab/isolation.sh >/dev/null <<'SCRIPT'
#!/bin/sh
set -e

if nft list table inet mitm_isolation >/dev/null 2>&1; then
    {
        echo 'delete table inet mitm_isolation'
        cat /etc/mitm-lab/isolation.nft
    } | nft -f -
else
    nft -f /etc/mitm-lab/isolation.nft
fi
SCRIPT

sudo chmod 750 /etc/mitm-lab/isolation.sh

sudo tee /etc/systemd/system/mitm-isolation.service >/dev/null <<'UNIT'
[Unit]
Description=MITM Laboratory Network Isolation
After=nftables.service
Before=network-pre.target
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/etc/mitm-lab/isolation.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable mitm-isolation.service
sudo systemctl restart mitm-isolation.service
sudo systemctl is-active --quiet mitm-isolation.service
sudo nft list table inet mitm_isolation
"@

        Invoke-Retry "Isolation $machine" {
            if (Test-LabIsolation -Machine $machine -Interface $nic) {
                Write-Log "$machine isolation already configured" 'SKIP'
                return
            }

            Write-Log "Applying isolation: $machine"

            try {
                $result = Invoke-LabSsh -Machine $machine -Command $command
                Write-Host $result
            }
            catch {
                Write-Log "Checking isolation after SSH failure: $_" 'WARN'
            }

            if (!(Test-LabIsolation -Machine $machine -Interface $nic)) {
                throw "Isolation validation failed: $machine"
            }

            Write-Log "$machine isolation configured" 'PASS'
        }
    }
}
