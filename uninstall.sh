#!/bin/bash
# Remove the Miku Plasma widgets and their data service. Your fastfetch/cava configs and
# sticker folder are left alone. Remove the widgets from the desktop/panel first (edit mode).
set -e
for id in org.miku.fetch org.miku.gauge org.miku.player org.miku.visualizer org.miku.audio; do
    kpackagetool6 -t Plasma/Applet -r "$id" >/dev/null 2>&1 && echo "removed $id" || true
done
systemctl --user disable --now miku-gauged.service >/dev/null 2>&1 || true
rm -f ~/.config/systemd/user/miku-gauged.service ~/.config/miku-desktop/miku-gauged.py \
      ~/.config/miku-desktop/fetch-data.jsonc ~/.local/bin/miku-screen
systemctl --user daemon-reload
if [ -e ~/.config/wireplumber/wireplumber.conf.d/95-miku-audio.conf ]; then
    rm -f ~/.config/wireplumber/wireplumber.conf.d/95-miku-audio.conf ~/.config/miku-desktop/audio.json
    echo "Removed Miku Audio's sample rate/bit depth settings; they end at the next login"
    echo "(or now: systemctl --user restart wireplumber, the sound pauses for a second)."
fi
echo "Done."
