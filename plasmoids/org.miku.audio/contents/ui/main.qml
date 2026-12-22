import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

// Miku Audio: the sound output's sample rate, bit depth and volume, on knobs.
// Data and changes go through miku-gauged (GET /audio, POST /audio/volume, /audio/config).
PlasmoidItem {
    id: root

    readonly property color teal: "#39c5bb"
    readonly property color pink: "#f17fa6"
    readonly property color dim: "#7896a0"
    readonly property color fg: "#d7f5f2"
    readonly property string mono: "Noto Sans Mono"
    readonly property string nerd: "Symbols Nerd Font Mono"
    readonly property string api: "http://127.0.0.1:47811"

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground | PlasmaCore.Types.ConfigurableBackground
    preferredRepresentation: fullRepresentation

    // ---------------------------------------------------------------- data
    property var outputs: []
    property bool online: false
    property bool applying: false
    // The output this widget controls: the one picked with the arrows, else the default output.
    readonly property var out: {
        var want = Plasmoid.configuration.output, def = null
        for (var i = 0; i < outputs.length; i++) {
            if (want !== "" && outputs[i].name === want) return outputs[i]
            if (outputs[i]["default"]) def = outputs[i]
        }
        return def || (outputs.length ? outputs[0] : null)
    }
    readonly property int outIndex: out ? outputs.indexOf(out) : -1

    function load() {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            if (x.status !== 200) { root.online = false; return }
            try {
                var d = JSON.parse(x.responseText)
                root.outputs = d.outputs || []
                root.applying = !!d.applying || applyBusy
                root.online = true
            } catch (e) { root.online = false }
        }
        x.open("GET", api + "/audio")
        x.send()
    }
    function post(path, body, done) {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.DONE && done) done(x.status === 200)
        }
        x.open("POST", api + path)
        x.setRequestHeader("X-Miku", "1")
        x.setRequestHeader("Content-Type", "application/json")
        x.send(JSON.stringify(body))
    }
    Timer { interval: 1000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.load() }

    // ---------------------------------------------------------------- volume
    property real volLocal: 0
    property real volHoldUntil: 0           // ignore polled values right after you turn it
    readonly property real volShown: Date.now() < volHoldUntil || !out || out.volume === null ? volLocal : out.volume
    onOutChanged: if (out && out.volume !== null && Date.now() >= volHoldUntil) volLocal = Math.min(1, out.volume)
    Timer {                                  // send at most every 60 ms while turning
        id: volSend; interval: 60
        onTriggered: if (root.out) root.post("/audio/volume", { name: root.out.name, pct: Math.round(root.volLocal * 100) })
    }
    function setVolume(v) {
        volLocal = v
        volHoldUntil = Date.now() + 1500
        if (!volSend.running) volSend.start()
    }

    // ---------------------------------------------------------------- rate and bit depth
    // Positions: AUTO (follow the playback, no resampling) then every rate the hardware takes.
    readonly property var rateChoices: out ? ["auto"].concat(out.rates) : ["auto"]
    readonly property var fmtChoices: out ? out.formats : []
    property int rateWant: -1                // a turned, not yet applied position
    property int fmtWant: -1
    readonly property int rateNow: {
        if (!out) return 0
        // configured: a fixed rate, else AUTO (follows the playback)
        var i = out.fixed_rate > 0 ? rateChoices.indexOf(out.fixed_rate) : 0
        return i < 0 ? 0 : i
    }
    readonly property int fmtNow: {
        if (!out) return 0
        var f = out.fixed_format || out.format || out.set_format
        var i = fmtChoices.indexOf(f)
        return i < 0 ? 0 : i
    }
    property bool applyBusy: false
    Timer {
        id: applyTimer
        interval: Math.max(300, Plasmoid.configuration.applyDelay)
        onTriggered: root.apply()
    }
    function apply() {
        if (!out || (rateWant < 0 && fmtWant < 0)) return
        var body = { name: out.name }
        if (rateWant >= 0 && rateWant !== rateNow) body.rate = rateChoices[rateWant]
        if (fmtWant >= 0 && fmtWant !== fmtNow) body.format = fmtChoices[fmtWant]
        if (body.rate === undefined && body.format === undefined) { rateWant = -1; fmtWant = -1; return }
        applyBusy = true; applying = true
        post("/audio/config", body, function (ok) {
            root.applyBusy = false
            root.rateWant = -1; root.fmtWant = -1
            root.load()
        })
    }
    function rateText(r) {
        if (r === "auto") return i18n("AUTO")
        var k = r / 1000
        return (k % 1 === 0 ? k.toFixed(0) : k.toFixed(1)) + " kHz"
    }
    function bitsText(f) { return out && out.bits && out.bits[f] ? out.bits[f] : (f || "–") }

    // ---------------------------------------------------------------- tooltip
    toolTipMainText: out ? out.desc : i18n("Miku Audio")
    toolTipSubText: !online ? i18n("No data: is miku-gauged running?")
                  : !out ? i18n("No sound output found")
                  : (out.rate ? i18n("Playing at %1, %2", rateText(out.rate), bitsText(out.format)) : i18n("Idle"))
                    + "  ·  " + i18n("volume %1%", Math.round((out.volume || 0) * 100)) + (out.mute ? " " + i18n("(muted)") : "")

    // ---------------------------------------------------------------- view
    fullRepresentation: Item {
        id: view
        Layout.preferredWidth: Kirigami.Units.gridUnit * 26
        Layout.preferredHeight: Kirigami.Units.gridUnit * 12
        Layout.minimumWidth: Kirigami.Units.gridUnit * 16
        Layout.minimumHeight: Kirigami.Units.gridUnit * 8

        readonly property real px: Math.max(8, Math.min(height / 12, width / 30))
        readonly property real line: px * 1.4

        Rectangle {
            id: box
            anchors.fill: parent
            anchors.topMargin: view.line * 0.5
            color: Qt.rgba(0.04, 0.08, 0.1, 0.55)
            border.color: root.teal
            border.width: Math.max(1, view.px * 0.12)
            radius: view.px * 0.4

            // title and output name sitting on the top border
            Row {
                x: view.px * 1.2; y: -height / 2
                spacing: view.px * 0.5
                Rectangle {
                    width: title.implicitWidth + view.px; height: title.implicitHeight
                    color: "#0e1a1f"; radius: height / 3; opacity: 0.9
                    Text {
                        id: title; anchors.centerIn: parent
                        text: " " + Plasmoid.configuration.title + " "
                        color: root.teal; font.bold: true; font.family: root.mono; font.pixelSize: view.px
                    }
                }
                Rectangle {
                    visible: root.out !== null
                    width: Math.min(outRow.implicitWidth + view.px, box.width * 0.62); height: title.implicitHeight
                    color: "#0e1a1f"; radius: height / 3; opacity: 0.9; clip: true
                    Row {
                        id: outRow; anchors.centerIn: parent; spacing: view.px * 0.4
                        Text {   // previous output
                            visible: root.outputs.length > 1
                            text: "‹"; color: root.pink; font.family: root.mono; font.pixelSize: view.px; font.bold: true
                            MouseArea {
                                anchors.fill: parent; anchors.margins: -view.px * 0.3
                                onClicked: { var n = root.outputs.length; Plasmoid.configuration.output = root.outputs[(root.outIndex - 1 + n) % n].name }
                            }
                        }
                        Text {
                            text: "\u{F04C3}"; color: root.pink; font.family: root.nerd; font.pixelSize: view.px
                        }
                        Text {
                            text: root.out ? root.out.desc : ""
                            color: root.pink; font.family: root.mono; font.pixelSize: view.px
                            elide: Text.ElideRight
                            width: Math.min(implicitWidth, box.width * 0.62 - view.px * 5)
                            MouseArea {   // click the name: back to "whatever is the default output"
                                anchors.fill: parent
                                onClicked: Plasmoid.configuration.output = ""
                            }
                        }
                        Text {   // next output
                            visible: root.outputs.length > 1
                            text: "›"; color: root.pink; font.family: root.mono; font.pixelSize: view.px; font.bold: true
                            MouseArea {
                                anchors.fill: parent; anchors.margins: -view.px * 0.3
                                onClicked: { var n = root.outputs.length; Plasmoid.configuration.output = root.outputs[(root.outIndex + 1) % n].name }
                            }
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                visible: !root.online || !root.out
                text: !root.online ? i18n("no data: is miku-gauged running?") : i18n("no sound output")
                color: root.dim; font.family: root.mono; font.pixelSize: view.px
            }

            // three knobs: rate, bit depth (stepped), volume (bigger)
            RowLayout {
                visible: root.online && root.out !== null
                anchors.fill: parent
                anchors.topMargin: view.line * 0.9
                anchors.bottomMargin: view.px * 0.5
                anchors.leftMargin: view.px; anchors.rightMargin: view.px
                spacing: view.px

                Repeater {
                    model: 3
                    delegate: ColumnLayout {
                        id: col
                        required property int index
                        readonly property bool isVol: index === 2
                        readonly property bool isRate: index === 0
                        // Bluetooth and virtual outputs pick their own rate and depth: volume only
                        visible: isVol || (root.out !== null && root.out.tunable !== false)
                        Layout.fillWidth: true; Layout.fillHeight: true
                        Layout.preferredWidth: isVol ? 1.35 : 1
                        Layout.maximumWidth: index === 1 ? view.px * 6.5 * Math.max(2, root.fmtChoices.length) + view.px : -1
                        Layout.minimumWidth: index === 1 ? view.px * 5.2 * Math.max(1, root.fmtChoices.length) : 0
                        spacing: view.px * 0.15

                        readonly property bool isBits: index === 1
                        Item { Layout.fillHeight: true; visible: col.isBits }    // centre the selector
                        Switcher {
                            visible: col.isBits
                            Layout.fillWidth: true
                            // room for "32-bit float" style labels: about 5.5 characters' width per option
                            Layout.minimumWidth: view.px * 5.2 * Math.max(1, root.fmtChoices.length)
                            Layout.maximumWidth: view.px * 6.5 * Math.max(1, root.fmtChoices.length)
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredHeight: view.px * 2.2
                            px: view.px
                            font: root.mono
                            options: root.fmtChoices.map(function (f) { return root.bitsText(f) })
                            index: root.fmtWant >= 0 ? root.fmtWant : root.fmtNow
                            isPending: root.fmtWant >= 0 && root.fmtWant !== root.fmtNow
                            enabled: !root.applying
                            opacity: enabled ? 1 : 0.5
                            onPicked: (i) => { root.fmtWant = i; applyTimer.restart() }
                        }
                        Item { Layout.fillHeight: true; visible: col.isBits }
                        Knob {
                            id: k
                            visible: !col.isBits
                            Layout.fillWidth: true; Layout.fillHeight: true
                            Layout.alignment: Qt.AlignHCenter
                            px: view.px
                            steps: col.isVol ? 0 : (col.isRate ? root.rateChoices.length : Math.max(1, root.fmtChoices.length))
                            value: col.isVol ? root.volShown : 0
                            index: col.isRate ? (root.rateWant >= 0 ? root.rateWant : root.rateNow)
                                 : (root.fmtWant >= 0 ? root.fmtWant : root.fmtNow)
                            isPending: !col.isVol && (col.isRate ? root.rateWant >= 0 && root.rateWant !== root.rateNow
                                                                 : root.fmtWant >= 0 && root.fmtWant !== root.fmtNow)
                            muted: col.isVol && root.out !== null && root.out.mute
                            enabled: col.isVol || !root.applying
                            opacity: enabled ? 1 : 0.5
                            onMoved: (v, i) => {
                                if (col.isVol) root.setVolume(v)
                                else if (col.isRate) { root.rateWant = i; applyTimer.restart() }
                                else { root.fmtWant = i; applyTimer.restart() }
                            }
                            onReleased: if (!col.isVol) applyTimer.restart()
                            onClicked: if (col.isVol && root.out) root.post("/audio/volume", { name: root.out.name, mute: "toggle" }, function () { root.load() })

                            // value in the middle of the knob
                            Text {
                                anchors.centerIn: parent
                                text: col.isVol ? (root.out && root.out.mute ? i18n("MUTE") : Math.round(root.volShown * 100) + "%")
                                    : col.isRate ? root.rateText(root.rateChoices[k.index])
                                    : root.bitsText(root.fmtChoices[k.index])
                                color: k.muted ? root.dim : (k.isPending ? root.pink : root.fg)
                                font.family: root.mono; font.bold: true
                                font.pixelSize: Math.max(7, Math.min(k.width, k.height) * (col.isVol ? 0.13 : 0.11))
                            }
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: col.isVol ? i18n("VOLUME") : col.isRate ? i18n("SAMPLE RATE") : i18n("BIT DEPTH")
                            color: root.teal; font.bold: true; font.family: root.mono; font.pixelSize: view.px * 0.85
                        }
                        Text {   // what the hardware runs at right now
                            Layout.alignment: Qt.AlignHCenter
                            text: col.isVol ? (root.out && root.out["default"] ? i18n("default output") : i18n("not the default"))
                                : root.applying ? i18n("applying…")
                                : (col.isBits ? root.fmtWant >= 0 && root.fmtWant !== root.fmtNow : k.isPending) ? i18n("sets in a moment")
                                : !root.out || !root.out.rate ? i18n("idle")
                                : i18n("now %1", col.isRate ? root.rateText(root.out.rate) : root.bitsText(root.out.format))
                            color: root.applying || (col.isBits ? root.fmtWant >= 0 && root.fmtWant !== root.fmtNow : k.isPending) ? root.pink : root.dim
                            font.family: root.mono; font.pixelSize: view.px * 0.75
                        }
                    }
                }
            }
        }
    }
}
