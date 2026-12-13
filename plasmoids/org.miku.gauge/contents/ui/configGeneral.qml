import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_pumpChannel: pumpSpin.value
    id: page
    property int cfg_fanHeader
    property alias cfg_fanName: fanNameField.text
    // Fan list from miku-gauged: the headers that spin, plus the chosen one if it stopped.
    property var fans: ({})
    function fanRole(k) { var f = fans[String(k)]; return f && f.role ? f.role : "" }
    readonly property var fanChoices: {
        var out = [{ text: i18n("First spinning fan (not the pump)"), value: 0 }]
        var keys = Object.keys(fans).sort(function (a, b) { return a - b })
        for (var i = 0; i < keys.length; i++) {
            var f = fans[keys[i]], n = parseInt(keys[i])
            if (f.rpm <= 0 && n !== cfg_fanHeader) continue
            out.push({ text: "fan" + n + (f.role ? "  ·  " + f.role : "") + "  ·  " + (f.rpm > 0 ? f.rpm + " RPM" : i18n("not spinning now")), value: n })
        }
        if (cfg_fanHeader > 0 && !fans[String(cfg_fanHeader)])
            out.push({ text: "fan" + cfg_fanHeader + "  ·  " + i18n("not found"), value: cfg_fanHeader })
        return out
    }
    Component.onCompleted: {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || x.status !== 200) return
            try { var d = JSON.parse(x.responseText); if (d.fans) page.fans = d.fans } catch (e) {}
        }
        x.open("GET", "http://127.0.0.1:47811/state")
        x.send()
    }
    property alias cfg_fanMaxRpm: fanMaxSpin.value
    readonly property bool netKind: cfg_kind !== "pump" && cfg_kind !== "fan"
    property string cfg_traffic
    property alias cfg_stickerOpacity: opacitySlider.value
    property alias cfg_stickerBrightness: brightSlider.value
    property string cfg_kind
    property string cfg_scale
    property alias cfg_maxMbps: maxSpin.value
    property alias cfg_minKbps: minSpin.value
    property alias cfg_interval: intervalSpin.value
    property alias cfg_showSticker: stickerBox.checked
    property alias cfg_stickerMinMbps: stickerMinSpin.value
    property alias cfg_stickerMinPct: stickerPctSpin.value
    property alias cfg_stickerFolder: stickerFolderField.text
    property string cfg_stickerSide

    Kirigami.FormLayout {
        QQC2.ComboBox {
            id: kindBox
            Kirigami.FormData.label: i18n("Shows:")
            textRole: "text"
            valueRole: "value"
            model: [ { text: i18n("Download speed"), value: "download" },
                     { text: i18n("Upload speed"),   value: "upload" },
                     { text: i18n("AIO pump"),       value: "pump" },
                     { text: i18n("Fan speed"),      value: "fan" } ]
            Component.onCompleted: currentIndex = indexOfValue(cfg_kind)
            onActivated: cfg_kind = currentValue
        }
        QQC2.SpinBox {
            id: pumpSpin
            visible: cfg_kind === "pump"
            Kirigami.FormData.label: i18n("Pump on fan header:")
            from: 0; to: 7; editable: true
            textFromValue: function (v) { return v === 0 ? i18n("Detect (fastest)") : "pwm" + v }
            valueFromText: function (t) { var n = parseInt(String(t).replace(/[^0-9]/g, "")); return isNaN(n) ? 0 : n }
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18n("Which motherboard fan header the pump is plugged into. \"Detect\" picks the fastest-spinning one above 1500 RPM. Needs a motherboard fan controller Linux supports.")
        }
        QQC2.ComboBox {
            id: fanBox
            visible: cfg_kind === "fan"
            Kirigami.FormData.label: i18n("Fan:")
            textRole: "text"
            valueRole: "value"
            model: page.fanChoices
            currentIndex: Math.max(0, indexOfValue(cfg_fanHeader))
            onActivated: cfg_fanHeader = currentValue
        }
        QQC2.TextField {
            id: fanNameField
            visible: cfg_kind === "fan"
            Kirigami.FormData.label: i18n("Name:")
            placeholderText: page.fanRole(cfg_fanHeader) || i18n("e.g. Front intake")
        }
        QQC2.SpinBox {
            id: fanMaxSpin
            visible: cfg_kind === "fan"
            Kirigami.FormData.label: i18n("Full at (RPM):")
            from: 0; to: 10000; stepSize: 100; editable: true
            textFromValue: function (v) { return v === 0 ? i18n("Fastest seen") : v + " RPM" }
            valueFromText: function (t) { var n = parseInt(String(t).replace(/[^0-9]/g, "")); return isNaN(n) ? 0 : n }
        }
        QQC2.ComboBox {
            id: trafficBox
            Kirigami.FormData.label: i18n("Count:")
            enabled: netKind
            textRole: "text"
            valueRole: "value"
            model: [ { text: i18n("All traffic on the network card"), value: "all" },
                     { text: i18n("Internet only (not the local network)"), value: "internet" } ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(cfg_traffic))
            onActivated: cfg_traffic = currentValue
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18n("\"Internet only\" needs the one-time setup: sudo bash ~/.config/miku-desktop/internet-counter-setup.sh. Until then, all traffic is shown.")
        }
        QQC2.SpinBox {
            id: maxSpin
            Kirigami.FormData.label: i18n("Full at (Mb/s):")
            enabled: netKind
            from: 1; to: 100000; stepSize: 10; editable: true
        }
        QQC2.SpinBox {
            id: minSpin
            Kirigami.FormData.label: i18n("Empty below (kb/s):")
            enabled: netKind
            from: 1; to: 1000000; editable: true
        }
        QQC2.ComboBox {
            id: scaleBox
            Kirigami.FormData.label: i18n("Scale:")
            enabled: netKind
            textRole: "text"
            valueRole: "value"
            model: [ { text: i18n("Logarithmic (light traffic still visible)"), value: "log" },
                     { text: i18n("Linear (share of your plan)"), value: "linear" } ]
            Component.onCompleted: currentIndex = indexOfValue(cfg_scale)
            onActivated: cfg_scale = currentValue
        }
        QQC2.SpinBox {
            id: intervalSpin
            Kirigami.FormData.label: i18n("Refresh every (ms):")
            from: 16; to: 2000; editable: true
        }
        QQC2.CheckBox {
            id: stickerBox
            Kirigami.FormData.label: i18n("Sticker:")
            text: i18n("Dancing sticker (desktop only)")
        }
        QQC2.ComboBox {
            id: sideBox
            Kirigami.FormData.label: i18n("Sticker side:")
            enabled: stickerBox.checked
            textRole: "text"
            valueRole: "value"
            model: [ { text: i18n("Left of the gauge"), value: "left" },
                     { text: i18n("Right of the gauge"), value: "right" } ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(cfg_stickerSide))
            onActivated: cfg_stickerSide = currentValue
        }
        QQC2.SpinBox {
            id: stickerMinSpin
            visible: netKind
            Kirigami.FormData.label: i18n("Show it above (Mb/s):")
            enabled: stickerBox.checked
            from: 0; to: 100000; editable: true
        }
        QQC2.SpinBox {
            id: stickerPctSpin
            visible: !netKind
            Kirigami.FormData.label: cfg_kind === "fan" ? i18n("Show it above (% of full):") : i18n("Show it above (pump %):")
            enabled: stickerBox.checked
            from: 0; to: 100; editable: true
            textFromValue: function (v) { return v === 0 ? i18n("Always") : v + " %" }
            valueFromText: function (t) { var n = parseInt(t); return isNaN(n) ? 0 : n }
        }
        QQC2.TextField {
            id: stickerFolderField
            Kirigami.FormData.label: i18n("Sticker folder:")
            placeholderText: "~/.config/miku-desktop/gifs"
            enabled: stickerBox.checked
        }
        Row {
            Kirigami.FormData.label: i18n("Sticker opacity:")
            spacing: Kirigami.Units.smallSpacing
            enabled: stickerBox.checked
            QQC2.Slider { id: opacitySlider; from: 0; to: 100; stepSize: 5 }
            QQC2.Label { text: opacitySlider.value + " %"; anchors.verticalCenter: parent.verticalCenter }
        }
        Row {
            Kirigami.FormData.label: i18n("Sticker brightness:")
            spacing: Kirigami.Units.smallSpacing
            enabled: stickerBox.checked
            QQC2.Slider { id: brightSlider; from: -100; to: 100; stepSize: 5 }
            QQC2.Label {
                text: brightSlider.value === 0 ? i18n("normal") : (brightSlider.value > 0 ? "+" : "") + brightSlider.value
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
