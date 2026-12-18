#!/usr/bin/env bash
# Exercise the real protocol with a headless Launcher and a synthetic selection.
set -euo pipefail
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
work=$(mktemp -d)
cleanup() {
	if [ -n "${pid:-}" ]; then
		kill "$pid" 2>/dev/null || true
		wait "$pid" 2>/dev/null || true
	fi
	rm -rf -- "$work"
}
trap cleanup EXIT
export XDG_RUNTIME_DIR="$work/runtime" XDG_CONFIG_HOME="$work/config"
export XDG_STATE_HOME="$work/state" XDG_CACHE_HOME="$work/cache" QT_QPA_PLATFORM=offscreen
export LINE_LAUNCHER_QML_DIR="$work"
unset WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE LINE_LAUNCHER_CONFIG LINE_LAUNCHER_ITEMS
mkdir -m 700 "$XDG_RUNTIME_DIR"
cp -r "$repo"/*.qml "$repo"/*.js "$repo"/qmldir "$repo"/providers "$work/"
awk '/^    \/\/ -+ window$/ { exit } { print }' "$repo/shell.qml" >"$work/resident.qml"
cat >>"$work/resident.qml" <<'QML'
    QtObject {
        id: frame
        property string text: ""
        function reset() { text = ""; }
    }
    QtObject { id: window; property var screen }
    Timer {
        interval: 25
        repeat: true
        running: true
        onTriggered: {
            if (!server.client || !shell.shown || !shell.ranked.length) return;
            if (shell.ranked[0].name === "cancel") shell.hide();
            else if (shell.ranked[0].name === "choose") activation.activate();
        }
    }
}
QML
"$repo/launcher.sh" --daemon >"$work/log" 2>&1 &
pid=$!
for ((i = 0; i < 100; ++i)); do
	[ ! -S "$XDG_RUNTIME_DIR/line-launcher-default.sock" ] || break
	sleep 0.05
done
[ -S "$XDG_RUNTIME_DIR/line-launcher-default.sock" ] || { cat "$work/log"; exit 1; }
for request in choose cancel choose; do
	status=0
	printf '42\t%s\n' "$request" | timeout 4 "$repo/launcher.sh" >"$work/out" || status=$?
	if [ "$request" = cancel ]; then
		[ "$status" -eq 1 ] && [ ! -s "$work/out" ] || { cat "$work/log"; exit 1; }
	else
		[ "$status" -eq 0 ] && [ "$(cat "$work/out")" = $'42\tchoose' ] || { cat "$work/log"; exit 1; }
	fi
done
kill -0 "$pid"
echo 'ok   same resident returns piped selections and cancels between them'
