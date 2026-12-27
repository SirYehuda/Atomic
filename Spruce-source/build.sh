#!/bin/zsh
# build.sh - compile Spruce and install it to ~/Applications/Spruce.app.
#
#   ./build.sh                 build, sign, install
#   ./build.sh --no-install    build into ./build/Spruce.app only
#
# Signing: uses the Vorssaint signing identity ("Vorssaint Utils Signing") from
# ~/Library/Keychains/vorssaint-signing.keychain-db when that keychain is unlocked,
# so macOS keeps the Accessibility permission across rebuilds. If the keychain is
# locked or missing, falls back to ad hoc signing (re-enable Accessibility after).
# Override the identity with SPRUCE_SIGN_IDENTITY="Name".
set -euo pipefail
cd "${0:a:h}"
IDENTITY=${SPRUCE_SIGN_IDENTITY:-Vorssaint Utils Signing}
KEYCHAIN="$HOME/Library/Keychains/vorssaint-signing.keychain-db"
OUT=build/Spruce.app
mkdir -p build
# Universal binary: Intel (macOS 10.15+) and Apple Silicon (macOS 11+)
swiftc -O -whole-module-optimization -target x86_64-apple-macosx10.15 -o build/Spruce-x86_64 src/main.swift src/tools.swift src/extras.swift
swiftc -O -whole-module-optimization -target arm64-apple-macosx11.0 -o build/Spruce-arm64 src/main.swift src/tools.swift src/extras.swift
lipo -create build/Spruce-x86_64 build/Spruce-arm64 -output build/Spruce
rm -rf "$OUT"; mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp Info.plist "$OUT/Contents/"
cp build/Spruce "$OUT/Contents/MacOS/"
[[ -f icns/AppIcon.icns ]] && cp icns/AppIcon.icns "$OUT/Contents/Resources/"
signed=0
if [[ -f "$KEYCHAIN" ]] && security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$IDENTITY"; then
  if codesign --force --keychain "$KEYCHAIN" --sign "$IDENTITY" --identifier io.github.siryehuda.spruce "$OUT" 2>/dev/null; then
    print "signed with \"$IDENTITY\""
    signed=1
  fi
fi
if [[ $signed -eq 0 ]]; then
  codesign --force --sign - --identifier io.github.siryehuda.spruce "$OUT"
  print "note: signed ad hoc (keychain $KEYCHAIN locked or identity missing); re-enable Accessibility after rebuilding"
fi
[[ ${1:-} == --no-install ]] && { print "built $OUT"; exit 0; }
APP=$HOME/Applications/Spruce.app
mkdir -p "$HOME/Applications"
pkill -x Spruce 2>/dev/null && sleep 0.5 || true
rm -rf "$APP"; cp -R "$OUT" "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
print "installed $APP"
