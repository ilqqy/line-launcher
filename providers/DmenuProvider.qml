import QtQuick
import Quickshell
import Quickshell.Io
import "root:/" as Root

// dmenu replacement. Active only when launcher.sh found stdin was not a tty
// and staged the piped lines into a file; the application providers switch
// themselves off in that case.
//
// A line containing tabs displays its second tab-separated column but returns
// the whole original line, matching rofi's -display-columns 2.
Provider {
    id: root

    providerId: "dmenu"
    available: Root.Config.dmenuMode

    // Line positions mean nothing across runs, and piped menus should come out
    // in the order they were piped in.
    usesDrunHistory: false
    orderWhenEmpty: "asIs"

    property var lines: []
    readonly property bool clipboard: lines.length > 0 && /^\d+\t/.test(lines[0])

    FileView {
        id: input

        path: Root.Config.dmenuInputPath
        blockLoading: true
        printErrors: false

        onLoaded: root.loadLines()
        onPathChanged: if (!path) root.lines = []
        onLoadFailed: root.lines = []
    }

    // FileView skips unchanged text even when the path changes. Each
    // request gets its own writer so choosing the same item twice works.
    Component {
        id: writer
        FileView {
            preload: false
            blockWrites: true
            atomicWrites: true
            printErrors: false
        }
    }

    function loadLines() {
        const text = input.text();
        if (!text) {
            root.lines = [];
            return;
        }

        // A trailing newline is a line terminator, not an empty final entry.
        const raw = text.split("\n");
        if (raw.length > 0 && raw[raw.length - 1] === "") raw.pop();
        root.lines = raw;
    }

    // Mask only cliphist-shaped rows. Generic dmenu input keeps its labels.
    function looksSecret(label: string): bool {
        if (/^(gh[pousr]_|github_pat_|sk-|AKIA|xox[baprs]-|eyJ[A-Za-z0-9_-]+\.)/.test(label)) return true;
        if (!/^\S{8,128}$/.test(label) || /[\/\\]|@.+\.[a-z]+$/i.test(label)) return false;
        return /\d/.test(label) && /[a-z]/.test(label) && (/[A-Z]/.test(label) || /[^a-zA-Z0-9]/.test(label));
    }

    function displayFor(line: string): string {
        const columns = line.split("\t");
        const shown = columns.length > 1 ? columns[1] : line;
        if (columns.length === 2 && /^\d+$/.test(columns[0])
                && Root.Config.data.maskSecrets && looksSecret(shown.trim())) return "••••••••";
        return shown.length > Root.Config.maxCharacters
            ? shown.substring(0, Root.Config.maxCharacters - 1) + "…"
            : shown;
    }

    readonly property var prepared: root.lines.map((line, index) => {
        const image = /^(\d+)\t\[\[ binary data (.+) (\S+) (\d+x\d+) \]\]$/.exec(line);
        const record = root.candidate({
            "name": image ? qsTr("Image · %1 · %2 · %3").arg(image[3]).arg(image[4]).arg(image[2])
                          : root.displayFor(line),
            "id": "dmenu:" + index,
            "payload": line,
            "value": line
        });
        if (image) record.entry.imageId = image[1];
        return record;
    })

    function candidates(text: string): var {
        return root.prepared;
    }

    function activate(payload: var) {
        if (Root.Config.dmenuOutputPath === "") {
            console.warn("line-launcher: dmenu mode with no output path");
            return;
        }
        // blockWrites means this is on disk before the process exits, which is
        // what lets the wrapper cat it straight after qs returns.
        const output = writer.createObject(root, {path: Root.Config.dmenuOutputPath});
        output.setText(payload + "\n");
        output.destroy();
    }
}
