#!/bin/bash
# Il terminale SSH dell'app nel simulatore, contro l'sshd di questo Mac (guida: TerminalLab.swift). Su un Mac di GitHub.
set -uo pipefail
cd "$(dirname "$0")/../.."; ROOT=$PWD
mkdir -p /tmp/lab; rm -f /tmp/lab/*
swiftc -o /tmp/ssh_test tools/ssh_test/main.swift idle-pro.swiftpm/{SSHClient,RemoteShell,RemoteTerminal}.swift 2>&1 | grep error:
echo sshtest pronto; # (su Intel Homebrew li compilerebbe: mezz'ora)
A=$([ "$(uname -m)" = arm64 ] && echo osx-arm64 || echo osx-64)
(mkdir -p /tmp/mm && cd /tmp/mm && curl -fsSL "https://micro.mamba.pm/api/micromamba/$A/latest" | tar xj bin/micromamba && ./bin/micromamba create -y -q -p /tmp/mm/env -c conda-forge tmux htop) 2>&1 | tail -5
sudo mkdir -p /usr/local/bin; sudo ln -sf /tmp/mm/env/bin/tmux /tmp/mm/env/bin/htop /usr/local/bin/
npm i -g @anthropic-ai/claude-code 2>&1 | tail -2; which tmux htop claude
cd /tmp; mkdir -p ~/.ssh && chmod 700 ~/.ssh
/tmp/ssh_test key >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
sudo systemsetup -setremotelogin on 2>/dev/null || sudo launchctl load -w /System/Library/LaunchDaemons/ssh.plist
sudo dseditgroup -o create -q com.apple.access_ssh; sudo dseditgroup -o edit -a "$USER" -t user com.apple.access_ssh
grep -q homebrew ~/.zprofile 2>/dev/null || echo 'eval "$($(ls /opt/homebrew/bin/brew /usr/local/bin/brew 2>/dev/null | head -1) shellenv)"' >> ~/.zprofile
echo "export PATH=\"\$PATH:$(dirname "$(which claude)")\"" >> ~/.zprofile
mkdir -p /tmp/labfolder; echo 'print("ciao")' > /tmp/labfolder/a.py
sleep 2; nc -z 127.0.0.1 22 && echo "sshd c'è"
(while true; do sleep 60 | nc -l 127.0.0.1 2299 >/dev/null; done) & MUTO=$!
/tmp/ssh_test terminal 2>&1; kill $MUTO
cd "$ROOT/idle-pro.swiftpm"
if [ ! -d /tmp/labapp/Idle.app ]; then          # già compilata dalla prova di prima (cache del workflow)
# llama.cpp non ha una versione per il simulatore, e per questa prova non serve: una vuota con gli stessi nomi
URL=$(sed -n 's/.*url: "\(https:[^"]*xcframework.zip\)".*/\1/p' Package.swift)
mkdir -p /tmp/ll && (cd /tmp/ll && curl -fsSL -o l.zip "$URL" && unzip -q l.zip
  F=$(find . -path "*ios-arm64/llama.framework" | head -1); mkdir sim; cp -R "$F" sim/
  nm -gU "$F/llama" | awk '{print $3}' | sed 's/^_//' | grep -E '^(llama|ggml|gguf|mtmd|clip)[a-z0-9_]*$' | sort -u | sed 's/.*/void &(void){__builtin_trap();}/' > stub.c; wc -l stub.c
  xcrun -sdk iphonesimulator clang -w -fno-builtin -dynamiclib -target "$(uname -m)-apple-ios16.4-simulator" -install_name @rpath/llama.framework/llama -o sim/llama.framework/llama stub.c
  /usr/libexec/PlistBuddy -c "Set :CFBundleSupportedPlatforms:0 iPhoneSimulator" sim/llama.framework/Info.plist; codesign -fs - sim/llama.framework
  xcodebuild -create-xcframework -framework sim/llama.framework -output llama.xcframework | tail -1)
