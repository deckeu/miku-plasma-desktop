import QtQuick
import QtQuick.Shapes

// One arc gauge, drawn by the GPU (Qt Quick Shapes, curve renderer).
// Full mode = the desktop look (270° arc, big number, unit, label, footnote).
// Compact mode = the panel look (full ring with the value inside, like the CPU monitor).
Item {
    id: g
    property real fraction: 0
    property color accent: "#39c5bb"
    property color track: Qt.rgba(60 / 255, 80 / 255, 90 / 255, 0.78)
    property color textColor: "#ebfaf8"
    property color dimColor: "#b4cdcd"
    property string valueText: ""
    property string unitText: ""
    property string labelText: ""
    property string footText: ""
    property bool compact: false
    property int glide: 120          // ms: the arc glides to new values instead of jumping

    readonly property real side: Math.min(width, height)
    readonly property real k: side / 300
    readonly property real stroke: compact ? side * 0.11 : 22 * k
    readonly property real radius: compact ? (side - stroke) / 2 - side * 0.02 : side / 2 - 18 * k - stroke / 2
    readonly property real startAngle: compact ? -90 : 135
    readonly property real span: compact ? 360 : 270

    property real shown: Math.max(0, Math.min(1, fraction))
    // Glide only when data is slow: at fast refresh the data itself is already smooth, and
    // animating would rebuild the arc at the monitor refresh rate (CPU work for nothing).
    Behavior on shown { enabled: g.glide > 0; NumberAnimation { duration: g.glide; easing.type: Easing.OutCubic } }

    Shape {
        id: shape
        anchors.centerIn: parent
        width: g.side
        height: g.side
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeColor: g.track
            strokeWidth: g.stroke
            fillColor: "transparent"
            capStyle: ShapePath.FlatCap
            PathAngleArc {
                centerX: g.side / 2; centerY: g.side / 2
                radiusX: g.radius; radiusY: g.radius
                startAngle: g.startAngle; sweepAngle: g.span
            }
        }
        ShapePath {
            strokeColor: g.shown > 0.002 ? g.accent : "transparent"
            strokeWidth: g.stroke
            fillColor: "transparent"
            capStyle: ShapePath.FlatCap
            PathAngleArc {
                centerX: g.side / 2; centerY: g.side / 2
                radiusX: g.radius; radiusY: g.radius
                startAngle: g.startAngle; sweepAngle: g.span * g.shown
            }
        }
    }

    // ---- desktop texts ----
    Text {
        visible: !g.compact
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -22 * g.k
        text: g.valueText
        color: g.textColor
        font.bold: true
        font.pixelSize: Math.max(8, 52 * g.k)
    }
    Text {
        visible: !g.compact
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 18 * g.k
        text: g.unitText
        color: g.dimColor
        font.pixelSize: Math.max(6, 24 * g.k)
    }
    Text {
        visible: !g.compact
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 52 * g.k
        text: g.labelText
        color: g.accent
        font.bold: true
        font.pixelSize: Math.max(6, 26 * g.k)
    }
    Text {
        visible: !g.compact && g.footText !== ""
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: g.side / 2 - 30 * g.k
        text: g.footText
        color: g.dimColor
        font.pixelSize: Math.max(6, 22 * g.k)
    }

    // ---- panel text ----
    Text {
        visible: g.compact
        anchors.centerIn: parent
        width: g.radius * 1.7
        horizontalAlignment: Text.AlignHCenter
        fontSizeMode: Text.Fit
        minimumPixelSize: 6
        font.pixelSize: g.side * 0.3
        text: g.valueText + g.unitText
        color: g.textColor
    }
}
