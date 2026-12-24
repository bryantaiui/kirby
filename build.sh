#!/bin/zsh
# Build Kirby and package it as build/Kirby.app (for personal use).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64

APP=build/Kirby.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/arm64-apple-macosx/release/Kirby "$APP/Contents/MacOS/Kirby"

# Copy Kirby brand mark into Resources BEFORE generating AppIcon.icns.
cp Resources/KirbyMark.png "$APP/Contents/Resources/KirbyMark.png"

# App icon: drawn by the app itself (white Kirby mark on an obsidian squircle) -> AppIcon.icns.
ICONSET="$(mktemp -d)/AppIcon.iconset"
"$APP/Contents/MacOS/Kirby" --make-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

# Scripts for the optional PDF sidecar (run only when you use a conversion that needs it).
mkdir -p "$APP/Contents/Resources/pdf-sidecar"
cp Tools/pdf_sidecar.py Tools/setup-pdf-sidecar.sh Tools/pdf-sidecar-requirements.txt "$APP/Contents/Resources/pdf-sidecar/"

# Silero VAD model for offline Dictation (MIT-licensed, ~1.2 MB).
if [[ -f "Resources/models/silero-vad-v6.2-F32.gguf" ]]; then
    mkdir -p "$APP/Contents/Resources/models"
    cp "Resources/models/silero-vad-v6.2-F32.gguf" "$APP/Contents/Resources/models/"
fi

# Bundled headless speech-to-text worker (built via Tools/kirby-asr).
if [[ -f "Tools/kirby-asr/target/release/kirby-asr" ]]; then
    mkdir -p "$APP/Contents/Helpers"
    cp "Tools/kirby-asr/target/release/kirby-asr" "$APP/Contents/Helpers/kirby-asr"
    chmod +x "$APP/Contents/Helpers/kirby-asr"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Kirby</string>
    <key>CFBundleDisplayName</key><string>Kirby</string>
    <key>CFBundleExecutable</key><string>Kirby</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>local.kirby.app</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Kirby watches your screenshot folder so new screenshots appear on the Shelf automatically.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Kirby watches Downloads so finished downloads appear on the Shelf automatically.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Kirby uses System Audio Recording only when you change an app's volume or output device in the Sound mixer.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Kirby uses your microphone only while you trigger offline voice dictation.</string>
    <!-- PDF Tools: lets "HTML to PDF" load a plain http:// page that you asked it to convert. -->
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoadsInWebContent</key><true/>
    </dict>
</dict>
</plist>
PLIST

# Sign with a stable identity when one exists (keeps TCC grants across rebuilds); otherwise ad-hoc.
SIGN_ID="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"kirby-dev"'; then
    SIGN_ID="kirby-dev"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q '"versace-dev"'; then
    SIGN_ID="versace-dev"
elif DEV_HASH=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/{print $2; exit}'); then
    if [[ -n "${DEV_HASH:-}" ]]; then SIGN_ID="$DEV_HASH"; fi
fi

if [[ -f "$APP/Contents/Helpers/kirby-asr" ]]; then
    codesign --force -s "$SIGN_ID" "$APP/Contents/Helpers/kirby-asr"
fi
codesign --force --deep -s "$SIGN_ID" "$APP"
echo "OK ($SIGN_ID) -> $PWD/$APP"
