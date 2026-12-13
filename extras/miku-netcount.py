#!/usr/bin/python3
"""miku-netcount: count only internet traffic, for the Miku network gauges.

Runs as root (system service miku-netcount.service). It adds an nftables table that counts the
bytes this PC exchanges with addresses OUTSIDE the local network, and writes the two totals to
/run/miku-net/counters ("<received> <sent>\n", world-readable) ten times a second. miku-gauged
(the user's data service) reads that file; it needs no privileges.

"Local" means: private IPv4 ranges (10/8, 172.16/12, 192.168/16), carrier-grade NAT (100.64/10,
e.g. the Starlink gateway), link-local, loopback and multicast; for IPv6, link-local, unique-local
(fc00::/7), multicast, and the PC's own on-link prefixes (other devices at home share the same
public /64, so those are refreshed every 30 s from the routing table).

Only counters are kept: no packet is dropped, changed or logged. Stopping the service removes
the table.
"""
import json, os, signal, subprocess, sys, time

import nftables

TABLE = "miku_net"
OUT_DIR = os.environ.get("MIKU_NETCOUNT_DIR", "/run/miku-net")   # override only for testing
OUT = OUT_DIR + "/counters"

RULES = f"""
table inet {TABLE} {{
    set local4 {{
        type ipv4_addr; flags interval
        elements = {{ 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16,
                     172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 255.255.255.255/32 }}
    }}
    set local6 {{
        type ipv6_addr; flags interval
        elements = {{ ::/128, ::1/128, fc00::/7, fe80::/10, ff00::/8 }}
    }}
    set onlink6 {{
        type ipv6_addr; flags interval
    }}
    counter internet_in {{ }}
    counter internet_out {{ }}
    chain count_in {{
        type filter hook input priority -300; policy accept;
        ip saddr != @local4 counter name internet_in
        ip6 saddr != @local6 ip6 saddr != @onlink6 counter name internet_in
    }}
    chain count_out {{
        type filter hook output priority -300; policy accept;
        ip daddr != @local4 counter name internet_out
        ip6 daddr != @local6 ip6 daddr != @onlink6 counter name internet_out
    }}
}}
"""

nft = nftables.Nftables()
nft.set_json_output(True)


def run(cmd):
    rc, out, err = nft.cmd(cmd)
    if rc != 0:
        raise RuntimeError(f"nft: {err.strip()}")
    return out


def remove_table():
    nft.cmd(f"delete table inet {TABLE}")


def onlink_prefixes():
    """Global IPv6 prefixes that are directly reachable (the home network's own /64s)."""
    try:
        out = subprocess.run(["ip", "-6", "-j", "route", "show"], capture_output=True, text=True, timeout=3).stdout
        routes = json.loads(out or "[]")
    except Exception:
        return set()
    found = set()
    for r in routes:
        dst = r.get("dst", "")
        if r.get("gateway") or dst in ("default", "") or "/" not in dst:
            continue
        if dst.startswith(("fe80", "ff", "fc", "fd")) or r.get("type") not in (None, "unicast"):
            continue
        found.add(dst)
    return found


def set_onlink(prefixes):
    run(f"flush set inet {TABLE} onlink6")
    if prefixes:
        run(f"add element inet {TABLE} onlink6 {{ {', '.join(sorted(prefixes))} }}")


def read_counters():
    data = json.loads(run(f"list counters table inet {TABLE}"))
    vals = {}
    for item in data.get("nftables", []):
        c = item.get("counter")
        if c:
            vals[c["name"]] = c.get("bytes", 0)
    return vals.get("internet_in", 0), vals.get("internet_out", 0)


def main():
    stop = {"now": False}
    signal.signal(signal.SIGTERM, lambda *a: stop.update(now=True))
    signal.signal(signal.SIGINT, lambda *a: stop.update(now=True))

    remove_table()                      # start clean if a previous run left it behind
    run(RULES)
    os.makedirs(OUT_DIR, exist_ok=True)
    os.chmod(OUT_DIR, 0o755)
    prefixes, refreshed = None, 0.0
    try:
        while not stop["now"]:
            now = time.monotonic()
            if now - refreshed > 30:
                p = onlink_prefixes()
                if p != prefixes:
                    set_onlink(p)
                    prefixes = p
                refreshed = now
            rx, tx = read_counters()
            tmp = OUT + ".tmp"
            with open(tmp, "w") as f:
                f.write(f"{rx} {tx}\n")
            os.chmod(tmp, 0o644)
            os.replace(tmp, OUT)
            time.sleep(0.1)
    finally:
        remove_table()
        try:
            os.remove(OUT)
        except OSError:
            pass


if __name__ == "__main__":
    sys.exit(main())
