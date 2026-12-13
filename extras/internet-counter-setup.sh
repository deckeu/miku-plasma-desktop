#!/bin/bash
# One-time setup so the Miku network gauges can count internet traffic only.
# Run with:     sudo bash internet-counter-setup.sh
# To remove:    sudo bash internet-counter-setup.sh --remove
#
# Installs a small system service (miku-netcount) that keeps two nftables byte counters:
# traffic to/from addresses outside your local network. No packet is dropped, changed or logged.
# The totals are written to /run/miku-net/counters, which the gauges read without privileges.
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"

if [ "$1" = "--remove" ]; then
    systemctl disable --now miku-netcount.service 2>/dev/null || true
    rm -f /etc/systemd/system/miku-netcount.service /usr/local/bin/miku-netcount
    systemctl daemon-reload
    echo "Removed: the gauges go back to counting all traffic on the network card."
    exit 0
fi

python3 -c "import nftables" 2>/dev/null || { echo "Needs the python3-nftables package."; exit 1; }

install -D -m 755 "$here/miku-netcount.py" /usr/local/bin/miku-netcount

cat > /etc/systemd/system/miku-netcount.service <<'EOF'
[Unit]
Description=Miku gauges: count internet-only traffic (nftables counters)
After=network-pre.target nftables.service firewalld.service

[Service]
ExecStart=/usr/local/bin/miku-netcount
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
chmod 644 /etc/systemd/system/miku-netcount.service

systemctl daemon-reload
systemctl enable --now miku-netcount.service
sleep 1
if [ -r /run/miku-net/counters ]; then
    echo "Done. Internet counters: $(cat /run/miku-net/counters)  (received sent, bytes)"
    echo "Now choose \"Internet only\" in a gauge's settings (right-click > Configure Miku Gauge)."
else
    echo "The service did not start; see: systemctl status miku-netcount"
    exit 1
fi
