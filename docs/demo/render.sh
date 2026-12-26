#!/bin/bash
# Regenerates the Obsidian Vault Git Watcher demo from scratch: compile kit + scene, render frames offscreen (no window is ever
# shown, nothing is clicked or captured, the installed app is never launched, no vault or config is read), encode.
# One command: ./render.sh, after ./build.sh (it uses the libraries that build fetched).
# The panel and the reminder are the app's real views with fake data (shots.swift); the menu bar and desktop are the kit.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
KIT="${KIT:-$HERE}"; [ -f "$KIT/DemoKit.swift" ] || KIT="$HERE/../kit"          # repo: kit is vendored next to this file
APP="${APP_SRC:-$HERE/../..}"                                                   # repo: docs/demo -> repo root
GIF="${GIF:-$HERE/../demo.gif}"                                                 # repo: docs/demo.gif
BUILD="${BUILD:-${TMPDIR:-/tmp}/obsidian-vault-git-watcher-demo}"               # never inside the repo (hundreds of MB of frames)
mkdir -p "$BUILD"
swiftc -swift-version 5 -parse-as-library -O -o "$BUILD/demo" "$KIT/DemoKit.swift" "$HERE/scene.swift" & SCENE=$!
PDS="$(ls -d "$APP"/build/PadinaDesignSystem-* | tail -1)" SPARKLE="$(ls -d "$APP"/build/sparkle-* | tail -1)"
"$PDS/Scripts/build-module.sh" "$BUILD/pds" "$(uname -m)-apple-macos14" >/dev/null
SOURCES=(); for f in "$APP"/App/*.swift; do [ "$(basename "$f")" = main.swift ] || SOURCES+=("$f"); done
swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14" -F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker "$SPARKLE" \
  -I "$BUILD/pds" -L "$BUILD/pds" -lPadinaDesignSystem -o "$BUILD/shots-bin" "${SOURCES[@]}" "$HERE/shots.swift"
rm -rf "$BUILD/shots"; mkdir -p "$BUILD/shots"
"$BUILD/shots-bin" "$BUILD/shots" 2.66667 "$APP/Assets/icons/AppIcon-1024.png" -AppleLocale en_US -AppleLanguages "(en)"
wait $SCENE
rm -rf "$BUILD/frames"
OVGW_ASSETS="$APP/Assets/icons" OVGW_SHOTS="$BUILD/shots" \
  "$BUILD/demo" "$BUILD/frames" 30 -AppleLocale en_US -AppleLanguages "(en)"
POSTER=${POSTER:-276}  # dialog with the message typed, badge still on (shows the app, never the empty desktop)
"$KIT/encode.sh" "$BUILD/frames" "$GIF" "${MP4:-}" "${WEBP:-}" "${POSTER:-}"
rm -rf "$BUILD/frames"                                                            # only after a successful encode (set -e)
