#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y dnsmasq iproute2 tcpdump dnsutils

echo "[OK] Gateway dependencies installed"