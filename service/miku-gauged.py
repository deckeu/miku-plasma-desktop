#!/usr/bin/python3 -I
"""miku-gauged: tiny local data source for the Miku Gauge Plasma widget.

Samples the network counters (default-route interface) and the AIO pump every 33 ms and
serves the latest values as JSON on 127.0.0.1 only. It also lets the widget set the pump.

  GET  /state              -> {"iface", "down", "up" (bits/s, 1-second window), "pump": {...}}
  POST /pump/pct/<n>       -> manual pump speed, never below MIN_PCT
  POST /pump/auto          -> hand the pump back to the BIOS curve
  GET  /fetch              -> system info for the Miku Fetch widget (fastfetch data, every 10 s)
  GET  /bars?n=<count>     -> latest audio visualizer frame (cava, 0-1000 per bar). cava only
                              runs while a widget keeps asking; it stops 3 s after the last request.
"""
import collections, glob, json, os, pwd, re, select, urllib.parse, shutil, subprocess, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 47811
FRAME = 0.033
WINDOW = 1.0
CHIP, CH, MIN_PCT = "nct6799", 7, 50

_state = b"{}"
_fetch = b"[]"
_lock = threading.Lock()


def default_iface():
    try:
        for line in open("/proc/net/route").read().splitlines()[1:]:
            f = line.split()
            if f[1] == "00000000":
                return f[0]
    except OSError:
        pass
    return None


def counters(iface):
    try:
        b = f"/sys/class/net/{iface}/statistics/"
        return int(open(b + "rx_bytes").read()), int(open(b + "tx_bytes").read())
    except (OSError, ValueError, TypeError):
        return None


def hwmon():
    for n in glob.glob("/sys/class/hwmon/hwmon*/name"):
        try:
            if open(n).read().strip() == CHIP:
                return os.path.dirname(n)
        except OSError:
            pass
    return None


def rd(h, f):
    try:
        return int(open(f"{h}/{f}").read().strip())
    except (OSError, ValueError, TypeError):
        return None


def wr(h, f, v):
    try:
        with open(f"{h}/{f}", "w") as fh:
            fh.write(str(v))
        return True
    except OSError:
        return False


def pump_state(h):
    if not h:
        return None
    pwm, en, rpm = rd(h, f"pwm{CH}"), rd(h, f"pwm{CH}_enable"), rd(h, f"fan{CH}_input")
    return {"pct": round((pwm or 0) * 100 / 255), "auto": en != 1, "rpm": rpm or 0, "min": MIN_PCT,
            "writable": os.access(f"{h}/pwm{CH}", os.W_OK) and os.access(f"{h}/pwm{CH}_enable", os.W_OK)}


def sampler():
    global _state
    hist, iface, h, slow_at = collections.deque(), None, None, 0.0
    next_t = time.monotonic()
    while True:
        now = time.monotonic()
        if now >= slow_at:                       # once a second: re-check interface and chip
            slow_at = now + 1.0
            new_if = default_iface()
            if new_if != iface:
                iface = new_if; hist.clear()
            h = h or hwmon()
        c = counters(iface) if iface else None
        if c:
            hist.append((now, c[0], c[1]))
            while len(hist) > 2 and now - hist[0][0] > WINDOW:
                hist.popleft()
        else:
            hist.clear()
        down = up = 0.0
        if len(hist) >= 2:
            dt = max(hist[-1][0] - hist[0][0], 1e-3)
            down = max(0, hist[-1][1] - hist[0][1]) * 8 / dt
            up = max(0, hist[-1][2] - hist[0][2]) * 8 / dt
        data = json.dumps({"iface": iface, "down": round(down), "up": round(up),
                           "pump": pump_state(h)}, separators=(",", ":")).encode()
        with _lock:
            _state = data
        next_t += FRAME
        delay = next_t - time.monotonic()
        if delay > 0:
            time.sleep(delay)
        else:
            next_t = time.monotonic()


