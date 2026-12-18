import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: bar
    property string url: ""
    property string title: ""
    property string file: ""
    property string thumbnail: ""
    property real progress: -1
    property bool failed: false
    property string requestedUrl: ""
    property bool unsupported: false
    readonly property bool dragging: drag.active || press.pressed || tile.Drag.active
    signal dismissed()

    function accept() {
        if (file) {
            Qt.openUrlExternally(file);
            dismissed();
        } else if (failed) startDownload();
    }

    function startDownload() {
        if (!url || job.running || unsupported || file) return;
        requestedUrl = url;
        failed = false;
        progress = -1;
        job.command = ["python3", Quickshell.shellPath("media.py"), url,
                       Config.data.downloadDirectory || Config.homeDir + "/Downloads"];
        job.running = true;
    }

    Timer {
        id: delay
        interval: 150
        onTriggered: bar.startDownload()
    }

    onUrlChanged: {
        delay.stop();
        unsupported = false;
        requestedUrl = "";
        if (job.running) job.signal(15);
        title = "";
        file = "";
        thumbnail = "";
        failed = false;
        progress = -1;
        if (url) delay.restart();
    }

    Process {
        id: job
        stdout: SplitParser {
            onRead: line => {
                if (!bar.requestedUrl || bar.requestedUrl !== bar.url) return;
                const event = JSON.parse(line);
                if (event.title) bar.title = event.title;
                if (event.progress !== undefined) bar.progress = event.progress;
                if (event.file) {
                    bar.file = event.file;
                    bar.thumbnail = event.thumb;
                }
                if (event.error) bar.failed = true;
            }
        }
        onExited: code => {
            if (!bar.requestedUrl) {
                // A replacement URL may have settled while the old job exited.
                if (bar.url && !delay.running) delay.restart();
            } else if (code === 3) bar.unsupported = true;
            else if (code !== 0 || !bar.file) bar.failed = true;
        }
    }

    Text {
        anchors.left: parent.left
        anchors.right: tile.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        horizontalAlignment: Text.AlignRight
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.uiFont
        font.pixelSize: Theme.rowFontSize
        color: bar.failed ? Theme.danger : Theme.textSecondary
        text: bar.failed ? qsTr("Download failed · Enter to retry")
            : bar.file ? bar.title
            : (bar.progress >= 0 ? Math.round(bar.progress) + "%  " : "")
                + (bar.title || qsTr("Loading…"))
    }

    Rectangle {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 6
        height: 2
        radius: 1
        color: Theme.activeAccent
        width: bar.width * Math.min(1, Math.max(0, bar.progress / 100))
        visible: job.running && !bar.file
    }

    Rectangle {
        id: tile
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: visible ? 52 : 0
        height: 36
        radius: 5
        color: Theme.selectionFill
        visible: bar.file !== ""
        Text {
            anchors.centerIn: parent
            visible: image.status !== Image.Ready
            text: "↗"
            color: Theme.textPrimary
        }
        Image {
            id: image
            anchors.fill: parent
            source: bar.thumbnail
            fillMode: Image.PreserveAspectFit
            asynchronous: true
        }
        TapHandler { id: press; onTapped: bar.accept() }
        DragHandler { id: drag; target: null }
        Drag.dragType: Drag.Automatic
        Drag.supportedActions: Qt.CopyAction
        Drag.mimeData: ({"text/uri-list": bar.file + "\r\n"})
        Drag.imageSource: bar.thumbnail
        Drag.active: drag.active && visible
        Drag.onDragFinished: action => { if (action !== Qt.IgnoreAction) bar.dismissed(); }
    }
}
