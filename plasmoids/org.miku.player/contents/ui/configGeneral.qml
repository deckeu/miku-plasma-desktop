import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_stickerOpacity: opacitySlider.value
    property alias cfg_stickerBrightness: brightSlider.value
    property alias cfg_title: titleField.text
    property alias cfg_stickerFolder: folderField.text
    property alias cfg_showStickers: stickerBox.checked
    Kirigami.FormLayout {
        QQC2.TextField { id: titleField; Kirigami.FormData.label: i18n("Box title:") }
        QQC2.CheckBox { id: stickerBox; Kirigami.FormData.label: i18n("Sticker:"); text: i18n("Show the dancing sticker (off: the title box takes the full width)") }
        QQC2.TextField {
            id: folderField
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
