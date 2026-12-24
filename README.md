# Miku Plasma Desktop

A set of teal, Hatsune Miku–themed **KDE Plasma 6 widgets** for the desktop and panel. All of them are drawn by the GPU through Qt Quick. There are no terminal windows or window rules to manage, and everything is placed and resized in Plasma's edit mode.

| Widget | What it shows |
|---|---|
| **Miku Fetch** | Your account picture next to fastfetch-style system info (OS, kernel, uptime, packages, DE, WM, shell, CPU, GPUs, memory, disk) and terminal colour swatches |
| **Miku Visualizer** | Audio spectrum bars (cava) in a blue → teal → white gradient, 60 fps data gliding at your screen's refresh rate |
| **Miku Player** | Now playing (any MPRIS player, browsers included): title, artist, cover art, a click-to-seek progress bar, controls, volume, and a random dancing sticker per song |
| **Miku Gauge** | An arc gauge for **download speed**, **upload speed**, an **AIO pump** or a **fan**. It works on the desktop or as a ring in the panel |
| **Miku Audio** | Knobs for the sound output's **sample rate**, **bit depth** and **volume** (any PipeWire output: USB DAC, onboard, HDMI…) |

## How it works

Plasma widgets can't read system files, listen to audio or run long commands themselves. So a small user service, **`miku-gauged`** (Python, standard library only), does that work and serves the results on `127.0.0.1:47811`:

