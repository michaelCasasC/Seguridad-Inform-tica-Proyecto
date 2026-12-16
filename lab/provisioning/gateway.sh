#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

free_port_53() {
    systemctl stop dnsmasq 2>/dev/null || true
    pkill -9 dnsmasq 2>/dev/null || true

    local pids
    pids=$(ss -H -tulnp 'sport = :53' 2>/dev/null \
        | grep -E '(0\.0\.0\.0|\*|\[::\]|::|192\.168\.56\.1):53' \
        | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u || true)

    for pid in $pids; do
        local comm
        comm=$(ps -p "$pid" -o comm= 2>/dev/null || true)
        if [ "$comm" = "systemd-resolve" ]; then
            mkdir -p /etc/systemd/resolved.conf.d
            printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/mitm-lab-nostub.conf
            systemctl restart systemd-resolved 2>/dev/null || true
        elif [ -n "$pid" ]; then
            kill -9 "$pid" 2>/dev/null || true
        fi
    done
}

# Self-heal any previously interrupted dpkg/apt state
dpkg --configure -a || true

apt-get update
apt-get install -y iproute2 tcpdump dnsutils

# Pre-configure dnsmasq before installing it so postinst does not collide with systemd-resolved on 127.0.0.53:53
mkdir -p /etc/dnsmasq.d
cat <<'EOF' > /etc/dnsmasq.d/mitm-lab.conf
interface=enp0s8
except-interface=lo
listen-address=192.168.56.1
bind-interfaces
no-resolv
no-hosts
address=/example.test/192.168.56.1
EOF

# Ensure internal interface is up before starting dnsmasq
if ip link show enp0s8 >/dev/null 2>&1; then
    ip link set enp0s8 up || true
    if ! ip -4 addr show dev enp0s8 | grep -q '192\.168\.56\.1/'; then
        ip addr add 192.168.56.1/24 dev enp0s8 || true
    fi
fi

free_port_53

# Install dnsmasq cleanly (retry once after disabling systemd-resolved stub if port 53 still collides)
if ! apt-get install -y dnsmasq; then
    mkdir -p /etc/systemd/resolved.conf.d
    printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/mitm-lab-nostub.conf
    systemctl restart systemd-resolved 2>/dev/null || true
    free_port_53
    dpkg --configure -a
    apt-get install -y -f
    apt-get install -y dnsmasq
fi

dnsmasq --test
systemctl enable dnsmasq

if ! systemctl restart dnsmasq; then
    mkdir -p /etc/systemd/resolved.conf.d
    printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/mitm-lab-nostub.conf
    systemctl restart systemd-resolved 2>/dev/null || true
    free_port_53
    systemctl restart dnsmasq
fi

systemctl is-active --quiet dnsmasq
echo "[OK] Gateway dependencies installed and DNS operational"
