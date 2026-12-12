import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami
import org.kde.coreaddons as KCoreAddons

PlasmoidItem {
    id: root

    readonly property string api: "http://127.0.0.1:47811"
    readonly property color teal: "#39c5bb"
    readonly property color fg: "#d7f5f2"
    readonly property var palette: ["#1b2a30", "#e05f8a", "#39c5bb", "#e6c07b", "#4f9fd6", "#c678dd", "#137a7f", "#c5d8d6",
                                    "#3c5258", "#f17fa6", "#6ee0d6", "#f2d49b", "#7cbbe6", "#e1a0f0", "#86cecb", "#ffffff"]
    property var sections: []

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground | PlasmaCore.Types.ConfigurableBackground
    preferredRepresentation: fullRepresentation

    KCoreAddons.KUser { id: kuser }

    // ---- system info from miku-gauged (it refreshes every 10 s) ----
    function load() {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || x.status !== 200) return
            try { var d = JSON.parse(x.responseText); if (d.length) root.sections = d } catch (e) {}
        }
        x.open("GET", api + "/fetch")
        x.send()
    }
    Timer { interval: 10000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.load() }

    // ---- right-click: Switch display (moves the whole Miku desktop to the next screen) ----
    P5Support.DataSource {
        id: runner
        engine: "executable"
        onNewData: (source) => disconnectSource(source)
    }
    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Switch display")
            icon.name: "video-display"
            onTriggered: runner.connectSource("setsid -f \"$HOME/.local/bin/miku-screen\" next >/dev/null 2>&1 </dev/null")
        }
    ]

    function pctColor(p) { return p < 0.5 ? "#39c5bb" : p < 0.8 ? "#e6c07b" : "#e05f8a" }
    function valueHtml(row) {
        var v = String(row.value).replace(/&/g, "&amp;").replace(/</g, "&lt;")
        if (row.pct === null || row.pct === undefined) return v
        return v.replace(/\((\d+%)\)/, "(<font color='" + pctColor(row.pct) + "'>$1</font>)")
    }

    fullRepresentation: Item {
        id: view
        Layout.preferredWidth: Kirigami.Units.gridUnit * 50
        Layout.preferredHeight: Kirigami.Units.gridUnit * 28
        Layout.minimumWidth: Kirigami.Units.gridUnit * 12
        Layout.minimumHeight: Kirigami.Units.gridUnit * 8

        // Text size: the largest that fits every line both in height and in width.
        readonly property int rowCount: {
            var n = 2 + (Plasmoid.configuration.showSwatches ? 2 : 0)
            for (var i = 0; i < root.sections.length; i++) n += root.sections[i].rows.length + 2
            return Math.max(n, 14)
        }
        readonly property int longest: {
            var m = 20
            for (var i = 0; i < root.sections.length; i++)
                for (var j = 0; j < root.sections[i].rows.length; j++)
                    m = Math.max(m, String(root.sections[i].rows[j].value).length)
            return m
        }
        // avatar (13 lines) + gap, then 14 key columns + the longest value; mono chars ≈ 0.6 em
        readonly property real px: Math.max(7, Math.min(height / (rowCount * 1.32),
                                                        width / (13 * 1.32 + 0.8 + 2.4 + 0.6 * (14 + longest))))
        readonly property real line: px * 1.32

        FontMetrics { id: fm; font.family: "Noto Sans Mono"; font.pixelSize: view.px }

        Kirigami.ShadowedImage {
            id: avatar
            x: view.line * 0.6
            y: view.line
            width: view.line * 13
            height: width
            radius: width * 0.12
            // Account picture (updates by itself when changed in System Settings → Users).
            source: kuser.faceIconUrl
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(width * 2, height * 2)
            Kirigami.Icon {     // no account picture set: a plain user icon
                anchors.fill: parent
                visible: kuser.faceIconUrl.toString() === ""
                source: "user-identity"
            }
        }

        Column {
            id: info
            x: avatar.x + avatar.width + fm.averageCharacterWidth * 4
            y: 0
            width: view.width - x
            spacing: 0

            Text {
                text: Plasmoid.configuration.greeting
                color: root.teal; font.bold: true
                font.family: "Noto Sans Mono"; font.pixelSize: view.px
                height: view.line; verticalAlignment: Text.AlignVCenter
            }
            Item { width: 1; height: view.line }

            Repeater {
                model: root.sections
                delegate: Column {
                    required property var modelData
                    required property int index
                    width: info.width
                    Text {
                        text: "▲ " + modelData.title
                        color: root.teal; font.bold: true
                        font.family: "Noto Sans Mono"; font.pixelSize: view.px
                        height: view.line; verticalAlignment: Text.AlignVCenter
                    }
                    Repeater {
                        model: modelData.rows
                        delegate: Row {
                            required property var modelData
                            height: view.line
                            readonly property string icon: String(modelData.key).split(" ")[0]
                            readonly property string label: String(modelData.key).split(" ").slice(1).join(" ")
                            Text {      // icon: Nerd Font glyphs need their own font here
                                width: fm.averageCharacterWidth * 2
                                text: parent.icon
                                color: root.teal
                                font.family: parent.icon === "▲" ? "Noto Sans Mono" : "Symbols Nerd Font Mono"
                                font.pixelSize: view.px
                                height: view.line; verticalAlignment: Text.AlignVCenter
                            }
                            Text {
                                width: fm.averageCharacterWidth * 12
                                text: parent.label
                                color: root.teal
                                font.family: "Noto Sans Mono"; font.pixelSize: view.px
                                height: view.line; verticalAlignment: Text.AlignVCenter
                            }
                            Text {
                                width: info.width - fm.averageCharacterWidth * 14
                                elide: Text.ElideRight
                                textFormat: Text.StyledText
                                text: root.valueHtml(modelData)
                                color: root.fg
                                font.family: "Noto Sans Mono"; font.pixelSize: view.px
                                height: view.line; verticalAlignment: Text.AlignVCenter
                            }
                        }
                    }
                    Item { width: 1; height: view.line }
                }
            }

            // Terminal colour swatches (two rows of eight, like fastfetch's "colors" module)
            Grid {
                visible: Plasmoid.configuration.showSwatches
                columns: 8
                Repeater {
                    model: root.palette
                    delegate: Rectangle {
                        required property var modelData
                        width: fm.averageCharacterWidth * 3
                        height: view.line
                        color: modelData
                    }
                }
            }
        }
    }
}