# ---------------------------------------------------------------- system info (Miku Fetch)
FF_LAYOUT = os.path.expanduser("~/.config/fastfetch/config.jsonc")      # labels + icons
FF_DATA = os.path.expanduser("~/.config/miku-desktop/fetch-data.jsonc")  # what to query
SECTIONS = [("SYSTEM", ["os", "kernel", "uptime", "packages"]),
            ("SOFTWARE", ["de", "wm", "shell"]),
            ("HARDWARE", ["cpu", "gpu", "memory", "disk"])]


def ff_labels():
    """Key labels (with their Nerd Font icons) from the user's fastfetch config."""
    labels = {}
    try:
        txt = re.sub(r"^\s*//.*$", "", open(FF_LAYOUT).read(), flags=re.M)
        for m in json.loads(txt).get("modules", []):
            if isinstance(m, dict) and "key" in m:
                labels[m["type"].lower()] = m["key"]
    except (OSError, ValueError):
        pass
    return labels


def size(b, unit="GiB"):
    div = {"GiB": 1 << 30, "TiB": 1 << 40}[unit]
    return f"{b / div:.2f} {unit}"


def uptime(sec):
    d, r = divmod(int(sec), 86400); h, r = divmod(r, 3600); m = r // 60
    parts = []
    if d: parts.append(f"{d} day" + ("s" if d != 1 else ""))
    if h: parts.append(f"{h} hour" + ("s" if h != 1 else ""))
    if m or not parts: parts.append(f"{m} min" + ("s" if m != 1 else ""))
    return ", ".join(parts)


def shell_text():
    try:
        sh = pwd.getpwuid(os.getuid()).pw_shell
        name = os.path.basename(sh)
        out = subprocess.run([sh, "--version"], capture_output=True, text=True, timeout=2).stdout
        m = re.search(r"(\d+\.\d+(\.\d+)?)", out)
        return f"{name} {m.group(1)}" if m else name
    except Exception:
        return None


def fetch_info(shell):
    try:
        out = subprocess.run(["/usr/bin/fastfetch", "-c", FF_DATA, "--format", "json"],
                             capture_output=True, text=True, timeout=10).stdout
        mods = {m["type"].lower(): m.get("result") for m in json.loads(out) if "result" in m}
    except Exception:
        return None
    v = {}
    try:
        o = mods.get("os") or {}
        v["os"] = f'{o.get("prettyName") or o.get("name")} {o.get("versionID", "")} ({o.get("variant") or "Linux"})'.strip()
        v["kernel"] = (mods.get("kernel") or {}).get("release")
        v["uptime"] = uptime((mods.get("uptime") or {}).get("uptime", 0) / 1000)
        pk = mods.get("packages") or {}
        names = [("appimage", "appimage"), ("brew", "brew"), ("brewCask", "brew-cask"),
                 ("flatpakSystem", "flatpak"), ("flatpakUser", "flatpak-user"), ("rpm", "rpm")]
        v["packages"] = ", ".join(f"{pk[k]} ({n})" for k, n in names if pk.get(k))
        de = mods.get("de") or {}
        v["de"] = f'{de.get("prettyName", "")} {de.get("version", "")}'.strip()
        wm = mods.get("wm") or {}
        v["wm"] = f'{wm.get("prettyName", "")} ({wm.get("protocolName", "")})' if wm else None
        v["shell"] = shell
        c = mods.get("cpu") or {}
        f = (c.get("frequency") or {}).get("max")
        v["cpu"] = f'{c.get("cpu")} ({(c.get("cores") or {}).get("logical")})' + (f" @ {f / 1000:.2f} GHz" if f else "")
        v["gpu"] = [f'{g.get("vendor", "")} {g.get("name", "")} [{g.get("type", "")}]'.strip()
                    for g in (mods.get("gpu") or [])]
        mem = mods.get("memory") or {}
        if mem.get("total"):
            v["memory"] = f'{size(mem["used"])} / {size(mem["total"])} ({round(mem["used"] * 100 / mem["total"])}%)'
            v["memory_pct"] = mem["used"] / mem["total"]
        disks = mods.get("disk") or [{}]
        # Prefer the disk holding home folders (/var/home on Fedora Atomic, /home elsewhere), else /.
        rank = {"/var/home": 0, "/home": 1, "/": 2}
        dk = sorted(disks, key=lambda d: rank.get(d.get("mountpoint"), 9))[0]
        b = dk.get("bytes") or {}
        if b.get("total"):
            v["disk"] = f'{size(b["used"], "TiB")} / {size(b["total"], "TiB")} ({round(b["used"] * 100 / b["total"])}%) - {dk.get("filesystem", "")}'
            v["disk_pct"] = b["used"] / b["total"]
    except Exception:
        pass
    labels = ff_labels()
    sections = []
    for title, keys in SECTIONS:
        rows = []
        for k in keys:
            val = v.get(k)
            if not val:
                continue
            label = labels.get(k, k.upper() if k in ("os", "de", "wm", "cpu") else k.capitalize())
            if k == "wm" and "wm" not in labels:
                label = " WM"
            for i, item in enumerate(val if isinstance(val, list) else [val]):
                rows.append({"key": label, "value": item, "pct": v.get(k + "_pct")})
        sections.append({"title": title, "rows": rows})
    return sections


