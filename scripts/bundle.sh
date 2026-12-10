#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="release"
UNIVERSAL=1
MAKE_ZIP=0
APP_NAME="LaunchGrid"
BUNDLE_ID="com.launchgrid.app"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
BUILD_NUM="${BUILD_NUM:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)
            CONFIG="debug"
            shift
            ;;
        --release)
            CONFIG="release"
            shift
            ;;
        --native-only)
            UNIVERSAL=0
            shift
            ;;
        --universal)
            UNIVERSAL=1
            shift
            ;;
        --zip)
            MAKE_ZIP=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--release|--debug] [--universal|--native-only] [--zip]" >&2
            exit 1
            ;;
    esac
done

echo "==> Building $APP_NAME ($CONFIG, universal=$UNIVERSAL)..."
mkdir -p "$ROOT_DIR/build"
if [[ "$UNIVERSAL" -eq 1 ]]; then
    swift build -c "$CONFIG" --arch arm64 --product "$APP_NAME"
    ARM_BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"
    swift build -c "$CONFIG" --arch x86_64 --product "$APP_NAME"
    X86_BIN_DIR="$(swift build -c "$CONFIG" --arch x86_64 --show-bin-path)"
    BIN_PATH="$ROOT_DIR/build/${APP_NAME}-universal"
    RESOURCE_BIN_DIR="$ARM_BIN_DIR"
    lipo -create "$ARM_BIN_DIR/$APP_NAME" "$X86_BIN_DIR/$APP_NAME" -output "$BIN_PATH"
else
    swift build -c "$CONFIG" --product "$APP_NAME"
    BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
    BIN_PATH="$BIN_DIR/$APP_NAME"
    RESOURCE_BIN_DIR="$BIN_DIR"
fi
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Generating original app icon..."
ICON_PATH="$ROOT_DIR/build/AppIcon.icns"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICON_PATH"

APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"

# Copy SwiftPM resource bundles (e.g. LaunchGrid_LaunchGridCore.bundle containing category-rules.json)
CORE_RES_BUNDLE="$RESOURCE_BIN_DIR/LaunchGrid_LaunchGridCore.bundle"
if [[ ! -d "$CORE_RES_BUNDLE" ]]; then
    echo "Error: SwiftPM resource bundle not found at $CORE_RES_BUNDLE" >&2
    exit 1
fi
ditto "$CORE_RES_BUNDLE" "$RESOURCES_DIR/LaunchGrid_LaunchGridCore.bundle"
if [[ ! -f "$RESOURCES_DIR/LaunchGrid_LaunchGridCore.bundle/category-rules.json" ]]; then
    echo "Error: category-rules.json missing inside bundled LaunchGrid_LaunchGridCore.bundle" >&2
    exit 1
fi
printf "APPL????" > "$CONTENTS/PkgInfo"

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 LaunchGrid. MIT License.</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Done: $APP_BUNDLE"
lipo -info "$MACOS_DIR/$APP_NAME"

if [[ "$MAKE_ZIP" -eq 1 ]]; then
    ARCH_LABEL="universal"
    if [[ "$UNIVERSAL" -eq 0 ]]; then
        ARCH_LABEL="$(uname -m)"
    fi
    ZIP_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH_LABEL}.zip"
    ZIP_PATH="$ROOT_DIR/build/$ZIP_NAME"
    SHA_PATH="${ZIP_PATH}.sha256"
    rm -f "$ZIP_PATH" "$SHA_PATH"
    echo "==> Packaging $ZIP_PATH..."
    ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
    (cd "$ROOT_DIR/build" && shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256")
    echo "==> SHA-256: $(cat "$SHA_PATH")"
fi