rm -rf ../llamasim; mkdir ../llamasim; cp -R /tmp/ll/llama.xcframework ../llamasim/
cat > ../llamasim/Package.swift <<'P'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "llamasim", products: [.library(name: "llama", targets: ["llama"])], targets: [.binaryTarget(name: "llama", path: "llama.xcframework")])
P
python3 - <<'P'
import re
s = open("Package.swift").read()
s = re.sub(r',\s*\.binaryTarget\(.*?checksum: "[0-9a-f]+"\s*\)', '', s, flags=re.S)
s = s.replace('"llama",', '.product(name: "llama", package: "llamasim"),').replace('dependencies: [\n        .package(', 'dependencies: [\n        .package(path: "../llamasim"),\n        .package(', 1)
open("Package.swift", "w").write(s)
P
SCHEME=$(xcodebuild -list | sed -n '/Schemes:/,$p' | sed -n '2p' | sed 's/^ *//')
DEV=$(xcrun simctl list devices available | grep -E "iPad (Air|Pro)" | grep -v "13-inch" | tail -1 | grep -oE "[0-9A-F-]{36}"); echo "simulatore $DEV"
xcodebuild -scheme "$SCHEME" -configuration Debug -destination "id=$DEV" -derivedDataPath /tmp/dd -clonedSourcePackagesDirPath /tmp/spm -skipPackagePluginValidation \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES build > /tmp/build.log 2>&1 || { grep -E "error:" /tmp/build.log | sort -u | head -60; tail -5 /tmp/build.log; exit 1; }
  APP=$(find /tmp/dd/Build/Products -name "*.app" -maxdepth 3 | head -1)
  mkdir -p "$APP/Frameworks" /tmp/labapp; cp -R /tmp/ll/sim/llama.framework "$APP/Frameworks/"
  B="$APP/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"
  otool -l "$B" | grep -A2 LC_RPATH | grep -q "@executable_path/Frameworks" || install_name_tool -add_rpath "@executable_path/Frameworks" "$B"
  cp -R "$APP" /tmp/labapp/Idle.app
fi
APP=/tmp/labapp/Idle.app
DEV=$(xcrun simctl list devices available | grep -E "iPad (Air|Pro)" | grep -v "13-inch" | tail -1 | grep -oE "[0-9A-F-]{36}")
xcrun simctl boot "$DEV"
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
echo compilata; open -a Simulator; xcrun simctl bootstatus "$DEV" -b | tail -1
xcrun simctl install "$DEV" "$APP"
ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
export SIMCTL_CHILD_LAB_HOST="$USER@127.0.0.1" SIMCTL_CHILD_LAB_KEY=$(base64 < /tmp/ssh_test.key)
for k in 1 2 3; do xcrun simctl launch "$DEV" "$ID" && break; sleep 8; done
T=$(which tmux)
for i in $(seq 1 1800); do
  [ "$i" = 600 ] && [ ! -e /tmp/lab/result.txt ] && { echo "non è partita"; sleep 5; break; }
  for f in /tmp/lab/*.ask; do
    [ -e "$f" ] || continue
    n=$(basename "$f" .ask)
    case $n in
      shot-*) xcrun simctl io "$DEV" screenshot "/tmp/lab/$n.png" >/dev/null 2>&1; sips -Z 1400 "/tmp/lab/$n.png" >/dev/null ;;
      cut) sudo pkill -9 -f "^sshd(-session)?: $USER" || sudo pkill -9 sshd-session ;;
      notmux) sudo mv "$T" "$T.off" ;;
      tmux) sudo mv "$T.off" "$T" ;;
    esac
    rm -f "$f"
  done
  grep -q "^END" /tmp/lab/result.txt 2>/dev/null && break
  sleep 0.3
done
sleep 1; xcrun simctl io "$DEV" screenshot /tmp/lab/last.png >/dev/null 2>&1
cat /tmp/lab/result.txt
ls ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | while read -r r; do head -c 6000 "$r" > "/tmp/lab/crash-$(basename "$r").txt"; done
