#!/bin/bash
# One-time setup for the Miku pump gauge. Run with: sudo bash ~/.config/miku-desktop/pump-setup.sh
# 1. Loads the ASUS fan/pump controller driver (nct6775) at every boot.
# 2. Lets the "wheel" group change ONLY the AIO_PUMP header (pwm7 + pwm7_enable).
# 3. Applies both right away, no reboot needed.
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

echo nct6775 > /etc/modules-load.d/nct6775.conf
chmod 644 /etc/modules-load.d/nct6775.conf

cat > /etc/udev/rules.d/90-pump-gauge.rules <<'EOF'
# Miku pump gauge: let the wheel group set the AIO_PUMP header speed (nct6799 pwm7).
ACTION=="add", SUBSYSTEM=="hwmon", ATTR{name}=="nct6799", RUN+="/usr/bin/chgrp wheel /sys%p/pwm7 /sys%p/pwm7_enable", RUN+="/usr/bin/chmod g+w /sys%p/pwm7 /sys%p/pwm7_enable"
EOF
chmod 644 /etc/udev/rules.d/90-pump-gauge.rules

modprobe nct6775
udevadm control --reload
udevadm trigger --subsystem-match=hwmon --action=add
udevadm settle

h=$(grep -l nct6799 /sys/class/hwmon/hwmon*/name | xargs dirname)
ls -l "$h/pwm7" "$h/pwm7_enable"
echo "Done: the gauge can now adjust the pump."
