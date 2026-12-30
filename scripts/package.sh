#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p out
export DEVELOPER_DIR="$(python3 - <<'PY'
import glob, re
choices = []
for path in glob.glob('/Applications/Xcode_26*.app'):
    match = re.fullmatch(r'/Applications/Xcode_(26(?:\.\d+)*)\.app', path)
    if match:
        choices.append((tuple(map(int, match[1].split('.'))), path))
if choices:
    print(max(choices)[1] + '/Contents/Developer')
PY
)"
if [[ -z "$DEVELOPER_DIR" ]]; then unset DEVELOPER_DIR; fi
xcodebuild -version
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
echo "iOS SDK $sdk"
[[ "${sdk%%.*}" -ge 26 ]] || { echo "error: iOS SDK 26 required"; exit 1; }
plutil -lint Nexus.xcodeproj/project.pbxproj
work="$(mktemp -d)"
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Release \
  -destination 'generic/platform=iOS' -sdk iphoneos -derivedDataPath "$work/Derived" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir "$work/Payload"
app="$work/Payload/Nexus.app"
ditto "$work/Derived/Build/Products/Release-iphoneos/Nexus.app" "$app"
plutil -lint "$app/Info.plist"
plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw "$app/Info.plist"
test -s "$app/AppIcon60x60@2x.png"
expected="$(awk '/^PRODUCT_BUNDLE_IDENTIFIER / {print $3}' Config/Nexus.xcconfig)"
actual="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
[[ -n "$expected" && "$actual" == "$expected" ]]
echo "Bundle ID $actual"
test -x "$app/Nexus"
lipo "$app/Nexus" -verify_arch arm64
echo "Verified arm64 device binary"
if [[ -e "$app/_CodeSignature" || -e "$app/embedded.mobileprovision" ]] || codesign -d "$app/Nexus" 2>/dev/null; then
  echo "error: unexpected signature or provisioning profile"
  exit 1
fi
echo "Verified unsigned executable without provisioning profile"
(cd "$work" && /usr/bin/zip -qry Nexus-unsigned.ipa Payload)
unzip -tq "$work/Nexus-unsigned.ipa"
cp "$work/Nexus-unsigned.ipa" out/
shasum -a 256 out/Nexus-unsigned.ipa
