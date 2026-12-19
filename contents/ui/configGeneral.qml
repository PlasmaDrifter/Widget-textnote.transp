import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import QtQuick.Dialogs
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami

KCM.SimpleKCM {
    id: generalPage

    property string cfg_notePages: ""
    property string cfg_notePagesDefault: ""
    property int cfg_currentPage: 0
    property int cfg_currentPageDefault: 0
    property string cfg_noteText: ""
    property string cfg_noteTextDefault: ""
    property color cfg_textColor: "#d5acd6"
    property color cfg_textColorDefault: "#d5acd6"
    property alias cfg_textSize: textSizeSpinBox.value
    property int cfg_textSizeDefault: 16
    property alias cfg_bgOpacity: opacitySlider.value
    property real cfg_bgOpacityDefault: 0.45
    property string cfg_fontFamily: "Noto Sans"
    property string cfg_fontFamilyDefault: "Noto Sans"
    property alias cfg_fontWeight: fontWeightCombo.currentIndex
    property int cfg_fontWeightDefault: 0

    property var pagesList: []
    property int activePageIndex: 0
    property bool internalChange: false
    property bool committingText: false
    property bool uiReady: false

    function saveConfig() {
        editDebounceTimer.stop();
        commitCurrentPageText();
    }

    function initPages() {
        internalChange = true;
        var raw = generalPage.cfg_notePages;
        var loaded = null;
        if (raw) {
            try {
                var parsed = JSON.parse(raw);
                if (Array.isArray(parsed) && parsed.length > 0) {
                    loaded = parsed.map(function(p) {
                        return (typeof p === "string" && p.trim() === "--- PAGE BREAK ---") ? "" : p;
                    });
                }
            } catch (e) {}
        }
        pagesList = loaded || [generalPage.cfg_noteText || ""];
        activePageIndex = Math.min(Math.max(0, generalPage.cfg_currentPage || 0), pagesList.length - 1);
        refreshComboModel();
        noteTextArea.text = pagesList[activePageIndex] || "";
        internalChange = false;
    }

    function refreshComboModel() {
        var arr = [];
        for (var i = 0; i < pagesList.length; i++) {
            arr.push(i18n("Page %1", i + 1));
        }
        pageCombo.model = arr;
        pageCombo.currentIndex = activePageIndex;
    }

    function commitCurrentPageText() {
        if (internalChange || !uiReady) return;
        var txt = noteTextArea.text;
        if (pagesList.length === 0)
            pagesList = [""];

        if (pagesList[activePageIndex] === txt)
            return;

        committingText = true;
        var p = pagesList.slice();
        p[activePageIndex] = txt;
        pagesList = p;
        generalPage.cfg_notePages = JSON.stringify(p);
        committingText = false;
    }

    function addNewPage() {
        editDebounceTimer.stop();
        var p = pagesList.slice();
        p[activePageIndex] = noteTextArea.text;
        p.push("");
        committingText = true;
        pagesList = p;
        activePageIndex = pagesList.length - 1;
        refreshComboModel();
        internalChange = true;
        noteTextArea.text = "";
        internalChange = false;
        generalPage.cfg_notePages = JSON.stringify(p);
        generalPage.cfg_currentPage = activePageIndex;
        committingText = false;
    }

    function deleteCurrentPage() {
        if (pagesList.length <= 1) return;
        editDebounceTimer.stop();
        var p = pagesList.slice();
        p.splice(activePageIndex, 1);
        committingText = true;
        pagesList = p;
        activePageIndex = Math.min(activePageIndex, pagesList.length - 1);
        refreshComboModel();
        internalChange = true;
        noteTextArea.text = pagesList[activePageIndex] || "";
        internalChange = false;
        generalPage.cfg_notePages = JSON.stringify(p);
        generalPage.cfg_currentPage = activePageIndex;
        committingText = false;
    }

    function selectPage(idx) {
        if (idx < 0 || idx >= pagesList.length || idx === activePageIndex) return;
        editDebounceTimer.stop();
        var p = pagesList.slice();
        p[activePageIndex] = noteTextArea.text;
        committingText = true;
        pagesList = p;
        generalPage.cfg_notePages = JSON.stringify(p);
        activePageIndex = idx;
        generalPage.cfg_currentPage = idx;
        committingText = false;
        internalChange = true;
        noteTextArea.text = pagesList[idx] || "";
        internalChange = false;
    }

    onCfg_notePagesChanged: {
        if (uiReady && !internalChange && !committingText)
            initPages();
    }

    onCfg_fontFamilyChanged: {
        if (uiReady)
            fontFamilyCombo.syncFromConfig();
    }

    Timer {
        id: editDebounceTimer
        interval: 150
        onTriggered: generalPage.commitCurrentPageText()
    }

    Kirigami.FormLayout {
        RowLayout {
            Kirigami.FormData.label: i18n("Text Color:")
            
            Rectangle {
                id: colorPreview
                Layout.preferredWidth: 50
                Layout.preferredHeight: 30
                border.color: "gray"
                border.width: 1
                radius: 3
                color: generalPage.cfg_textColor
                
                MouseArea {
                    anchors.fill: parent
                    onClicked: colorDialog.open()
                }
            }
            
            QQC2.Label {
                text: generalPage.cfg_textColor.toString()
            }
        }
        
        ColorDialog {
            id: colorDialog
            title: i18n("Choose Text Color")
            selectedColor: generalPage.cfg_textColor
            onAccepted: {
                generalPage.cfg_textColor = selectedColor
            }
        }
        
        QQC2.SpinBox {
            id: textSizeSpinBox
            Kirigami.FormData.label: i18n("Text Size:")
            from: 8
            to: 48
            stepSize: 1
        }

        QQC2.ComboBox {
            id: fontFamilyCombo
            Kirigami.FormData.label: i18n("Font Family:")
            readonly property var sortedFamilies: Qt.fontFamilies().sort()
            model: sortedFamilies
            Layout.fillWidth: true
            displayText: currentIndex >= 0
                ? currentText
                : (generalPage.cfg_fontFamily.length > 0
                    ? i18n("%1 (missing)", generalPage.cfg_fontFamily)
                    : i18n("Select a font…"))
            function syncFromConfig() {
                var idx = sortedFamilies.indexOf(generalPage.cfg_fontFamily);
                currentIndex = idx;
            }
            Component.onCompleted: syncFromConfig()
            onActivated: {
                generalPage.cfg_fontFamily = currentText
            }
        }

        QQC2.ComboBox {
            id: fontWeightCombo
            Kirigami.FormData.label: i18n("Font weight:")
            model: [
                i18n("Normal"),
                i18n("Medium"),
                i18n("Demi-Bold"),
                i18n("Bold")
            ]
        }
        
        RowLayout {
            Kirigami.FormData.label: i18n("Background Opacity:")
            
            QQC2.Slider {
                id: opacitySlider
                from: 0.0
                to: 1.0
                stepSize: 0.05
                Layout.fillWidth: true
            }
            
            QQC2.Label {
                text: Math.round(opacitySlider.value * 100) + "%"
            }
        }
        
        Item {
            Kirigami.FormData.isSection: true
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Page Management:")

            QQC2.ComboBox {
                id: pageCombo
                Layout.fillWidth: true
                onActivated: {
                    generalPage.selectPage(currentIndex);
                }
            }

            QQC2.Button {
                text: i18n("Add Page")
                icon.name: "list-add"
                onClicked: {
                    generalPage.addNewPage();
                }
            }

            QQC2.Button {
                text: i18n("Delete Page")
                icon.name: "list-remove"
                enabled: generalPage.pagesList.length > 1
                onClicked: {
                    generalPage.deleteCurrentPage();
                }
            }
        }
        
        QQC2.TextArea {
            id: noteTextArea
            Kirigami.FormData.label: i18n("Page Content:")
            Kirigami.FormData.labelAlignment: Qt.AlignTop
            placeholderText: i18n("Edit note content for the selected page…")
            Layout.fillWidth: true
            wrapMode: QQC2.TextArea.Wrap
            selectByMouse: true
            Layout.minimumHeight: Kirigami.Units.gridUnit * 12
            implicitHeight: Math.max(Layout.minimumHeight, contentHeight + topPadding + bottomPadding)
            onActiveFocusChanged: {
                if (!activeFocus && !generalPage.internalChange) {
                    editDebounceTimer.stop();
                    generalPage.commitCurrentPageText();
                }
            }
            onTextChanged: {
                if (!generalPage.internalChange)
                    editDebounceTimer.restart();
            }
        }
    }

    Component.onCompleted: {
        generalPage.initPages();
        fontFamilyCombo.syncFromConfig();
        generalPage.uiReady = true;
    }
}
