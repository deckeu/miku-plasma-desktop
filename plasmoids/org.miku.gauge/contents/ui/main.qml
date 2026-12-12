import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    readonly property string kind: Plasmoid.configuration.kind      // download | upload | pump
    readonly property bool isPump: kind === "pump"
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
                                  : isPump ? (pump && !pump.auto ? pink : teal) : teal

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
    readonly property real fraction: !online ? 0 : isPump ? (pump ? pump.pct / 100 : 0) : netFraction(bps)

    // ---- data: one small local request per refresh (keep-alive connection) ----
    property bool busy: false
    function poll() {
        if (busy) return
        busy = true
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            busy = false
            if (x.status !== 200) { online = false; return }
            try {
                var d = JSON.parse(x.responseText)
                iface = d.iface || ""
                pump = d.pump
                bps = kind === "upload" ? d.up : d.down
                online = true
            } catch (e) { online = false }
        }
        x.open("GET", api + "/state")
        x.send()
    }
    function post(path) {
        var x = new XMLHttpRequest()
        x.open("POST", api + path)
        x.send()
        poll()
    }
    Timer {
        interval: Math.max(16, Plasmoid.configuration.interval)
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.poll()
    }

    // ---- tooltip ----
    toolTipMainText: isPump ? i18n("AIO pump") : kind === "upload" ? i18n("Upload") : i18n("Download")
    toolTipSubText: !online ? i18n("No data: is miku-gauged running?")
                  : isPump ? (pump ? i18n("%1 RPM, %2% %3", pump.rpm, pump.pct, pump.auto ? i18n("auto (BIOS)") : i18n("manual"))
                                   : i18n("Pump not found"))
                  : netText[0] + " " + netText[1] + (iface ? "  ·  " + iface : "")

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
        Layout.preferredWidth: Kirigami.Units.gridUnit * 10
        Layout.preferredHeight: Kirigami.Units.gridUnit * 10
        Layout.minimumWidth: Kirigami.Units.gridUnit * 3
        Layout.minimumHeight: Kirigami.Units.gridUnit * 3
        GaugeView { anchors.fill: parent }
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
                     : (root.inPanel ? root.netText[0] : root.netText[0])
            unitText: !root.online ? ""
                    : root.isPump ? (root.inPanel ? "" : "RPM")
                    : (root.inPanel ? root.netText[1].charAt(0) : root.netText[1])
            labelText: root.isPump ? (root.pump ? root.pump.pct + "%  " + (root.pump.auto ? "AUTO" : "MANUAL") : "no pump")
                     : root.kind === "upload" ? "UPLOAD" : "DOWNLOAD"
            footText: root.isPump ? "PUMP" : root.iface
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
