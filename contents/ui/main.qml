import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as Plasma5Support

PlasmoidItem {
    id: root
    
    width: 400
    height: 300
    
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground

    property bool disableSave: false
    property bool isApplyingConfig: false
    property bool isSaving: false
    property bool hasUnsavedChanges: false
    property bool kconfigHadData: false
    property bool pagesInitialized: false
    property bool backupInFlight: false
    property bool backupPending: false
    property bool restoreInFlight: false
    property string lastSavedNotePages: ""
    property QQC2.TextArea textAreaInstance: null
    readonly property var fontWeights: [400, 500, 600, 700]

    property var pages: [""]
    property int currentPageIndex: 0

    function resolveScriptPath() {
        var url = String(Qt.resolvedUrl("../scripts/sync_backup.py"));
        if (url.indexOf("file://") === 0)
            return decodeURIComponent(url.substring(7));

        return url;
    }

    function shellQuote(value) {
        return "'" + String(value).replace(/'/g, "'\"'\"'") + "'";
    }

    function appletIdString() {
        var idStr = String(Plasmoid.id !== undefined ? Plasmoid.id : "").trim();
        return /^\d+$/.test(idStr) ? idStr : "";
    }

    function applyCurrentPageToEditor() {
        if (root.textAreaInstance) {
            root.disableSave = true;
            root.textAreaInstance.text = root.pages[root.currentPageIndex] || "";
            root.textAreaInstance.cursorPosition = 0;
            root.disableSave = false;
        }
    }

    function writeBackupFile() {
        var idStr = root.appletIdString();
        if (!idStr)
            return;

        if (root.backupInFlight) {
            root.backupPending = true;
            return;
        }
        root.backupInFlight = true;
        var cmd = "python3 " + root.shellQuote(root.resolveScriptPath())
            + " --applet-id " + idStr
            + " --mode backup";
        executableDataSource.connectSource(cmd);
    }

    function requestRestoreBackup() {
        var idStr = root.appletIdString();
        if (!idStr || root.restoreInFlight)
            return;

        root.restoreInFlight = true;
        var cmd = "python3 " + root.shellQuote(root.resolveScriptPath())
            + " --applet-id " + idStr
            + " --mode restore";
        executableDataSource.connectSource(cmd);
    }

    function initPages() {
        if (root.isApplyingConfig || root.isSaving) return;

        var raw = Plasmoid.configuration.notePages;
        root.lastSavedNotePages = raw || "";
        var loaded = null;
        if (raw) {
            try {
                var parsed = JSON.parse(raw);
                if (Array.isArray(parsed) && parsed.length > 0) {
                    loaded = parsed.map(function(p) {
                        return (typeof p === "string" && p.trim() === "--- PAGE BREAK ---") ? "" : String(p || "");
                    });
                }
            } catch (e) {}
        }
        if (loaded && loaded.some(function(p) { return p.length > 0; })) {
            root.kconfigHadData = true;
        } else if ((Plasmoid.configuration.noteText || "").length > 0) {
            root.kconfigHadData = true;
        }
        root.pages = loaded || [Plasmoid.configuration.noteText || ""];

        var savedCurrent = Plasmoid.configuration.currentPage !== undefined ? Plasmoid.configuration.currentPage : 0;
        root.currentPageIndex = Math.min(Math.max(0, savedCurrent), root.pages.length - 1);
        root.hasUnsavedChanges = false;
        root.pagesInitialized = true;
        applyCurrentPageToEditor();
    }

    function syncCurrentText() {
        if (root.textAreaInstance) {
            var currentText = root.textAreaInstance.text;
            if (root.pages[root.currentPageIndex] !== currentText) {
                var updated = root.pages.slice();
                updated[root.currentPageIndex] = currentText;
                root.pages = updated;
            }
        }
    }

    function flushConfigToDisk() {
        if (typeof Plasmoid.configuration.writeConfig === "function")
            Plasmoid.configuration.writeConfig();
    }

    function saveNote(runBackup) {
        if (root.disableSave) return;
        saveTimer.stop();
        syncCurrentText();

        var serialized = JSON.stringify(root.pages);
        root.isApplyingConfig = true;
        root.isSaving = true;
        root.lastSavedNotePages = serialized;
        Plasmoid.configuration.notePages = serialized;
        Plasmoid.configuration.currentPage = root.currentPageIndex;
        root.flushConfigToDisk();
        root.isSaving = false;
        root.isApplyingConfig = false;
        root.kconfigHadData = true;
        root.hasUnsavedChanges = false;

        if (runBackup !== false)
            writeBackupFile();
    }

    function switchPage(newIndex) {
        if (newIndex < 0 || newIndex >= root.pages.length || newIndex === root.currentPageIndex) return;
        syncCurrentText();

        root.currentPageIndex = newIndex;
        root.isApplyingConfig = true;
        Plasmoid.configuration.currentPage = newIndex;
        root.isApplyingConfig = false;

        applyCurrentPageToEditor();
        saveNote();
    }

    function addPage() {
        syncCurrentText();

        var newPagesList = root.pages.slice();
        newPagesList.push("");
        root.pages = newPagesList;

        var newIndex = root.pages.length - 1;
        root.currentPageIndex = newIndex;
        root.isApplyingConfig = true;
        Plasmoid.configuration.currentPage = newIndex;
        root.isApplyingConfig = false;

        applyCurrentPageToEditor();
        if (root.textAreaInstance) {
            root.textAreaInstance.forceActiveFocus();
        }

        saveNote();
    }

    function deletePage(indexToDelete) {
        if (root.pages.length <= 1) return;
        if (indexToDelete === undefined || indexToDelete < 0) indexToDelete = root.currentPageIndex;

        var newPagesList = root.pages.slice();
        newPagesList.splice(indexToDelete, 1);
        root.pages = newPagesList;

        var nextIndex = Math.min(root.currentPageIndex, root.pages.length - 1);
        root.currentPageIndex = nextIndex;
        root.isApplyingConfig = true;
        Plasmoid.configuration.currentPage = nextIndex;
        root.isApplyingConfig = false;

        applyCurrentPageToEditor();
        saveNote();
    }

    Connections {
        target: Plasmoid.configuration
        function onNotePagesChanged() {
            if (root.isApplyingConfig || root.isSaving) return;
            if (Plasmoid.configuration.notePages === root.lastSavedNotePages) return;
            root.initPages();
            root.flushConfigToDisk();
            root.writeBackupFile();
        }
        function onCurrentPageChanged() {
            if (root.isApplyingConfig || root.isSaving) return;
            var newIdx = Math.min(Math.max(0, Plasmoid.configuration.currentPage || 0), root.pages.length - 1);
            if (newIdx !== root.currentPageIndex) {
                root.currentPageIndex = newIdx;
                root.applyCurrentPageToEditor();
            }
        }
    }

    Plasma5Support.DataSource {
        id: executableDataSource
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);

            if (sourceName.indexOf("--mode backup") !== -1) {
                root.backupInFlight = false;
                if (root.backupPending) {
                    root.backupPending = false;
                    root.writeBackupFile();
                }
                return;
            }

            if (sourceName.indexOf("--mode restore") !== -1) {
                root.restoreInFlight = false;
                if (root.kconfigHadData)
                    return;

                var stdout = (data["stdout"] || "").trim();
                if (!stdout)
                    return;

                try {
                    var payload = JSON.parse(stdout);
                    if (payload && Array.isArray(payload.pages) && payload.pages.length > 0) {
                        var loadedPages = payload.pages.map(function(p) {
                            return p === null || p === undefined ? "" : String(p);
                        });
                        root.pages = loadedPages;
                        root.currentPageIndex = Math.min(root.currentPageIndex, loadedPages.length - 1);
                        root.kconfigHadData = true;
                        root.applyCurrentPageToEditor();
                        var serialized = JSON.stringify(loadedPages);
                        root.isApplyingConfig = true;
                        root.isSaving = true;
                        root.lastSavedNotePages = serialized;
                        Plasmoid.configuration.notePages = serialized;
                        Plasmoid.configuration.currentPage = root.currentPageIndex;
                        root.flushConfigToDisk();
                        root.isSaving = false;
                        root.isApplyingConfig = false;
                    }
                } catch (e) {
                    console.log("Error restoring text note backup: " + e);
                }
            }
        }
    }

    Timer {
        id: saveTimer
        interval: 2000
        onTriggered: {
            root.saveNote();
        }
    }

    compactRepresentation: Item {
        Kirigami.Icon {
            anchors.fill: parent
            source: "text-x-generic"
            active: compactMouse.containsMouse
        }
        
        MouseArea {
            id: compactMouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: root.expanded = !root.expanded
        }
    }
    
    fullRepresentation: Item {
        Layout.minimumWidth: 209
        Layout.minimumHeight: 150
        Layout.preferredWidth: 209
        Layout.preferredHeight: 300
        
        Rectangle {
            anchors.fill: parent
            color: "black"
            opacity: Plasmoid.configuration.bgOpacity
            radius: 12
        }
        
        QQC2.ScrollView {
            id: scrollView
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: bottomNavBar.top
            anchors.topMargin: 10
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.bottomMargin: 4
            
            QQC2.TextArea {
                id: textArea
                width: scrollView.availableWidth
                height: Math.max(contentHeight + topPadding + bottomPadding, scrollView.availableHeight)
                color: Plasmoid.configuration.textColor
                font.pixelSize: Plasmoid.configuration.textSize
                font.family: Plasmoid.configuration.fontFamily
                font.weight: root.fontWeights[Plasmoid.configuration.fontWeight] || 400
                wrapMode: QQC2.TextArea.Wrap
                selectByMouse: true
                background: Rectangle {
                    color: "transparent"
                }

                Keys.onPressed: (event) => {
                    if (event.modifiers & Qt.AltModifier) {
                        if (event.key === Qt.Key_Left || event.key === Qt.Key_PageUp) {
                            root.switchPage(root.currentPageIndex - 1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_PageDown) {
                            root.switchPage(root.currentPageIndex + 1);
                            event.accepted = true;
                        }
                    }
                }

                TapHandler {
                    id: tapHandler
                    onTapped: (point) => {
                        var pos = point.position;
                        if (pos.y > textArea.topPadding + textArea.contentHeight || textArea.text.length === 0) {
                            textArea.cursorPosition = textArea.text.length;
                            textArea.forceActiveFocus();
                        }
                    }
                }

                onActiveFocusChanged: {
                    if (!activeFocus && (root.hasUnsavedChanges || saveTimer.running))
                        root.saveNote();
                }

                onTextChanged: {
                    if (!root.disableSave) {
                        root.hasUnsavedChanges = true;
                        saveTimer.restart();
                    }
                }
                Component.onCompleted: {
                    root.textAreaInstance = textArea;
                    if (!root.pagesInitialized)
                        root.initPages();
                    else
                        root.applyCurrentPageToEditor();
                }
                Component.onDestruction: {
                    if (root.hasUnsavedChanges || saveTimer.running)
                        root.saveNote();

                    root.textAreaInstance = null;
                }
            }
        }

        RowLayout {
            id: bottomNavBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            anchors.bottomMargin: 6
            height: 22
            spacing: 4
            opacity: root.pages.length > 1 ? (navHoverArea.hovered ? 0.95 : 0.5) : (navHoverArea.hovered ? 0.95 : 0.0)
            
            Behavior on opacity {
                NumberAnimation { duration: 150 }
            }

            HoverHandler {
                id: navHoverArea
            }

            // Container for page rectangles that automatically shrink as more pages are added
            RowLayout {
                visible: root.pages.length > 1
                Layout.fillWidth: true
                Layout.preferredHeight: 22
                Layout.alignment: Qt.AlignVCenter
                spacing: Math.max(2, Math.min(4, Math.floor(40 / Math.max(1, root.pages.length))))

                Repeater {
                    model: root.pages.length

                    Rectangle {
                        id: pageRect
                        required property int index

                        Layout.fillWidth: true
                        Layout.preferredHeight: 22
                        Layout.maximumHeight: 22
                        Layout.minimumHeight: 22
                        Layout.maximumWidth: 38
                        Layout.minimumWidth: 12
                        Layout.alignment: Qt.AlignVCenter

                        radius: Math.min(5, Math.max(3, Math.floor(pageRect.width / 4)))
                        color: root.currentPageIndex === index
                            ? Qt.alpha(Plasmoid.configuration.textColor, 0.2)
                            : (pageMouseArea.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.1))
                        border.color: root.currentPageIndex === index
                            ? Qt.alpha(Plasmoid.configuration.textColor, 0.55)
                            : (pageMouseArea.containsMouse ? Qt.rgba(1, 1, 1, 0.45) : Qt.rgba(1, 1, 1, 0.2))
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            text: (pageRect.index + 1)
                            color: Plasmoid.configuration.textColor
                            font.pixelSize: Math.max(8, Math.min(11, Math.floor(pageRect.width * 0.45)))
                            font.bold: root.currentPageIndex === pageRect.index
                        }

                        MouseArea {
                            id: pageMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.switchPage(pageRect.index)
                            }
                        }
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                visible: root.pages.length <= 1
            }

            // Delete Page Button (shown when multiple pages exist)
            Rectangle {
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                radius: 5
                visible: root.pages.length > 1
                color: deleteMouseArea.containsMouse ? Qt.rgba(1, 0.3, 0.3, 0.3) : Qt.rgba(1, 1, 1, 0.1)
                border.color: deleteMouseArea.containsMouse ? Qt.rgba(1, 0.4, 0.4, 0.6) : Qt.rgba(1, 1, 1, 0.25)
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "-"
                    color: Plasmoid.configuration.textColor
                    font.pixelSize: 13
                    font.bold: true
                }

                MouseArea {
                    id: deleteMouseArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.deletePage(root.currentPageIndex)
                }
            }

            // Add Page Button at far right
            Rectangle {
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                radius: 5
                color: addMouseArea.containsMouse ? Qt.rgba(1, 1, 1, 0.25) : Qt.rgba(1, 1, 1, 0.1)
                border.color: addMouseArea.containsMouse ? Qt.rgba(1, 1, 1, 0.5) : Qt.rgba(1, 1, 1, 0.25)
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "+"
                    color: Plasmoid.configuration.textColor
                    font.pixelSize: 13
                    font.bold: true
                }

                MouseArea {
                    id: addMouseArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.addPage()
                }
            }
        }
    }

    Component.onCompleted: {
        if (!root.pagesInitialized)
            root.initPages();

        if (!root.kconfigHadData)
            root.requestRestoreBackup();
    }

    Component.onDestruction: {
        if (root.hasUnsavedChanges || saveTimer.running)
            root.saveNote(false);
    }
}
