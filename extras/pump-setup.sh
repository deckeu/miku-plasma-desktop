#!/bin/bash
# One-time setup so the Miku pump gauge can change the AIO pump speed without root.
# Run with:     sudo bash pump-setup.sh            (finds the pump: the fastest header above 1500 RPM)
#          or:  sudo bash pump-setup.sh <header>   (e.g. 7 for pwm7, if you know where the pump is)
# To remove:    sudo bash pump-setup.sh --remove
#
# 1. Loads the Nuvoton fan controller driver (nct6775, covers nct6775 … nct6799) at every boot.
# 2. Lets YOUR user's group change ONLY the pump header (pwmN + pwmN_enable), nothing else.
# 3. Applies both right away, no reboot needed.
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
RULE=/etc/udev/rules.d/90-pump-gauge.rules

if [ "$1" = "--remove" ]; then
    rm -f "$RULE" /etc/modules-load.d/nct6775.conf
    udevadm control --reload
    echo "Removed. (Permissions already granted stay until the next reboot.)"
    exit 0
fi

user="${SUDO_USER:-}"
[ -n "$user" ] && [ "$user" != root ] || { echo "Run it with sudo from your own account."; exit 1; }
group="$(id -gn "$user")"

modprobe nct6775 2>/dev/null || true
sleep 1
h=""
for n in /sys/class/hwmon/hwmon*/name; do
    if grep -qE '^nct6[0-9]{3}$' "$n" 2>/dev/null; then h="$(dirname "$n")"; break; fi
done
[ -n "$h" ] || { echo "No Nuvoton (nct67xx) fan controller found: the pump gauge can't control this board."; exit 1; }
chip="$(cat "$h/name")"

ch="$1"
if [ -z "$ch" ]; then
    best=0; best_rpm=1499
    for f in "$h"/fan*_input; do
        i="${f##*/fan}"; i="${i%_input}"
        rpm="$(cat "$f" 2>/dev/null || echo 0)"
        [ -e "$h/pwm$i" ] && [ "$rpm" -gt "$best_rpm" ] && { best=$i; best_rpm=$rpm; }
    done
    [ "$best" -gt 0 ] || { echo "No header spins above 1500 RPM. Tell me where the pump is: sudo bash $0 <header>"; exit 1; }
    ch=$best
    echo "Pump found on pwm$ch ($best_rpm RPM) of $chip."
fi
[[ "$ch" =~ ^[0-9]+$ ]] && [ -e "$h/pwm$ch" ] || { echo "$chip has no header pwm$ch."; exit 1; }

echo nct6775 > /etc/modules-load.d/nct6775.conf
chmod 644 /etc/modules-load.d/nct6775.conf
cat > "$RULE" <<EOF
# Miku pump gauge: let group '$group' set the pump header speed ($chip pwm$ch) only.
ACTION=="add", SUBSYSTEM=="hwmon", ATTR{name}=="$chip", RUN+="/usr/bin/chgrp $group /sys%p/pwm$ch /sys%p/pwm${ch}_enable", RUN+="/usr/bin/chmod g+w /sys%p/pwm$ch /sys%p/pwm${ch}_enable"
EOF
chmod 644 "$RULE"
udevadm control --reload
udevadm trigger --subsystem-match=hwmon --action=add
udevadm settle

ls -l "$h/pwm$ch" "$h/pwm${ch}_enable"
echo "Done: the gauge can now adjust the pump on pwm$ch. If the gauge picked another header, set"
echo "\"Pump on fan header\" to $ch in its settings (right-click > Configure Miku Gauge)."
