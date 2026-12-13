import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import QtCore
import Qt.labs.folderlistmodel
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import "../code/feed.js" as Feed

PlasmoidItem {
    id: root

    readonly property string kind: Plasmoid.configuration.kind      // download | upload | pump | fan
    readonly property bool isPump: kind === "pump"
    readonly property bool isFan: kind === "fan"
    readonly property bool isNet: !isPump && !isFan
    // ---- fan (any header of the motherboard's fan chip, read-only) ----
    property var fans: null
    // Header 0 = the first one that spins and isn't the pump.
    readonly property string fanKey: {
        var want = Plasmoid.configuration.fanHeader
        if (want > 0) return String(want)
        if (!fans) return ""
        var keys = Object.keys(fans).sort(function (a, b) { return a - b })
        for (var i = 0; i < keys.length; i++)
            if (fans[keys[i]].rpm > 0 && !(pump && String(pump.channel) === keys[i])) return keys[i]
        return ""
    }
    readonly property var fan: fans && fanKey !== "" && fans[fanKey] ? fans[fanKey] : null
    // Your name for it, else its role (only the pump is known), else the header.
    readonly property string fanTitle: Plasmoid.configuration.fanName !== "" ? Plasmoid.configuration.fanName
                                     : fan && fan.role ? fan.role : i18n("Fan %1", fanKey || "–")
    property int fanPeak: 1000      // "full at" on auto: the fastest seen since login, at least 1000 RPM
    onFanChanged: if (fan && fan.rpm > fanPeak) fanPeak = fan.rpm
    readonly property int fanFull: Plasmoid.configuration.fanMaxRpm > 0 ? Plasmoid.configuration.fanMaxRpm : fanPeak
    readonly property bool inPanel: Plasmoid.formFactor === PlasmaCore.Types.Horizontal
                                    || Plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property string api: "http://127.0.0.1:47811"
    readonly property color teal: "#39c5bb"
    readonly property color pink: "#e12885"

    property bool online: false
    property real bps: 0
    property string iface: ""
    property var pump: null

    readonly property color accent: kind === "upload" ? pink
                                  : isPump ? (pump && !pump.auto ? pink : teal)
                                  : isFan ? (fan && !fan.auto ? pink : teal) : teal

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground | PlasmaCore.Types.ConfigurableBackground
    preferredRepresentation: inPanel ? compactRepresentation : fullRepresentation

    // ---- value -> arc fraction ----
    function netFraction(v) {
        var lo = Math.max(1, Plasmoid.configuration.minKbps) * 1e3
        var hi = Math.max(1, Plasmoid.configuration.maxMbps) * 1e6
        if (hi <= lo) hi = lo * 10
        if (Plasmoid.configuration.scale === "linear") return Math.min(1, v / hi)
        if (v <= lo) return 0
        return Math.min(1, Math.log(v / lo) / Math.log(hi / lo))
    }
    function human(v) {                              // [number, unit]
        var units = [["Gb/s", 1e9], ["Mb/s", 1e6], ["kb/s", 1e3]]
        for (var i = 0; i < units.length; i++) {
            if (v >= units[i][1]) {
                var x = v / units[i][1]
                return [x < 100 ? x.toFixed(1) : x.toFixed(0), units[i][0]]
            }
        }
        return [v.toFixed(0), "b/s"]
    }
    readonly property var netText: human(bps)
    readonly property real fraction: !online ? 0 : isPump ? (pump ? pump.pct / 100 : 0)
                                   : isFan ? (fan ? Math.min(1, fan.rpm / fanFull) : 0) : netFraction(bps)

    // ---- data: one shared feed for all gauges (see ../code/feed.js) ----
    // The pump's fan header is kept by miku-gauged (one pump per PC); tell it when the setting changes.
    readonly property int pumpChannel: Plasmoid.configuration.pumpChannel
    onPumpChannelChanged: if (isPump) post("/pump/channel/" + pumpChannel)
    Timer { running: root.isPump; interval: 1500; onTriggered: root.post("/pump/channel/" + root.pumpChannel) }   // at start

    property bool internetOnly: false        // true while showing internet-only traffic
    function receive(d, ok) {
        if (!ok || !d) { online = false; return }
        iface = d.iface || ""
        pump = d.pump
        fans = d.fans || null
        // "Internet only" uses the root helper's counters when it runs; otherwise all traffic.
        var useInet = Plasmoid.configuration.traffic === "internet" && d.inet
        internetOnly = !!useInet
        bps = useInet ? (kind === "upload" ? d.inet.up : d.inet.down) : (kind === "upload" ? d.up : d.down)
        online = true
    }
    readonly property int refresh: Math.max(16, Plasmoid.configuration.interval)
    property int feedId: 0
    Component.onCompleted: feedId = Feed.subscribe(receive, refresh)
    Component.onDestruction: Feed.unsubscribe(feedId)
    onRefreshChanged: Feed.setInterval(feedId, refresh)
    function post(path) { Feed.post(path) }
    Timer {
        interval: root.refresh
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: Feed.tick()
    }

    // ---- dancing sticker (desktop gauges) ----
    // Network: shown only while traffic is above the Mb/s threshold. Pump: shown while the pump
    // runs at or above the % threshold (0 = always). It dances faster the fuller the gauge is
    // (10 % speed when empty → 200 % when full) and changes every 60–240 s.
    readonly property bool stickerEnabled: Plasmoid.configuration.showSticker && !inPanel
    readonly property bool busyNet: !online ? false
                                  : isPump ? (pump !== null && pump !== undefined && pump.pct >= Plasmoid.configuration.stickerMinPct)
                                  : isFan ? (fan !== null && fan.rpm > 0 && fraction * 100 >= Plasmoid.configuration.stickerMinPct)
                                  : bps >= Plasmoid.configuration.stickerMinMbps * 1e6
    property bool stickerShown: false
    onBusyNetChanged: {
        if (busyNet) { stickerHide.stop(); stickerShown = true }
        else stickerHide.restart()
    }
    Timer { id: stickerHide; interval: 2000; onTriggered: root.stickerShown = false }   // no flicker on short dips
    readonly property real stickerSpeed: 0.1 + 1.9 * Math.max(0, Math.min(1, fraction))

    readonly property url stickerFolder: {
        var f = Plasmoid.configuration.stickerFolder
        var home = StandardPaths.writableLocation(StandardPaths.HomeLocation).toString()
        if (!f) return home + "/.config/miku-desktop/gifs"
        if (f.indexOf("~/") === 0) return home + f.slice(1)
        return f.indexOf("file://") === 0 ? f : "file://" + f
    }
    FolderListModel {
        id: stickers
        folder: root.stickerEnabled ? root.stickerFolder : ""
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
        id: stickerSwap
        running: root.stickerEnabled
        repeat: true
        interval: 60000 + Math.floor(Math.random() * 180001)
        onTriggered: { root.pickSticker(); interval = 60000 + Math.floor(Math.random() * 180001) }
    }

    // ---- tooltip ----
    toolTipMainText: isPump ? i18n("AIO pump") : isFan ? fanTitle
                   : kind === "upload" ? i18n("Upload") : i18n("Download")
    toolTipSubText: !online ? i18n("No data: is miku-gauged running?")
                  : isPump ? (pump ? i18n("%1 RPM, %2% %3", pump.rpm, pump.pct, pump.auto ? i18n("auto (BIOS)") : i18n("manual"))
                                     + "  ·  " + pump.chip + " pwm" + pump.channel + (pump.detected ? " " + i18n("(detected)") : "")
                                     + (pump.writable ? "" : "  ·  " + i18n("read-only: run pump-setup.sh to control it"))
                                   : i18n("Pump not found (needs the pump on a motherboard fan header that Linux can read)"))
                  : isFan ? (fan ? i18n("%1 RPM (dial full at %2)", fan.rpm, fanFull) + "  ·  fan" + fanKey
                                   + (fan.pct !== null ? "  ·  " + i18n("driven at %1% %2", fan.pct, fan.auto ? i18n("auto (BIOS)") : i18n("manual")) : "")
                                   + (fan.rpm === 0 ? "  ·  " + i18n("no speed signal: nothing connected, or a 2-pin fan") : "")
                                 : fans ? i18n("No spinning fan found: pick the header in the settings")
                                        : i18n("No motherboard fan controller that Linux can read"))
                  : netText[0] + " " + netText[1] + (iface ? "  ·  " + iface : "")
                    + (internetOnly ? "  ·  " + i18n("internet only")
                       : Plasmoid.configuration.traffic === "internet" ? "  ·  " + i18n("all traffic (internet counter not set up)")
                       : "")

    // ---- pump presets in the right-click menu ----
    Plasmoid.contextualActions: [
        PlasmaCore.Action { text: i18n("Pump: Quiet 50%"); icon.name: "audio-volume-low"; visible: root.isPump; onTriggered: root.post("/pump/pct/50") },
        PlasmaCore.Action { text: i18n("Pump: Normal 70%"); icon.name: "audio-volume-medium"; visible: root.isPump; onTriggered: root.post("/pump/pct/70") },
        PlasmaCore.Action { text: i18n("Pump: Max 100%"); icon.name: "audio-volume-high"; visible: root.isPump; onTriggered: root.post("/pump/pct/100") },
        PlasmaCore.Action { text: i18n("Pump: Auto (BIOS)"); icon.name: "view-refresh"; visible: root.isPump; onTriggered: root.post("/pump/auto") }
    ]

    compactRepresentation: Item {
        readonly property bool horizontal: Plasmoid.formFactor !== PlasmaCore.Types.Vertical
        readonly property real thick: Math.max(horizontal ? height : width, Kirigami.Units.iconSizes.medium)
        Layout.minimumWidth: horizontal ? thick : Kirigami.Units.iconSizes.medium
        Layout.preferredWidth: horizontal ? thick : -1
        Layout.maximumWidth: horizontal ? thick : Infinity
        Layout.minimumHeight: horizontal ? Kirigami.Units.iconSizes.medium : thick
        Layout.preferredHeight: horizontal ? -1 : thick
        Layout.maximumHeight: horizontal ? Infinity : thick
        GaugeView { anchors.fill: parent }
    }

    fullRepresentation: Item {
        id: full
        Layout.preferredWidth: Kirigami.Units.gridUnit * (root.stickerEnabled ? 16 : 10)
        Layout.preferredHeight: Kirigami.Units.gridUnit * 10
        Layout.minimumWidth: Kirigami.Units.gridUnit * 3
        Layout.minimumHeight: Kirigami.Units.gridUnit * 3

        // With a sticker the gauge is a square at one end; the sticker gets the rest of the width,
        // on the side chosen in the settings, and hugs the gauge.
        readonly property real side: root.stickerEnabled ? Math.min(height, width) : 0
        readonly property bool stickerLeft: Plasmoid.configuration.stickerSide !== "right"

        AnimatedImage {
            id: dancer
            // Opacity and brightness from the settings; the brightness effect only runs when it isn't "normal".
            readonly property real setOpacity: Math.max(0, Math.min(100, Plasmoid.configuration.stickerOpacity)) / 100
            readonly property real setBrightness: Math.max(-100, Math.min(100, Plasmoid.configuration.stickerBrightness)) / 100
            layer.enabled: setBrightness !== 0
            layer.effect: MultiEffect { brightness: dancer.setBrightness }
            visible: opacity > 0.001
            opacity: root.stickerEnabled && root.stickerShown && root.sticker !== "" ? setOpacity : 0
            Behavior on opacity { NumberAnimation { duration: 400 } }
            source: root.stickerEnabled && root.sticker !== "" ? root.sticker : ""
            x: full.stickerLeft ? 0 : full.side
            y: (full.height - height) / 2 - full.side * 0.05
            width: Math.max(0, full.width - full.side)
            height: full.side * 0.62
            fillMode: Image.PreserveAspectFit
            horizontalAlignment: full.stickerLeft ? Image.AlignRight : Image.AlignLeft
            playing: visible
            speed: root.stickerSpeed
            cache: false
            smooth: true
        }

        GaugeView {
            id: gaugeView
            x: root.stickerEnabled && full.stickerLeft ? full.width - width : 0
            y: 0
            height: full.height
            width: root.stickerEnabled ? full.side : full.width
        }
    }

    component GaugeView: Item {
        Gauge {
            anchors.fill: parent
            compact: root.inPanel
            fraction: root.fraction
            accent: root.accent
            textColor: root.inPanel ? Kirigami.Theme.textColor : "#ebfaf8"
            dimColor: root.inPanel ? Kirigami.Theme.disabledTextColor : "#b4cdcd"
            glide: Plasmoid.configuration.interval < 100 ? 0 : Math.min(400, Plasmoid.configuration.interval)
            valueText: !root.online ? "–"
                     : root.isPump ? (root.inPanel ? (root.pump ? root.pump.pct + "%" : "–") : (root.pump ? String(root.pump.rpm) : "–"))
                     : root.isFan ? (root.fan ? (root.inPanel && root.fan.rpm >= 1000 ? (root.fan.rpm / 1000).toFixed(1) : String(root.fan.rpm)) : "–")
                     : (root.inPanel ? root.netText[0] : root.netText[0])
            unitText: !root.online ? ""
                    : root.isPump ? (root.inPanel ? "" : "RPM")
                    : root.isFan ? (root.inPanel ? (root.fan && root.fan.rpm >= 1000 ? "k" : "") : "RPM")
                    : (root.inPanel ? root.netText[1].charAt(0) : root.netText[1])
            labelText: root.isPump ? (root.pump ? root.pump.pct + "%  " + (root.pump.auto ? "AUTO" : "MANUAL") : "no pump")
                     : root.isFan ? (root.fan ? (root.fan.pct !== null ? root.fan.pct + "%  " : "") + (root.fan.auto ? "AUTO" : "MANUAL") : "no fan")
                     : root.kind === "upload" ? "UPLOAD" : "DOWNLOAD"
            footText: root.isPump ? "PUMP" : root.isFan ? root.fanTitle.toUpperCase() : (root.internetOnly ? "internet" : root.iface)
        }

        // Pump: scroll to change speed in 5% steps (right-click still opens the menu).
        MouseArea {
            anchors.fill: parent
            enabled: root.isPump
            acceptedButtons: Qt.NoButton
            property int acc: 0
            onWheel: (wheel) => {
                acc += wheel.angleDelta.y
                while (Math.abs(acc) >= 120) {
                    var step = acc > 0 ? 5 : -5
                    acc -= acc > 0 ? 120 : -120
                    if (root.pump) root.post("/pump/pct/" + Math.max(root.pump.min, Math.min(100, root.pump.pct + step)))
                }
            }
        }
    }
}
