#!/bin/bash
# Install the Miku Plasma desktop widgets for the current user.
#   ./install.sh          install / update widgets, data service, configs and miku-screen
#   ./install.sh --add    also put the widgets on your desktop in the default layout
set -e
cd "$(dirname "$0")"
say() { printf '\033[1;38;2;57;197;187m==>\033[0m %s\n' "$*"; }

for cmd in python3 fastfetch cava kpackagetool6 qdbus-qt6 kscreen-doctor jq busctl pw-dump curl; do
    command -v "$cmd" >/dev/null || echo "warning: '$cmd' not found (needed by some features, see README)"
done

say "Widgets"
for p in plasmoids/*/; do
    id=$(basename "$p")
    if kpackagetool6 -t Plasma/Applet -s "$id" >/dev/null 2>&1; then
        kpackagetool6 -t Plasma/Applet -u "$p" >/dev/null
        echo "  updated $id"
    else
        kpackagetool6 -t Plasma/Applet -i "$p" >/dev/null
        echo "  installed $id"
    fi
done

say "Data service (miku-gauged)"
mkdir -p ~/.config/miku-desktop/gifs ~/.config/systemd/user
install -m 755 service/miku-gauged.py ~/.config/miku-desktop/miku-gauged.py
install -m 644 extras/internet-counter-setup.sh extras/miku-netcount.py ~/.config/miku-desktop/   # optional, run with sudo
install -m 644 config/fastfetch/fetch-data.jsonc ~/.config/miku-desktop/fetch-data.jsonc
install -m 644 service/miku-gauged.service ~/.config/systemd/user/miku-gauged.service
systemctl --user daemon-reload
systemctl --user enable miku-gauged.service >/dev/null 2>&1
systemctl --user restart miku-gauged.service

say "Configs (existing files are kept)"
for pair in "config/fastfetch/config.jsonc:$HOME/.config/fastfetch/config.jsonc" \
            "config/cava/config:$HOME/.config/cava/config"; do
    src=${pair%%:*}; dst=${pair#*:}
    if [ -e "$dst" ]; then echo "  kept   $dst"; else mkdir -p "$(dirname "$dst")"; cp "$src" "$dst"; echo "  added  $dst"; fi
done

say "miku-screen"
mkdir -p ~/.local/bin
install -m 755 bin/miku-screen ~/.local/bin/miku-screen

if [ "${1:-}" = "--add" ]; then
    say "Adding widgets to the desktop"
    qdbus-qt6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript '
var d = null;
desktops().forEach(function (c) { if (!d && c.screen == 0) d = c; });
if (d) {
  function has(t) { return d.widgets(t).length > 0; }
  if (!has("org.miku.fetch")) d.addWidget("org.miku.fetch", 0, 0, 400, 300);
  if (!has("org.miku.visualizer")) d.addWidget("org.miku.visualizer", 0, 0, 300, 300);
  if (!has("org.miku.player")) d.addWidget("org.miku.player", 0, 0, 300, 300);
  if (!has("org.miku.gauge")) {
    ["download", "upload", "pump"].forEach(function (k) {
      var w = d.addWidget("org.miku.gauge", 0, 0, 150, 150);
      w.currentConfigGroup = ["General"]; w.writeConfig("kind", k); w.reloadConfig();
    });
  }
}' >/dev/null
    ~/.local/bin/miku-screen 1 || true
fi

say "Done."
echo "Add widgets any time: right-click the desktop or panel → Add Widgets… → search \"Miku\"."
echo "Stickers for Miku Player go in ~/.config/miku-desktop/gifs (transparent GIFs)."
