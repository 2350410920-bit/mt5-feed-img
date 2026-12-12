#!/bin/bash
# One-shot diagnostic: is it network, or is it wine?
#
# Both installers that failed are downloaders (mt5setup.exe pulls the terminal,
# python-3.9.13-amd64.exe pulls its payload), while the bundled mono MSI installed
# normally. Test Linux egress, DNS, and wine's own winsock, then run the MT5
# installer again with its output captured.
set -u
export DISPLAY=:99
export WINEPREFIX=/config/.wine
export WINEDEBUG=-all

say() { echo "[diag] $*"; }

say "=== linux egress ==="
for u in https://download.mql5.com/ https://www.python.org/ https://pypi.org/simple/; do
  code=$(curl -s -o /dev/null -m 20 -w '%{http_code}' "$u" 2>/dev/null)
  say "curl $u -> $code"
done
say "getent mql5: $(getent hosts download.mql5.com | head -1)"
say "getent python.org: $(getent hosts www.python.org | head -1)"
say "resolv.conf: $(cat /etc/resolv.conf 2>/dev/null | tr '\n' ' ')"

say "=== wine ==="
say "version: $(wine --version 2>&1 | head -1)"
mkdir -p /config
if [ ! -d "$WINEPREFIX/drive_c" ]; then
  say "creating prefix"
  WINEDLLOVERRIDES="mscoree=d" wineboot --init >/dev/null 2>&1
  wineserver -w
fi
say "drive_c: $(ls /config/.wine/drive_c 2>/dev/null | tr '\n' ' ')"
say "=== wine winsock (ping) ==="
timeout 60 wine ping -n 1 download.mql5.com 2>&1 | head -8

say "=== mt5 installer, second run, output captured ==="
cd /config/.wine/drive_c || exit 1
curl -sL -o mt5setup.exe https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe
say "installer bytes: $(stat -c%s mt5setup.exe 2>/dev/null)"
timeout 240 wine mt5setup.exe /auto > /tmp/mt5-installer.out 2>&1
say "installer exit: $?"
say "installer output ($(wc -l < /tmp/mt5-installer.out) lines):"
sed -n '1,40p' /tmp/mt5-installer.out
say "program files: $(ls "/config/.wine/drive_c/Program Files" 2>/dev/null | tr '\n' ' ')"
say "=== done, holding container open ==="
sleep 3600
