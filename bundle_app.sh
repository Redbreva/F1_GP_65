#!/usr/bin/env zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${F1GP65_BUILD_DIR:-$HOME/Developer/Builds/F1_GP_65}"
APP="$BUILD_DIR/F1 GP 65.app"
mkdir -p "$BUILD_DIR"

swift build --package-path "$ROOT" --scratch-path "$BUILD_DIR/.build" -c release --product F1GP65App
BIN_DIR="$(swift build --package-path "$ROOT" --scratch-path "$BUILD_DIR/.build" -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/F1GP65App" "$APP/Contents/MacOS/F1GP65App"

# Copy SwiftPM resource bundle next to executable
for b in "$BIN_DIR"/*.bundle; do
    [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"
done

# Build macOS .icns icon from assets/AppIcon.png (reframed from AppIcon_artwork.png via BBCGameKit),
# falling back to Sources/F1GP65Core/Resources/Art/icon_car.png if absent.
REFRAME="$HOME/Developer/BBCGameKit/Tools/reframe_icon.swift"
if [ -f "$ROOT/assets/AppIcon_artwork.png" ] && [ -f "$REFRAME" ]; then
    mkdir -p "$ROOT/assets"
    if [ ! -f "$ROOT/assets/AppIcon.png" ] || [ "$ROOT/assets/AppIcon_artwork.png" -nt "$ROOT/assets/AppIcon.png" ]; then
        swift "$REFRAME" "$ROOT/assets/AppIcon_artwork.png" "$ROOT/assets/AppIcon.png"
    fi
fi
ICON_SRC="$ROOT/assets/AppIcon.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$ROOT/Sources/F1GP65Core/Resources/Art/icon_car.png"
if [ -f "$ICON_SRC" ]; then
    ICONSET="$BUILD_DIR/AppIcon.iconset"
    rm -rf "$ICONSET" && mkdir -p "$ICONSET"
    for sz in 16 32 128 256 512; do
        sips -z $sz $sz "$ICON_SRC" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
        sips -z $((sz*2)) $((sz*2)) "$ICON_SRC" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" || true
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>F1GP65App</string>
    <key>CFBundleIdentifier</key><string>com.redbreva.f1gp65</string>
    <key>CFBundleName</key><string>F1 GP 65</string>
    <key>CFBundleDisplayName</key><string>F1 GP 65</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.1</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.racing-games</string>
    <key>GameMenuGenres</key>
    <array>
        <string>Simulation</string>
    </array>
    <key>NSHumanReadableCopyright</key><string>Drive the 1965 Lotus 33 across four period British circuits in a standalone Metal 3D historic Formula 1 simulator.</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>GCSupportedGameControllers</key>
    <array>
        <dict>
            <key>ProfileName</key>
            <string>ExtendedGamepad</string>
        </dict>
    </array>
    <key>GCSupportsControllerUserInteraction</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built: $APP"
