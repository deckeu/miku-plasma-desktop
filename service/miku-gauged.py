#!/usr/bin/python3 -I
"""miku-gauged: tiny local data source for the Miku Gauge Plasma widget.

Samples the network counters (default-route interface) and the AIO pump every 33 ms and
serves the latest values as JSON on 127.0.0.1 only. It also lets the widget set the pump.

  GET  /state              -> {"iface", "down", "up" (bits/s, 1-second window), "pump": {...},
                               "fans": {"<header>": {"rpm", "pct", "auto", "role"}} for every header}
  POST /pump/pct/<n>       -> manual pump speed, never below MIN_PCT
  POST /pump/auto          -> hand the pump back to the BIOS curve
  POST /pump/channel/<n>   -> which fan header the pump is on (1-7; 0 = detect: the fastest one)
  GET  /fetch              -> system info for the Miku Fetch widget (fastfetch data, every 10 s)
  GET  /audio              -> audio outputs: volume, rate/format now, supported rates/formats
  POST /audio/volume       -> {"name", "pct"} or {"name", "mute": "toggle"}
  POST /audio/config       -> {"name", "rate": "auto"|<Hz>, "format"}  WirePlumber rule + restart
  GET  /bars?n=<count>     -> latest audio visualizer frame (cava, 0-1000 per bar); optional
                              &src=selected, &sens=<%>, &id=<widget>. Widgets asking for the same
                              bars share one cava; it stops 3 s after the last request.

Every POST needs the header "X-Miku: 1". The widgets send it; a web page open in a browser can't
add it to a request to this PC, so no site can change the pump, the playback or the audio.
"""
import collections, glob, json, os, pwd, re, select, urllib.parse, shutil, subprocess, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 47811
FRAME = 0.033
WINDOW = 1.0
MIN_PCT = 50
# Fans and pump: the motherboard's fan controller, whichever one Linux has a driver for (Nuvoton
# nct67xx, ITE it87xx, Fintek, Winbond, ...): the hwmon device with fan speed inputs and fan
# outputs that isn't a graphics card. The pump header is a setting of the pump gauge; on "detect"
# it is the fastest-spinning header above 1500 RPM (AIO pumps run much faster than fans).
PUMP_CONF = os.path.expanduser("~/.config/miku-desktop/pump.json")
SUPERIO_RE = re.compile(r"^(nct\d|it\d|f7\d|f8\d|w83)")         # the usual board chips: tried first
NOT_BOARD = {"amdgpu", "radeon", "nouveau", "nvidia", "i915", "xe"}  # graphics cards have fans too
PUMP_MIN_RPM = 1500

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


# Internet-only totals, kept by the optional root helper miku-netcount (extras/internet-counter-
# setup.sh): bytes exchanged with addresses outside the local network. None when not installed
# or not running (the file is rewritten ten times a second; older than 2 s counts as stopped).
NETCOUNT = "/run/miku-net/counters"


def internet_counters():
    try:
        if time.time() - os.stat(NETCOUNT).st_mtime > 2:
            return None
        rx, tx = open(NETCOUNT).read().split()[:2]
        return int(rx), int(tx)
    except (OSError, ValueError):
        return None


def hwmon():
    found = []
    for n in sorted(glob.glob("/sys/class/hwmon/hwmon*/name")):
        try:
            name, d = open(n).read().strip(), os.path.dirname(n)
        except OSError:
            continue
        if name in NOT_BOARD or not glob.glob(f"{d}/fan*_input") or not glob.glob(f"{d}/pwm[0-9]*"):
            continue
        found.append((0 if SUPERIO_RE.match(name) else 1, d))
    return min(found)[1] if found else None


def _pump_conf():
    try:
        return json.load(open(PUMP_CONF))
    except (OSError, ValueError):
        return {}


def _save_pump_conf(**kv):
    c = _pump_conf()
    c.update(kv)
    os.makedirs(os.path.dirname(PUMP_CONF), exist_ok=True)
    tmp = PUMP_CONF + ".tmp"
    json.dump(c, open(tmp, "w"))
    os.replace(tmp, PUMP_CONF)


_detected = {"ch": 0}


