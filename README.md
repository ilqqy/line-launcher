# line-launcher

An application launcher for Hyprland, written in [Quickshell](https://quickshell.org),
laid out as a command palette in the style of Raycast: a search bar over
one list of results, in one centred translucent panel blurred by the
compositor. It
replaces rofi for applications, shell commands, custom actions and
`rofi -dmenu` pipelines such as `cliphist`.

## Contents

- [Features](#features)
- [Installation](#installation)
- [Hyprland setup](#hyprland-setup)
- [Using the launcher](#using-the-launcher)
- [Keyboard and mouse](#keyboard-and-mouse)
- [Configuration](#configuration)
- [Command-line reference](#command-line-reference)
- [Theming](#theming)
- [Files and state](#files-and-state)
- [Development and tests](#development-and-tests)
- [Known limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)

## Features

- Search ported from rofi 2.x: token matching over name, generic name,
  executable, categories and keywords; normal, glob, fuzzy, regex and prefix
  matching methods; `-` negation; rofi's ranking and launch history
  (`rofi3.druncache` format, shareable with rofi).
- One ranked list for applications, custom actions and shell commands;
  applications and actions rank above command candidates.
- English/Russian keyboard-layout fallback: `вшысщкв` finds Discord.
- Opens as the search bar alone and expands downward to fit the
  results once you type; clearing the query collapses it again.
- A single result list: icon and name per row, a gliding selection
  highlight, and a section header naming what is shown.
- Shell-command mode (`>` prefix) and dmenu mode (piped stdin, e.g. the
  clipboard picker) in the same list.
- Confirm-before-running for dangerous actions.
- Damped springs for panel size, selection and scrolling. The panel edges
  settle around stationary text as the launcher opens.
- Inline arithmetic, searchable clipboard previews and automatic media downloads.
- Light or dark following the active pywal, wallust or matugen palette, with
  an automatically chosen readable accent; palette changes apply live.
- System icon theme with a generic fallback icon and a drawn letter tile when
  nothing resolves.
- Opens on Hyprland's focused monitor.

## Installation

### Flake

Run without installing:

```sh
nix run github:ilqqy/line-launcher
```

Add it as an input:

```nix
{
  inputs.line-launcher = {
    url = "github:ilqqy/line-launcher";
    inputs.nixpkgs.follows = "nixpkgs";
  };
}
```

Outputs: `packages.<system>.default` (also `.line-launcher`),
`apps.<system>.default`, `homeManagerModules.default` (also
`.line-launcher`), `nixosModules.default` (also `.line-launcher`),
`devShells.<system>.default`, `formatter`. Systems: `x86_64-linux`,
`aarch64-linux`.

### Home Manager

```nix
{inputs, ...}: {
  imports = [inputs.line-launcher.homeManagerModules.default];

  programs.line-launcher = {
    enable = true;
    font = "Inter";
    terminal = "kitty -e";
  };
}
```

Installs the package and writes `$XDG_CONFIG_HOME/line-launcher/config.json`.

### NixOS

```nix
{inputs, pkgs, ...}: {
  imports = [inputs.line-launcher.nixosModules.default];

  programs.line-launcher = {
    enable = true;
    font = "Inter";
    terminal = "kitty -e";
  };

  # The module does not install fonts.
  fonts.packages = [pkgs.inter];
}
```

Same options; writes `/etc/xdg/line-launcher/config.json`. If both modules are
used, the per-user file overrides the system one key by key.

### Fonts

The panel uses Inter throughout. `programs.line-launcher.font` sets the
family; when it is null, `"Inter"` is requested anyway. Install the font yourself, for example with `pkgs.inter` in
`fonts.packages`. Without it, fontconfig substitutes another face.

### Icon theme

Icons come from the system icon theme. Qt only reads an icon theme from
qt6ct/KDE settings, and without one it resolves against hicolor alone, which
has no generic icons. The packaged wrapper therefore exports `QS_ICON_THEME`
from `gtk-icon-theme-name` in `$XDG_CONFIG_HOME/gtk-3.0/settings.ini`, unless
`QS_ICON_THEME` is already set. When running from a checkout (no wrapper), set
`QS_ICON_THEME` yourself.

For each result the launcher asks for the entry's icon name or absolute path,
falls back to the theme's `application-x-executable`, and, when neither
resolves, draws a rounded tile with the entry's first letter. A placeholder
tile holds the slot while an icon is loading, and rows below the fold look
their icons up only once they scroll into view.

## Hyprland setup

Hyprland 0.55+ Lua configuration:

```lua
hl.bind("Super_L", hl.dsp.exec_cmd("line-launcher --toggle"), { release = true })
hl.bind("SUPER + V", hl.dsp.exec_cmd("line-launcher --clipboard"))

hl.layer_rule({
  match = { namespace = "line-launcher" },
  blur = true,
  ignore_alpha = 0.15,
  no_anim = true,
})
```

- `blur` blurs what is behind the panel.
- `ignore_alpha = 0.15` is required. The launcher is a transparent
  full-screen layer surface; blur applies only where its alpha exceeds 0.15,
  which is the panel (fill alpha 0.82 dark, 0.86 light) and not the shadow
  (kept at 0.14 or less) or the empty screen.
- `no_anim` disables Hyprland's layer animation; the launcher animates its own
  open and close, and the two would otherwise play on top of each other.

Use one binding for opening and closing, and make it `--toggle`. Do not add a
second binding that kills Quickshell separately. If Hyprland cannot find the
Home Manager package on its `PATH`, call it by profile path:

```lua
local launcher = os.getenv("HOME")
  .. "/.local/state/nix/profiles/home-manager/home-path/bin/line-launcher"
hl.bind("SUPER + SUPER_L", hl.dsp.exec_cmd(launcher .. " --toggle"))
```

A custom namespace (`--namespace NAME`) needs the same rule with that name.

## Resident launcher

By default every `--toggle` starts a new Quickshell process, and most of the
time before the panel appears is Quickshell starting up and compiling the
QML. A resident launcher pays that once: one process stays running with
its search index ready. Closing the panel unmaps the Wayland layer. Opening
it maps the layer with keyboard focus so Hyprland can deliver input to the
search field immediately.

With the modules, set

```nix
programs.line-launcher.resident = true;
```

This adds the systemd user service `line-launcher.service`
(`line-launcher --daemon`, `Restart=always`), started and stopped with
`graphical-session.target`. The Hyprland binding stays exactly as above.
Without the modules, run `line-launcher --daemon` once per session from your
compositor's autostart or a unit of your own.

How it behaves:

- `--toggle`, and a plain `line-launcher` from a terminal, go to the resident
  launcher over a per-display Unix socket using `socat`. The wrapper falls
  back to Quickshell IPC and finally to a one-off launcher.
- Every show starts clean: empty query, collapsed, list scrolled to the top,
  the first result selected, no action waiting for confirmation, and the
  panel on the monitor that has focus at that moment.
- Esc, a click outside, a launch and `--toggle` hide it with the normal close
  animation; the process keeps running.
- The application list follows `.desktop` files being added, changed or
  removed, including a profile switch: Quickshell watches the data
  directories and their parents. The launch history file and the palette and
  `config.json` are watched too.
- `--items`, `--prompt`, `--config` and `--namespace` cannot be applied to a
  process that is already running. With any of them, `--toggle` opens a
  one-off launcher; pass them to `--daemon` to configure the resident one.
- Piped menus use the same resident process. A second menu request cancels
  the open picker and returns no selection to either caller. With per-call
  options or without the socket, each menu gets its own process.

The IPC target can be called directly, with the QML directory the wrapper
exports as `LINE_LAUNCHER_QML_DIR`:

```sh
qs ipc --path "$qml_dir/resident.qml" call launcher toggle   # or show, hide
```

Trade-offs:

- Memory usage includes a resident Quickshell process and the search index.
- Environment: the service gets the systemd user manager's environment, not
  the compositor's, and applications launched from it inherit that. The
  session's `WAYLAND_DISPLAY`, `XDG_DATA_DIRS`, `PATH` and Qt variables must
  be imported into systemd (Hyprland's systemd integration, or
  `dbus-update-activation-environment --systemd --all`). The unit only starts
  when `WAYLAND_DISPLAY` is present. Variables changed later reach it only
  after a restart.
- Updates: the running process keeps the version it started with. If a
  rebuild does not restart the service, run
  `systemctl --user restart line-launcher.service`.
- Crashes: systemd restarts it after a second; `--toggle` meanwhile falls
  back to a one-off launcher. Applications started from it are not affected:
  each runs in its own scope (see
  [Where launched programs run](#where-launched-programs-run)).

## Using the launcher

### Layout

A 750 px wide panel, centred horizontally, above the vertical centre of the
focused monitor:

1. Search bar: the query. The panel opens as this bar alone (56 px).
2. Results: one scrolling list (about 8.5 rows visible) of everything that
   matches, under a section header -- "Results" while searching, "Commands"
   in `>` mode, "Items" (or the `--prompt` text) in dmenu mode. Each row
   shows the icon and the name.

Typing (anything but whitespace) expands the panel downward to fit the
results, up to 433 px tall, and it follows their count as you type; a query
with no matches leaves room for "No Results". Clearing the query collapses
it back to the bar, with the list back at its top and the first result
selected. Piped menus and `>` mode are always expanded. When the search bar is empty,
navigation and Enter do nothing.

While filtering, the panel height animates inside a fixed-size surface.
The layer surface covers the whole monitor and is never resized, and the list keeps
its full height under the panel's clip, so nothing is re-laid out per frame.
The surface takes input only where the panel is drawn, so clicks anywhere
else -- including just below a collapsed bar -- reach the windows
underneath. On Hyprland, a click outside the panel closes the launcher
(through a focus grab); elsewhere, close it with Esc.

### Search

Type to search. Results are shown in exactly the order the search engine
returns them. Desktop entries marked `NoDisplay` are hidden and duplicate
desktop IDs are removed.

Recently launched applications still rank first, most frecent first, among
the matches for what you type.

If the query matches no application or action, the other keyboard layout
(English/Russian) is tried; the text you typed stays in the field.

Applications with `Terminal=true` run in `terminal` (or `$TERMINAL`); with
neither set they run without a terminal and a warning is logged.

The launcher keeps a manually selected result when it still matches an
edited query. An index of individual characters and adjacent pairs narrows
the default application search before the rofi matcher checks each field.

### Calculator and media

Type `(125+25)*1.23` to see `184.5` in the bar. Enter copies the result.
The calculator supports parentheses, decimal commas, powers (`^`), factorials
and remainders (`%`). Use `>` to force shell mode.

Paste an HTTP or HTTPS media link on its own. After 150 ms the download
starts automatically. Editing the link or dismissing the bar cancels the job.
Unsupported links leave download mode. Command and clipboard searches never
trigger downloads.
After completion, drag the thumbnail to another app or press Enter to open
the file. Downloads go to `~/Downloads` by default. The helper caches a hash
of each URL and a content hash to reuse completed files in that directory.
Removing the file allows a fresh download.

### Shell commands

Commands take part in ordinary search: the typed text is offered as a
command (terminal icon), after any matching applications and actions,
together with matching command-history entries. Enter runs it through
`sh -c`.

Start the query with `>` to search commands only. The results become rows
under a "Commands" header: the typed command first, then history, most recent
first. Commands are matched literally (flags and punctuation are not
interpreted).

History: `$XDG_STATE_HOME/line-launcher/history.json`, most recent first,
duplicates moved to the top, capped at 200 entries.

Commands run with your user's authority, like a terminal.

### Actions

```nix
programs.line-launcher.actions = [
  { name = "Lock"; exec = "hyprlock"; }
  { name = "Suspend"; exec = "systemctl suspend"; }
  { name = "Reboot"; exec = "systemctl reboot"; confirm = true; }
  { name = "Power off"; exec = "systemctl poweroff"; icon = "system-shutdown"; confirm = true; }
];
```

Actions are matched by `name` and `exec` (`poweroff` finds "Power off") and
are ranked with applications. `icon` (theme name or absolute path) is shown
in the row; without it the generic executable icon is used. `terminal = true`
runs the command in the configured terminal.

With `confirm = true` the first Enter arms the action: the highlight turns
the danger colour and the row reads "Press Enter to confirm". A second
Enter (or `Ctrl+m`) runs it. Holding Enter does not confirm; any other
non-modifier key or a change of selection disarms it.

### Clipboard and dmenu mode

Piping into `line-launcher` lists the piped lines instead of applications,
prints the chosen line to stdout and exits 0; Esc prints nothing and exits 1:

```sh
printf 'first\nsecond\n' | line-launcher
line-launcher --clipboard
```

A tab-separated line displays its second column and returns the original
line. Labels are shortened at `maxCharacters`. Cliphist images are decoded
as they scroll into view and cached in the private menu directory until it
closes. `--clipboard` runs `cliphist list` and only calls `cliphist decode`
and `wl-copy` after a selection. Escape leaves the clipboard unchanged.

Likely passwords and tokens in numeric-ID rows are masked by default. This
heuristic can miss secrets or mask ordinary text. The original data remains
in cliphist and is returned unchanged when selected.

### Where launched programs run

Every program the launcher starts -- applications, `Terminal=true`
applications inside `terminal`, actions, `>` commands -- goes through
`launch-app.sh`, which ships next to the QML. When a systemd user manager is
running, it starts the program in a transient scope of its own:

```text
app.slice/app-line\x2dlauncher-<desktop id>-<pid>.scope
```

(`action-<name>` for actions, `command` for `>` commands, named after the
application in `systemctl --user status`). The program is then independent
of the launcher: restarting or stopping `line-launcher.service`, or a crash
of it, does not take it down, as it otherwise would with systemd's default
`KillMode=control-group`. Children it forks, and programs that daemonize,
stay in that scope.

`systemd-run --scope` creates the scope and then execs the program in the
same process, so it starts exactly as before: the launcher's environment,
the entry's `Path=` (or the launcher's working directory), the `Exec=`
arguments with field codes dropped, stdin from `/dev/null`.

Without `systemd-run` or a running user manager (checked by its socket,
`$XDG_RUNTIME_DIR/systemd/private`), or with `LINE_LAUNCHER_SCOPE=0` in the
launcher's environment, programs are started directly, as before. Piped
menus print the chosen line and start nothing. `uwsm app` is not used.

`systemd-cgls --user-unit app.slice` lists the scopes.

## Keyboard and mouse

| Input | Action |
| --- | --- |
| typing | search |
| `Up` / `Down`, `Ctrl+p` / `Ctrl+n` | previous / next result, stopping at either end |
| `Left` / `Right` and their `Shift` / `Ctrl` forms | edit the text as in any field |
| `PageUp` / `PageDown` | 8 results up / down |
| `Tab` / `Shift+Tab` | next / previous result |
| `Enter`, `Ctrl+m` | launch the selection (twice for `confirm = true` actions); nothing while collapsed |
| `Esc` | close |
| pointer motion over a row | select it |
| click a row | launch it |
| mouse wheel | scroll the results |
| click outside the panel | close (Hyprland) |

Hover selects only when the pointer actually moves, so a pointer resting
where the panel opens does not take the selection from the keyboard.

Closing fades the panel. Holding Escape retains keyboard focus until release
with a 750 ms timeout. A non-resident `--toggle` closes immediately.

## Configuration

### Module options

`programs.line-launcher.*` (Home Manager and NixOS):

| Option | Default | Effect |
| --- | --- | --- |
| `enable` | `false` | install and write `config.json` |
| `package` | flake package | package to install |
| `resident` | `false` | run a hidden resident launcher as a systemd user service (see [Resident launcher](#resident-launcher)) |
| `font` | `null` | font family; null requests Inter |
| `terminal` | `null` | terminal command for `Terminal=true` entries and `terminal = true` actions; null uses `$TERMINAL` |
| `colorsFile` | `null` | palette JSON path; null probes pywal, wallust, matugen (see [Theming](#theming)) |
| `colorsFormat` | `null` | `pywal`, `wallust` or `matugen`; inferred when null |
| `accentKey` | `"auto"` | palette key for the accent, or `auto` |
| `colors.foreground` | `null` | static fallback; reference colour for the `auto` accent choice |
| `colors.background` | `null` | static fallback; tints the panel and decides light or dark |
| `colors.accent` | `null` | static fallback accent |
| `colors.danger` | `"#d75f5f"` | confirm-state colour |
| `stylix.enable` | `false` | take the colour fallbacks from Stylix base05, base00, base0D |
| `panelWidth` | `750` | panel width in logical pixels (320–2000) |
| `panelRadius` | `12` | panel corner radius (0–28) |
| `verticalBias` | `0.38` | position from top (0) to bottom (1) |
| `rows` | `8.5` | visible results (1–30), including partial rows |
| `maskSecrets` | `true` | hide likely secrets in clipboard previews |
| `downloadDirectory` | `null` | path for media files, defaults to `~/Downloads` |
| `maxCharacters` | `60` | display cut for dmenu lines |
| `actions` | `[]` | custom actions (`name`, `exec`, `icon`, `confirm`, `terminal`) |

Still accepted, written to `config.json`, but with no effect on the current
interface: `glowEnabled`, `glowRadius`, `glowOpacity`, `auraRadius`,
`auraOpacity`, `frameWidth`, `frameHeight`, `frameFillOpacity`, `topMargin`,
`whiskerLength`, `hookLength`, `visibleItems`, `listPerspective`. The panel's
size and look are set in [`Theme.qml`](#theming).

### config.json

Without a module, create `$XDG_CONFIG_HOME/line-launcher/config.json` with
the same keys (`colors` is an object, `actions` a list). Precedence, lowest
first:

1. built-in defaults (`Config.qml`),
2. `/etc/xdg/line-launcher/config.json`,
3. `$XDG_CONFIG_HOME/line-launcher/config.json`, or the `--config` file,
4. command-line flags.

Configuration and palette files are watched; edits apply to a running
launcher.

JSON-only keys (no module option):

| Key | Default | Effect |
| --- | --- | --- |
| `matchingMethod` | `"normal"` | `normal`, `glob`, `fuzzy`, `regex`, `prefix` |
| `sortMatches` | `false` | sort by distance instead of match quality |
| `sortingMethod` | `"normal"` | `normal` (Levenshtein) or `fzf` |
| `matchFields` | `"name,generic,exec,categories,keywords"` | desktop fields searched (`comment` and `all` also accepted) |
| `preferNameMatch` | `true` | rank name matches above generic/keyword/category/exec matches |
| `normalizeMatch` | `false` | strip accents before matching |
| `drunCache` | `line-launcher.druncache` | launch-history file: absolute, or relative to `$XDG_CACHE_HOME`; `"rofi3.druncache"` shares rofi's history |
| `commandAccent` | unset | accent while the `>` prefix is active |
| `fontSize` | `14` | no effect on the current interface |

## Command-line reference

```text
line-launcher [OPTIONS]
<command> | line-launcher [OPTIONS]      # dmenu mode
```

| Flag | Effect |
| --- | --- |
| `--toggle` | close the running launcher, or open it if none is running; goes to the resident launcher when one is running |
| `--daemon` | run the resident launcher: hidden until toggled, stays running (see [Resident launcher](#resident-launcher)) |
| `--prompt TEXT` | placeholder text; in dmenu mode also the list header |
| `--config PATH` | use an alternate `config.json` |
| `-n NAME`, `--namespace NAME` | layer-shell namespace (default `line-launcher`) |
| `--items N` | override visible rows, capped at 30 |
| `--clipboard` | open the cliphist picker, used alone |
| `-h`, `--help` | usage |

Without `--toggle`, a second launcher does not stack on top of a running one
(Quickshell `--no-duplicate`); a second resident menu request cancels the first. A second
`--daemon` exits at once while one is running.

## Theming

Colours come from the active palette. With `colorsFile` unset the launcher
probes, in order, `$XDG_CACHE_HOME/wal/colors.json` (pywal),
`$XDG_CACHE_HOME/wallust/colors.json` (wallust) and
`$XDG_CACHE_HOME/matugen/colors.json` (matugen); the first readable file
wins, and the static `colors` apply when none is found. Rewriting the
palette file recolours a running launcher.

- Light or dark: dark when the palette background's HSL lightness is below
  0.5. Text is white or black at fixed opacities in either mode.
- Panel: the palette background at 82% opacity (dark) or 86% (light), a 1 px
  inner border, a soft shadow.
- Accent: for pywal/wallust with `accentKey = "auto"`, whichever of
  `color1`...`color6` is furthest from the foreground in CIEDE2000; matugen
  uses its `primary` role. Used for the caret and text selection. The chosen source and accent are printed to the log at startup.

The look is defined in [`Theme.qml`](Theme.qml), a singleton at the repo
root. Below its palette parsing, the "design tokens" section holds every
value the panel draws with:

| Group | Tokens (defaults) |
| --- | --- |
| type | `uiFont`, `searchFontSize` 18, `rowFontSize` 14, `accessoryFontSize` 13, `sectionFontSize` 12, `emptyTitleSize` 14, `emptyBodySize` 13 |
| colour | `textPrimary`, `textSecondary`, `textTertiary`, `placeholder`, `glyph`, `panelOpacity`, `panelFill`, `panelBorder`, `divider`, `shadowColor`, `selectionFill`, `dangerFill`, `caret`, `textSelection`, `fallbackIconFill` |
| radii | `radiusPanel` 12, `radiusRow` 8 |
| sizes, spacing | `panelWidth` 750, `searchHeight` 56, `sectionHeight` 30, `rowHeight` 40, `rowIconSize` 20, `listVisibleRows` 8.5, `listPageRows` 8, `shadowBlur` 48, `shadowOffsetY` 16, `emptyHeight` 128, `panelVerticalBias` 0.38, and the rest of the group; `resultsHeight`/`panelHeight` (the expanded height) are derived |
| icons | `fallbackIcon` (`application-x-executable`), `commandIcon` (`utilities-terminal`) |
| spring responses (s) | `openResponse` 0.145, `closeResponse` 0.095, `expandResponse` 0.125, `selectionResponse` 0.1 |
| durations (ms) | `revealFadeDuration` 140, `hoverDuration` 100, `fadeDuration` 120, `caretBlink` 530 |

To change the look, edit the tokens and restart the launcher (or rebuild the
package). Colour tokens choose per mode with `root.dark ? <dark> : <light>`.
Constraints:

- `panelFill` alpha must stay above the layer rule's `ignore_alpha` (0.15),
  or the blur behind the panel is dropped; `shadowColor` alpha must stay
  below it, or the shadow region gets blurred too.
- Keep the closing spring short enough for the 120 ms fade.

## Files and state

| Path | Purpose |
| --- | --- |
| `/etc/xdg/line-launcher/config.json` | system configuration |
| `$XDG_CONFIG_HOME/line-launcher/config.json` | user configuration |
| `$XDG_CACHE_HOME/line-launcher.druncache` | application/action launch history (rofi format, 25 entries) |
| `$XDG_STATE_HOME/line-launcher/history.json` | shell-command history |
| `$XDG_RUNTIME_DIR/line-launcher-$UID-resident.pid` | pid hint for the fallback IPC path |
| `$XDG_RUNTIME_DIR/line-launcher-<display>.sock` | resident control socket |
| `$XDG_CACHE_HOME/line-launcher/media/` | media file references, hashes and thumbnails |

## Development and tests

```sh
nix develop          # quickshell, Qt tooling, shellcheck, alejandra
QS_ICON_THEME=Papirus-Dark qs -p .    # run the checkout (any icon theme name)
./launcher.sh --toggle               # or through the wrapper script, with qs on PATH
```

The Nix package and dev shell include `socat`, `cliphist`, `wl-clipboard`,
Python 3.11+, `yt-dlp` and FFmpeg. For a checkout outside Nix, install these
tools on your PATH to enable the matching features.

### Test suite

```sh
./tests/run.sh
nix flake check
```

`tests/run.sh` runs headless (`QT_QPA_PLATFORM=offscreen`, isolated XDG
directories): the CLI wrapper (argument validation, dmenu output,
cancellation, `--daemon` and the IPC toggle with its fallbacks), the launch
wrapper `launch-app.sh` (the `systemd-run --scope` call and its fallbacks,
arguments, working directory and environment passed through), `launch`
(every launch path for real -- applications with arguments and `Path=`,
terminal applications, actions, `>` commands, a forking command -- each
through its own scope), `activation` (confirm and launch), `color` (CIEDE2000 and the accent choice),
`frame` (config layering, palette colours, the search field key map), `rows`
(row content, icons below the fold load on scroll, revealing the header),
`panel` (collapsed and expanded heights, keys while collapsed, collapsing
on a cleared query, the reset on every show),
`search` (matching, ranking, history, actions, commands, dmenu, layout
fallback), `detect` (palette auto-detection), `desktop-entries` (the
application list following added and removed `.desktop` files and a profile
switch), `resident` (show, hide, toggle and history reload, on `shell.qml`'s
real logic), and finally checks that `shell.qml` and `resident.qml` compile.
It exits non-zero on any failure.

### Search baseline

```sh
tests/baseline/run.sh            # compare against tests/baseline/baseline.json
tests/baseline/run.sh --record   # rewrite baseline.json
```

The baseline guards the search engine. It runs `shell.qml` verbatim up to
its `window` section marker (providers, ranking, history), `rofi-search.js`
and the providers over the machine's live desktop-entry index. Launch and
command history come from the fixtures in `tests/baseline/fixtures/`. It
pushes the 25 queries in `tests/baseline/queries.json` through and writes
each ordered result list, plus the application catalog it ran against, as
JSON.

`BASELINE: IDENTICAL` (exit 0) means every query returned the same results
in the same order, with the same entry Enter would launch, as when the
baseline was recorded. Otherwise it prints `BASELINE: DIFFERS` and a unified
diff (exit 1). A change in installed applications shows up in the `catalog`
part of the diff; on a different machine, record a baseline first and compare
against that.

## Known limitations

- Hyprland's blur is applied per pixel, on or off by `ignore_alpha`; it
  cannot fade in with the panel. It switches on, at full strength, once the
  fading panel's alpha crosses the threshold, early in the open animation.
- The shadow must stay below `ignore_alpha`, so it is lighter than macOS's.
- Icon lookups are slow when the icon theme, or a theme it inherits (hicolor,
  breeze-dark for Papirus), has no `icon-theme.cache`: about 16 ms per icon,
  so the first screen of icons fades in over placeholders for roughly 0.3 s
  after the panel appears. NixOS builds no caches unless
  `gtk.iconCache.enable = true` (its default follows
  `services.xserver.enable`); with it, the same icons load in about 80 ms.
- Without a resident launcher, `--toggle` closes instantly, without the close
  animation.

## Troubleshooting

- **The launcher reopens instead of closing.** There must be exactly one
  binding, running `line-launcher --toggle`.
- **`unknown option: --toggle`.** Hyprland finds an older package; check
  `type -a line-launcher` and rebuild, or use the profile path above.
- **The whole monitor is blurred, or nothing is.** The layer rule must match
  the namespace (`line-launcher` unless `--namespace` is used) and set
  `ignore_alpha = 0.15`.
- **Letter tiles instead of icons.** No icon theme reached Quickshell: check
  `gtk-icon-theme-name` in `~/.config/gtk-3.0/settings.ini`, or set
  `QS_ICON_THEME`.
- **Wrong font.** Inter is not installed; `fc-match Inter` shows the
  substitute.
- **Colours do not update.** The startup log names the palette file and
  format in use; an explicit `colorsFile` disables probing.
- **Inspect or close instances.** `qs list --all`, `qs kill --path <qml dir>`;
  the resident launcher is `qs list --path <qml dir>/resident.qml`, and is
  stopped with `systemctl --user stop line-launcher.service`.
- **The resident launcher shows no or old applications, or launched apps
  miss programs.** Its environment is the systemd user manager's:
  compare `systemctl --user show-environment` with your session.
- **Applications close when the launcher service restarts.** They were
  started without a scope: `systemd-cgls --user-unit line-launcher.service`
  should list nothing but Quickshell. Check that `systemd-run` is on the
  service's `PATH` and that `LINE_LAUNCHER_SCOPE` is not `0`. Applications
  started before an update to a version with scopes stay in the old
  cgroup until they exit.

## Credits

`rofi-search.js` is taken from
[wave-launcher](https://github.com/Kalkaro/wave-launcher) (MIT), which ports
the search, ranking and history logic from
[Rofi](https://github.com/davatorium/rofi) (MIT). Both licences are reproduced
in [`licenses/`](licenses/).

The spring and arithmetic parser are adapted from
[Kalkaro/aial](https://github.com/Kalkaro/aial/tree/85857a1ebab481dd548bbb712685b82c44c2a558).
Its [MIT notice](licenses/aial-MIT.txt) is included. See [LICENSE](LICENSE)
for Line Launcher’s licence.
