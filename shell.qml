//@ pragma Env QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "providers"
import "calculator.js" as Calculator
import "rofi-search.js" as RofiSearch

ShellRoot {
    id: shell

    // ------------------------------------------------------------- providers

    // The static sources share an index. Dynamic providers keep the general matcher.
    readonly property list<Provider> providers: [
        DrunProvider {
            available: !Config.dmenuMode
        },
        ActionsProvider {
            available: !Config.dmenuMode
        },
        CommandProvider {
            id: commands
            available: !Config.dmenuMode
        },
        DmenuProvider { id: menu }
    ]

    readonly property string rawText: frame.text

    // A standalone URL owns the bar. Never pass it to the shell, even when
    // yt-dlp rejects it (query strings can contain shell metacharacters).
    readonly property string mediaUrl: {
        if (Config.dmenuMode || activeProvider || !rawText.includes("://")) return "";
        const link = rawText.trim();
        return /^https?:\/\/[^\s/?#@]+(?:[/?#]\S*)?$/i.test(link) ? link : "";
    }
    readonly property var answer: !Config.dmenuMode && !mediaUrl && !activeProvider
        ? Calculator.calculate(rawText) : null

    // The provider whose prefix the query opens with, if any.
    readonly property var activeProvider: {
        if (shell.rawText.length === 0) return null;
        for (let i = 0; i < shell.providers.length; i++) {
            const provider = shell.providers[i];
            if (!provider.available || provider.prefix === "") continue;
            if (shell.rawText.startsWith(provider.prefix)) return provider;
        }
        return null;
    }

    readonly property string activePrefix: shell.activeProvider ? shell.activeProvider.prefix : ""
    readonly property string queryText: shell.rawText.substring(shell.activePrefix.length)

    // A provider may claim its own accent while its prefix is active; Theme
    // animates the transition.
    Binding {
        target: Theme
        property: "accentOverride"
        value: shell.activeProvider ? shell.activeProvider.accent : "transparent"
    }

    // --------------------------------------------------------------- ranking

    readonly property var catalog: {
        const records = [];
        for (const source of providers) {
            if (source.indexable) records.push(...source.candidates(""));
        }
        return RofiSearch.indexRecords(records, drunHistory);
    }
    readonly property var ranked: shell.rank()

    // One matcher over the union of every active provider's candidates, so
    // applications and actions land in a single ranked list rather than two.
    // The matching, the field ranking and the history tie-break are all
    // rofi-search.js -- this function only decides what goes in.
    function rank(): var {
        if (shell.answer !== null || shell.mediaUrl !== "") return [];
        const active = shell.activeProvider;
        const text = shell.queryText;

        // Only the default ordering separates the static catalog from
        // literal commands. Other modes keep the general provider merger.
        const indexed = !active && !Config.dmenuMode && text.trim() !== ""
            && Config.matchingMethod === "normal" && !Config.normalizeMatch && !Config.sortMatches
            && shell.providers.every(source => !source.available || source === commands
                || (source.indexable && source.resultPriority === 0));
        let records = [];
        for (let i = 0; i < shell.providers.length; i++) {
            const provider = shell.providers[i];
            if (!provider.available || (indexed && provider !== commands)) continue;

            // With a prefix active, only that provider runs. Otherwise use
            // ordinary unprefixed providers plus sources such as shell
            // commands that explicitly join the combined search.
            if (active !== null
                    ? provider !== active
                    : (provider.prefix !== "" && !provider.participatesWithoutPrefix)) continue;

            records = records.concat(provider.candidates(text));
        }

        if (text.trim().length === 0) {
            // rofi's search() matches nothing on an empty pattern, so the
            // resting order has to be chosen here.
            //
            // For applications and actions that order is frecency and nothing
            // else. rofi falls back to alphabetical once history runs out, but
            // alphabetical is not a meaningful resting state -- it just parks
            // the selection on whatever sorts first. So the untouched tail is
            // dropped: with an empty history the list is empty, and the frame
            // stands alone until the user types.
            //
            // Piped menus and command history keep the order they came in;
            // their order is the caller's, not a ranking.
            const mode = RofiSearch.emptyOrderMode(active, Config.dmenuMode);
            if (mode !== "history") return records.map(record => record.entry);

            const known = records.filter(record =>
                RofiSearch.historySortIndex(record, shell.drunHistory) !== null);
            return RofiSearch.sortApplicationsLikeRofi(known, shell.drunHistory)
                .map(record => record.entry);
        }

        const options = {
            "matchingMethod": Config.matchingMethod,
            "normalizeMatch": Config.normalizeMatch,
            "sort": Config.sortMatches,
            "sortingMethod": Config.sortingMethod,
            "matchFieldsSpec": Config.matchFields,
            "drunHistory": shell.drunHistory,
            "useDrunHistory": true,
            "preferNameMatch": Config.preferNameMatch
        };
        if (indexed) {
            options.commandsOnly = true;
            return RofiSearch.searchCatalog(text, shell.catalog, options)
                .concat(RofiSearch.search(text, records, options));
        }
        return active === null && !Config.dmenuMode
            ? RofiSearch.searchWithKeyboardFallback(text, records, options)
            : RofiSearch.search(text, records, options);
    }

    // currentIndex is authoritative. The lane's scroll position is derived
    // from it inside ResultList, never the reverse.
    property int currentIndex: 0
    readonly property bool confirming: activation.confirming

    // Only an explicit selection follows a result across query edits.
    property string pickedId: ""
    onRawTextChanged: {
        activation.armedItem = null;
        if (!rawText.trim()) pickedId = "";
    }
    onRankedChanged: {
        const index = pickedId ? ranked.findIndex(item => item.id === pickedId) : -1;
        if (index < 0) pickedId = "";
        currentIndex = Math.max(0, index);
    }

    // -------------------------------------------------------- launch history

    // rofi's rofi3.druncache, byte-for-byte: "{score} {desktop_id}" lines,
    // capped at 25 entries, rebased so the least recent sits at 0. Keeping the
    // format means Config.drunCache can point at rofi's own cache file and the
    // two share history.
    property int drunHistoryGeneration: 0

    readonly property var drunHistory: {
        shell.drunHistoryGeneration;
        if (!drunCacheFile.loaded) return ({});
        return RofiSearch.parseDrunHistory(drunCacheFile.text());
    }

    FileView {
        id: drunCacheFile

        path: Config.drunCachePath
        blockLoading: true
        blockWrites: true
        atomicWrites: true
        printErrors: false
        // A resident launcher outlives any one read: rofi, or another
        // line-launcher process, may record launches in the meantime.
        watchChanges: Config.resident

        // `text()` still returns the previous contents when fileChanged
        // fires; reload() re-reads and emits loaded with the new bytes.
        onFileChanged: drunCacheFile.reload()
        onLoaded: shell.drunHistoryGeneration += 1
        onLoadFailed: shell.drunHistoryGeneration += 1
    }

    function recordLaunch(item: var) {
        // Command history is the command provider's own file, and dmenu keys
        // are line positions that mean nothing across runs.
        if (!item.source.usesDrunHistory) return;
        if (!item.id) return;

        const current = drunCacheFile.loaded ? drunCacheFile.text() : "";
        drunCacheFile.setText(RofiSearch.recordDrunLaunch(current, item.id));
        shell.drunHistoryGeneration += 1;
    }

    // ------------------------------------------------------------- activate

    ActivationController {
        id: activation
        selectedItem: shell.ranked[shell.currentIndex] || null
        onCancel: shell.close(shell.closeFade)
        onLaunch: item => {
            shell.recordLaunch(item);
            item.source.activate(item.payload);
            if (item.source === menu) server.finish(true);
            shell.close(shell.closeCollapse);
        }
    }

    // -------------------------------------------------------- open handling

    // False until the window is on screen, and again once a resident launcher
    // has hidden it. Everything the entrance animates rests at its off state
    // while this is false, so the animation starts from the first visible
    // frame rather than running while the surface is still hidden waiting on
    // the monitor.
    property bool entered: false

    // -------------------------------------------------------- close handling

    readonly property int closeNone: 0
    readonly property int closeCollapse: 1
    readonly property int closeFade: 2

    property int closing: shell.closeNone

    function close(mode: int) {
        if (shell.closing !== shell.closeNone) return;
        server.finish(false);
        activation.closing = true;
        activation.armedItem = null;
        shell.closing = mode;
        exitTimer.interval = mode === shell.closeCollapse ? 160 : 120;
        exitTimer.start();
    }

    Timer {
        id: exitTimer
        repeat: false
        onTriggered: shell.finishClose()
    }

    property bool escapeHeld: false
    Timer { id: escapeTimeout; interval: 750; onTriggered: shell.releaseEscape() }
    function releaseEscape() {
        if (!escapeHeld) return;
        escapeHeld = false;
        escapeTimeout.stop();
        if (!exitTimer.running && closing !== closeNone) finishClose();
    }

    function finishClose() {
        if (escapeHeld) return;
        if (!Config.resident) {
            Qt.quit();
            return;
        }
        shell.shown = false;
        shell.entered = false;
        Config.menuDirectory = "";
        shell.resetSession();
    }

    // ------------------------------------------------------- resident mode

    // A one-shot launcher is shown from the start and quits when it closes.
    // The resident instance (launcher.sh --daemon) starts hidden, hides when
    // it closes, and is shown again over IPC by launcher.sh --toggle.
    property bool shown: !Config.resident

    ResidentServer {
        id: server
        onRequested: verb => {
            if (verb === "toggle") shell.toggle();
            else shell.show();
        }
        onMenuRequested: directory => {
            if (shell.shown && shell.closing === shell.closeNone) shell.resetSession();
            Config.menuDirectory = directory;
            shell.show();
        }
        onAbandoned: shell.hide()
    }

    IpcHandler {
        id: ipc

        target: "launcher"
        enabled: Config.resident

        function toggle(): void {
            shell.toggle();
        }
        function show(): void {
            shell.show();
        }
        function hide(): void {
            shell.hide();
        }
    }

    function toggle() {
        if (shell.shown && shell.closing === shell.closeNone) shell.close(shell.closeFade);
        else shell.show();
    }

    function hide() {
        if (shell.shown) shell.close(shell.closeFade);
    }

    function show() {
        if (!server.client && Config.resident) Config.menuDirectory = "";
        if (shell.shown) {
            // Reopened during the exit animation: cancel it, and the entrance
            // runs back from wherever the exit had reached. The window stays
            // mapped, so the monitor is not re-resolved.
            if (shell.closing === shell.closeNone) return;
            exitTimer.stop();
            shell.resetSession();
            return;
        }

        shell.resetSession();
        // The user may have moved to another monitor since the last show.
        // Hyprland's IPC is long connected by now, so this normally resolves
        // on the spot; screenDeadline covers the rest.
        if (!shell.hyprlandAvailable || Hyprland.focusedMonitor !== null) shell.resolveScreen();
        shell.shown = true;
    }

    // Each show starts with an empty query and nothing armed for confirmation.
    function resetSession() {
        escapeHeld = false;
        escapeTimeout.stop();
        pickedId = "";
        frame.reset();
        shell.currentIndex = 0;
        activation.armedItem = null;
        activation.closing = false;
        shell.closing = shell.closeNone;
    }

    // -------------------------------------------------- monitor resolution

    // The launcher belongs on the monitor the user is looking at. Hyprland's
    // IPC is not up yet at component completion -- it lands a frame or two
    // later -- so the window stays hidden until either the monitor is known or
    // a short deadline passes. Outside Hyprland the deadline is skipped and
    // Quickshell's default screen is used unchanged.
    property bool screenResolved: false

    readonly property bool hyprlandAvailable: (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || "") !== ""

    function resolveScreen() {
        const monitor = Hyprland.focusedMonitor;
        if (monitor !== null) {
            const screens = Quickshell.screens;
            for (let i = 0; i < screens.length; i++) {
                const candidate = screens[i];
                const mapped = Hyprland.monitorFor(candidate);
                if (mapped === monitor || (mapped !== null && mapped.name === monitor.name)) {
                    if (window.screen !== candidate) window.screen = candidate;
                    break;
                }
            }
        }

        // Nothing matched, or no IPC at all: window.screen is left untouched,
        // which is Quickshell's default screen.
        shell.screenResolved = true;
    }

    Connections {
        target: Hyprland
        enabled: !shell.screenResolved || (Config.resident && !shell.shown)

        function onFocusedMonitorChanged() {
            shell.resolveScreen();
        }
    }

    Timer {
        id: screenDeadline
        // Only a safety net: the Connections above normally fire first.
        interval: 150
        running: shell.hyprlandAvailable && !shell.screenResolved
        onTriggered: shell.resolveScreen()
    }

    Component.onCompleted: {
        if (!shell.hyprlandAvailable) shell.resolveScreen();
        else if (Hyprland.focusedMonitor !== null) shell.resolveScreen();
    }

    // ----------------------------------------------------------------- window

    PanelWindow {
        id: window

        WlrLayershell.layer: WlrLayer.Overlay
        // Acquire focus when the layer is mapped. Hyprland may clear a grab
        // immediately on an already mapped transparent layer.
        WlrLayershell.keyboardFocus: frame.dragging ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive
        WlrLayershell.namespace: Config.namespace

        // A fixed surface lets the card expand without resizing the Wayland window.
        exclusionMode: ExclusionMode.Ignore
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        color: "transparent"
        visible: shell.screenResolved && shell.shown
        readonly property bool presenting: visible && shell.shown
        onPresentingChanged: {
            if (presenting) {
                frame.focusInput();
                shell.entered = true;
            }
        }

        Component.onCompleted: {
            Config.devicePixelRatio = Screen.devicePixelRatio;
            if (presenting) shell.entered = true;
        }

        Connections {
            target: Screen
            function onDevicePixelRatioChanged() {
                Config.devicePixelRatio = Screen.devicePixelRatio;
            }
        }

        // Input reaches the surface only where the panel is, so everything
        // else -- including the space below a collapsed bar -- passes clicks
        // through to the windows underneath.
        mask: Region {
            item: frame.container
        }

        // With the rest of the surface click-through, a click outside the
        // panel is seen as the grab being cleared, and closes the launcher.
        HyprlandFocusGrab {
            windows: [window]
            active: shell.hyprlandAvailable && window.presenting && !frame.dragging
                && shell.closing === shell.closeNone
            onCleared: if (!frame.dragging && window.presenting) shell.close(shell.closeFade)
        }

        Item {
            id: stage

            width: Math.min(frame.implicitWidth, parent.width - 40)
            height: Math.min(frame.implicitHeight, parent.height - 32)
            x: Config.snap((parent.width - width) / 2)
            y: Config.snap((parent.height - height) * Theme.panelVerticalBias)
            visible: shell.shown
            opacity: Math.max(0, Math.min(1, presence.value))
            Spring {
                id: presence
                value: 0
                target: shell.entered && shell.closing === shell.closeNone ? 1 : 0
                response: target ? Theme.openResponse : Theme.closeResponse
                precision: 0.003
                enabled: shell.shown
            }

            LauncherPanel {
                id: frame

                anchors.fill: parent

                stretch: Config.snap(15 * (1 - stage.opacity))
                answer: shell.answer
                mediaUrl: shell.mediaUrl
                mode: Config.dmenuMode ? "menu" : frame.downloadMode ? "download"
                    : shell.answer !== null ? "calculator" : shell.activeProvider ? "terminal" : "search"
                results: shell.ranked
                currentIndex: shell.currentIndex
                confirming: shell.confirming
                closing: shell.closing !== shell.closeNone

                appMode: !Config.dmenuMode && shell.activeProvider === null
                showRowIcons: !Config.dmenuMode
                listTitle: Config.dmenuMode
                    ? (Config.prompt || (menu.clipboard ? qsTr("Clipboard") : qsTr("Items")))
                    : qsTr("Commands")
                placeholder: Config.prompt !== ""
                    ? Config.prompt
                    : (Config.dmenuMode ? qsTr("Search…") : qsTr("Search for apps and commands…"))

                onSelectRequested: index => {
                    if (shell.closing !== shell.closeNone) return;
                    shell.currentIndex = index;
                    shell.pickedId = shell.rawText.trim() || Config.dmenuMode
                        ? shell.ranked[index]?.id || "" : "";
                }
                onAccepted: {
                    if (shell.closing !== shell.closeNone) return;
                    if (shell.answer !== null) {
                        Quickshell.execDetached(["wl-copy", "--", shell.answer]);
                        shell.close(shell.closeFade);
                    } else activation.activate();
                }
                onCancelled: {
                    shell.escapeHeld = true;
                    escapeTimeout.restart();
                    shell.close(shell.closeFade);
                }
                onDismissed: shell.close(shell.closeFade)
                onEscapeReleased: shell.releaseEscape()
                onKeyActivity: (key, modifiers) => activation.keyActivity(key, modifiers)
            }
        }
    }
}