def fetcher():
    global _fetch
    shell = shell_text()
    while True:
        info = fetch_info(shell)
        if info is not None:
            data = json.dumps(info, ensure_ascii=False, separators=(",", ":")).encode()
            with _lock:
                _fetch = data
        time.sleep(10)


# ---------------------------------------------------------------- audio bars (Miku Visualizer)
CAVA = shutil.which("cava") or "/home/linuxbrew/.linuxbrew/bin/cava"
CAVA_CONF = os.path.expanduser("~/.cache/miku-desktop/cava-raw.conf")
_bars = b"[]"
_bars_want = {"n": 0, "at": 0.0, "src": "all"}   # src: all output, or only the selected playback
_bars_target = {"source": "auto"}                 # "auto" (everything) or one PipeWire stream's serial


def cava_conf(n, source="auto"):
    """Same feel as the terminal visualizer (~/.config/cava/config), but raw numbers out."""
    os.makedirs(os.path.dirname(CAVA_CONF), exist_ok=True)
    sens, noise = 110, 77
    try:   # follow the user's sensitivity / smoothing if they change the main cava config
        txt = open(os.path.expanduser("~/.config/cava/config")).read()
        m = re.search(r"^\s*sensitivity\s*=\s*(\d+)", txt, re.M); sens = int(m.group(1)) if m else sens
        m = re.search(r"^\s*noise_reduction\s*=\s*(\d+)", txt, re.M); noise = int(m.group(1)) if m else noise
    except OSError:
        pass
    open(CAVA_CONF, "w").write(f"""[general]
framerate = 60
bars = {n}
sensitivity = {sens}
[input]
{"method = pulse" if source == "auto" else "method = pipewire"}
source = {source}
[output]
method = raw
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = 1000
bar_delimiter = 59
frame_delimiter = 10
[smoothing]
noise_reduction = {noise}
""")


