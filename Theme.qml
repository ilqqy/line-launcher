pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "color.js" as Colour

// Colours.
//
// Config.colorsFile, when set, is watched at runtime through a second
// FileView. Re-running pywal/wallust/matugen rewrites that file, the watcher
// fires, and every binding below re-evaluates -- a running launcher recolours
// with no restart and no rebuild.
//
// If the file is missing, unreadable, or malformed, every accessor falls back
// to the static colours from config.json, and those in turn fall back to
// Config.builtinDefaults. Nothing here can throw.
Singleton {
    id: root

    // ------------------------------------------------------- watched source

    property var palette: ({})

    FileView {
        id: colorsFile
        path: Config.colorsFile
        watchChanges: true
        blockLoading: true
        printErrors: false
        // `text()` still returns the previous contents when fileChanged
        // fires; reload() re-reads and emits loaded with the new bytes. This
        // is what makes a wallpaper change recolour a running launcher.
        onFileChanged: colorsFile.reload()
        onLoaded: root.reloadPalette()
        onLoadFailed: root.palette = ({})
        // Config resolves its path by probing, so it can arrive after this
        // view is built. reloadPalette() reads through text(), which blocks,
        // so the new palette is in place before this handler returns.
        onPathChanged: root.reloadPalette()
    }

    function reloadPalette() {
        if (Config.colorsFile === "") {
            root.palette = ({});
            return;
        }
        try {
            const text = colorsFile.text();
            const parsed = JSON.parse(text);
            root.palette = (parsed && typeof parsed === "object") ? parsed : ({});
        } catch (e) {
            root.palette = ({});
        }
    }

    Component.onCompleted: root.reloadPalette()

    // ------------------------------------------------------------- parsing

    function isColor(value: var): bool {
        return typeof value === "string" && /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(value);
    }

    // Walks a list of candidate lookups and returns the first that yields
    // something that actually looks like a colour.
    function pick(candidates: var): var {
        for (let i = 0; i < candidates.length; i++) {
            if (root.isColor(candidates[i])) return candidates[i];
        }
        return null;
    }

    function at(object: var, key: string): var {
        return (object && typeof object === "object") ? object[key] : undefined;
    }

    // pywal and wallust both write a pywal-shaped file most of the time, but
    // wallust can also emit the palette flat at the top level, so both shapes
    // are probed for both formats.
    readonly property var walColors: root.at(root.palette, "colors") || root.palette
    readonly property var walSpecial: root.at(root.palette, "special") || root.palette

    // matugen nests by scheme; when generated with a single scheme the roles
    // sit at the top level instead.
    readonly property var matugenRoles: {
        const colors = root.at(root.palette, "colors");
        return root.at(colors, "dark") || root.at(colors, "light") || colors || root.palette;
    }

    readonly property var parsedForeground: {
        if (Config.colorsFormat === "matugen") {
            return root.pick([
                root.at(root.matugenRoles, "on_surface"),
                root.at(root.matugenRoles, "on_background"),
                root.at(root.matugenRoles, "on_primary_container")
            ]);
        }
        return root.pick([
            root.at(root.walSpecial, "foreground"),
            root.at(root.walColors, "color7"),
            root.at(root.walColors, "color15")
        ]);
    }

    // The palette background. It tints the panel glass and decides light or
    // dark, so a light scheme gets a light panel rather than a black one.
    readonly property var parsedBackground: {
        if (Config.colorsFormat === "matugen") {
            return root.pick([
                root.at(root.matugenRoles, "surface"),
                root.at(root.matugenRoles, "background"),
                root.at(root.matugenRoles, "surface_container")
            ]);
        }
        return root.pick([
            root.at(root.walSpecial, "background"),
            root.at(root.walColors, "color0")
        ]);
    }

    // ------------------------------------------------------ accent selection

    // Which palette entries are eligible when accentKey is "auto". color0 and
    // color7-15 are excluded on purpose: 0 is the background shade and 8-15 are
    // the bright variants of 1-7, so including them would mostly offer the same
    // hues twice.
    readonly property var accentCandidateKeys: [
        "color1", "color2", "color3", "color4", "color5", "color6"
    ]

    // A fixed accent key is a bet that one slot of the palette will always be
    // distinct from the foreground, and that bet loses on any near-monochrome
    // wallpaper: every candidate comes back a slightly different grey and the
    // accent stops standing out from the text. So "auto" measures instead, picking
    // whichever entry is furthest from the resolved foreground in CIEDE2000.
    // Recomputed on every palette reload, so a new wallpaper re-picks.
    readonly property var autoAccent: {
        const foreground = root.parsedForeground || Config.fallbackColors.foreground;

        let best = {"key": "", "color": "", "distance": -1};
        for (let i = 0; i < root.accentCandidateKeys.length; i++) {
            const key = root.accentCandidateKeys[i];
            const value = root.at(root.walColors, key);
            if (!root.isColor(value)) continue;

            const distance = Colour.deltaE2000(value, String(foreground));
            if (distance > best.distance) {
                best = {"key": key, "color": value, "distance": distance};
            }
        }
        return best;
    }

    // An explicit key in the config always wins over the measurement.
    readonly property string resolvedAccentKey: Config.accentKey === "auto"
        ? root.autoAccent.key
        : Config.accentKey

    readonly property var parsedAccent: {
        if (Config.colorsFormat === "matugen") {
            return root.pick([
                root.at(root.matugenRoles, "primary"),
                root.at(root.matugenRoles, "tertiary"),
                root.at(root.matugenRoles, "secondary")
            ]);
        }
        // An empty resolvedAccentKey (auto found no usable candidate) misses
        // and falls through, same as a key naming an entry that is not there.
        return root.pick([
            root.at(root.walColors, root.resolvedAccentKey),
            root.at(root.walColors, "color4"),
            root.at(root.walSpecial, "foreground")
        ]);
    }

    readonly property var parsedDanger: {
        if (Config.colorsFormat === "matugen") {
            return root.pick([
                root.at(root.matugenRoles, "error"),
                root.at(root.matugenRoles, "on_error_container")
            ]);
        }
        return root.pick([
            root.at(root.walColors, "color1"),
            root.at(root.walColors, "color9")
        ]);
    }

    // ------------------------------------------------------------- exposed

    readonly property color foreground: root.parsedForeground || Config.fallbackColors.foreground
    readonly property color background: root.parsedBackground || Config.fallbackColors.background
    readonly property color accent: root.parsedAccent || Config.fallbackColors.accent
    readonly property color danger: root.parsedDanger || Config.fallbackColors.danger

    // Palette-derived contrast colours: white on dark palettes and black on
    // light ones, plus muted variants. Part of Theme's colour API; the panel
    // itself draws with the design tokens below.
    readonly property color queryForeground:
        root.background.hslLightness < 0.5 ? "#ffffff" : "#000000"

    readonly property real mutedAlpha: 0.45
    readonly property color muted: Qt.alpha(root.foreground, root.mutedAlpha)

    readonly property color resultForeground: root.queryForeground
    readonly property real resultMutedAlpha: 0.9
    readonly property color resultMuted: Qt.alpha(root.resultForeground, root.resultMutedAlpha)
    readonly property color resultBackdrop:
        root.resultForeground.hslLightness > 0.5 ? "#000000" : "#ffffff"

    // A provider may claim its own accent (CommandProvider does, once the ">"
    // prefix is active). Setting this to a transparent colour means "no
    // override, use the global accent". The transition is animated so
    // switching prefixes recolours smoothly rather than snapping.
    property color accentOverride: "transparent"

    readonly property bool hasAccentOverride: root.accentOverride.a > 0

    property color activeAccent: root.hasAccentOverride ? root.accentOverride : root.accent

    Behavior on activeAccent {
        ColorAnimation {
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    // ---------------------------------------------------------- diagnostics

    // Which palette file was used, by which rule, and what "auto" resolved to
    // -- all on one line, at startup, every run. Both decisions are invisible
    // in the UI and wrong-looking colours are otherwise indistinguishable from
    // a parser bug, so this exists to make them answerable without adding
    // instrumentation after the fact.
    property bool decisionsLogged: false

    function describeAccent(): string {
        if (Config.colorsFormat === "matugen") {
            return String(root.accent) + " (matugen primary role)";
        }
        if (Config.accentKey !== "auto") {
            return Config.accentKey + " " + String(root.accent) + " (explicit)";
        }
        if (root.autoAccent.key === "") {
            return String(root.accent) + " (auto found no usable palette entry, fell back)";
        }
        return root.autoAccent.key + " " + root.autoAccent.color
            + " (auto, deltaE2000 " + root.autoAccent.distance.toFixed(1)
            + " from foreground " + String(root.foreground) + ")";
    }

    function logDecisions() {
        if (root.decisionsLogged) return;
        root.decisionsLogged = true;

        const source = Config.colorsFile !== ""
            ? Config.colorsFile + " (" + Config.colorsRule + ", " + Config.colorsFormat + ")"
            : "none (no colorsFile set and nothing found by probing); using config.json statics";

        console.info("line-launcher: colors=" + source + "; accent=" + root.describeAccent());
    }

    // Deferred by one event-loop pass so the probes in Config and this file's
    // own FileView have both settled before anything is reported.
    Timer {
        interval: 0
        repeat: false
        running: true
        onTriggered: root.logDecisions()
    }

    // --------------------------------------------------------------- fonts

    readonly property string fontFamily: Config.fontFamily
    readonly property int fontSize: Config.fontSize

    // ======================================================= design tokens
    //
    // Everything the launcher panel draws with: colours, radii, sizes,
    // spacing and durations. Components read these and nothing else, so the
    // whole look is retuned here.
    //
    // Light or dark follows the current palette: whatever pywal, wallust or
    // matugen resolved as the background decides, and a wallpaper change
    // that flips it flips the panel with it.

    readonly property bool dark: root.background.hslLightness < 0.5

    // ---------------------------------------------------------------- type

    // The configured font (programs.line-launcher.font), else Inter.
    readonly property string uiFont: root.fontFamily !== "" ? root.fontFamily : "Inter"

    readonly property int searchFontSize: 18
    readonly property int searchFontWeight: Font.Normal
    readonly property int rowFontSize: 14
    readonly property int accessoryFontSize: 13
    readonly property int sectionFontSize: 12
    readonly property int sectionFontWeight: Font.Medium
    readonly property int emptyTitleSize: 14
    readonly property int emptyBodySize: 13

    // -------------------------------------------------------------- colour

    // Text and glyphs are white or black at fixed alphas, so they keep their
    // contrast over whatever the blur brings through.
    readonly property color ink: root.dark ? "#ffffff" : "#000000"
    readonly property color textPrimary: Qt.alpha(root.ink, root.dark ? 0.92 : 0.86)
    readonly property color textSecondary: Qt.alpha(root.ink, root.dark ? 0.52 : 0.52)
    readonly property color textTertiary: Qt.alpha(root.ink, root.dark ? 0.36 : 0.36)
    readonly property color placeholder: Qt.alpha(root.ink, root.dark ? 0.36 : 0.36)
    readonly property color glyph: root.textSecondary

    // The panel. Tinted with the palette background so it sits in the
    // wallpaper's colour family; Hyprland's layer blur shows faintly through.
    // The fill alpha must stay above the layer rule's ignore_alpha (0.15) or
    // the blur is dropped.
    readonly property real panelOpacity: root.dark ? 0.82 : 0.86
    readonly property color panelFill: Qt.alpha(root.background, root.panelOpacity)
    readonly property color panelBorder: root.dark ? Qt.alpha("#ffffff", 0.12) : Qt.alpha("#000000", 0.10)
    readonly property color divider: Qt.alpha(root.ink, root.dark ? 0.08 : 0.08)

    // Kept below ignore_alpha (0.15): a shadow pixel above it would get the
    // blur behind it too, and the shadow would turn into a frosted halo.
    readonly property color shadowColor: Qt.rgba(0, 0, 0, root.dark ? 0.14 : 0.10)

    readonly property color selectionFill: Qt.alpha(root.ink, root.dark ? 0.10 : 0.07)
    readonly property color dangerFill: Qt.alpha(root.danger, 0.22)

    readonly property color caret: root.activeAccent
    readonly property color textSelection: Qt.alpha(root.activeAccent, 0.35)

    readonly property color fallbackIconFill: Qt.alpha(root.ink, root.dark ? 0.10 : 0.07)

    // --------------------------------------------------------------- radii

    readonly property int radiusPanel: Math.max(0, Math.min(28, Config.data.panelRadius))
    readonly property int radiusRow: 8

    // ------------------------------------------------------ sizes, spacing

    readonly property int panelWidth: Math.max(320, Math.min(2000, Config.data.panelWidth))
    readonly property int panelPadding: 16
    // Where the panel's centre sits, as a fraction of the free height above
    // it: a little above the middle, at the optical centre.
    readonly property real panelVerticalBias: Math.max(0, Math.min(1, Config.data.verticalBias))

    readonly property int searchHeight: 56
    readonly property int searchGap: 12

    // The results list. Rows sit `listInset` in from the panel's sides, with
    // their content another `rowPaddingX` in, so text lines up with the field.
    readonly property int listInset: 8
    readonly property int listPaddingY: 6
    readonly property int sectionHeight: 30
    readonly property int rowHeight: 40
    readonly property int rowSpacing: 0
    readonly property int rowIconSize: 20
    readonly property int rowPaddingX: 8
    readonly property int rowIconGap: 12
    // 8.5 rows under the header: the cut-off half row says "this scrolls".
    readonly property real listVisibleRows: Math.max(1, Math.min(30, Config.itemsOverride > 0 ? Config.itemsOverride : Config.data.rows))
    readonly property int listPageRows: Math.floor(root.listVisibleRows)

    readonly property int shadowBlur: 48
    readonly property int shadowOffsetY: 16

    readonly property int emptyGlyphSize: 28
    // The revealed area when a query matches nothing.
    readonly property int emptyHeight: 128

    // Derived layout, top to bottom: field, hairline, results. The panel is
    // `searchHeight` tall collapsed and at most `panelHeight` expanded.
    readonly property int resultsY: root.searchHeight + 1
    readonly property int resultsHeight: Math.round(2 * root.listPaddingY + root.sectionHeight
        + root.listVisibleRows * root.rowHeight)
    readonly property int panelHeight: root.resultsY + root.resultsHeight

    // --------------------------------------------------------------- icons

    readonly property string fallbackIcon: "application-x-executable"
    property var iconPaths: new Map()
    Connections {
        target: DesktopEntries
        function onApplicationsChanged() { root.iconPaths = new Map(); }
    }

    function resolveIcon(name: string): string {
        if (name.startsWith("/")) return "file://" + name;
        if (!iconPaths.has(name)) {
            const path = name ? Quickshell.iconPath(name, fallbackIcon) : Quickshell.iconPath(fallbackIcon, true);
            iconPaths.set(name, path);
        }
        return iconPaths.get(name);
    }

    readonly property string commandIcon: "utilities-terminal"

    // ----------------------------------------------------------- durations

    // Spring response in seconds. Closing must fit within the 120 ms fade.
    readonly property real openResponse: 0.145
    readonly property real closeResponse: 0.095
    readonly property real expandResponse: 0.125
    readonly property real selectionResponse: 0.1
    readonly property int revealFadeDuration: 140
    readonly property int hoverDuration: 100
    readonly property int fadeDuration: 120
    readonly property int caretBlink: 530
}
