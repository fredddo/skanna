#!/bin/zsh
# kor.sh <mapp för bygget> <testprojekt> [appens källmapp]: bygger appen med autopiloten och kör den (kod 0 = godkänt).
set -e
TF="${0:A:h}"; HEM="${TF:h:h}"; UT="$1/fonster"; KALLA="${3:-$HEM/app}"
APP="$UT/Fonstertest.app"; DOM=local.skanna.fonstertest
rm -rf "$UT"; mkdir -p "$UT/src" "$UT/rot" "$APP/Contents/MacOS"
cp "$KALLA"/*.swift "$TF/Autopilot.swift" "$UT/src/"
cp -R "$2" "$UT/rot/Testlåda"
sed -i '' 's/minHeight: 700)/minHeight: 700).onAppear { autopilot(run) }/' "$UT/src/SkannaApp.swift"
grep -q "autopilot(run)" "$UT/src/SkannaApp.swift" || { echo "kunde inte lägga in autopiloten i SkannaApp.swift"; exit 1; }
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>fonstertest</string><key>CFBundleIdentifier</key><string>$DOM</string>
<key>CFBundleName</key><string>Fönstertest</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/><key>SkannaHem</key><string>$HEM</string></dict></plist>
P
swiftc -O -parse-as-library -o "$APP/Contents/MacOS/fonstertest" "$UT"/src/*.swift 2>"$UT/bygg.txt" || { grep error: "$UT/bygg.txt"; exit 1; }
codesign -s - -f "$APP" 2>/dev/null
defaults delete $DOM 2>/dev/null || true
defaults write $DOM harSettValkommen -bool true
defaults write $DOM sidebarHidden -bool true
defaults write $DOM objektPanelHojd -float 1400
k=0
SKANNA_INGEN_MIK=1 SKANNA_ALDRIG_SLICER=1 SKANNA_PROJEKTROT="$UT/rot" SKANNA_TESTPROJEKT="$UT/rot/Testlåda" \
  perl -e 'alarm 120; exec @ARGV' "$APP/Contents/MacOS/fonstertest" 2>/dev/null || k=$?
[[ $k -le 1 ]] || echo "appen avslutades med kod $k (139 = krasch, 142 = hängde sig)"
defaults delete $DOM 2>/dev/null || true
exit $k