def bars_worker():
    global _bars
    proc, running_n, running_src, buf, last_data = None, 0, "", b"", 0.0
    while True:
        want_n, idle = _bars_want["n"], time.monotonic() - _bars_want["at"] > 3
        want_src = _bars_target["source"] if _bars_want["src"] == "selected" else "auto"
        if proc and (idle or want_n != running_n or want_src != running_src or proc.poll() is not None):
            proc.kill(); proc.wait(); proc = None
            with _lock:
                _bars = b"[]"
        if not proc and not idle and want_n > 0:
            cava_conf(want_n, want_src)
            proc = subprocess.Popen([CAVA, "-p", CAVA_CONF], stdout=subprocess.PIPE,
                                    stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
            running_n, running_src, buf, last_data = want_n, want_src, b"", time.monotonic()
        if not proc:
            time.sleep(0.2)
            continue
        # A single stream goes quiet (no frames at all) when it pauses, so wait with a timeout
        # instead of blocking; after half a second without frames the bars drop to zero.
        r, _, _ = select.select([proc.stdout], [], [], 0.2)
        if not r:
            if time.monotonic() - last_data > 0.5:
                with _lock:
                    _bars = ("[" + ",".join(["0"] * running_n) + "]").encode()
            continue
        chunk = os.read(proc.stdout.fileno(), 65536)
        if not chunk:
            continue
        last_data = time.monotonic()
        buf += chunk
        *frames, buf = buf.split(b"\n")    # one frame per line, at 60 fps; keep the newest
        frames = [f for f in frames if f.strip()]
        if not frames:
            continue
        vals = frames[-1].decode(errors="ignore").strip().rstrip(";")
        with _lock:
            _bars = ("[" + vals.replace(";", ",") + "]").encode()


# Which PipeWire stream belongs to the playback selected in Miku Player? Browser tabs are
# matched by tab title (the browser's own media entry uses the tab title, and every tab is its
# own stream named after it); apps by their name (tidal-hifi, spotify…). No match → all output.
def _streams():
    try:
        objs = json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=3).stdout)
    except Exception:
        return []
    out = []
    for o in objs:
        info = o.get("info") or {}
        pr = info.get("props") or {}
        if pr.get("media.class") != "Stream/Output/Audio":
            continue
        clean = lambda v: re.sub(r"[\u200e\u200f\u202a-\u202e]", "", str(v or "")).replace("\xa0", " ").strip()
        fmt = ((info.get("params") or {}).get("Format") or [{}])[0]
        out.append({"serial": str(pr.get("object.serial") or o.get("id")), "state": info.get("state"),
                    "format": fmt.get("format") or "", "rate": fmt.get("rate") or 0,
                    "name": clean(pr.get("media.name")),
                    "app": " ".join(clean(pr.get(k)).lower() for k in ("application.name", "node.name", "application.process.binary"))})
    return out


def _resolve_target(title=None):
    st = _find_stream(_selected["title"] if title is None else title)
    return st["serial"] if st else "auto"


def _find_stream(title):
    if not title:
        return None
    ps = _players()
    chosen = [p for p in ps if p["title"] == title or (len(title) > 3 and title in p["title"])]
    if not chosen:
        return None
    urls = {p["url"] for p in chosen if p["url"]}
    titles = {p["title"] for p in ps if p["title"] and (p in chosen or (p["url"] and p["url"] in urls))}
    apps = set()
    for p in chosen:
        apps.add(p["bus"].split("org.mpris.MediaPlayer2.", 1)[-1].split(".")[0].lower())
        apps.add(p["identity"].lower())
    norm = lambda t: re.sub(r"[\u200e\u200f\u202a-\u202e]", "", t).replace("\xa0", " ").strip().lower()
    titles = {norm(t) for t in titles if len(norm(t)) > 3}
    streams = sorted(_streams(), key=lambda st: st["state"] != "running")      # running first
    for st in streams:                                   # browser tab: by title
        n = st["name"].lower()
        if n and any(n == t or t in n or n in t for t in titles):
            return st
    browsers = ("firefox", "chrom", "brave", "vivaldi", "opera", "edge", "librewolf", "zen")
    for st in streams:                                   # app: by name (not browsers: tabs differ)
        if any(b in st["app"] for b in browsers):
            continue
        if any(a and len(a) > 2 and (a in st["app"] or st["app"].split(" ")[0] in a) for a in apps):
            return st
    return None


