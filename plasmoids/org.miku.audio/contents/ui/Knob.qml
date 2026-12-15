import QtQuick

// A rotary knob: drag up/down (or sideways) or scroll to turn it. Continuous (steps = 0) or
// with click-stop positions (steps = number of positions). The value arc sweeps 270 degrees.
Item {
    id: knob
    property real value: 0              // 0..1 (continuous)
    property int index: 0               // 0..steps-1 (stepped)
    property int steps: 0
    property var labels: []             // stepped: a short label per position (drawn around the dial)
    property color accent: "#39c5bb"
    property color pending: "#f17fa6"
    property bool isPending: false
    property color tickColor: "#2c4a52"
    property real px: 12
    property bool muted: false
    signal moved(real value, int index)    // while turning
    signal released()                      // turning ended
    signal clicked()                       // pressed and let go without turning

    readonly property real pos: steps > 1 ? index / (steps - 1) : value
    readonly property real a0: Math.PI * 0.75                       // 7:30 o'clock
    readonly property real sweep: Math.PI * 1.5
    readonly property real r: Math.min(width, height) / 2

    onPosChanged: dial.requestPaint()
    onAccentChanged: dial.requestPaint()
    onIsPendingChanged: dial.requestPaint()
    onMutedChanged: dial.requestPaint()
    onStepsChanged: dial.requestPaint()

    Canvas {
        id: dial
        anchors.fill: parent
        antialiasing: true
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"), w = width, h = height, cx = w / 2, cy = h / 2, R = knob.r
            c.reset()
            var col = knob.muted ? "#5a6b70" : (knob.isPending ? knob.pending : knob.accent)
            // tick ring
            var n = knob.steps > 1 ? knob.steps : 31
            for (var i = 0; i < n; i++) {
                var t = i / (n - 1), a = knob.a0 + knob.sweep * t
                var on = t <= knob.pos + 1e-6
                var big = knob.steps > 1 || i % 5 === 0
                c.strokeStyle = on ? col : knob.tickColor
                c.lineWidth = Math.max(1, R * (big ? 0.035 : 0.022))
                c.beginPath()
                c.moveTo(cx + Math.cos(a) * R * (big ? 0.80 : 0.84), cy + Math.sin(a) * R * (big ? 0.80 : 0.84))
                c.lineTo(cx + Math.cos(a) * R * 0.92, cy + Math.sin(a) * R * 0.92)
                c.stroke()
            }
            // value arc (track + filled part)
            c.lineCap = "round"
            c.lineWidth = Math.max(2, R * 0.06)
            c.strokeStyle = "#16262b"
            c.beginPath(); c.arc(cx, cy, R * 0.70, knob.a0, knob.a0 + knob.sweep); c.stroke()
            if (knob.pos > 0.001) {
                c.strokeStyle = col
                c.beginPath(); c.arc(cx, cy, R * 0.70, knob.a0, knob.a0 + knob.sweep * knob.pos); c.stroke()
            }
            // knob body: dark metal with a soft top light
            var g = c.createRadialGradient(cx - R * 0.18, cy - R * 0.22, R * 0.05, cx, cy, R * 0.6)
            g.addColorStop(0, "#3d5a62"); g.addColorStop(0.55, "#1b2c31"); g.addColorStop(1, "#0b1417")
            c.fillStyle = g
            c.beginPath(); c.arc(cx, cy, R * 0.58, 0, Math.PI * 2); c.fill()
            c.lineWidth = Math.max(1, R * 0.025); c.strokeStyle = "#0a1215"
            c.beginPath(); c.arc(cx, cy, R * 0.58, 0, Math.PI * 2); c.stroke()
            // grip: fine ridges around the edge
            c.strokeStyle = "rgba(255,255,255,0.06)"; c.lineWidth = Math.max(1, R * 0.012)
            for (var k = 0; k < 48; k++) {
                var b = Math.PI * 2 * k / 48
                c.beginPath()
                c.moveTo(cx + Math.cos(b) * R * 0.50, cy + Math.sin(b) * R * 0.50)
                c.lineTo(cx + Math.cos(b) * R * 0.57, cy + Math.sin(b) * R * 0.57)
                c.stroke()
            }
            // pointer
            var pa = knob.a0 + knob.sweep * knob.pos
            c.lineCap = "round"; c.lineWidth = Math.max(2, R * 0.07); c.strokeStyle = col
            c.beginPath()
            c.moveTo(cx + Math.cos(pa) * R * 0.20, cy + Math.sin(pa) * R * 0.20)
            c.lineTo(cx + Math.cos(pa) * R * 0.48, cy + Math.sin(pa) * R * 0.48)
            c.stroke()
        }
    }

    // drag to turn: 1.4 knob heights for the full sweep; for steps, the same distance per step
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.SizeVerCursor
        preventStealing: true
        property real startY: 0
        property real startX: 0
        property real startPos: 0
        property bool turned: false
        onPressed: (m) => { startY = m.y; startX = m.x; startPos = knob.pos; turned = false }
        onPositionChanged: (m) => {
            var d = ((startY - m.y) + (m.x - startX)) / (knob.height * 1.4)
            if (Math.abs(startY - m.y) + Math.abs(m.x - startX) > 4) turned = true
            if (!turned) return
            var p = Math.max(0, Math.min(1, startPos + d))
            if (knob.steps > 1) {
                var i = Math.round(p * (knob.steps - 1))
                if (i !== knob.index) knob.moved(i / (knob.steps - 1), i)
            } else if (Math.abs(p - knob.value) > 0.001) knob.moved(p, -1)
        }
        onReleased: { if (turned) knob.released(); else knob.clicked() }
        onWheel: (w) => {
            var up = (w.angleDelta.y || w.angleDelta.x) > 0
            if (knob.steps > 1) {
                var i = Math.max(0, Math.min(knob.steps - 1, knob.index + (up ? 1 : -1)))
                if (i !== knob.index) { knob.moved(i / (knob.steps - 1), i); knob.released() }
            } else {
                knob.moved(Math.max(0, Math.min(1, knob.value + (up ? 0.02 : -0.02))), -1)
                knob.released()
            }
        }
    }
}
