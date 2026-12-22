import QtQuick
import QtQml
import QtQuick.Layouts
import QtQuick.Effects
import QtCore
import Qt.labs.folderlistmodel
import org.kde.plasma.private.mpris as Mpris
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    readonly property string api: "http://127.0.0.1:47811"
    property var values: []           // 0..1000 per bar, from cava via miku-gauged (targets)
    property var shown: []            // what is drawn: glides toward values on every screen refresh
    property int barCount: 18          // set by the view from its width (or the setting)

    readonly property var colors: {
        var c = String(Plasmoid.configuration.colors).split(",").map(function (s) { return s.trim() })
                    .filter(function (s) { return s.length > 0 })
        return c.length >= 2 ? c : ["#1e6fd9", "#2a8fe0", "#39c5bb", "#86cecb", "#d7f5f2"]
    }

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground | PlasmaCore.Types.ConfigurableBackground
    preferredRepresentation: fullRepresentation

    // Applet numbers can coincide on the desktop and LCD shell.
    readonly property string feedId: Date.now().toString(36) + "-" + Math.random().toString(36).slice(2)
    property bool busy: false
    function poll() {
        if (busy) return
        busy = true
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            busy = false
            if (x.status !== 200) return
            try { root.values = JSON.parse(x.responseText); if (root.unsettled()) glide.running = true } catch (e) {}
        }
        x.open("GET", api + "/bars?n=" + barCount + "&id=" + feedId
               + "&sens=" + (Plasmoid.configuration.sensitivity || 0)
               + (Plasmoid.configuration.audioSource === "selected" ? "&src=selected" : ""))
        x.send()
    }
    Timer {
        interval: Math.max(8, Plasmoid.configuration.interval)
        running: true; repeat: true; triggeredOnStart: true
        onTriggered: root.poll()
    }

    // Is anything left to draw? Unchanged bars (silence) must not repaint the screen: the cooler
    // display's encoder then sleeps until the first new bar, and reacts to it at once.
    function unsettled() {
        if (values.length !== shown.length) return true
        for (var i = 0; i < values.length; i++) if (values[i] !== shown[i]) return true
        return false
    }

    // cava gives 60 frames/s; the screen may refresh faster (240 Hz here). Each refresh moves the
    // drawn bars part of the way to the latest frame, so motion is continuous instead of stepping.
    // It stops by itself once everything has settled (silence costs nothing).
    FrameAnimation {
        id: glide
        running: false
        onTriggered: {
            var k = 1 - Math.exp(-frameTime / Math.max(0.001, Plasmoid.configuration.smoothing / 1000))
            var out = [], moving = false
            for (var i = 0; i < root.values.length; i++) {
                var cur = i < root.shown.length ? root.shown[i] : 0
                var nv = cur + (root.values[i] - cur) * k
                if (Math.abs(root.values[i] - nv) < 1) nv = root.values[i]; else moving = true
                out.push(nv)
            }
            root.shown = out
            if (!moving) running = false
        }
    }

    // ---- dancing sticker behind the bars ----
    // Shown only while some player is playing; dances at that player's speed (0.5×, 2×…)
    // and changes to another random sticker every 60–240 s.
    Mpris.Mpris2Model { id: mpris }
    property var players: []
    Instantiator {
        model: mpris
        delegate: QtObject { required property var container }
        onObjectAdded: (i, o) => { if (o.container) root.players = root.players.concat([o.container]) }
        onObjectRemoved: (i, o) => { root.players = root.players.filter(function (c) { return c !== o.container }) }
    }
    // Same choice as Miku Player: score every player and follow the best one, so both stickers
    // always dance to the same player at the same speed.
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
    property var player: null
    readonly property bool playing: !!player && player.playbackStatus === Mpris.PlaybackStatus.Playing
    readonly property real rate: player && player.rate > 0 ? player.rate : 1
    // Miku Player shares which playback it shows (picked automatically, or by its ‹ 1/3 › arrows).
    // The visualizer follows the same one; without Miku Player it picks on its own.
    property string selTitle: ""
    property bool selPinned: false
    function readSelection() {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            try { var r = JSON.parse(x.responseText); root.selTitle = r.title || ""; root.selPinned = r.pinned === true }
            catch (e) { root.selTitle = ""; root.selPinned = false }
            root.checkPlayback()
        }
        x.open("GET", api + "/media/selected")
        x.send()
    }
    Timer { interval: 1000; repeat: true; running: Plasmoid.configuration.showSticker; triggeredOnStart: true; onTriggered: root.readSelection() }
    function selectedPlayer() {
        if (!selTitle) return null
        var best = null
        for (var i = 0; i < players.length; i++) {
            var c = players[i]
            if (c && c.track && (String(c.track) === selTitle) && (!best || score(c) > score(best))) best = c
        }
        return best
    }

    function checkPlayback() {
        var sel = selectedPlayer()
        if (sel) { player = sel; return }
        var top = null, topScore = -1
        for (var i = 0; i < players.length; i++) {
            var sc = score(players[i])
            if (sc > topScore) { top = players[i]; topScore = sc }
        }
        if (player && players.indexOf(player) >= 0 && score(player) >= topScore) return   // keep on a tie
        player = top || mpris.currentPlayer || null
    }
    onPlayersChanged: checkPlayback()

    // "Only music": miku-gauged answers every 2 s whether music is playing on any player. Music
    // has priority, so a song keeps the sticker on even with a video playing at the same time.
    // The service caches each track's answer, so a check is cheap.
    readonly property bool musicOnly: Plasmoid.configuration.stickerWhen === "music"
    property bool musicPlaying: false
    property string musicTitle: ""
    property bool asking: false
    function askMusic() {
        if (asking) return
        asking = true
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            root.asking = false
            try {
                var r = JSON.parse(x.responseText)
                root.musicPlaying = r.music === true
                root.musicTitle = r.title || ""
            } catch (e) { root.musicPlaying = false; root.musicTitle = "" }
        }
        x.open("GET", api + "/media/playing")
        x.send()
    }
    Timer {
        interval: 2000; repeat: true; triggeredOnStart: true
        running: Plasmoid.configuration.showSticker && root.musicOnly && !root.selPinned
        onTriggered: root.askMusic()
        onRunningChanged: if (!running) { root.musicPlaying = false; root.musicTitle = "" }
    }
    // The player the music comes from, if the media controls list it (for its speed).
    readonly property var musicPlayer: {
        if (!musicTitle) return null
        for (var i = 0; i < players.length; i++)
            if (players[i] && players[i].track && (musicTitle === players[i].track || musicTitle.indexOf(players[i].track) >= 0)) return players[i]
        return null
    }
    // Chosen by hand in Miku Player: only that playback counts (is it playing, is it music).
    // Automatic: music anywhere wins, as above.
    property bool pinnedIsMusic: false
    property string pinnedAsked: ""
    function askPinned() {
        if (!selPinned || !musicOnly || !selTitle) { pinnedIsMusic = false; pinnedAsked = ""; return }
        if (pinnedAsked === selTitle) return
        pinnedAsked = selTitle
        var want = selTitle
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || want !== root.selTitle) return
            try { root.pinnedIsMusic = JSON.parse(x.responseText).music === true } catch (e) { root.pinnedIsMusic = false }
        }
        x.open("GET", api + "/media?title=" + encodeURIComponent(want))
        x.send()
    }
    onSelTitleChanged: { pinnedIsMusic = false; pinnedAsked = ""; askPinned() }
    onSelPinnedChanged: askPinned()
    onMusicOnlyChanged: { pinnedAsked = ""; askPinned() }

    readonly property bool stickerWanted: selPinned ? (playing && (!musicOnly || pinnedIsMusic))
                                        : (musicOnly ? musicPlaying : playing)
    readonly property real stickerRate: (musicOnly && !selPinned) ? (musicPlayer && musicPlayer.rate > 0 ? musicPlayer.rate : 1) : rate
    Timer { interval: 500; repeat: true; running: Plasmoid.configuration.showSticker; triggeredOnStart: true; onTriggered: root.checkPlayback() }

    readonly property url stickerFolder: {
        var f = Plasmoid.configuration.stickerFolder
        var home = StandardPaths.writableLocation(StandardPaths.HomeLocation).toString()
        if (!f) return home + "/.config/miku-desktop/gifs"
        if (f.indexOf("~/") === 0) return home + f.slice(1)
        return f.indexOf("file://") === 0 ? f : "file://" + f
    }
    FolderListModel {
        id: stickers
        folder: Plasmoid.configuration.showSticker ? root.stickerFolder : ""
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
    Timer {
        running: Plasmoid.configuration.showSticker
        repeat: true
        interval: 60000 + Math.floor(Math.random() * 180001)
        onTriggered: { root.pickSticker(); interval = 60000 + Math.floor(Math.random() * 180001) }
    }

    fullRepresentation: Item {
        id: view
        Layout.preferredWidth: Kirigami.Units.gridUnit * 30
        Layout.preferredHeight: Kirigami.Units.gridUnit * 30
        Layout.minimumWidth: Kirigami.Units.gridUnit * 4
        Layout.minimumHeight: Kirigami.Units.gridUnit * 2

        // Auto: one bar per ~36 px (3 parts bar, 1 part gap), like the terminal version.
        readonly property int count: Plasmoid.configuration.bars > 0 ? Plasmoid.configuration.bars
                                     : Math.max(4, Math.round(width / 36))
        onCountChanged: root.barCount = count
        Component.onCompleted: root.barCount = count
        readonly property real step: width / count
        readonly property real barW: step * 0.75
        clip: true      // a wide sticker in a narrow widget is cut at the edges, never squashed

        // Drawn first, so the bars are on top. Full widget height, centred; its width follows the
        // GIF's own proportions whatever the widget's width.
        AnimatedImage {
            id: dancer
            readonly property real aspect: implicitHeight > 0 ? implicitWidth / implicitHeight : 1
            height: view.height
            width: height * aspect
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            fillMode: Image.Stretch
            source: Plasmoid.configuration.showSticker && root.sticker !== "" ? root.sticker : ""
            // Opacity and brightness come from the settings; the brightness effect is only
            // switched on when it isn't "normal", so the default costs nothing extra.
            readonly property real setOpacity: Math.max(0, Math.min(100, Plasmoid.configuration.stickerOpacity)) / 100
            readonly property real setBrightness: Math.max(-100, Math.min(100, Plasmoid.configuration.stickerBrightness)) / 100
            layer.enabled: setBrightness !== 0
            layer.effect: MultiEffect { brightness: dancer.setBrightness }
            opacity: Plasmoid.configuration.showSticker && root.stickerWanted && root.sticker !== "" ? setOpacity : 0
            Behavior on opacity { NumberAnimation { duration: 400 } }
            visible: opacity > 0.001
            playing: visible
            speed: root.stickerRate
            cache: false
            smooth: true
        }

        // All bars sit in one layer so the opacity setting fades them as a whole.
        Item {
            id: barsLayer
            anchors.fill: parent
            opacity: Math.max(5, Math.min(100, Plasmoid.configuration.barOpacity)) / 100
        Repeater {
            model: view.count
            delegate: Item {
                required property int index
                readonly property real v: index < root.shown.length ? root.shown[index] / 1000 : 0
                x: index * view.step + (view.step - view.barW) / 2
                width: view.barW
                height: Math.max(0, Math.min(1, v)) * view.height
                anchors.bottom: parent.bottom
                clip: true
                // The gradient is the full widget height and only the bar's part shows,
                // so taller bars reach the lighter colours (the cava look).
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: view.height
                    gradient: Gradient {
                        GradientStop { position: 0.0;  color: root.colors[root.colors.length - 1] }
                        GradientStop { position: 0.25; color: root.colors[Math.min(3, root.colors.length - 1)] }
                        GradientStop { position: 0.5;  color: root.colors[Math.min(2, root.colors.length - 1)] }
                        GradientStop { position: 0.75; color: root.colors[Math.min(1, root.colors.length - 1)] }
                        GradientStop { position: 1.0;  color: root.colors[0] }
                    }
                }
            }
        }
        }
    }
}
