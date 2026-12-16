#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

dpkg --configure -a || true
apt-get update
apt-get install -y iproute2 iputils-ping tcpdump bind9-dnsutils python3 python3-scapy dsniff bettercap

echo "[OK] Kali dependencies installed"