def pump_channel(h):
    """The pump's header number, or 0 if there is no pump."""
    ch = int(_pump_conf().get("channel") or 0)
    if ch:
        return ch if os.path.exists(f"{h}/pwm{ch}") else 0
    if _detected["ch"] and os.path.exists(f"{h}/pwm{_detected['ch']}"):
        return _detected["ch"]                     # found once: keep it (it may slow down later)
    best, best_rpm = 0, PUMP_MIN_RPM
    for f in glob.glob(f"{h}/fan*_input"):
        m = re.search(r"fan(\d+)_input$", f)
        rpm = rd(h, os.path.basename(f))
        if m and rpm and rpm >= best_rpm and os.path.exists(f"{h}/pwm{m.group(1)}"):
            best, best_rpm = int(m.group(1)), rpm
    _detected["ch"] = best
    return best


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
    ch = pump_channel(h)
    if not ch:
        return None
    pwm, en, rpm = rd(h, f"pwm{ch}"), rd(h, f"pwm{ch}_enable"), rd(h, f"fan{ch}_input")
    # Remember the board's own automatic mode (it differs between chips), to restore it on "Auto".
    if en not in (None, 0, 1) and _pump_conf().get(f"bios_mode_{ch}") != en:
        _save_pump_conf(**{f"bios_mode_{ch}": en})
    return {"pct": round((pwm or 0) * 100 / 255), "auto": en != 1, "rpm": rpm or 0, "min": MIN_PCT,
            "channel": ch, "chip": open(f"{h}/name").read().strip(),
            "detected": not int(_pump_conf().get("channel") or 0),
            "writable": os.access(f"{h}/pwm{ch}", os.W_OK) and os.access(f"{h}/pwm{ch}_enable", os.W_OK)}


def fan_roles(h):
    """{header: role}. Linux doesn't name fan headers, so the only one known is the pump."""
    ch = pump_channel(h)
    return {ch: "AIO pump"} if ch else {}


def fans_state(h):
    """Every fan header of the chip: speed from the tach wire (PWM or DC fans alike; 0 = nothing
    connected, or a 2-pin fan without a speed wire) and the duty the chip drives it with."""
    if not h:
        return None
    out = {}
    roles = fan_roles(h)
    for f in glob.glob(f"{h}/fan*_input"):
        m = re.search(r"fan(\d+)_input$", f)
        if not m:
            continue
        i = m.group(1)
        pwm, en = rd(h, f"pwm{i}"), rd(h, f"pwm{i}_enable")
        out[i] = {"rpm": rd(h, f"fan{i}_input") or 0,
                  "pct": None if pwm is None else round(pwm * 100 / 255),
                  "auto": en != 1,
                  "role": roles.get(int(i))}
    return out


def sampler():
    global _state
    hist, iface, h, slow_at = collections.deque(), None, None, 0.0
    ihist = collections.deque()                  # same, for the internet-only counters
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
        ic = internet_counters()
        if ic:
            if ihist and (ic[0] < ihist[-1][1] or ic[1] < ihist[-1][2]):
                ihist.clear()                    # helper restarted: counters began again at 0
            ihist.append((now, ic[0], ic[1]))
            while len(ihist) > 2 and now - ihist[0][0] > WINDOW:
                ihist.popleft()
        else:
            ihist.clear()
        inet = None
        if ic and len(ihist) >= 2:
            dt = max(ihist[-1][0] - ihist[0][0], 1e-3)
            inet = {"down": round(max(0, ihist[-1][1] - ihist[0][1]) * 8 / dt),
                    "up": round(max(0, ihist[-1][2] - ihist[0][2]) * 8 / dt)}
        down = up = 0.0
        if len(hist) >= 2:
            dt = max(hist[-1][0] - hist[0][0], 1e-3)
            down = max(0, hist[-1][1] - hist[0][1]) * 8 / dt
            up = max(0, hist[-1][2] - hist[0][2]) * 8 / dt
        data = json.dumps({"iface": iface, "down": round(down), "up": round(up), "inet": inet,
                           "pump": pump_state(h), "fans": fans_state(h)}, separators=(",", ":")).encode()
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
_bars_target = {"source": "auto"}                 # "auto" (everything) or one PipeWire stream's serial