# GET /media/format?title=…  →  {"rate", "bits", "float", "codec"} of the playback.
# By default: what its app hands to the sound system (its PipeWire stream; browsers and most apps
# send 32-bit float whatever the source is, and no codec is known). TIDAL reports its own quality
# tier, which says what the track really is, so that wins for bit depth and codec:
#   Low → AAC (lossy), High → FLAC 16-bit 44.1 kHz, Max → FLAC up to 24-bit (rate from the stream).
_FMT_BITS = {"S16": (16, False), "S24": (24, False), "S24_32": (24, False), "S32": (32, False),
             "F32": (32, True), "F64": (64, True), "U8": (8, False)}
_TIDAL_TIERS = {"low": {"codec": "AAC", "bits": 0},
                "high": {"codec": "FLAC", "bits": 16, "rate": 44100},
                "lossless": {"codec": "FLAC", "bits": 16, "rate": 44100},
                "max": {"codec": "FLAC", "bits": 24},
                "hi_res": {"codec": "FLAC", "bits": 24},
                "hi_res_lossless": {"codec": "FLAC", "bits": 24}}
_format_cache = {}


def media_format(title):
    st = _find_stream(title)
    res = {"rate": 0, "bits": 0, "float": False, "codec": ""}
    if st and st["rate"]:
        f = re.sub(r"(LE|BE|P)$", "", st["format"].upper())
        bits, flt = _FMT_BITS.get(f, (0, False))
        res.update(rate=st["rate"], bits=bits, float=flt)
    elif title in _format_cache:          # paused: the stream may be gone, keep the last reading
        res.update({k: _format_cache[title][k] for k in ("rate", "bits", "float")})
    for p in _players():
        if p["title"] == title or (len(title) > 3 and title in p["title"]):
            t = _TIDAL_TIERS.get(p.get("quality", "").lower())
            if t:
                res.update(codec=t["codec"], bits=t["bits"], float=False)
                if t.get("rate"):
                    res["rate"] = t["rate"]
                break
    if res["rate"]:
        _format_cache[title] = res
        if len(_format_cache) > 200:
            _format_cache.pop(next(iter(_format_cache)))
    return res


def target_worker():
    while True:
        busy = _bars_want["src"] == "selected" and time.monotonic() - _bars_want["at"] <= 3
        if busy:
            try:
                _bars_target["source"] = _resolve_target()
            except Exception:
                _bars_target["source"] = "auto"
        time.sleep(1.0 if busy else 0.5)


# ---------------------------------------------------------------- song or video?
# GET /media?title=<track>  →  {"music": true|false, "why": "..."}
# Finds the MPRIS player playing that title, then decides:
#   music services by web address (YouTube Music, Apple Music, Spotify...) → song;
#   YouTube videos → YouTube's own category for that video ("Music" or not), fetched once;
#   everything else → clues in the title/channel/length, or the app being a music player.
MUSIC_HOSTS = ("music.youtube.com", "music.apple.com", "spotify.com", "soundcloud.com",
               "bandcamp.com", "deezer.com", "tidal.com", "music.amazon.", "pandora.com")
MUSIC_APPS = ("elisa", "strawberry", "rhythmbox", "clementine", "amarok", "lollypop", "audacious",
              "cmus", "mpd", "cider", "spotify", "tauon", "quod libet", "deadbeef", "juk",
              "g4music", "gapless", "amberol", "harmonoid", "musicpod", "tidal", "deezer")
SONG_TITLE = re.compile(r"official\s*(music\s*)?(video|audio|visuali[sz]er|lyric)|\blyrics?\b|\(audio\)|"
                        r"\bft\.|\bfeat\.|\bremix\b|\bcover\b|\bacoustic\b|\binstrumental\b|\bkaraoke\b|"
                        r"\bm/?v\b|\bost\b|\bopening\b|\bending\b|\bvocaloid\b|\bnightcore\b", re.I)
