#!/bin/bash
# Il terminale SSH dell'app nel simulatore, contro l'sshd di questo Mac (guida: TerminalLab.swift). Su un Mac di GitHub.
set -uo pipefail
cd "$(dirname "$0")/../.."; ROOT=$PWD
mkdir -p /tmp/lab; rm -f /tmp/lab/*
swiftc -o /tmp/ssh_test tools/ssh_test/main.swift idle-pro.swiftpm/{SSHClient,RemoteShell,RemoteTerminal}.swift 2>&1 | grep error:
(brew install -q tmux htop; npm i -g @anthropic-ai/claude-code) >/dev/null 2>&1; which tmux htop claude
cd /tmp; mkdir -p ~/.ssh && chmod 700 ~/.ssh
/tmp/ssh_test key >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
sudo systemsetup -setremotelogin on 2>/dev/null || sudo launchctl load -w /System/Library/LaunchDaemons/ssh.plist
sudo dseditgroup -o create -q com.apple.access_ssh; sudo dseditgroup -o edit -a "$USER" -t user com.apple.access_ssh
grep -q homebrew ~/.zprofile 2>/dev/null || echo 'eval "$($(ls /opt/homebrew/bin/brew /usr/local/bin/brew 2>/dev/null | head -1) shellenv)"' >> ~/.zprofile
echo "export PATH=\"\$PATH:$(dirname "$(which claude)")\"" >> ~/.zprofile
mkdir -p /tmp/labfolder; echo 'print("ciao")' > /tmp/labfolder/a.py
sleep 2; nc -z 127.0.0.1 22 && echo "sshd c'è"
/tmp/ssh_test run /tmp/ssh_files 2>&1 | grep -E "FAIL|key |tmux|session|found|exec|size|OK|failed"
cd "$ROOT/idle-pro.swiftpm"
SCHEME=$(xcodebuild -list | sed -n '/Schemes:/,$p' | sed -n '2p' | sed 's/^ *//')
DEV=$(xcrun simctl list devices available | grep -E "iPad (Air|Pro)" | grep -v "13-inch" | tail -1 | grep -oE "[0-9A-F-]{36}"); echo "simulatore $DEV"
xcrun simctl boot "$DEV"
xcodebuild -scheme "$SCHEME" -configuration Debug -destination "id=$DEV" -derivedDataPath /tmp/dd -clonedSourcePackagesDirPath /tmp/spm -skipPackagePluginValidation \
  CODE_SIGNING_ALLOWED=NO build > /tmp/build.log 2>&1 || { grep -E "error:" /tmp/build.log | sort -u | head -60; tail -5 /tmp/build.log; exit 1; }
APP=$(find /tmp/dd/Build/Products -name "*.app" -maxdepth 3 | head -1); echo "$APP"
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
open -a Simulator; xcrun simctl bootstatus "$DEV" -b | tail -1
xcrun simctl install "$DEV" "$APP"
ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
export SIMCTL_CHILD_LAB_HOST="$USER@127.0.0.1" SIMCTL_CHILD_LAB_KEY=$(base64 < /tmp/ssh_test.key)
xcrun simctl launch "$DEV" "$ID"
T=$(which tmux)
for i in $(seq 1 1800); do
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