def cava_conf(n, source="auto", path=None, sensitivity=0):
    """Same feel as the terminal visualizer (~/.config/cava/config), but raw numbers out."""
    os.makedirs(os.path.dirname(CAVA_CONF), exist_ok=True)
    sens, noise = 110, 77
    try:   # follow the user's sensitivity / smoothing if they change the main cava config
        txt = open(os.path.expanduser("~/.config/cava/config")).read()
        m = re.search(r"^\s*sensitivity\s*=\s*(\d+)", txt, re.M); sens = int(m.group(1)) if m else sens
        m = re.search(r"^\s*noise_reduction\s*=\s*(\d+)", txt, re.M); noise = int(m.group(1)) if m else noise
    except OSError:
        pass
    open(path or CAVA_CONF, "w").write(f"""[general]
framerate = 60
bars = {n + n % 2}
sensitivity = {sensitivity or sens}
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


# One analyzer per active analysis profile. Legacy clients need no widget ID.
_profiles = {}
_clients = {}
_profile_lock = threading.Lock()
_IDLE = 3.0


def _profile_request(query):
    params = urllib.parse.parse_qs(query)
    def number(name, default, low, high):
        value = params.get(name, [""])[0]
        return max(low, min(high, int(value))) if re.fullmatch(r"[0-9]{1,6}", value) else default
    n = number("n", 32, 2, 256)
    mode = "selected" if params.get("src") == ["selected"] else "all"
    key = (n, mode, number("sens", 0, 0, 1000))
    client = params.get("id", [""])[0]
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", client):
        client = key
    with _profile_lock:
        previous = _clients.get(client)
        if not previous and len(_clients) >= 128:
            return 503, b"[]"
        if key not in _profiles and len(_profiles) >= 16:
            return 503, b"[]"
        if previous and previous[0] != key:
            _profiles[previous[0]].clients.discard(client)
        if key not in _profiles:
            _profiles[key] = Spectrum(key)
        profile = _profiles[key]
        profile.clients.add(client)
        _clients[client] = (key, time.monotonic())
        return 200, profile.frame


def _selected_active():
    with _profile_lock:
        return any(key[1] == "selected" for key, at in _clients.values())


class Spectrum:
    def __init__(self, key):
        self.n, self.mode, self.sens = key
        self.path = f"{CAVA_CONF}.{self.mode}-{self.n}-{self.sens}"
        self.clients = set()
        self.silence = self.frame = json.dumps([0] * self.n).encode()
        self.proc = None
        self.retry = 0

    def stop(self):
        if self.proc:
            self.proc.kill()
            self.proc.wait()
            self.proc.stdout.close()
            self.proc = None
        self.frame = self.silence
        try:
            os.unlink(self.path)
        except FileNotFoundError:
            pass

    def update(self, now):
        target = _bars_target["source"] if self.mode == "selected" else "auto"
        if self.proc and (self.proc.poll() is not None or self.source != target):
            self.stop()
        if not self.proc and now >= self.retry:
            self.retry = now + 0.5
            self.source, self.buffer, self.last = target, b"", now
            cava_conf(self.n, target, self.path, self.sens)
            self.proc = subprocess.Popen([CAVA, "-p", self.path], stdout=subprocess.PIPE,
                                         stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        if self.proc and now - self.last > 0.5:
            self.frame = self.silence

    def read(self):
        chunk = os.read(self.proc.stdout.fileno(), 65536)
        if not chunk:
            self.stop()
            return
        *frames, self.buffer = (self.buffer + chunk).split(b"\n")
        if not frames:
            return
        values = frames[-1].strip().rstrip(b";").split(b";")
        if values and all(v.isdigit() and len(v) <= 5 for v in values):
            # Stereo CAVA requires even counts; resample back to the requested width.
            self.frame = json.dumps([int(values[i * len(values) // self.n]) for i in range(self.n)]).encode()
            self.last = time.monotonic()


def bars_worker():
    while True:
        now = time.monotonic()
        with _profile_lock:
            for client, (key, at) in list(_clients.items()):
                if now - at > _IDLE:
                    del _clients[client]
                    _profiles[key].clients.discard(client)
            stale = [_profiles.pop(k) for k in list(_profiles) if not _profiles[k].clients]
            active = list(_profiles.values())
        for profile in stale:
            profile.stop()
        readers = {}
        for profile in active:
            try:
                profile.update(now)
                if profile.proc:
                    readers[profile.proc.stdout] = profile
            except OSError:
                profile.stop()
        ready, _, _ = select.select(list(readers), [], [], 0.08)
        for pipe in ready:
            readers[pipe].read()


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
                    "rate": fmt.get("rate") or 0,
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


# GET /media/format?title=…  →  {"rate"}: the sample rate the playback's app hands to the
# sound system, read from its PipeWire stream. Only what the operating system reports is used
# (no service-specific information); the last reading is kept while the playback is paused.
_format_cache = {}


def media_format(title):
    st = _find_stream(title)
    if st and st["rate"]:
        res = {"rate": st["rate"]}
        _format_cache[title] = res
        if len(_format_cache) > 200:
            _format_cache.pop(next(iter(_format_cache)))
        return res
    return _format_cache.get(title, {"rate": 0})


def target_worker():
    while True:
        busy = _selected_active()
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
        out.append({"bus": n, "title": str(g("xesam:title") or ""), "url": str(g("xesam:url") or ""),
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


# ---- audio outputs (Miku Audio widget) ------------------------------------------------------
# Every PipeWire output (Audio/Sink) with its volume, the rate and sample format it runs at now,
# and what its hardware accepts. Rate and bit depth are set with a WirePlumber rule of our own
# (95-miku-audio.conf, after any rule of yours, so it wins) and a WirePlumber restart.
AUDIO_STATE = os.path.expanduser("~/.config/miku-desktop/audio.json")
AUDIO_RULES = os.path.expanduser("~/.config/wireplumber/wireplumber.conf.d/95-miku-audio.conf")
STD_RATES = [44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000]
# ALSA format names (as in /proc/asound) -> PipeWire names, and how to show them.
ALSA_TO_PW = {"S16_LE": "S16LE", "S24_3LE": "S24LE", "S24_LE": "S24_32LE", "S32_LE": "S32LE",
              "FLOAT_LE": "F32LE"}
PW_BITS = {"S16LE": "16-bit", "S24LE": "24-bit", "S24_32LE": "24-bit (32)", "S32LE": "32-bit",
           "F32LE": "32-bit float", "S16BE": "16-bit", "S24BE": "24-bit", "S32BE": "32-bit"}
_audio_lock = threading.Lock()


def _audio_conf():
    try:
        return json.load(open(AUDIO_STATE))
    except (OSError, ValueError):
        return {}


def _hw_caps(card, dev):
    """Rates and formats from the kernel's USB audio stream description, if there is one."""
    rates, fmts = set(), []
    for f in sorted(glob.glob(f"/proc/asound/card{card}/stream*")):
        try:
            txt = open(f).read().split("Capture:")[0]
        except OSError:
            continue
        for m in re.finditer(r"Format: (\S+)", txt):
            pw = ALSA_TO_PW.get(m.group(1))
            if pw and pw not in fmts:
                fmts.append(pw)
        for m in re.finditer(r"Rates: ([0-9, ]+)", txt):
            rates.update(int(r) for r in m.group(1).replace(" ", "").split(",") if r)
    return sorted(rates), fmts


def _choice_list(v):
    """A pw-dump format/rate choice: a value, or {"default", "alt1", ...} / {"min", "max"}."""
    if isinstance(v, dict):
        return v
    return {"default": v}


def audio_state():
    try:
        dump = json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=3).stdout)
    except Exception:
        return {"outputs": [], "error": "pw-dump failed"}
    default = ""
    for o in dump:
        if o.get("type") == "PipeWire:Interface:Metadata" and (o.get("props") or {}).get("metadata.name") == "default":
            for m in o.get("metadata") or []:
                if m.get("key") == "default.audio.sink":
                    default = (m.get("value") or {}).get("name", "")
    conf, outs = _audio_conf(), []
    for o in dump:
        info = o.get("info") or {}
        p = info.get("props") or {}
        if p.get("media.class") != "Audio/Sink":
            continue
        prm = info.get("params") or {}
        vol, mute = None, False
        for x in prm.get("Props") or []:
            if "channelVolumes" in x:
                cv = x["channelVolumes"]
                vol = round((sum(cv) / len(cv)) ** (1 / 3), 3) if cv else None   # same scale as wpctl
                mute = bool(x.get("mute"))
        now = (prm.get("Format") or [{}])[0] if prm.get("Format") else {}
        rates, fmts = [], []
        if p.get("alsa.card") is not None:
            rates, fmts = _hw_caps(p.get("alsa.card"), p.get("alsa.device"))
        if not rates or not fmts:            # not USB: what the device node offers
            for ef in prm.get("EnumFormat") or []:
                if ef.get("mediaSubtype") != "raw":
                    continue
                fc, rc = _choice_list(ef.get("format")), _choice_list(ef.get("rate"))
                if not fmts:
                    fmts = [v for k, v in fc.items() if k != "default" and v in PW_BITS] \
                        or ([fc["default"]] if fc.get("default") in PW_BITS else [])
                if not rates:
                    if "min" in rc and "max" in rc:
                        rates = [r for r in STD_RATES if rc["min"] <= r <= rc["max"]]
                    else:
                        rates = sorted({v for v in rc.values() if isinstance(v, int)})
        name = p.get("node.name", "")
        c = conf.get(name, {})
        outs.append({"serial": p.get("object.serial"), "id": o.get("id"), "name": name,
                     "desc": p.get("node.description") or p.get("node.nick") or name,
                     "default": name == default, "state": info.get("state"),
                     "volume": vol, "mute": mute,
                     "rate": now.get("rate"), "format": now.get("format"),
                     "rates": rates, "formats": fmts, "bits": {f: PW_BITS.get(f, f) for f in fmts},
                     "set_rate": c.get("rate", None), "set_format": c.get("format", None),
                     # what the output is configured to (by any rule, yours or ours): a fixed rate
                     # (0 = follows the playback) and a fixed format ("" = PipeWire's choice)
                     "fixed_rate": int(p.get("audio.rate") or 0), "fixed_format": p.get("audio.format") or "",
                     # the rule only reaches outputs made by WirePlumber's ALSA monitor: not Bluetooth
                     # (its codec decides), network or virtual outputs
                     "tunable": bool(p.get("api.alsa.path")), "managed": name in conf})
    return {"outputs": outs, "applying": _audio_lock.locked()}


