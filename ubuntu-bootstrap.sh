#!/bin/bash
# Bring up MT5 + the rpyc bridge on a plain Ubuntu 24.04 Altare sandbox.
# Uses gmag11's own start.sh, which pins the versions that are known to work:
#   MetaTrader5 5.0.6231 (5.0.36 times out on IPC), mt5linux 0.1.9,
#   rpyc 5.0.1, plumbum 1.7.0, 64-bit Python 3.9.13 inside wine.
set -uo pipefail
DIR=/root/mt5-feed
mkdir -p "$DIR"
LOG="$DIR/bootstrap.log"
exec > >(tee -a "$LOG") 2>&1
echo "=== bootstrap $(date -Is)"

export DEBIAN_FRONTEND=noninteractive
export DISPLAY=:99
export WINEPREFIX=/config/.wine
export WINEDEBUG=-all

say() { echo "[bootstrap] $*"; }

apt-get update -qq
apt-get install -y -qq curl ca-certificates gnupg2 wget xvfb x11-utils \
  python3 python3-pip python3-venv iproute2 procps unzip

if ! command -v wine >/dev/null 2>&1; then
  say "installing winehq-devel for noble"
  dpkg --add-architecture i386
  mkdir -pm755 /etc/apt/keyrings
  wget -qO /etc/apt/keyrings/winehq-archive.key https://dl.winehq.org/wine-builds/winehq.key
  wget -qNP /etc/apt/sources.list.d/ https://dl.winehq.org/wine-builds/ubuntu/dists/noble/winehq-noble.sources
  apt-get update -qq
  apt-get install -y --install-recommends winehq-devel
fi
say "wine: $(wine --version 2>&1 | head -1)"

if ! pgrep -f "Xvfb :99" >/dev/null 2>&1; then
  say "starting Xvfb :99"
  nohup Xvfb :99 -screen 0 1280x800x24 >"$DIR/xvfb.log" 2>&1 &
  sleep 3
fi

mkdir -p /config

if [ ! -f "$DIR/start.sh" ]; then
  curl -fsSL -o "$DIR/start.sh" \
    https://raw.githubusercontent.com/gmag11/MetaTrader5-Docker-Image/main/Metatrader/start.sh
fi
chmod +x "$DIR/start.sh"

say "launching gmag11 start.sh (installs mono, MT5, wine python, libraries, bridge)"
nohup bash "$DIR/start.sh" >"$DIR/mt5-start.log" 2>&1 &
sleep 10
tail -5 "$DIR/mt5-start.log" 2>/dev/null
say "bootstrap done, install continues in background"