SONG_CHANNEL = re.compile(r"(-\s*topic|vevo|records|music|official)$", re.I)
_media_cache = {}


def _players():
    out = []
    try:
        names = subprocess.run(["busctl", "--user", "list", "--no-legend"], capture_output=True,
                               text=True, timeout=3).stdout.split()
    except Exception:
        return out
    for n in names:
        if not n.startswith("org.mpris.MediaPlayer2."):
            continue
        def prop(iface, p):
            try:
                r = subprocess.run(["busctl", "--user", "-j", "get-property", n, "/org/mpris/MediaPlayer2",
                                    iface, p], capture_output=True, text=True, timeout=3)
                return json.loads(r.stdout)["data"]
            except Exception:
                return None
        md = prop("org.mpris.MediaPlayer2.Player", "Metadata") or {}
        g = lambda k: (md.get(k) or {}).get("data")
        artist = g("xesam:artist")
        out.append({"bus": n, "quality": str(g("custom:audioQuality.quality") or ""),
                    "title": str(g("xesam:title") or ""), "url": str(g("xesam:url") or ""),
                    "artist": ", ".join(artist) if isinstance(artist, list) else str(artist or ""),
                    "length": int(g("mpris:length") or 0),
                    "identity": str(prop("org.mpris.MediaPlayer2", "Identity") or ""),
                    "status": str(prop("org.mpris.MediaPlayer2.Player", "PlaybackStatus") or "")})
    return out


def _youtube_category(vid):
    try:
        r = subprocess.run(["curl", "-s", "-m", "8", "-A", "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0",
                            "-H", "Accept-Language: en", "-b", "SOCS=CAI",
                            "https://www.youtube.com/watch?v=" + vid], capture_output=True, text=True, timeout=10)
        m = re.search(r'"category":"([^"]*)"', r.stdout)
        return m.group(1) if m else None
    except Exception:
        return None


def _clues(p):
    t, a, sec = p["title"], p["artist"], p["length"] / 1e6
    if SONG_TITLE.search(t) or SONG_TITLE.search(a):
        return True, "title"
    if a and SONG_CHANNEL.search(a.strip()):
        return True, "channel"
    if re.search(r"\S\s+[-–—]\s+\S", t) and 60 <= sec <= 480:
        return True, "Artist - Song, song length"
    return False, "no song clues"


def media_kind(title):
    ps = _players()
    pick = None
    for p in ps:                                    # the player showing this title, richest first
        if title and (p["title"] == title or title in p["title"]):
            if pick is None or (p["url"] and not pick["url"]) or (p["length"] and not pick["length"]):
                pick = p
    if pick is None:
        pick = next((p for p in ps if p["status"] == "Playing"), None)
    if pick is None:
        return {"music": None, "why": "no player"}
    return _decide(pick)


def _decide(pick):
    key = pick["url"] or (pick["identity"] + "\x01" + pick["title"])
    if key in _media_cache:
        return _media_cache[key]
    url, ident = pick["url"], pick["identity"].lower()
    m = re.match(r"^[a-z]+://([^/:?#]+)(/[^?#]*)?", url, re.I)
    host = m.group(1).lower() if m else ""
    path = (m.group(2) or "") if m else ""
    res = None
    if host:
        if any(host == h or host.endswith("." + h) or (h.endswith(".") and h in host) for h in MUSIC_HOSTS):
            podcast = "spotify.com" in host and ("/episode/" in path or "/show/" in path)
            res = {"music": not podcast, "why": "podcast" if podcast else "music service"}
        elif host.endswith("youtube.com") or host == "youtu.be":
            vid = re.search(r"[?&]v=([\w-]{6,})", url) or re.search(r"youtu\.be/([\w-]{6,})", url) \
                  or re.search(r"/shorts/([\w-]{6,})", url)
            cat = _youtube_category(vid.group(1)) if vid else None
            if cat:
                res = {"music": cat == "Music", "why": "YouTube category: " + cat}
    elif any(a in ident for a in MUSIC_APPS):
        res = {"music": True, "why": "music app"}
    if res is None:
        music, why = _clues(pick)
        res = {"music": music, "why": why}
    _media_cache[key] = res
    if len(_media_cache) > 500:
        _media_cache.pop(next(iter(_media_cache)))
    return res


