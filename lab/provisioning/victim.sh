#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

dpkg --configure -a || true
apt-get update
apt-get install -y python3 python3-pip python3-venv python3-scapy dnsutils tcpdump iproute2 iputils-ping

echo "[OK] Victim dependencies installed"
