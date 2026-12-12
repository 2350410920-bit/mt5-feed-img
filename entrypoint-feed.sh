#!/bin/bash
# Container entry for the Altare Docker App.
#
# s6-overlay refuses to run unless it is PID 1, and this host wraps the
# container, so the image's own /init cannot be used. Run the pieces directly
# instead: a virtual display, gmag11's MT5 installer/bridge script, and the API.
set -u

export DISPLAY=:99
export WINEPREFIX=/config/.wine
export WINEDEBUG=-all
mkdir -p /config /var/log/feed

if command -v Xvfb >/dev/null 2>&1; then
  echo "[feed] starting Xvfb on :99"
  Xvfb :99 -screen 0 1280x800x24 >/var/log/feed/xvfb.log 2>&1 &
elif command -v Xvnc >/dev/null 2>&1; then
  echo "[feed] starting Xvnc on :99"
  Xvnc :99 -geometry 1280x800 -depth 24 -SecurityTypes None -AlwaysShared \
    >/var/log/feed/xvfb.log 2>&1 &
else
  echo "[feed] no X server found; MT5 will not start"
fi
sleep 3

echo "[feed] starting MT5 install + rpyc bridge (first run takes several minutes)"
nohup bash /Metatrader/start.sh >/var/log/feed/mt5-start.log 2>&1 &
( tail -n +1 -F /var/log/feed/mt5-start.log | sed -u 's/^/[mt5] /' ) &

echo "[feed] starting API on port ${PORT:-8080}"
exec python3 /opt/feed/feed_api.py