def _write_audio_rules(conf):
    lines = ["# Written by Miku Audio (the audio widget). Delete this file to undo its settings.",
             "monitor.alsa.rules = ["]
    for name, c in sorted(conf.items()):
        props = []
        if c.get("rate") == "auto":
            rates = c.get("rates") or STD_RATES
            props += ["audio.rate = 0", "audio.allowed-rates = [ " + " ".join(map(str, rates)) + " ]"]
        elif isinstance(c.get("rate"), int):
            props += [f"audio.rate = {c['rate']}", f"audio.allowed-rates = [ {c['rate']} ]"]
        if c.get("format"):
            props.append(f'audio.format = "{c["format"]}"')
        if not props:
            continue
        lines += ["  {", f'    matches = [ {{ node.name = "{name}" }} ]',
                  "    actions = { update-props = {"] + [f"      {x}" for x in props] + ["    } }", "  }"]
    lines.append("]")
    os.makedirs(os.path.dirname(AUDIO_RULES), exist_ok=True)
    tmp = AUDIO_RULES + ".tmp"
    open(tmp, "w").write("\n".join(lines) + "\n")
    os.replace(tmp, AUDIO_RULES)


def audio_configure(name, rate, fmt):
    """rate: "auto" (follow the playback), a number, or None (leave it); fmt: a PipeWire format or None."""
    out = next((o for o in audio_state()["outputs"] if o["name"] == name), None)
    if not out or not out["tunable"]:
        return False
    if rate not in (None, "auto") and (not isinstance(rate, int) or rate not in out["rates"]):
        return False
    if fmt is not None and fmt not in out["formats"]:
        return False
    if not _audio_lock.acquire(blocking=False):
        return False
    try:
        conf = _audio_conf()
        c = conf.get(name, {})
        if rate is not None:
            c["rate"] = rate
            c["rates"] = out["rates"]
        if fmt is not None:
            c["format"] = fmt
        conf[name] = c
        tmp = AUDIO_STATE + ".tmp"
        os.makedirs(os.path.dirname(AUDIO_STATE), exist_ok=True)
        json.dump(conf, open(tmp, "w"))
        os.replace(tmp, AUDIO_STATE)
        _write_audio_rules(conf)
        # WirePlumber reads its rules at start: restart it (sound pauses for about a second;
        # volumes and the default output are kept by WirePlumber itself).
        subprocess.run(["systemctl", "--user", "restart", "wireplumber"], timeout=15)
        time.sleep(1.5)
        return True
    finally:
        _audio_lock.release()


