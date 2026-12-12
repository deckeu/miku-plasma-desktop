import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_title: titleField.text
    property alias cfg_stickerFolder: folderField.text
    property alias cfg_showStickers: stickerBox.checked
    Kirigami.FormLayout {
        QQC2.TextField { id: titleField; Kirigami.FormData.label: i18n("Box title:") }
        QQC2.CheckBox { id: stickerBox; Kirigami.FormData.label: i18n("Stickers:"); text: i18n("Show a random sticker for each song") }
        QQC2.TextField {
            id: folderField
            Kirigami.FormData.label: i18n("Sticker folder:")
            placeholderText: "~/.config/miku-desktop/gifs"
            enabled: stickerBox.checked
        }
    }
}
