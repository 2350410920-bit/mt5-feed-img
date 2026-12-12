# MT5 feed on Altare as a Docker App.
#
# Altare Sandboxes are proot (ptrace-based), and MetaTrader refuses to run under
# a tracer: /proc/self/status shows a non-zero TracerPid and mt5setup.exe dies on
# a single-step exception. A Docker App runs a real container, so this image is
# the way to host the feed there.
#
# Base is gmag11's image: it carries wine 11.10 devel, mono, python3 and
# /Metatrader/start.sh, which installs MT5 with the pinned versions that work
# (MetaTrader5 5.0.6231, mt5linux 0.1.9, rpyc 5.0.1, plumbum 1.7.0, wine python
# 3.9.13 64-bit) and starts the rpyc bridge on 8001.
#
# No apt here on purpose: the base image carries a winehq apt source without its
# key, so `apt-get update` fails the build. The entrypoint uses whatever X
# server the base image already ships.
FROM gmag11/metatrader5_vnc:2.4

COPY feed_api.py /opt/feed/feed_api.py
COPY entrypoint-feed.sh /opt/feed/entrypoint-feed.sh
RUN chmod +x /opt/feed/entrypoint-feed.sh

ENV PORT=8080
EXPOSE 8080

ENTRYPOINT ["/opt/feed/entrypoint-feed.sh"]
