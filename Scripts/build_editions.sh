#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ICON_DEST="$ROOT_DIR/MacMedic/Assets.xcassets/AppIcon.appiconset"
ORIG_ICON="$ROOT_DIR/Scripts/OriginalAppIcon.appiconset"
RURUKA_ICON="$ROOT_DIR/Local_Ruruka_Assets/RurukaAppIcon.appiconset"

mkdir -p "$ROOT_DIR/Distribution" "$ROOT_DIR/Release"

# Always restore Original clean icon on exit so Git working tree stays clean
restore_original_icon() {
    if [ -d "$ORIG_ICON" ]; then
        rm -rf "$ICON_DEST"
        cp -R "$ORIG_ICON" "$ICON_DEST"
    fi
}
trap restore_original_icon EXIT

echo "=== [1/3] Building Original Edition (for Distribution DMG & GitHub) ==="
restore_original_icon
rm -rf "$ROOT_DIR/build"
xcodebuild -project MacMedic.xcodeproj -scheme MacMedic -configuration Release \
    ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO -derivedDataPath "$ROOT_DIR/build" build >/dev/null

rm -rf "$ROOT_DIR/Release/MacMedic.app"
ditto "$ROOT_DIR/build/Build/Products/Release/MacMedic.app" "$ROOT_DIR/Release/MacMedic.app"

echo "=== [2/3] Creating Distribution DMG & ZIP Archive ==="
STAGE_DIR="$(mktemp -d)"
ditto "$ROOT_DIR/Release/MacMedic.app" "$STAGE_DIR/MacMedic.app"
ln -s /Applications "$STAGE_DIR/Applications"
cp "$ROOT_DIR/Readme.txt" "$STAGE_DIR/Readme.txt"

DMG_PATH="$ROOT_DIR/Distribution/MacMedic_v3.0.dmg"
rm -f "$DMG_PATH"
hdiutil create -volname "MacMedic v3.0" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$STAGE_DIR"

ZIP_STAGE="$(mktemp -d)"
mkdir -p "$ZIP_STAGE/MacMedic_v3.0_Package"
cp "$DMG_PATH" "$ZIP_STAGE/MacMedic_v3.0_Package/"
cp "$ROOT_DIR/Readme.txt" "$ZIP_STAGE/MacMedic_v3.0_Package/"
cp "$ROOT_DIR/LICENSE" "$ZIP_STAGE/MacMedic_v3.0_Package/"
cp "$ROOT_DIR/プロジェクト概要.md" "$ZIP_STAGE/MacMedic_v3.0_Package/"

ZIP_PATH="$ROOT_DIR/Distribution/MacMedic_v3.0_Distribution.zip"
rm -f "$ZIP_PATH"
(cd "$ZIP_STAGE" && ditto -c -k --sequesterRsrc "MacMedic_v3.0_Package" "$ZIP_PATH")
rm -rf "$ZIP_STAGE"

if [ -d "$RURUKA_ICON" ]; then
    echo "=== [3/3] Building Local Ruruka Edition ==="
    rm -rf "$ICON_DEST"
    cp -R "$RURUKA_ICON" "$ICON_DEST"
    rm -rf "$ROOT_DIR/build"
    xcodebuild -project MacMedic.xcodeproj -scheme MacMedic -configuration Release \
        ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO -derivedDataPath "$ROOT_DIR/build" build >/dev/null

    mkdir -p "$ROOT_DIR/Local_Ruruka_Assets/Release"
    rm -rf "$ROOT_DIR/Local_Ruruka_Assets/Release/MacMedic.app"
    ditto "$ROOT_DIR/build/Build/Products/Release/MacMedic.app" "$ROOT_DIR/Local_Ruruka_Assets/Release/MacMedic.app"

    R_STAGE="$(mktemp -d)"
    ditto "$ROOT_DIR/Local_Ruruka_Assets/Release/MacMedic.app" "$R_STAGE/MacMedic.app"
    ln -s /Applications "$R_STAGE/Applications"
    R_DMG="$ROOT_DIR/Local_Ruruka_Assets/MacMedic_v3.0_Ruruka_Edition.dmg"
    rm -f "$R_DMG"
    hdiutil create -volname "MacMedic v3.0 (Ruruka Edition)" -srcfolder "$R_STAGE" -ov -format UDZO "$R_DMG" >/dev/null
    rm -rf "$R_STAGE"
fi

echo "All builds & packages completed successfully!"
