import QtQuick
import QtQuick.Layouts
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

    property bool busy: false
    function poll() {
        if (busy) return
        busy = true
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            busy = false
            if (x.status !== 200) return
            try { root.values = JSON.parse(x.responseText); glide.running = true } catch (e) {}
        }
        x.open("GET", api + "/bars?n=" + barCount)
        x.send()
    }
    Timer {
        interval: Math.max(8, Plasmoid.configuration.interval)
        running: true; repeat: true; triggeredOnStart: true
        onTriggered: root.poll()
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
