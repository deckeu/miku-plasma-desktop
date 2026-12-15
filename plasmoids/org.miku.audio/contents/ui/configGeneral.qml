import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: page
    property string cfg_output
    property alias cfg_title: titleField.text
    property alias cfg_applyDelay: delaySpin.value
    property var outputs: []
    readonly property var choices: {
        var out = [{ text: i18n("The default output"), value: "" }]
        for (var i = 0; i < outputs.length; i++) out.push({ text: outputs[i].desc, value: outputs[i].name })
        if (cfg_output !== "" && !outputs.some(function (o) { return o.name === cfg_output }))
            out.push({ text: cfg_output + " " + i18n("(not connected)"), value: cfg_output })
        return out
    }
    Component.onCompleted: {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || x.status !== 200) return
            try { page.outputs = JSON.parse(x.responseText).outputs || [] } catch (e) {}
        }
        x.open("GET", "http://127.0.0.1:47811/audio")
        x.send()
    }

    Kirigami.FormLayout {
        QQC2.ComboBox {
            Kirigami.FormData.label: i18n("Controls:")
            textRole: "text"
            valueRole: "value"
            model: page.choices
            currentIndex: Math.max(0, indexOfValue(cfg_output))
            onActivated: cfg_output = currentValue
        }
        QQC2.TextField {
            id: titleField
            Kirigami.FormData.label: i18n("Title:")
        }
        QQC2.SpinBox {
            id: delaySpin
            Kirigami.FormData.label: i18n("Apply rate/bit depth after (ms):")
            from: 300; to: 10000; stepSize: 100; editable: true
        }
    }
}
