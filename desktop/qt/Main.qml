import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15

ApplicationWindow {
    id: root
    title: "Zapret 2 Universal"
    width: 820
    height: 590
    visible: true
    color: "#121924"

    RowLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 15

        // Left: strategies
        ColumnLayout {
            Layout.preferredWidth: 360
            Layout.fillHeight: true
            spacing: 8

            Label {
                text: "Стратегии"
                color: "#eff5ff"
                font.pixelSize: 16
                font.bold: true
            }
            TextField {
                id: search
                Layout.fillWidth: true
                placeholderText: "Поиск стратегий"
                color: "#eff5ff"
                background: Rectangle { radius: 9; color: "#202c3c" }
                onTextChanged: backend.searchText = text
                enabled: !backend.running
            }
            Button {
                id: favBtn
                Layout.fillWidth: true
                text: "★ Только избранное"
                checkable: true
                checked: backend.favOnly
                onCheckedChanged: backend.favOnly = checked
                enabled: !backend.running
            }
            ListView {
                id: list
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: backend.visibleKeys
                spacing: 2
                delegate: ItemDelegate {
                    width: ListView.view.width
                    text: backend.names[modelData]
                    icon.source: "file://" + backend.rootPath + "/Symbols/" + modelData + ".svg"
                    highlighted: modelData === backend.currentKey
                    enabled: !backend.running
                    onClicked: backend.currentKey = modelData
                    background: Rectangle {
                        radius: 6
                        color: modelData === backend.currentKey ? "#1c494a" : (hovered ? "#304458" : "transparent")
                    }
                    contentItem: RowLayout {
                        spacing: 8
                        Image {
                            source: "file://" + backend.rootPath + "/Symbols/" + modelData + ".svg"
                            width: 22; height: 22
                        }
                        Label {
                            text: backend.names[modelData]
                            color: modelData === backend.currentKey ? "#76efcd" : "#eff5ff"
                            Layout.fillWidth: true
                        }
                    }
                }
            }
        }

        // Right: tabs
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Label {
                text: "Zapret 2 Universal"
                color: "#eff5ff"
                font.pixelSize: 25
                font.bold: true
            }
            TabBar {
                id: tabs
                Layout.fillWidth: true
                background: Rectangle { color: "transparent" }
                TabButton { text: "Главная" }
                TabButton { text: "Настройки" }
            }
            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: tabs.currentIndex

                // ---- Home ----
                ColumnLayout {
                    spacing: 10
                    Item { Layout.fillHeight: true }
                    Label {
                        id: state
                        text: backend.stateText
                        color: "#78ebcb"
                        font.pixelSize: 17
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                    Label {
                        text: backend.choiceText
                        color: "#eff5ff"
                        font.pixelSize: 16
                        Layout.fillWidth: true
                    }
                    Button {
                        text: backend.starText
                        enabled: !backend.running
                        onClicked: backend.favorite()
                    }
                    Button {
                        id: action
                        Layout.fillWidth: true
                        text: backend.actionText
                        enabled: (backend.visibleKeys.length > 0) || backend.running
                        highlighted: true
                        onClicked: backend.toggle()
                        background: Rectangle {
                            radius: 9
                            color: action.enabled ? "#64e5bd" : "#304458"
                        }
                        contentItem: Label {
                            text: action.text
                            color: "#102129"
                            font.bold: true
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                    Button {
                        id: updateBtn
                        Layout.fillWidth: true
                        text: backend.updateText
                        visible: backend.updateVisible
                        enabled: !backend.updating
                        onClicked: backend.install_update()
                    }
                    Item { Layout.fillHeight: true }
                    Label {
                        text: "Авто проверит 24 стратегии. Сначала учитывается число успешных ответов, затем скорость. Для смены режима остановите движок."
                        color: "#9aa7bd"
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                }

                // ---- Settings ----
                ColumnLayout {
                    spacing: 6
                    Label { text: "Система"; color: "#78ebcb"; font.pixelSize: 16; font.bold: true }
                    CheckBox {
                        text: "Запускать при входе в систему"
                        checked: backend.autorun
                        onToggled: backend.autorun = checked
                    }
                    CheckBox {
                        text: "При автозапуске скрывать окно в трей"
                        checked: backend.hiddenStart
                        onToggled: backend.hiddenStart = checked
                    }
                    Label {
                        text: backend.note
                        visible: backend.note !== ""
                        color: "#ffb454"
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                    Label { text: "Сеть"; color: "#78ebcb"; font.pixelSize: 16; font.bold: true; topPadding: 10 }
                    ComboBox {
                        id: ipCombo
                        Layout.fillWidth: true
                        model: ["IPSet · выключен", "IPSet · из списка", "IPSet · все IP"]
                        currentIndex: backend.ipIndex
                        onActivated: backend.ipIndex = currentIndex
                        enabled: !backend.running
                    }
                    Button {
                        text: "Открыть списки (user-lists)"
                        onClicked: backend.openLists()
                    }
                    Label { text: "Обновления"; color: "#78ebcb"; font.pixelSize: 16; font.bold: true; topPadding: 10 }
                    Label {
                        text: backend.versionText !== "" ? ("Версия " + backend.versionText) : "Запуск из исходников, обновления отключены"
                        color: "#9aa7bd"
                    }
                    CheckBox {
                        text: "Устанавливать обновления автоматически"
                        enabled: backend.versionText !== ""
                        checked: backend.autoUpdate
                        onToggled: backend.autoUpdate = checked
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }
}
