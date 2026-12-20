#!/bin/bash
set -eu -o pipefail
cd "$(dirname "$0")"
root="$PWD"
build="$root/.build"
mkdir -p "$build"
arch="$(uname -m)"
compiler="$(xcrun -f swiftc)"
opts=(-swift-version 5 -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$build/modules")
headers="$(dirname "$(dirname "$compiler")")/include/swift"
if [ -f "$headers/bridging.modulemap" ] && [ -f "$headers/module.modulemap" ] && grep -q SwiftBridging "$headers/bridging.modulemap" && grep -q SwiftBridging "$headers/module.modulemap"; then
    : > "$build/empty.modulemap"
    printf '{"version":0,"roots":[{"type":"file","name":"%s/bridging.modulemap","external-contents":"%s/empty.modulemap"}]}\n' "$headers" "$build" > "$build/overlay.json"
    opts+=(-vfsoverlay "$build/overlay.json")
fi
mode="${1:-release}"
if [[ "$mode" == "test" ]]; then
    "$compiler" "${opts[@]}" -D QA -target "$arch-apple-macos13.0" Sources/{Models,Catalog,Airing,WebSources,Bili,Danmu,QualityPicker,QualityCache,AdMarkers,Store,Playback,AutoQuality,Design,Artwork,MediaOptions,ExternalSubtitles,Voices,CacheActions,OfflineLibrary,HLSOffline,FileOffline}.swift Tests/{IntegrationTests,QualityPickerChecks,QualityCacheChecks,SubtitleChecks,AiringChecks,MediaChecks,FileOfflineChecks,OfflineChecks}.swift -o "$build/tests"
    shift
    exec "$build/tests" "$@"
fi
archs=("$arch")
extra=()
if [[ "$mode" == "release" ]]; then
    opts+=(-O -whole-module-optimization)
    archs=(arm64 x86_64)
elif [[ "$mode" == "qa" ]]; then
    opts+=(-D QA)
    extra+=("Tests/UI.swift" "Tests/WindowChecks.swift")
elif [[ "$mode" != "debug" ]]; then
    echo 'Usage: ./build.sh [release|debug|qa|test [--online]]'
    exit 2
fi
app="$build/$mode/AniFrame.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
if [ "$mode" == "qa" ]; then /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier app.fanyu.test' "$app/Contents/Info.plist"; fi
cp -R Resources/ "$app/Contents/Resources/"
out=()
for cpu in "${archs[@]}"; do
    echo "Building $mode / $cpu"
    bin="$build/$mode/AniFrame-$cpu"
    "$compiler" "${opts[@]}" -target "$cpu-apple-macos13.0" -module-name AniFrame Sources/*.swift ${extra[@]+"${extra[@]}"} -o "$bin"
    out+=("$bin")
done
xcrun lipo -create "${out[@]}" -output "$app/Contents/MacOS/AniFrame"
chmod +x "$app/Contents/MacOS/AniFrame"
# Prefer a valid distribution identity in release builds. A local build
# works without an Apple developer account or keychain changes.
identity="${ANIFRAME_SIGN_IDENTITY:-}"
if [[ -z "$identity" && "$mode" == release ]]; then
    identity="$(security find-identity -p codesigning -v | awk '/"Developer ID Application: / && !found {print $2; found=1}' || true)"
fi
if [[ -z "$identity" || "$identity" == "-" ]]; then
    echo 'Local ad hoc signature'
    codesign --force --sign - --timestamp=none "$app"
else
    echo 'Signing with the selected certificate'
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --deep --strict "$app"
echo "$app"
