#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Run on macOS with Xcode and an iPhone simulator." >&2; exit 2; }
for tool in python3 flutter pod xcodebuild xcrun plutil; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
export FLUTTER_SUPPRESS_ANALYTICS=true COCOAPODS_DISABLE_STATS=true
python3 tools/check-ios.py
python3 tools/test-ios-tools.py
python3 tools/test-local-backup.py
python3 tools/test-qa-period.py
cd app
flutter --version
xcodebuild -version
flutter pub get
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 -r expanded
(cd ios && pod install)
plutil -lint ios/Runner.xcodeproj/project.pbxproj
flutter build ios --simulator --debug --no-pub
product=build/ios/iphonesimulator/Runner.app
extension="$product/PlugIns/ExpiryWidgets.appex"
python3 ../tools/check-ios.py --product "$product"
for bundle in "$product" "$extension"; do
  plutil -lint "$bundle/Info.plist"
  test -x "$bundle/$(plutil -extract CFBundleExecutable raw "$bundle/Info.plist")"
done
plutil -extract CFBundleIcons.CFBundleAlternateIcons.Ocean xml1 -o - "$product/Info.plist" >/dev/null
sim="${SIMULATOR_UDID:-}"
if [[ -z "$sim" ]]; then
  sim="$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
choices = []
for runtime, rows in devices.items():
    version = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if version and int(version[1]) >= 15:
        for row in rows:
            if row["name"].startswith("iPhone"):
                choices.append((row["state"] == "Booted", int(version[1]), int(version[2]), row["udid"]))
if not choices:
    sys.exit("Install an iPhone simulator for iOS 15 or later.")
print(max(choices)[-1])')"
fi
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$PWD/build/ios-check" CODE_SIGNING_ALLOWED=NO test
python3 ../tools/verify-ios-simulator.py
flutter build ios --release --no-codesign --no-pub
python3 ../tools/check-ios.py --product build/ios/iphoneos/Runner.app
echo "PASS iOS simulator, XCTest and unsigned device build. Signing and real-device checks remain."
