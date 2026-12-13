import QtQuick
import QtQml
import QtQuick.Layouts
import QtQuick.Effects
import QtCore
import Qt.labs.folderlistmodel
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.private.mpris as Mpris
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

PlasmoidItem {
    id: root

    readonly property color teal: "#39c5bb"
    readonly property color pink: "#f17fa6"
    readonly property color dim: "#7896a0"
    readonly property color fg: "#d7f5f2"
    readonly property string mono: "Noto Sans Mono"
    readonly property string nerd: "Symbols Nerd Font Mono"

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground | PlasmaCore.Types.ConfigurableBackground
    preferredRepresentation: fullRepresentation

    // ---------------------------------------------------------------- player
    // Plasma's own player list: it already picks the active player and merges a browser tab
    // with Plasma Browser Integration's richer entry (title, artist, cover).
    Mpris.Mpris2Model { id: mpris }

    // Choose the player ourselves instead of Plasma's pick. A browser can show up twice for one
    // tab: its own entry (page title, no length, no cover) and Plasma Browser Integration's
    // (real length, position and artwork). Score every player and keep the richest:
    //   playing > paused, real timeline (≥ 30 s) > none, cover art > none.
    // On a tie the current choice stays, so the view doesn't flip between equal players.
    property var players: []
    Instantiator {
        model: mpris
        delegate: QtObject { required property var container }
        onObjectAdded: (i, o) => { if (o.container) root.players = root.players.concat([o.container]) }
        onObjectRemoved: (i, o) => { root.players = root.players.filter(function (c) { return c !== o.container }) }
    }
    function score(c) {
        if (!c) return -1
        var s = 0
        if (c.playbackStatus === Mpris.PlaybackStatus.Playing) s += 1000
        else if (c.playbackStatus === Mpris.PlaybackStatus.Paused) s += 300
        if (c.length >= 30e6) s += 100
        if (c.artUrl && c.artUrl.toString() !== "") s += 50
        if (c.track) s += 5
        return s
    }
    // ---- playbacks to choose from (the selector: ‹ 1/3 ›) ----
    // Entries for the same web page (a browser's own + Plasma Browser Integration's) count as
    // one playback; the richest of them is the one controlled. Others are one each.
    readonly property var groups: {
        var out = [], byKey = {}
        for (var i = 0; i < players.length; i++) {
            var c = players[i]
            if (!c) continue
            var u = urlOf(c)
            var key = u ? "url:" + u : "id:" + String(c.identity) + ":" + i
            if (byKey[key] === undefined) { byKey[key] = out.length; out.push({ key: key, rep: c }) }
            else if (score(c) > score(out[byKey[key]].rep)) out[byKey[key]].rep = c
        }
        return out
    }
    property string pinnedKey: ""          // set by the arrows; "" = choose automatically
    function groupIndexOf(c) {
        for (var i = 0; i < groups.length; i++) {
            if (groups[i].rep === c) return i
            if (c && urlOf(c) && groups[i].key === "url:" + urlOf(c)) return i
        }
        return -1
    }
    function step(d) {
        if (groups.length < 2) return
        var i = groupIndexOf(player)
        i = ((i < 0 ? 0 : i) + d + groups.length) % groups.length
        pinnedKey = groups[i].key
        pick()
    }
    function unpin() { pinnedKey = ""; pick() }

    property var player: null
    function pick() {
        if (pinnedKey !== "") {
            for (var g = 0; g < groups.length; g++)
                if (groups[g].key === pinnedKey) { player = groups[g].rep; return }
            pinnedKey = ""                  // the chosen playback is gone: back to automatic
        }
        var top = null, topScore = -1
        for (var i = 0; i < players.length; i++) {
            var sc = score(players[i])
            if (sc > topScore) { top = players[i]; topScore = sc }
        }
        if (player && players.indexOf(player) >= 0 && score(player) >= topScore) return   // keep on a tie
        player = top || mpris.currentPlayer || null
    }

    // Tell miku-gauged which playback is shown, so Miku Visualizer can follow the same one.
    readonly property string selectedTitle: hasPlayer ? String(player.track || "") : ""
    function shareSelection() {
        var x = new XMLHttpRequest()
        x.open("POST", "http://127.0.0.1:47811/media/select")
        x.setRequestHeader("Content-Type", "application/json")
        x.send(JSON.stringify({ title: selectedTitle, pinned: pinnedKey !== "" }))
    }
    onSelectedTitleChanged: { shareSelection(); formatText = ""; formatDelay.restart() }
    Timer { id: formatDelay; interval: 800; onTriggered: root.readFormat() }
    onPinnedKeyChanged: shareSelection()
    Timer { interval: 5000; repeat: true; running: true; onTriggered: root.shareSelection() }   // survives a service restart
    onPlayersChanged: pick()
    Timer { interval: 500; repeat: true; running: true; triggeredOnStart: true; onTriggered: root.pick() }
    readonly property bool hasPlayer: player !== null && player !== undefined
    readonly property bool playing: hasPlayer && player.playbackStatus === Mpris.PlaybackStatus.Playing
    // Playback speed (0.5×, 1×, 2×…). Players that don't report it count as 1×.
    readonly property real rate: hasPlayer && player.rate > 0 ? player.rate : 1
    // Nothing to show: no player at all, or one that is stopped with no track loaded.
    readonly property bool active: hasPlayer && (player.playbackStatus !== Mpris.PlaybackStatus.Stopped || !!player.track)
    readonly property string songKey: hasPlayer ? (info.track + "\u0001" + info.artist) : ""

    // ---- source: which service or app is playing ----
    // Plasma's player object has no page URL, so the widget asks D-Bus for every player's
    // metadata (title + URL) when the song changes and matches it by title. The URL tells
    // YouTube from Apple Music in a browser; without one, the app's own name is shown.
    P5Support.DataSource {
        id: busReader
        engine: "executable"
        connectedSources: []
        onNewData: (src, data) => {
            disconnectSource(src)
            var list = [], lines = String(data["stdout"] || "").split("\n")
            for (var i = 0; i < lines.length; i++) {
                try {
                    var m = JSON.parse(lines[i]).data
                    var g = function (k) { return m[k] ? m[k].data : "" }
                    var ar = g("xesam:artist")
                    list.push({ title: String(g("xesam:title") || ""), url: String(g("xesam:url") || ""),
                                artist: Array.isArray(ar) ? ar.join(", ") : String(ar || "") })
                } catch (e) {}
            }
            root.busEntries = list
        }
    }
    property var busEntries: []
    // The page address of a player, found by its title (browser titles may carry extras).
    function urlOf(c) {
        if (!c || !c.track) return ""
        var t = String(c.track)
        for (var i = 0; i < busEntries.length; i++)
            if (busEntries[i].url && (busEntries[i].title === t || busEntries[i].title.indexOf(t) >= 0 || t.indexOf(busEntries[i].title) >= 0))
                return busEntries[i].url
        return ""
    }
    readonly property string sourceUrl: hasPlayer ? urlOf(player) : ""

    // Some sites (Apple Music in Firefox) show up twice: the entry that is really playing has
    // only the page title, while a second entry for the same page has the song, artist and
    // cover. Show the song info from that second entry; controls still go to the playing one.
    readonly property var info: {
        if (!hasPlayer || String(player.artist || "") !== "") return player
        var u = urlOf(player)
        if (!u) return player
        for (var i = 0; i < players.length; i++) {
            var c = players[i]
            if (c && c !== player && String(c.artist || "") !== "" && c.track && urlOf(c) === u) return c
        }
        return player
    }
    readonly property url artUrl: !hasPlayer ? "" : (player.artUrl && player.artUrl.toString() !== "" ? player.artUrl : (info.artUrl || ""))
    function readSource() {
        busReader.connectSource("for n in $(busctl --user list --no-legend 2>/dev/null | awk '{print $1}' | grep '^org.mpris.MediaPlayer2\\.'); do "
            + "busctl --user -j get-property \"$n\" /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player Metadata 2>/dev/null; echo; done # " + Date.now())
    }
    Timer { id: sourceDelay; interval: 600; onTriggered: root.readSource() }   // let the metadata settle first
    Timer { interval: 3000; repeat: true; running: root.hasPlayer; onTriggered: { root.readSource(); root.readFormat() } }

    // Sample rate and bit depth the playback's app hands to the sound system (from miku-gauged,
    // which finds its PipeWire stream), plus TIDAL's quality tier. Shown after the service name.
    property string formatText: ""
    function readFormat() {
        if (!selectedTitle) { formatText = ""; return }
        var want = selectedTitle
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || want !== root.selectedTitle) return
            try {
                var f = JSON.parse(x.responseText), parts = []
                if (f.rate > 0) parts.push((f.rate % 1000 === 0 ? f.rate / 1000 : (f.rate / 1000).toFixed(1)) + " kHz")
                if (f.bits > 0) parts.push(f.bits + "-bit" + (f.float ? " float" : ""))
                if (f.codec) parts.push(f.codec)
                root.formatText = parts.join(" · ")
            } catch (e) { root.formatText = "" }
        }
        x.open("GET", "http://127.0.0.1:47811/media/format?title=" + encodeURIComponent(want))
        x.send()
    }
    readonly property string identity: hasPlayer ? String(player.identity || "") : ""
    onIdentityChanged: sourceDelay.restart()

    // Known services by web address, then known apps by name. Icons are Nerd Font glyphs.
    readonly property var source: {
        var host = ""
        var m = /^[a-z]+:\/\/([^\/:?#]+)/i.exec(sourceUrl)
        if (m) host = m[1].toLowerCase().replace(/^www\./, "").replace(/^m\./, "")
        function on(d) { return host === d || host.slice(-(d.length + 1)) === "." + d }
        if (on("music.youtube.com"))  return { name: "YouTube Music", icon: "\u{F05C3}" }
        if (on("youtube.com") || on("youtu.be")) return { name: "YouTube", icon: "\u{F05C3}" }
        if (on("music.apple.com"))    return { name: "Apple Music",   icon: "\u{F0035}" }
        if (on("spotify.com"))        return { name: "Spotify",       icon: "\u{F04C7}" }
        if (on("soundcloud.com"))     return { name: "SoundCloud",    icon: "\u{F04C1}" }
        if (on("twitch.tv"))          return { name: "Twitch",        icon: "\u{F0543}" }
        if (on("netflix.com"))        return { name: "Netflix",       icon: "\u{F0746}" }
        if (on("vimeo.com"))          return { name: "Vimeo",         icon: "\u{F0857}" }
        if (on("bandcamp.com"))       return { name: "Bandcamp",      icon: "\u{F2D5}" }
        if (on("deezer.com"))         return { name: "Deezer",        icon: "\u{F075A}" }
        if (on("tidal.com"))          return { name: "TIDAL",         icon: "\u{F075A}" }
        if (host && host !== "localhost") return { name: host,        icon: "\u{F059F}" }
        var id = identity, low = id.toLowerCase()
        if (low.indexOf("spotify") >= 0) return { name: "Spotify",    icon: "\u{F04C7}" }
        if (low.indexOf("cider") >= 0 || low.indexOf("apple music") >= 0) return { name: "Apple Music", icon: "\u{F0035}" }
        if (low.indexOf("firefox") >= 0) return { name: "Firefox",    icon: "\u{F0239}" }
        if (low.indexOf("chrom") >= 0)   return { name: id,           icon: "\u{F02AF}" }
        if (low.indexOf("vlc") >= 0)     return { name: "VLC",        icon: "\u{F057C}" }
        return { name: id || "Unknown", icon: "\u{F075A}" }
    }

    // ---- steady clock ----
    // Browser players often report 0/0 or a short looping chunk between real updates.
    // Real readings (length ≥ 30 s) re-anchor the clock; in between it keeps counting while
    // playing and holds while paused. A new song restarts at 0:00.
    property real clockPos: 0
    property real clockLen: 0
    property string clockSong: ""
    property real clockAt: 0
    function tick() {
        if (!hasPlayer) return
        player.updatePosition()
        var now = Date.now()
        if (songKey !== clockSong) { clockSong = songKey; clockPos = 0; clockLen = 0; clockAt = now }
        var p = player.position, l = player.length
        if (l >= 30e6 && p >= 0 && p <= l) { clockPos = p; clockLen = l }
        else if (playing) clockPos += (now - clockAt) * 1000 * rate
        clockAt = now
        if (clockLen > 0) clockPos = Math.min(clockPos, clockLen)
    }
    Timer { interval: 250; repeat: true; running: root.hasPlayer; triggeredOnStart: true; onTriggered: root.tick() }

    function fmt(us) {
        var s = Math.max(0, Math.floor(us / 1e6))
        var m = Math.floor(s / 60); s = s % 60
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

    // ---------------------------------------------------------------- stickers
    readonly property url stickerFolder: {
        var f = Plasmoid.configuration.stickerFolder
        var home = StandardPaths.writableLocation(StandardPaths.HomeLocation).toString()
        if (!f) return home + "/.config/miku-desktop/gifs"
        if (f.indexOf("~/") === 0) return home + f.slice(1)
        return f.indexOf("file://") === 0 ? f : "file://" + f
    }
    FolderListModel {
        id: stickers
        folder: root.stickerFolder
        nameFilters: ["*.gif"]
        showDirs: false
        onCountChanged: if (root.sticker === "") root.pickSticker()
    }
    property string sticker: ""
    function pickSticker() {
        if (stickers.count === 0) { sticker = ""; return }
        var url = sticker, tries = 0
        while ((url === sticker || url === "") && tries++ < 8)
            url = stickers.get(Math.floor(Math.random() * stickers.count), "fileUrl").toString()
        sticker = url
    }
    onSongKeyChanged: { pickSticker(); sourceDelay.restart() }   // a new random sticker per song, never the same twice

    // ---------------------------------------------------------------- view
    fullRepresentation: Item {
        id: view
        Layout.preferredWidth: Kirigami.Units.gridUnit * 30
        Layout.preferredHeight: Kirigami.Units.gridUnit * 32
        Layout.minimumWidth: Kirigami.Units.gridUnit * 14
        Layout.minimumHeight: Kirigami.Units.gridUnit * 12

        // Fade the whole widget out when nothing is on the player.
        opacity: root.active ? 1 : 0
        enabled: root.active
        Behavior on opacity { NumberAnimation { duration: 500 } }

        readonly property real px: Math.max(8, Math.min(height / 30, width / 34))
        readonly property real line: px * 1.4
        readonly property real pad: px * 0.8

        FontMetrics { id: fm; font.family: root.mono; font.pixelSize: view.px }

        // Scroll anywhere: volume ±5%
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (ev) => { if (root.hasPlayer) root.player.changeVolume(ev.angleDelta.y > 0 ? 0.05 : -0.05, true) }
        }

        // ---- title box ----
        Rectangle {
            id: box
            x: 0; y: view.line * 0.5
            width: view.width - (sticker.visible ? sticker.width + view.pad : 0)
            height: view.line * (root.hasPlayer ? 3.2 : 1.6)
            color: "transparent"
            border.color: root.teal
            border.width: Math.max(1, view.px * 0.12)
            radius: view.px * 0.4

            // title sitting on the top border, like the terminal frame
            Rectangle {
                id: titleBadge
                x: view.px * 1.2; y: -height / 2
                width: boxTitle.implicitWidth + view.px; height: boxTitle.implicitHeight
                color: "#0e1a1f"; radius: height / 3; opacity: 0.85
                Text {
                    id: boxTitle
                    anchors.centerIn: parent
                    text: " " + Plasmoid.configuration.title + " "
                    color: root.teal; font.bold: true
                    font.family: root.mono; font.pixelSize: view.px
                }
            }

            // second label on the border: the service's icon and name (YouTube, Apple Music…)
            Rectangle {
                id: sourceBadge
                visible: root.hasPlayer
                x: titleBadge.x + titleBadge.width + view.px * 0.5; y: -height / 2
                width: Math.min(sourceRow.implicitWidth + view.px * 1.4, box.width - x - view.px)
                height: titleBadge.height
                color: "#0e1a1f"; radius: height / 3; opacity: 0.85
                clip: true
                Row {
                    id: sourceRow
                    anchors.centerIn: parent
                    spacing: fm.averageCharacterWidth * 0.8
                    Text {
                        text: root.source.icon; color: root.pink
                        font.family: root.nerd; font.pixelSize: view.px
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: root.source.name; color: root.pink; font.bold: true
                        font.family: root.mono; font.pixelSize: view.px
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            // third label: sample rate · bit depth · codec (e.g. 44.1 kHz · 16-bit · FLAC)
            Rectangle {
                visible: root.hasPlayer && root.formatText !== "" && width > view.px * 2
                x: sourceBadge.x + sourceBadge.width + view.px * 0.5; y: -height / 2
                width: Math.max(0, Math.min(formatLabel.implicitWidth + view.px * 1.4, box.width - x - view.px))
                height: titleBadge.height
                color: "#0e1a1f"; radius: height / 3; opacity: 0.85
                clip: true
                Text {
                    id: formatLabel
                    anchors.centerIn: parent
                    text: root.formatText; color: root.fg
                    font.family: root.mono; font.pixelSize: view.px
                }
            }

            Column {
                visible: root.hasPlayer
                x: view.pad; y: view.line * 0.6
                width: box.width - view.pad * 2
                Repeater {
                    model: [ { icon: "\u{F0386}", label: "TITLE  :", value: root.hasPlayer ? (root.info.track || "Unknown") : "", color: root.fg, bold: true },
                             { icon: "\u{F0803}", label: "ARTIST :", value: root.hasPlayer ? (root.info.artist || "Unknown") : "", color: root.pink, bold: false } ]
                    delegate: Row {
                        required property var modelData
                        height: view.line
                        spacing: fm.averageCharacterWidth
                        Text { text: modelData.icon; color: root.teal; font.family: root.nerd; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter }
                        Text { text: modelData.label; color: root.teal; font.family: root.mono; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter }
                        Text {
                            width: box.width - view.pad * 2 - fm.averageCharacterWidth * 13
                            text: modelData.value; elide: Text.ElideRight
                            color: modelData.color; font.bold: modelData.bold
                            font.family: root.mono; font.pixelSize: view.px
                            height: view.line; verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }

        // ---- dancing sticker, right of the box ----
        AnimatedImage {
            id: sticker
            // Opacity and brightness from the settings; the brightness effect only runs when it isn't "normal".
            readonly property real setOpacity: Math.max(0, Math.min(100, Plasmoid.configuration.stickerOpacity)) / 100
            readonly property real setBrightness: Math.max(-100, Math.min(100, Plasmoid.configuration.stickerBrightness)) / 100
            layer.enabled: setBrightness !== 0
            layer.effect: MultiEffect { brightness: sticker.setBrightness }
            visible: Plasmoid.configuration.showStickers && root.hasPlayer && root.sticker !== "" && setOpacity > 0
            opacity: setOpacity
            source: visible ? root.sticker : ""
            anchors.right: parent.right
            y: 0
            height: box.y + box.height
            width: height
            fillMode: Image.PreserveAspectFit
            horizontalAlignment: Image.AlignRight
            // Dances at the playback speed (2× song → 2× dance) and freezes on its frame when paused.
            playing: visible
            paused: !root.playing
            speed: root.rate
            cache: false
            smooth: true
        }

        // ---- cover art ----
        Kirigami.ShadowedImage {
            id: art
            visible: root.hasPlayer && root.artUrl.toString() !== ""
            x: view.pad
            y: box.y + box.height + view.line
            readonly property real space: view.height - y - view.line * 4.6
            width: Math.max(0, Math.min(view.width * 0.6, space))
            height: width
            radius: view.px * 0.8
            source: root.hasPlayer ? root.artUrl : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(width * 2, height * 2)
            asynchronous: true
            MouseArea {     // click the cover: bring the player's window up
                anchors.fill: parent
                cursorShape: root.hasPlayer && root.player.canRaise ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: if (root.hasPlayer && root.player.canRaise) root.player.Raise()
            }
        }

        // ---- progress ----
        Row {
            id: progressRow
            visible: root.hasPlayer
            x: view.pad
            y: view.height - view.line * 3.6
            spacing: fm.averageCharacterWidth
            height: view.line
            Text { text: root.fmt(root.clockPos); color: root.fg; font.family: root.mono; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter }
            Item {
                id: bar
                width: view.width - view.pad * 2 - fm.averageCharacterWidth * 12
                height: view.line
                readonly property real frac: root.clockLen > 0 ? Math.min(1, root.clockPos / root.clockLen) : 0
                Rectangle {   // track
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width; height: view.px * 0.45; radius: height / 2
                    color: Qt.rgba(120 / 255, 150 / 255, 160 / 255, 0.35)
                }
                Rectangle {   // played
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width * bar.frac; height: view.px * 0.45; radius: height / 2
                    color: root.teal
                    Behavior on width { NumberAnimation { duration: 240 } }
                }
                Rectangle {   // knob
                    anchors.verticalCenter: parent.verticalCenter
                    x: parent.width * bar.frac - width / 2
                    width: view.px * 0.5; height: view.px * 1.1; radius: width / 2
                    color: root.pink
                    Behavior on x { NumberAnimation { duration: 240 } }
                }
                MouseArea {   // click to seek
                    anchors.fill: parent
                    enabled: root.hasPlayer && root.player.canSeek && root.clockLen > 0
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: (m) => {
                        var target = root.clockLen * Math.max(0, Math.min(1, m.x / width))
                        root.player.position = target
                        root.clockPos = target; root.clockAt = Date.now()
                    }
                }
            }
            Text { text: root.clockLen > 0 ? root.fmt(root.clockLen) : "--:--"; color: root.dim; font.family: root.mono; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter }
        }

        // ---- status, volume ----
        Row {
            visible: root.hasPlayer
            x: view.pad
            y: view.height - view.line * 2.4
            height: view.line
            spacing: fm.averageCharacterWidth
            Text { text: root.playing ? "\u{F040A}" : "\u{F03E4}"; color: root.teal; font.family: root.nerd; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter }
            Text {
                width: fm.averageCharacterWidth * 10
                text: !root.hasPlayer ? "" : root.playing ? "Playing" : root.player.playbackStatus === Mpris.PlaybackStatus.Paused ? "Paused" : "Stopped"
                color: root.teal; font.family: root.mono; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter
            }
            Text { text: "VOL:"; color: root.fg; font.family: root.mono; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter }
            Text {
                text: root.hasPlayer && root.player.volume >= 0 ? Math.round(root.player.volume * 100) + "%" : "n/a"
                color: root.teal; font.family: root.mono; font.pixelSize: view.px; height: view.line; verticalAlignment: Text.AlignVCenter
            }
        }

        // ---- playback selector: ‹ 1/3 › (click the counter to go back to automatic) ----
        Row {
            visible: root.hasPlayer
            anchors.right: parent.right
            anchors.rightMargin: view.pad
            y: view.height - view.line * 2.4
            height: view.line
            spacing: fm.averageCharacterWidth * 0.6
            readonly property bool many: root.groups.length > 1
            Text {
                text: "\u{F0141}"          // chevron left
                font.family: root.nerd; font.pixelSize: view.px * 1.25
                height: view.line; verticalAlignment: Text.AlignVCenter
                opacity: parent.many ? 1 : 0.35
                color: prevHover.hovered && parent.many ? root.pink : root.teal
                HoverHandler { id: prevHover; cursorShape: parent.parent.many ? Qt.PointingHandCursor : Qt.ArrowCursor }
                TapHandler { onTapped: root.step(-1) }
            }
            Text {
                text: (Math.max(0, root.groupIndexOf(root.player)) + 1) + "/" + Math.max(1, root.groups.length)
                font.family: root.mono; font.pixelSize: view.px
                height: view.line; verticalAlignment: Text.AlignVCenter
                // pink while a playback is chosen by hand, teal while automatic
                color: counterHover.hovered && root.pinnedKey !== "" ? root.fg : (root.pinnedKey !== "" ? root.pink : root.teal)
                HoverHandler { id: counterHover; cursorShape: root.pinnedKey !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor }
                TapHandler { onTapped: root.unpin() }
            }
            Text {
                text: "\u{F0142}"          // chevron right
                font.family: root.nerd; font.pixelSize: view.px * 1.25
                height: view.line; verticalAlignment: Text.AlignVCenter
                opacity: parent.many ? 1 : 0.35
                color: nextHover.hovered && parent.many ? root.pink : root.teal
                HoverHandler { id: nextHover; cursorShape: parent.parent.many ? Qt.PointingHandCursor : Qt.ArrowCursor }
                TapHandler { onTapped: root.step(1) }
            }
        }

        Rectangle {
            visible: root.hasPlayer
            x: view.pad; y: view.height - view.line * 1.25
            width: view.width - view.pad * 2; height: 1
            color: root.dim; opacity: 0.6
        }

        // ---- controls ----
        Row {
            visible: root.hasPlayer
            x: view.pad
            y: view.height - view.line * 1.1
            height: view.line
            spacing: fm.averageCharacterWidth * 2.5
            Repeater {
                model: [ { glyph: "\u{F04AE}", tip: "Previous", enabled: root.hasPlayer && root.player.canGoPrevious, act: function () { root.player.Previous() } },
                         { glyph: root.playing ? "\u{F03E4}" : "\u{F040A}", tip: "Play / Pause", enabled: root.hasPlayer && (root.player.canPlay || root.player.canPause), act: function () { root.player.PlayPause() } },
                         { glyph: "\u{F04AD}", tip: "Next", enabled: root.hasPlayer && root.player.canGoNext, act: function () { root.player.Next() } },
                         { glyph: "\u{F075E}", tip: "Volume down", enabled: root.hasPlayer, act: function () { root.player.changeVolume(-0.05, true) } },
                         { glyph: "\u{F075D}", tip: "Volume up", enabled: root.hasPlayer, act: function () { root.player.changeVolume(0.05, true) } } ]
                delegate: Text {
                    required property var modelData
                    text: modelData.glyph
                    font.family: root.nerd
                    font.pixelSize: view.px * 1.25
                    height: view.line
                    verticalAlignment: Text.AlignVCenter
                    opacity: modelData.enabled ? 1 : 0.35
                    color: hover.hovered && modelData.enabled ? root.pink : root.teal
                    HoverHandler { id: hover; cursorShape: modelData.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }
                    TapHandler { enabled: modelData.enabled; onTapped: modelData.act() }
                }
            }
        }
    }
}