| Endpoint | Data |
|---|---|
| `GET /state` | download/upload bits/s over a 1 s window (default-route interface), pump state; sampled every 33 ms |
| `GET /fetch` | system info from `fastfetch --format json`, refreshed every 10 s; labels and icons come from your `~/.config/fastfetch/config.jsonc` |
| `GET /media?title=…` | whether that track is a song or a video: music services by address, YouTube by the video's own category (one request to youtube.com per video, cached), else clues in the title and channel |
| `GET /media/players` | title, artist and page address of every media player, so Miku Player can name the service that is playing |
| `GET /media/playing` | whether music is playing on any player right now (music wins over a video playing at the same time) |
| `POST /media/select`, `GET /media/selected` | the playback shown in Miku Player (chosen automatically or with its ‹ 1/3 › arrows), so Miku Visualizer follows the same one |
| `GET /media/format?title=…` | the sample rate that playback's app hands to the sound system, read from its PipeWire stream (operating-system information only) |
| `GET /bars?n=N[&src=selected][&sens=P][&id=W]` | the latest cava frame (N bars, 0–1000), of all sound output or, with `src=selected`, only of the playback selected in Miku Player (that app or browser tab alone, via PipeWire; all output if it can't be matched). `sens` is cava's sensitivity in %, `id` tells widgets apart. Visualizers asking for the same bars share one cava, different ones each get their own; it stops 3 s after the last request |
| `POST /pump/pct/<n>`, `POST /pump/auto` | set the AIO pump speed (never below 50 %) or hand it back to the BIOS curve |
| `GET /audio` | every sound output: volume, mute, the rate and format it runs at, what it's set to, and the rates and formats its hardware accepts |
| `POST /audio/volume`, `POST /audio/config` | set an output's volume or mute; set its sample rate (or AUTO) and bit depth. |

It only listens on localhost, and every `POST` needs the `X-Miku: 1` header, which a web page can't send: a site open in your browser can't change your pump speed, playback or audio.

All Miku Gauges share one data feed (`contents/code/feed.js`, a QML `.pragma library`, loaded once per Plasma shell). However many gauges you add to the desktop and panel, the service gets one `/state` request per refresh.

## Requirements

- KDE Plasma 6 (tested on Plasma 6.8, Qt 6, Wayland). Not Plasma 5. Miku Player uses Plasma's own media-player module, which a future Plasma release could change.
- **PipeWire** with **WirePlumber** as the sound server (default on most current distributions), with `pw-dump` and `wpctl`
- **systemd** (`busctl`), `python3`, `fastfetch`, `cava` 0.10 or newer, `curl`, `jq`, `kscreen-doctor`, `qdbus-qt6`, `kpackagetool6`
- Fonts: **Noto Sans Mono** and **Symbols Nerd Font Mono** for the icons

Nothing depends on specific hardware, except the pump gauge (see below): the network gauges use whichever card has the internet route, and the visualizer works with any sound card.
- Optional: *Plasma Browser Integration*, so browser players (e.g. Apple Music or YouTube in the browser) show full song info and cover art

## Install

```bash
git clone https://github.com/deckeu/miku-plasma-desktop.git
cd miku-plasma-desktop
./install.sh
```

At the end it asks how to start:

1. **Default layout:** puts the widgets on your desktop, already arranged (system info top-left, gauges top-right, visualizer bottom-left, player bottom-right).
2. **Start from scratch** (the default): leaves the desktop as it is. Add the widgets yourself: right-click the desktop or panel → **Add Widgets…** → search **Miku**, then arrange them in edit mode.

If Miku widgets are already on the desktop, it warns that the default layout would move them. To skip the question, use `./install.sh --add` (default layout) or `./install.sh --no-add` (leave the desktop alone).
Run `./install.sh` again to update, and `./uninstall.sh` to remove everything (your configs are kept).

### Stickers

The stickers (Miku Player, the visualizer, and the gauges if enabled) are random transparent GIFs from `~/.config/miku-desktop/gifs/`. The installer puts 35 dancing Miku and Teto stickers there (the `gifs/` folder of this repo), without overwriting files you already have. Add your own or delete the ones you don't like; you can also pick another folder in each widget's settings.

The included GIFs are fan-made stickers collected from Tenor; they belong to their creators and the characters to their owners (Crypton Future Media for Hatsune Miku). They're here for personal, non-commercial use. If you made one and want it removed, open an issue.

### Miku Audio

Knobs and a selector for one sound output (the default one, or another picked with the ‹ › arrows on its label):

- **Sample rate:** **AUTO** follows the playback: the output switches to each song's own rate (44.1 kHz for CDs, 96 kHz for hi-res…), so nothing is resampled. Or a fixed rate, from the list the hardware accepts; everything is then converted to it.
- **Bit depth:** a sliding selector with the sample formats the hardware accepts (for example 16-bit and 32-bit): click one, or slide the highlight across.
- **Volume:** drag or scroll; click it to mute. This is the sound system's volume for that output.

Drag a knob up or down (or sideways), or scroll on it. Rate and bit depth are applied 1.5 s after you stop turning, as a WirePlumber rule in `~/.config/wireplumber/wireplumber.conf.d/95-miku-audio.conf`. It comes after your own rules, so it wins, and WirePlumber restarts to load it: **the sound pauses for about a second**. Delete that file and restart WirePlumber (`systemctl --user restart wireplumber`) to go back to your own settings.

Bluetooth, network and virtual outputs show only the volume knob: their rate and format aren't set by this kind of rule.

What a setting really does depends on the device: it shows the rates and formats the hardware reports, and below each knob, what it's running at now.

### Fan gauges

Set a gauge to **Shows: Fan speed** to watch any motherboard fan header. The **Fan** list shows only the fans spinning right now, plus "first spinning fan". Set the RPM that fills the dial, or let it use the fastest seen. Linux numbers fan headers but doesn't name them, so only the pump is recognized; give the fan a **Name** (CPU fan, front intake…) and the gauge shows it. It works for 4-pin PWM and 3-pin DC fans alike, since both report their speed; 2-pin fans have no speed wire and read 0. It only reads the speed, it doesn't change it. Like the pump, it needs a motherboard fan controller that Linux has a driver for (Nuvoton, ITE, Fintek, Winbond…, found on almost every desktop board); graphics-card fans and USB fan hubs aren't covered.

### AIO pump gauge (optional)

The pump gauge works with the pump on a motherboard fan header, on any board whose fan controller Linux has a driver for (Nuvoton `nct6775`, ITE `it87`, Fintek, Winbond…). It finds the pump on its own: the fastest-spinning fan header above 1500 RPM, since AIO pumps run much faster than fans. If it picks the wrong one, set **Pump on fan header** in the gauge's settings. Without such a chip the gauge just says "Pump not found". To control the pump without root, run once:

```bash
sudo bash extras/pump-setup.sh
```

This loads the fan controller's driver at boot and lets your user's group write to the pump header only (`pwmN` and `pwmN_enable`). It finds the header the same way; pass the number if you know it (`sudo bash extras/pump-setup.sh 7`). "Auto" restores the board's own fan mode, whatever it was. After that, scroll on the gauge to change the speed (±5 %), or right-click for **Quiet 50 % / Normal 70 % / Max 100 % / Auto (BIOS)**. The speed never goes below 50 %.

### Internet-only network gauges (optional)

By default the Download/Upload gauges count everything on the network card, including traffic that stays at home (a NAS, other PCs, the router or a Starlink dish). To count only traffic to and from the internet, run once:

```bash
sudo bash extras/internet-counter-setup.sh
```

This installs a small system service, `miku-netcount`. It keeps two nftables byte counters for traffic with addresses outside your local network, and writes them to `/run/miku-net/counters`. Local network here means private IPv4 ranges, carrier-grade NAT, link-local and multicast, unique-local IPv6, and your own IPv6 /64s. No packet is dropped, changed or logged. Then choose **Count: Internet only** in a gauge's settings. Remove it with `sudo bash extras/internet-counter-setup.sh --remove`.

With a VPN, traffic is counted twice: once inside the tunnel and once as the encrypted tunnel itself.

## Settings

Right-click a widget → **Configure…**

- **Miku Gauge:** what it shows (download, upload, pump or a fan), the pump's or fan's header, what to count (all traffic, or internet only once set up), "full at" (Mb/s), "empty below" (kb/s), log or linear scale, refresh interval (default 33 ms). On the desktop, it can also show a **dancing sticker** on its left or right (your choice). For download/upload the sticker appears above a set speed (default 5 Mb/s); for the pump, above a set pump % (default: always), dances faster as the gauge fills (10 % → 200 % speed), and changes every 60–240 s. It uses the same sticker folder as Miku Player. Its opacity and brightness can be adjusted.
- **Miku Visualizer:** what to visualize (all sound output, or only the playback selected in Miku Player), number of bars (auto fits the width), CAVA sensitivity (0 uses your cava setting), refresh interval, glide (lower is snappier, higher is softer), gradient colours, bar opacity, and a **dancing sticker** behind the bars. The sticker is full height and keeps its proportions, shows during playback (or, if you choose, only when music is playing), follows the playback speed, and changes every 60–240 s. Its opacity and brightness can be adjusted.
- **Miku Player:** box title, sticker folder, stickers on or off, sticker opacity and brightness. With several playbacks, the ‹ 1/3 › arrows switch between them (click the counter to go back to automatic)
- **Miku Fetch:** greeting text, colour swatches on or off
- **Miku Audio:** which output it controls (the default one, or a specific one), title, how long to wait after turning a knob before applying rate or bit depth

## miku-screen

`miku-screen <n>` moves the whole layout to screen *n* (numbered left to right) and scales it to that screen; `miku-screen next` cycles through screens. Miku Fetch has the same command as **Switch display** in its right-click menu.

## Performance

On a Ryzen 7 9800X3D with a 240 Hz monitor, with all widgets running and music playing: Plasma uses about 29 % of one core, `miku-gauged` about 4 % and cava about 1 %. That's roughly 2 % of the whole CPU. Setting the visualizer's glide to 1 ms saves about 6 % of a core, and the gauges' refresh interval can be raised for less.

## License

GPL-2.0-or-later. Hatsune Miku is a character of Crypton Future Media. This project is fan-made and is not affiliated with Crypton.
