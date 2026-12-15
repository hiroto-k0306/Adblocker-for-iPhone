#!/bin/sh
# Check both embedded extensions in unsigned Simulator builds. No install.
set -eu
cd "$(dirname "$0")/.."
python3 -B Tests/test_rules.py
sh Tools/build.sh --check
sh Tests/engine.sh
python3 -B ../OptionalDNS/verify_profile.py
python3 -B ../OptionalDNS/verify_ios27.py
work=$(mktemp -d "${TMPDIR:-/tmp}/Nagi-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
read_plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"; }
for variant in Debug LocalDebug; do
    scheme="Nagi"
    if [ "$variant" = LocalDebug ]; then scheme="Nagi Local"; fi
    xcodebuild -project Nagi.xcodeproj -scheme "$scheme" \
        -configuration "$variant" -destination 'generic/platform=iOS Simulator' \
        -sdk iphonesimulator -derivedDataPath "$work/$variant" CODE_SIGNING_ALLOWED=NO build
    app="$work/$variant/Build/Products/$variant-iphonesimulator/Nagi.app"
    blocker="$app/PlugIns/NagiBlocker.appex"
    video="$app/PlugIns/NagiVideo.appex"
    test -x "$app/Nagi"
    test -x "$blocker/NagiBlocker"
    test -x "$video/NagiVideo"
    for bundle in "$app" "$blocker" "$video"; do
        cmp "$bundle/bundled.json" Rules/bundled.json
        test -f "$bundle/PrivacyInfo.xcprivacy"
    done
    cmp "$app/blockerList.json" Extension/blockerList.json
    cmp "$blocker/blockerList.json" Extension/blockerList.json
    cmp "$app/fixture.html" Tests/fixture.html
    cmp "$app/core.json" Rules/core.json
    for file in Filters/*.txt; do cmp "$app/$(basename "$file")" "$file"; done
    for file in manifest.json skip.js background.js; do cmp "$video/$file" "Video/$file"; done
    test -s "$video/Nagi.png"
    id=$(read_plist "$app" CFBundleIdentifier)
    test "$(read_plist "$blocker" CFBundleIdentifier)" = "$id.Blocker"
    test "$(read_plist "$video" CFBundleIdentifier)" = "$id.Video"
    test "$(read_plist "$blocker" NSExtension:NSExtensionPointIdentifier)" = "com.apple.Safari.content-blocker"
    test "$(read_plist "$blocker" NSExtension:NSExtensionPrincipalClass)" = "NagiBlocker.ActionRequestHandler"
    test "$(read_plist "$video" NSExtension:NSExtensionPointIdentifier)" = "com.apple.Safari.web-extension"
    test "$(read_plist "$video" NSExtension:NSExtensionPrincipalClass)" = "NagiVideo.SafariWebExtensionHandler"
    if [ "$variant" = Debug ]; then
        group=$(read_plist "$app" NagiGroupID)
        test -n "$group"
        test "$(read_plist "$video" NagiGroupID)" = "$group"
        test "$(read_plist "$blocker" NagiGroupID)" = "$group"
        test "$(read_plist "$app" BGTaskSchedulerPermittedIdentifiers:0)" = "$id.refresh"
    fi
    echo "PASS: $scheme — Simulator app, blocker, video extension and resources"
done
