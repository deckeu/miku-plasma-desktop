import QtQuick

// A sliding selector: the options side by side in a rounded track, with a highlight that slides
// to the chosen one. Click an option, or drag the highlight across.
Item {
    id: sw
    property var options: []            // labels
    property int index: 0
    property color accent: "#39c5bb"
    property color pending: "#f17fa6"
    property bool isPending: false
    property color dim: "#7896a0"
    property string font: "Noto Sans Mono"
    property real px: 12
    signal picked(int index)

    readonly property int n: Math.max(1, options.length)
    readonly property real seg: track.width / n
    readonly property real inset: Math.max(2, px * 0.18)
    implicitHeight: px * 2.2

    Rectangle {
        id: track
        anchors.fill: parent
        radius: height / 2
        color: "#0b1417"
        border.color: "#2c4a52"; border.width: Math.max(1, sw.px * 0.1)

        Rectangle {   // the sliding highlight
            id: thumb
            y: sw.inset
            height: track.height - sw.inset * 2
            width: sw.seg - sw.inset * 2
            radius: height / 2
            color: sw.isPending ? sw.pending : sw.accent
            Behavior on x { enabled: !ma.drag.active; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 150 } }
        }
        Binding { target: thumb; property: "x"; value: sw.index * sw.seg + sw.inset; when: !ma.drag.active }

        Row {
            anchors.fill: parent
            Repeater {
                model: sw.options
                delegate: Text {
                    required property int index
                    required property var modelData
                    width: sw.seg; height: track.height
                    horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                    text: modelData
                    color: Math.round((thumb.x - sw.inset) / sw.seg) === index ? "#0b1417" : sw.dim
                    font.family: sw.font; font.bold: true
                    font.pixelSize: Math.max(7, Math.min(sw.px, track.height * 0.42))
                }
            }
        }

        MouseArea {
            id: ma
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            drag.target: sw.n > 1 ? thumb : null
            drag.axis: Drag.XAxis
            drag.minimumX: sw.inset
            drag.maximumX: track.width - thumb.width - sw.inset
            drag.threshold: 3
            property bool dragged: false
            onPressed: dragged = false
            onPositionChanged: if (drag.active) dragged = true
            onReleased: (m) => {
                var i = dragged ? Math.round((thumb.x - sw.inset) / sw.seg) : Math.floor(m.x / sw.seg)
                i = Math.max(0, Math.min(sw.n - 1, i))
                if (i !== sw.index) sw.picked(i)
                else thumb.x = sw.index * sw.seg + sw.inset    // snap back
            }
        }
    }
}
