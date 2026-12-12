#!/usr/bin/env python3
"""HTTP API in front of the MetaTrader 5 rpyc bridge.

Talks to the rpyc server that the gmag11/metatrader5_vnc image exposes on port
8001 (mt5linux), and answers JSON over HTTP:

    GET /                      -> {"status":"ok","mt5_connected":true,...}
    GET /health                -> same as /
    GET /history/<SYMBOL>?timeframe=M1&count=10
    GET /symbol/<SYMBOL>

No third-party HTTP framework: stdlib only, so the only pip package needed is
mt5linux (which pulls rpyc and plumbum).
"""
import json
import os
import sys
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

RPYC_HOST = os.environ.get("RPYC_HOST", "127.0.0.1")
RPYC_PORT = int(os.environ.get("RPYC_PORT", "8001"))
# Optional: log the terminal into the account itself, so the feed does not depend
# on someone having signed in over VNC.
MT5_LOGIN = os.environ.get("MT5_LOGIN")
MT5_PASSWORD = os.environ.get("MT5_PASSWORD")
MT5_SERVER = os.environ.get("MT5_SERVER")
API_PORT = int(os.environ.get("PORT", os.environ.get("API_PORT", "8000")))
STARTED_AT = time.time()

TIMEFRAMES = {
    "M1": 1, "M5": 5, "M15": 15, "M30": 30,
    "H1": 16385, "H4": 16388, "D1": 16408, "W1": 32769,
}

_state = {
    "mt5": None,
    "connected": False,
    "error": None,
    "connected_since": None,
    "terminal": None,
}
_lock = threading.Lock()


def connect(force=False):
    """Attach to the Windows-side MT5 terminal through rpyc. Idempotent."""
    with _lock:
        if _state["connected"] and not force:
            return True
        try:
            # Imported here, not at module load: on a first run the bridge's
            # Linux-side package is installed by the image's own start script
            # minutes after this process starts, and the API must stay up and
            # answer "not connected" until then instead of crashing.
            from mt5linux import MetaTrader5
            mt5 = MetaTrader5(host=RPYC_HOST, port=RPYC_PORT)
            if MT5_LOGIN and MT5_PASSWORD and MT5_SERVER:
                ok = mt5.initialize(login=int(MT5_LOGIN),
                                    password=MT5_PASSWORD,
                                    server=MT5_SERVER)
            else:
                ok = mt5.initialize()
        except ImportError as exc:
            _state.update(mt5=None, connected=False,
                          error="bridge client not installed yet (%s)" % exc,
                          connected_since=None)
            return False
        except Exception as exc:  # rpyc down, terminal gone, timeout
            _state.update(mt5=None, connected=False,
                          error="%s: %s" % (type(exc).__name__, exc),
                          connected_since=None)
            return False
        if not ok:
            err = None
            try:
                err = mt5.last_error()
            except Exception:
                pass
            _state.update(mt5=mt5, connected=False,
                          error="initialize() returned False %r" % (err,),
                          connected_since=None)
            return False
        version = None
        try:
            version = mt5.version()
        except Exception:
            pass
        _state.update(mt5=mt5, connected=True, error=None,
                      connected_since=time.time(),
                      terminal=str(version) if version is not None else None)
        return True


def mt5_call(fn_name, *args):
    """Run one MT5 call, reconnecting once if the bridge has dropped."""
    for attempt in (0, 1):
        if not connect(force=bool(attempt)):
            raise RuntimeError(_state["error"] or "not connected")
        mt5 = _state["mt5"]
        try:
            return getattr(mt5, fn_name)(*args)
        except Exception as exc:
            if attempt:
                raise
            _state.update(connected=False, error="%s: %s" % (type(exc).__name__, exc))


def bars_to_json(rates):
    if rates is None:
        return None
    try:
        records = rates.tolist() if hasattr(rates, "tolist") else list(rates)
    except Exception:
        return None
    names = getattr(getattr(rates, "dtype", None), "names", None)
    out = []
    for row in records:
        if names and isinstance(row, (list, tuple)):
            out.append(dict(zip(names, row)))
        elif isinstance(row, dict):
            out.append(row)
        else:
            out.append(row)
    return out


class Handler(BaseHTTPRequestHandler):
    server_version = "mt5-feed/1.0"

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (time.strftime("%H:%M:%S"), fmt % args))

    def _send(self, code, payload):
        body = json.dumps(payload, default=str).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        query = parse_qs(parsed.query)
        try:
            if path in ("/", "/health"):
                connected = connect()
                return self._send(200, {
                    "status": "ok",
                    "mt5_connected": bool(connected),
                    "terminal": _state["terminal"],
                    "error": _state["error"],
                    "connected_since": _state["connected_since"],
                    "uptime_seconds": round(time.time() - STARTED_AT, 1),
                })

            if path.startswith("/history/"):
                symbol = path.split("/history/", 1)[1].upper()
                tf_name = (query.get("timeframe", ["M1"])[0] or "M1").upper()
                if tf_name not in TIMEFRAMES:
                    return self._send(400, {"error": "unknown timeframe %r" % tf_name,
                                            "known": sorted(TIMEFRAMES)})
                try:
                    count = max(1, min(5000, int(query.get("count", ["10"])[0])))
                except ValueError:
                    return self._send(400, {"error": "count must be an integer"})
                rates = mt5_call("copy_rates_from_pos", symbol,
                                 TIMEFRAMES[tf_name], 0, count)
                bars = bars_to_json(rates)
                if not bars:
                    return self._send(502, {"error": "no bars returned",
                                            "symbol": symbol,
                                            "timeframe": tf_name,
                                            "last_error": str(mt5_call("last_error"))})
                return self._send(200, {
                    "status": "ok",
                    "symbol": symbol,
                    "timeframe": tf_name,
                    "count": len(bars),
                    "bars": bars,
                })

            if path.startswith("/symbol/"):
                symbol = path.split("/symbol/", 1)[1].upper()
                info = mt5_call("symbol_info", symbol)
                if info is None:
                    return self._send(404, {"error": "unknown symbol", "symbol": symbol})
                fields = {}
                for name in dir(info):
                    if name.startswith("_"):
                        continue
                    try:
                        value = getattr(info, name)
                    except Exception:
                        continue
                    if isinstance(value, (int, float, str, bool)):
                        fields[name] = value
                return self._send(200, {"status": "ok", "symbol": symbol, "info": fields})

            return self._send(404, {"error": "not found", "path": path})
        except Exception as exc:
            traceback.print_exc()
            return self._send(500, {"error": "%s: %s" % (type(exc).__name__, exc)})


def main():
    # Keep a background reconnect so /health turns true on its own once the
    # terminal finishes booting, without waiting for a request.
    def keeper():
        while True:
            if not _state["connected"]:
                connect()
            time.sleep(15)

    threading.Thread(target=keeper, daemon=True).start()
    srv = ThreadingHTTPServer(("0.0.0.0", API_PORT), Handler)
    sys.stderr.write("mt5-feed listening on 0.0.0.0:%d, rpyc %s:%d\n"
                     % (API_PORT, RPYC_HOST, RPYC_PORT))
    srv.serve_forever()


if __name__ == "__main__":
    main()
