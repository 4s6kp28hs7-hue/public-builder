#!/bin/bash
# Commit su main, copia su public-builder e avvio della build. Uso: tools/ship.sh "messaggio"
set -euo pipefail
cd "$(dirname "$0")/.."
PUB=4s6kp28hs7-hue/public-builder
python3 tools/agent_coverage.py idle-pro.swiftpm | grep -q "✓" || { echo "manca un id per l'IA"; exit 1; }
python3 tools/app_icons.py --check
git add -A; git commit -qm "$1 [skip ci]" || true; git push -q origin HEAD:main
if git grep -lE 'ghp_[A-Za-z0-9]{20}|github_pat_[A-Za-z0-9_]{20}|sk-ant-[A-Za-z0-9-]{20}|AIza[A-Za-z0-9_-]{30}|BEGIN [A-Z ]*PRIVATE KEY'; then echo "SEGRETI: non copio"; exit 1; fi
H=$(git log -1 --format=%h)
git fetch -q --depth=1 https://github.com/$PUB computer-use
C=$(git commit-tree "HEAD^{tree}" -p FETCH_HEAD -m "Idle Pro $H: $1")
git push -q https://github.com/$PUB "$C:refs/heads/computer-use"
env -u GH_TOKEN gh workflow run build.yml -R $PUB --ref computer-use -f runner=macos-15-intel
echo "idle-pro $H → public-builder ${C:0:7}"
