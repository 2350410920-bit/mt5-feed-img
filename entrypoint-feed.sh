#!/bin/bash
# Entry point for the Altare Docker App: start the API, then hand PID 1 to the
# image's own s6 init so KasmVNC, MT5 and the rpyc bridge come up as designed.
set -u
mkdir -p /var/log/feed
nohup python3 /opt/feed/feed_api.py >/var/log/feed/api.log 2>&1 &
echo "[feed] api started on port ${PORT:-8080}"
exec /init