def audio_volume(name, pct=None, mute=None):
    out = next((o for o in audio_state()["outputs"] if o["name"] == name), None)
    if not out:
        return False
    if pct is not None:
        r = subprocess.run(["wpctl", "set-volume", str(out["id"]), f"{max(0, min(100, pct)) / 100:.3f}"],
                           capture_output=True, timeout=3)
        return r.returncode == 0
    if mute is not None:
        r = subprocess.run(["wpctl", "set-mute", str(out["id"]), "toggle" if mute == "toggle" else str(int(bool(mute)))],
                           capture_output=True, timeout=3)
        return r.returncode == 0
    return False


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
            self._send(*_profile_request(self.path.partition("?")[2]))
            return
        if self.path.startswith("/media/selected"):
            self._send(200, json.dumps(dict(_selected, stream=_bars_target["source"],
                                            bars="selected" if _selected_active() else "all")).encode())
            return
        if self.path.startswith("/media/format"):
            m = re.search(r"[?&]title=([^&]*)", self.path)
            self._send(200, json.dumps(media_format(urllib.parse.unquote(m.group(1)) if m else "")).encode())
            return
        if self.path.startswith("/media/players"):
            self._send(200, json.dumps([{k: p[k] for k in ("title", "url", "artist")} for p in _players()]).encode())
            return
        if self.path.startswith("/media/playing"):
            self._send(200, json.dumps(media_playing()).encode())
            return
        if self.path.startswith("/media"):
            m = re.search(r"[?&]title=([^&]*)", self.path)
            title = urllib.parse.unquote(m.group(1)) if m else ""
            self._send(200, json.dumps(media_kind(title)).encode())
            return
        if self.path == "/audio":
            self._send(200, json.dumps(audio_state(), separators=(",", ":")).encode())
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
        if self.headers.get("X-Miku") != "1":      # see the note at the top
            self._send(403, b'{"ok": false, "error": "missing X-Miku header"}')
            return
        if self.path == "/media/select":
            try:
                d = json.loads(raw or b"{}")
                _selected["title"] = str(d.get("title") or "")[:500]
                _selected["pinned"] = bool(d.get("pinned"))
                self._send(200, b'{"ok": true}')
            except Exception:
                self._send(400, b'{"ok": false}')
            return
        if self.path.startswith("/audio/"):
            try:
                d = json.loads(raw or b"{}")
            except ValueError:
                d = {}
            ok = False
            if self.path == "/audio/volume":
                ok = audio_volume(str(d.get("name") or ""), pct=d.get("pct") if isinstance(d.get("pct"), (int, float)) else None,
                                  mute=d.get("mute"))
            elif self.path == "/audio/config":
                rate = d.get("rate")
                rate = rate if rate == "auto" else (int(rate) if isinstance(rate, (int, float)) else None)
                ok = audio_configure(str(d.get("name") or ""), rate, d.get("format") or None)
            self._send(200 if ok else 400, json.dumps({"ok": ok}).encode())
            return
        h = hwmon()
        parts = self.path.strip("/").split("/")
        ok = False
        ch = pump_channel(h) if h else 0
        if parts[:2] == ["pump", "channel"] and len(parts) == 3 and parts[2].isdigit():
            n = int(parts[2])
            ok = 0 <= n <= 16
            if ok:
                _save_pump_conf(channel=n)
                _detected["ch"] = 0
        elif ch and parts[:2] == ["pump", "pct"] and len(parts) == 3 and parts[2].isdigit():
            pct = max(MIN_PCT, min(100, int(parts[2])))
            ok = wr(h, f"pwm{ch}_enable", 1) and wr(h, f"pwm{ch}", round(pct * 255 / 100))
        elif ch and parts == ["pump", "auto"]:
            ok = wr(h, f"pwm{ch}_enable", int(_pump_conf().get(f"bios_mode_{ch}") or 5))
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
