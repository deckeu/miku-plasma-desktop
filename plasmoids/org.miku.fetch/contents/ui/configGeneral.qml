import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_greeting: greetingField.text
    property alias cfg_showSwatches: swatchBox.checked
    Kirigami.FormLayout {
        QQC2.TextField { id: greetingField; Kirigami.FormData.label: i18n("Greeting:") }
        QQC2.CheckBox { id: swatchBox; Kirigami.FormData.label: i18n("Colour swatches:"); text: i18n("Show") }
    }
}
