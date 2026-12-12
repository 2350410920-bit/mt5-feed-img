#!/usr/bin/env bash
# Bring up the MT5 feed on an Altare sandbox (root, no systemd, no docker).
#
# Expects the sandbox to be built from the gmag11/metatrader5_vnc image, which
# already carries wine 11.10 devel, python3, /Metatrader/start.sh and the MT5
# install recipe. Everything here is idempotent: run it again after a restart.
#
#   ssh root@<sandbox> -p <port> 'bash -s' < bootstrap.sh
#
# Files it expects next to itself: feed_api.py, mt5.env (MT5_LOGIN, MT5_PASSWORD,
# MT5_SERVER, PORT, RPYC_PORT).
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

have() { command -v "$1" >/dev/null 2>&1; }
say() { echo "[bootstrap] $*"; }

# ---------------------------------------------------------------- X display
if ! pgrep -f "Xvfb :99" >/dev/null 2>&1; then
  if ! have Xvfb; then
    say "installing xvfb"
    apt-get update -qq && apt-get install -y -qq --no-install-recommends xvfb x11-utils
  fi
  say "starting Xvfb :99"
  nohup Xvfb :99 -screen 0 1280x800x24 >"$DIR/xvfb.log" 2>&1 &
  sleep 3
fi

# ---------------------------------------------------------------- wine check
if ! have wine; then
  say "FATAL: wine is missing - this sandbox was not built from the mt5 image"
  exit 2
fi
say "wine: $(wine --version 2>&1 | head -1)"

# ------------------------------------------------- mt5 terminal + rpyc server
# start.sh installs MT5 into the wine prefix, launches terminal64 and starts the
# Windows-side mt5server (rpyc, port 8001). First run takes several minutes.
if pgrep -f terminal64.exe >/dev/null 2>&1; then
  say "terminal64 already running"
else
  say "running /Metatrader/start.sh (first run installs MT5, be patient)"
  nohup bash /Metatrader/start.sh >"$DIR/mt5-start.log" 2>&1 &
fi

# ------------------------------------------------------- linux-side client deps
if [ ! -x /opt/feedenv/bin/python ]; then
  say "creating python venv with mt5linux 0.1.9 / rpyc 5.0.1 / plumbum 1.7.0"
  apt-get install -y -qq --no-install-recommends python3 python3-venv python3-pip >/dev/null 2>&1 || true
  python3 -m venv /opt/feedenv
  /opt/feedenv/bin/pip install -q --no-cache-dir mt5linux==0.1.9 rpyc==5.0.1 plumbum==1.7.0
fi

# ------------------------------------------------------------------ the API
if pgrep -f feed_api.py >/dev/null 2>&1; then
  say "feed_api already running"
else
  set -a
  # shellcheck disable=SC1091
  [ -f "$DIR/mt5.env" ] && . "$DIR/mt5.env"
  set +a
  say "starting feed_api on port ${PORT:-8000}, rpyc 127.0.0.1:${RPYC_PORT:-8001}"
  nohup /opt/feedenv/bin/python "$DIR/feed_api.py" >"$DIR/api.log" 2>&1 &
fi

sleep 5
say "health: $(curl -s -m 5 "http://127.0.0.1:${PORT:-8000}/" || echo 'no answer yet')"
say "done"
