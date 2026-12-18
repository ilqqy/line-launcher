{
  lib,
  stdenvNoCC,
  writeShellApplication,
  quickshell,
  socat,
  wl-clipboard,
  cliphist,
  python3,
  yt-dlp,
  ffmpeg-headless,
}: let
  # QML is interpreted, not compiled -- the "build" is a copy into the store.
  # Keeping it a separate derivation means the wrapper below can reference a
  # stable path without embedding the whole source tree in its script.
  qmlSource = stdenvNoCC.mkDerivation {
    pname = "line-launcher-qml";
    version = "0.1.0";

    # Keep runtime components, helpers and third-party notices together.
    src = lib.fileset.toSource {
      root = ../.;
      fileset =
        lib.fileset.difference
        (lib.fileset.fileFilter
          (file: file.hasExt "qml" || file.hasExt "js" || file.name == "qmldir" || builtins.elem file.name ["launch-app.sh" "media.py" "aial-MIT.txt" "wave-launcher-MIT.txt" "rofi-MIT.txt"])
          ../.)
        (lib.fileset.maybeMissing ../tests);
    };

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/share/line-launcher"
      cp -r ./. "$out/share/line-launcher/"
      runHook postInstall
    '';
  };

  # The shebang and `set` line are dropped: writeShellApplication supplies its
  # own, and a second copy would trip shellcheck.
  launcherBody =
    builtins.replaceStrings
    ["#!/usr/bin/env bash\n" "set -euo pipefail\n"]
    ["" ""]
    (builtins.readFile ../launcher.sh);
in
  writeShellApplication {
    name = "line-launcher";

    runtimeInputs = [quickshell socat wl-clipboard cliphist python3 yt-dlp ffmpeg-headless];

    # Qt only picks an icon theme up from qt6ct/KDE settings; without one it
    # resolves against hicolor alone, which has no generic fallback icons.
    # Follow the GTK icon theme unless QS_ICON_THEME is already set.
    text =
      ''
        export LINE_LAUNCHER_QML_DIR="${qmlSource}/share/line-launcher"

        if [ -z "''${QS_ICON_THEME:-}" ]; then
        	gtk_settings=''${XDG_CONFIG_HOME:-$HOME/.config}/gtk-3.0/settings.ini
        	if [ -r "$gtk_settings" ]; then
        		while IFS='=' read -r key value; do
        			key=''${key//[[:space:]]/}
        			[ "$key" = gtk-icon-theme-name ] || continue
        			value=''${value#"''${value%%[![:space:]]*}"}
        			value=''${value%"''${value##*[![:space:]]}"}
        			if [ -n "$value" ]; then export QS_ICON_THEME=$value; fi
        			break
        		done <"$gtk_settings"
        	fi
        fi
      ''
      + launcherBody;

    meta = {
      description = "Wayland application launcher for Hyprland, written in Quickshell";
      homepage = "https://github.com/ilyanix/line-launcher";
      license = lib.licenses.mit;
      platforms = lib.platforms.linux;
      mainProgram = "line-launcher";
    };
  }
