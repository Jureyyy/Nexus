#!/usr/bin/env bash
set -euo pipefail
mkdir -p out/screens
work="$(mktemp -d)"
xcodebuild -version
xcrun swiftc -swift-version 5 App/Waveform.swift Tests/WaveformChecks.swift -o "$work/waveform-checks"
"$work/waveform-checks"
xcrun swiftc -swift-version 5 App/ConversationStore.swift Tests/ConversationChecks.swift -lsqlite3 -o "$work/conversation-checks"
"$work/conversation-checks"
xcrun simctl list devices available | grep 'iPhone' | head -40 || true
python3 - <<'PY' > "$work/devices"
import json, subprocess
devices=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','-j']))['devices']
for runtime in sorted(devices,reverse=True):
    if '.iOS-26-' not in runtime: continue
    phones=[p for p in devices[runtime] if p['name'].startswith('iPhone')]
    if len(phones)<2: continue
    for p in [next((p for p in phones if p['name'] in ('iPhone 17 Pro','iPhone 16 Pro')),phones[0]),
              next((p for p in phones if 'Max' in p['name']),phones[-1])]:
        print(p['udid'])
    break
PY
test -s "$work/devices"
xcodebuild -quiet -project Nexus.xcodeproj -scheme Nexus -configuration Debug -sdk iphonesimulator \
  -destination "platform=iOS Simulator,id=$(head -1 "$work/devices")" -derivedDataPath "$work/Derived" build
bundle=com.islandstudio.nexus
capture() {
  local mode="$1" state="$2" question="" draft=""
  if [[ "$state" == "answer" ]]; then question="什么是Nexus AI？"; fi
  if [[ "$state" == "typing" ]]; then draft="什么是Nexus AI？"; fi
  SIMCTL_CHILD_NEXUS_POPUP="$state" xcrun simctl launch --terminate-running-process "$id" "$bundle" \
    -mode "$mode" -lastQuestion "$question" -draft "$draft"
  sleep 3
  xcrun simctl io "$id" screenshot "out/screens/$style-$mode-$state.png"
}
style=light
result=0
while read -r id <&3; do
  echo "Testing $id $style"
  xcrun simctl bootstatus "$id" -b
  xcrun simctl ui "$id" appearance "$style"
  xcrun simctl install "$id" "$work/Derived/Build/Products/Debug-iphonesimulator/Nexus.app"
  capture search home
  capture review home
  capture record home
  if [[ "$style" == "light" ]]; then
    capture search model
    capture search mode
    capture review mode
    capture search answer
    xcrun simctl terminate "$id" "$bundle" || true
    xcrun simctl privacy "$id" grant microphone "$bundle"
    xcrun simctl privacy "$id" revoke speech-recognition "$bundle" || true
    xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
      -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$work/Derived" \
      -resultBundlePath "$work/Nexus.xcresult" -parallel-testing-enabled NO test || result=$?
    if xcrun xcresulttool export attachments --path "$work/Nexus.xcresult" --output-path "$work/attachments"; then
      python3 - "$work/attachments" <<'PY'
import json, pathlib, shutil, sys
root = pathlib.Path(sys.argv[1])
manifest = root / "manifest.json"
if manifest.exists():
    for test in json.loads(manifest.read_text()):
        for item in test.get("attachments", []):
            for label in ("record-detail-confirm", "review-detail-confirm", "card-paused", "card-playing", "reprocess-feedback", "wave-zoom", "wave-detail", "wave-play", "profile-scroll", "profile-usage", "new-session", "answer-selection", "review-actions", "recording-share", "recording-actions", "recording-confirm", "review-share", "paused-review", "paused-record", "restored-record", "review-fade", "cover-start", "cover-bottom", "cover-return", "photo-preview", "photo-zoom", "gemini-menu", "long-chat-tail", "continuous-chat", "dots-first", "dots-next", "streaming-answer", "markdown-answer", "markdown-review", "waterfall-review"):
                if label in item.get("suggestedHumanReadableName", ""):
                    src = root / item["exportedFileName"]
                    shutil.copyfile(src, "out/screens/" + label + src.suffix)
PY
    fi
    capture search typing
    capture review history
    capture record saved
  fi
  xcrun simctl shutdown "$id"
  style=dark
done 3< "$work/devices"
exit "$result"
