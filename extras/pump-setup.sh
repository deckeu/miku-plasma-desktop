#!/bin/bash
# One-time setup so the Miku pump gauge can change the AIO pump speed without root.
# Run with:     sudo bash pump-setup.sh            (finds the pump: the fastest header above 1500 RPM)
#          or:  sudo bash pump-setup.sh <header>   (e.g. 7 for pwm7, if you know where the pump is)
# To remove:    sudo bash pump-setup.sh --remove
#
# 1. Loads the motherboard's fan controller driver at every boot (nct6775 for Nuvoton, it87 for ITE, ...).
# 2. Lets YOUR user's group change ONLY the pump header (pwmN + pwmN_enable), nothing else.
# 3. Applies both right away, no reboot needed.
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
RULE=/etc/udev/rules.d/90-pump-gauge.rules

if [ "$1" = "--remove" ]; then
    rm -f "$RULE" /etc/modules-load.d/miku-pump.conf /etc/modules-load.d/nct6775.conf
    udevadm control --reload
    echo "Removed. (Permissions already granted stay until the next reboot.)"
    exit 0
fi

user="${SUDO_USER:-}"
[ -n "$user" ] && [ "$user" != root ] || { echo "Run it with sudo from your own account."; exit 1; }
group="$(id -gn "$user")"

# The usual board fan controller drivers; loading one the board doesn't have just fails quietly.
for m in nct6775 it87 f71882fg w83627ehf; do modprobe "$m" 2>/dev/null || true; done
sleep 1
# Same choice as miku-gauged: a hwmon device with fan inputs and fan outputs that isn't a
# graphics card, the usual board chips (nct, it, f7x, f8x, w83) first.
h=""; fallback=""
for n in /sys/class/hwmon/hwmon*/name; do
    d="$(dirname "$n")"; name="$(cat "$n" 2>/dev/null)"
    case "$name" in amdgpu|radeon|nouveau|nvidia|i915|xe) continue ;; esac
    ls "$d"/fan*_input >/dev/null 2>&1 && ls "$d"/pwm[0-9]* >/dev/null 2>&1 || continue
    if [[ "$name" =~ ^(nct[0-9]|it[0-9]|f7[0-9]|f8[0-9]|w83) ]]; then h="$d"; break; fi
    [ -n "$fallback" ] || fallback="$d"
done
h="${h:-$fallback}"
[ -n "$h" ] || { echo "No motherboard fan controller found that Linux can drive: the pump gauge can't control this board."; exit 1; }
chip="$(cat "$h/name")"
driver="$(basename "$(readlink -f "$h/device/driver" 2>/dev/null)" 2>/dev/null)"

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

if [ -n "$driver" ] && modinfo "$driver" >/dev/null 2>&1; then
    echo "$driver" > /etc/modules-load.d/miku-pump.conf
    chmod 644 /etc/modules-load.d/miku-pump.conf
fi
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
