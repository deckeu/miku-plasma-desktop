import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_bars: barsSpin.value
    property string cfg_audioSource
    property alias cfg_sensitivity: sensitivitySpin.value
    property alias cfg_interval: intervalSpin.value
    property alias cfg_colors: colorsField.text
    property alias cfg_barOpacity: barOpacitySlider.value
    property alias cfg_smoothing: smoothSpin.value
    property alias cfg_showSticker: stickerBox.checked
    property alias cfg_stickerFolder: stickerFolderField.text
    property string cfg_stickerWhen
    property alias cfg_stickerOpacity: opacitySlider.value
    property alias cfg_stickerBrightness: brightSlider.value
    Kirigami.FormLayout {
        QQC2.ComboBox {
            id: sourceBox
            Kirigami.FormData.label: i18n("Visualize:")
            textRole: "text"
            valueRole: "value"
            model: [ { text: i18n("All sound output"), value: "all" },
                     { text: i18n("Only the playback selected in Miku Player"), value: "selected" } ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(cfg_audioSource))
            onActivated: cfg_audioSource = currentValue
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18n("\"Only the selected playback\" listens to that app or browser tab alone. If it can't be found, all sound output is shown.")
        }
        QQC2.SpinBox {
            id: barsSpin
            Kirigami.FormData.label: i18n("Bars:")
            from: 0; to: 256; editable: true
            textFromValue: function (v) { return v === 0 ? i18n("Auto (fit width)") : String(v) }
            valueFromText: function (t) { var n = parseInt(t); return isNaN(n) ? 0 : n }
        }
        QQC2.SpinBox {
            id: sensitivitySpin
            Kirigami.FormData.label: i18n("CAVA sensitivity (%):")
            from: 0; to: 1000; editable: true
            textFromValue: function (v) { return v === 0 ? i18n("Use CAVA default") : String(v) }
            valueFromText: function (t) { return parseInt(t) || 0 }
        }
        QQC2.SpinBox {
            id: intervalSpin
            Kirigami.FormData.label: i18n("Refresh every (ms):")
            from: 8; to: 200; editable: true
        }
        QQC2.SpinBox {
            id: smoothSpin
            Kirigami.FormData.label: i18n("Glide (ms):")
            from: 1; to: 200; editable: true
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18n("How quickly bars catch up with the music. Lower = snappier, higher = softer.")
        }
        QQC2.TextField {
            id: colorsField
            Kirigami.FormData.label: i18n("Gradient, bottom to top:")
            placeholderText: "#1e6fd9,#2a8fe0,#39c5bb,#86cecb,#d7f5f2"
        }
        Row {
            Kirigami.FormData.label: i18n("Bar opacity:")
            spacing: Kirigami.Units.smallSpacing
            QQC2.Slider { id: barOpacitySlider; from: 5; to: 100; stepSize: 5 }
            QQC2.Label { text: barOpacitySlider.value + " %"; anchors.verticalCenter: parent.verticalCenter }
        }
        QQC2.CheckBox {
            id: stickerBox
            Kirigami.FormData.label: i18n("Sticker:")
            text: i18n("Dancing sticker behind the bars")
        }
        QQC2.ComboBox {
            id: whenBox
            Kirigami.FormData.label: i18n("Show it:")
            enabled: stickerBox.checked
            textRole: "text"
            valueRole: "value"
            model: [ { text: i18n("During any playback"), value: "playback" },
                     { text: i18n("Only when music is playing"), value: "music" } ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(cfg_stickerWhen))
            onActivated: cfg_stickerWhen = currentValue
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: i18n("Music services count as music. For YouTube, the video's own category decides (Music or not). Elsewhere, clues in the title and channel are used.")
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
