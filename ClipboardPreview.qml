import QtQuick
import Quickshell.Io

// Only decode visible rows. Reuse the image while filtering the same menu.
// The wrapper removes the private directory when the request ends.
Item {
    id: preview
    required property string imageId
    property string readyPath: ""
    readonly property string directory: Config.dmenuInputPath.slice(0, -6)
    readonly property string file: directory + "/image-" + imageId

    function request() {
        if (decode.running || !directory || !/^\d+$/.test(imageId)) return;
        decode.command = ["sh", "-c",
            'test -s "$2" || { cliphist decode "$1" > "$2.tmp" && mv -- "$2.tmp" "$2"; }',
            "preview", imageId, file];
        decode.running = true;
    }

    onFileChanged: Qt.callLater(request)
    Component.onCompleted: request()

    Process {
        id: decode
        onExited: code => {
            if (command[5] !== preview.file) Qt.callLater(preview.request);
            else if (code === 0) preview.readyPath = preview.file;
        }
    }

    Text {
        anchors.centerIn: parent
        color: Theme.textSecondary
        text: "▧"
        visible: picture.status !== Image.Ready
    }
    Image {
        id: picture
        anchors.fill: parent
        asynchronous: true
        cache: false
        sourceSize: Qt.size(88, 64)
        fillMode: Image.PreserveAspectFit
        source: preview.readyPath === preview.file ? "file://" + preview.file : ""
    }
}
