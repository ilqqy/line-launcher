import QtQuick
import Quickshell
import Quickshell.Io

// One request per connection. A menu keeps its connection until the caller
// gets a selection or cancels. No clipboard contents go through qs ipc.
SocketServer {
    id: server
    path: Quickshell.env("LINE_LAUNCHER_SOCKET") || ""
    active: Config.resident && path !== ""
    property var client: null
    signal requested(string verb)
    signal menuRequested(string directory)
    signal abandoned()

    function finish(selected: bool) {
        const socket = client;
        client = null;
        if (socket) socket.reply(selected ? "selected" : "cancel");
    }

    handler: Socket {
        id: peer
        property bool handled: false

        function reply(status: string) {
            peer.write(status + "\n");
            peer.flush();
            peer.connected = false;
        }

        onConnectionStateChanged: {
            if (!connected && server.client === peer) {
                server.client = null;
                server.abandoned();
            }
        }

        parser: SplitParser {
            onRead: message => {
                if (peer.handled) return;
                peer.handled = true;
                if (message === "toggle" || message === "show") {
                    server.requested(message);
                    peer.reply("ok");
                } else if (/^menu line-launcher\.[a-zA-Z0-9]+$/.test(message)) {
                    if (server.client) {
                        server.finish(false);
                        server.abandoned();
                        peer.reply("cancel");
                        return;
                    }
                    server.client = peer;
                    server.menuRequested(Quickshell.env("XDG_RUNTIME_DIR") + "/" + message.slice(5));
                } else peer.reply("invalid");
            }
        }
    }
}
