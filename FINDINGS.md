# Altare as an always-on host for the MT5 feed: what was tried, and why it does not work

Result: **Altare cannot host MetaTrader 5 on the Always Free plan.** Two different
runtimes were tried, with two different wine builds, and both fail in their own
way. The details below are the record so nobody pays for this twice.

Date: 2026-12-12. Host: Altare (console.altare.gg), team "Default", Always Free.

## 1. Sandbox (proot) - cannot run the binary at all

A Sandbox is not a container. It is proot: a ptrace-based chroot. Every process in
it is traced, which MT5's anti-debug check sees immediately.

Evidence from inside the sandbox:

    $ grep TracerPid /proc/self/status
    TracerPid:	11450          <- not zero: the sandbox itself is the tracer

    $ wine mt5setup.exe /auto     (winehq-devel 12.0-rc2, 32 and 64 bit)
    # WINEDEBUG=+seh shows:
    dispatch_exception code=80000004 (EXCEPTION_SINGLE_STEP) addr=... (mt5setup.exe+00a2807c)
    err:sync:RtlLeaveCriticalSection section ... is not acquired

The installer exits 0 in about two seconds having installed nothing. The same
happens with the Pi Securities web installer
(https://download.mql5.com/cdn/web/21687/mt5/pisecurities5setup.exe, 5.28 MB).

Everything else works on the sandbox: wine, a wine prefix, mono, 64-bit Python
3.9.13 inside wine, pip, and the mt5linux rpyc bridge listening on 8001. Only the
protected binary fails.

A fresh 32-bit prefix does not help either: `wineboot -i` with WINEARCH=win32
hangs indefinitely under proot.

Pinning an older wine is not available: winehq's Ubuntu pool carries only the
current 12.0 packages plus winehq-stable 11.0.0.0, and gmag11's own comment says
11.0 stable trips the same anti-debug check.

## 2. Docker App (real container) - our code runs, MT5 does not install

A Docker App runs a real container, so proot is out of the picture. Image:
`FROM gmag11/metatrader5_vnc:2.4`, plus `feed_api.py` and an entrypoint that
starts Xvnc, runs `/Metatrader/start.sh`, and serves the API on `$PORT`.

What works, verified from outside:

    $ curl -s https://mt5-feed.go.altare.global/
    HTTP 200
    {"status": "ok", "mt5_connected": false, "terminal": null,
     "error": "ConnectionRefusedError: [Errno 111] Connection refused", ...}

So the container runs, the domain resolves, and our code serves publicly.

What fails, from the container log:

    [0/7] Creating the Wine prefix...  wine: created the configuration directory '/config/.wine'
    [1/7] Mono installed.                              (90 s - a bundled MSI, works)
    [2/7] terminal64.exe is not installed. Installing...
    [3/7] Installing MetaTrader 5...
    [4/7] terminal64.exe is not installed. MT5 cannot be run.    (5 s later)
    [5/7] Python installed in Wine.                    (9 s, but wine python.exe is then absent)
    [7/7] Starting the mt5linux server... Failed.
    Application could not be started ... ShellExecuteEx failed: File not found.

Network was ruled out with a dedicated diagnostic image:

    [diag] curl https://download.mql5.com/ -> 200
    [diag] curl https://www.python.org/     -> 200
    [diag] curl https://pypi.org/simple/    -> 200
    [diag] getent mql5: 203.29.60.248   download.mql5.com
    [diag] version: wine-11.10                     <- the series gmag11 pins
    [diag] === wine winsock (ping) ===
    Pinging download.mql5.com [203.29.60.248]: Reply ... time=2ms TTL=58
    [diag] === mt5 installer, second run, output captured ===
    [diag] installer bytes: 23784536
    [diag] installer exit: 0
    [diag] installer output (0 lines):
    [diag] program files: Common Files Internet Explorer Windows Media Player Windows NT

Egress, DNS and wine's own winsock all test clean; the installer still exits 0
having installed nothing. Two hosts, two wines, the same silent no-op.

## 3. Things that cost time and are worth knowing

- Altare's "Custom image" sandbox template never asks for a Docker Hub image; it
  creates a plain Ubuntu 24.04 box with no wine, python3 or curl.
- Power control in the console ("Start", "Restart") is gated on a linked Discord
  account. The `altr` CLI does it without one. CLI login needs the console's
  approval page's **Sign in** button pressed, not just the URL opened.
- Deleting a server requires a 6-digit code emailed to the account address.
- Sandboxes and Docker Apps share one free pool: 4 GiB memory, 125% CPU, 15 GiB
  disk, one app slot on this team.
- Every image change means the host pulls the whole 2 GB base again: about six
  minutes per iteration.
- GHCR packages pushed from a workflow are private and cannot be made public with
  a `repo`-scoped token; this build also pushes to `ttl.sh` (anonymous pulls,
  24-hour tags) for that reason.
- Altare Workstations (full VM, own kernel, Docker) would sidestep proot entirely,
  but the beta showed 0 of 30 seats left on 2026-12-12.

## 4. What the image here is good for

The container plumbing is sound and reusable: `Dockerfile`, `entrypoint-feed.sh`
and `feed_api.py` give a working public JSON API in front of the rpyc bridge. If
the host ever allows MT5 to install, this is the shape to deploy.