# The playback chosen in Miku Player (auto or by its arrows), so the visualizer can follow it.
_selected = {"title": "", "pinned": False}


def media_playing():
    """Is music playing on any player right now? Music has priority: one music player is
    enough, even with a video playing at the same time."""
    for p in _players():
        if p["status"] == "Playing":
            r = _decide(p)
            if r.get("music"):
                return {"music": True, "title": p["title"], "why": r["why"]}
    return {"music": False, "title": "", "why": "no music playing"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"                # keep-alive: the widget reuses one connection
    # Send each reply at once. Without this, headers and body go out as two small packets
    # and the kernel delays the second by ~40 ms (Nagle + delayed ACK), capping updates at ~24/s.
    disable_nagle_algorithm = True

    def _send(self, code, body=b"{}"):
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith("/bars"):
            m = re.search(r"[?&]n=(\d+)", self.path)
            _bars_want["n"] = max(2, min(256, int(m.group(1)))) if m else (_bars_want["n"] or 32)
            _bars_want["at"] = time.monotonic()
            _bars_want["src"] = "selected" if re.search(r"[?&]src=selected\b", self.path) else "all"
            with _lock:
                body = _bars
            self._send(200, body)
            return
        if self.path.startswith("/media/selected"):
            self._send(200, json.dumps(dict(_selected, stream=_bars_target["source"],
                                            bars=_bars_want["src"])).encode())
            return
        if self.path.startswith("/media/format"):
            m = re.search(r"[?&]title=([^&]*)", self.path)
            self._send(200, json.dumps(media_format(urllib.parse.unquote(m.group(1)) if m else "")).encode())
            return
        if self.path.startswith("/media/playing"):
            self._send(200, json.dumps(media_playing()).encode())
            return
        if self.path.startswith("/media"):
            m = re.search(r"[?&]title=([^&]*)", self.path)
            title = urllib.parse.unquote(m.group(1)) if m else ""
            self._send(200, json.dumps(media_kind(title)).encode())
            return
        if self.path in ("/state", "/fetch"):
            with _lock:
                body = _state if self.path == "/state" else _fetch
            self._send(200, body)
        else:
            self._send(404)

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(min(n, 65536)) if n else b""
        if self.path == "/media/select":
            try:
                d = json.loads(raw or b"{}")
                _selected["title"] = str(d.get("title") or "")[:500]
                _selected["pinned"] = bool(d.get("pinned"))
                self._send(200, b'{"ok": true}')
            except Exception:
                self._send(400, b'{"ok": false}')
            return
        h = hwmon()
        parts = self.path.strip("/").split("/")
        ok = False
        if h and parts[:2] == ["pump", "pct"] and len(parts) == 3 and parts[2].isdigit():
            pct = max(MIN_PCT, min(100, int(parts[2])))
            ok = wr(h, f"pwm{CH}_enable", 1) and wr(h, f"pwm{CH}", round(pct * 255 / 100))
        elif h and parts == ["pump", "auto"]:
            ok = wr(h, f"pwm{CH}_enable", 5)
        self._send(200 if ok else 403, json.dumps({"ok": ok}).encode())

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    threading.Thread(target=sampler, daemon=True).start()
    threading.Thread(target=fetcher, daemon=True).start()
    threading.Thread(target=bars_worker, daemon=True).start()
    threading.Thread(target=target_worker, daemon=True).start()
    ThreadingHTTPServer.daemon_threads = True
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
