#!/bin/bash
# Uso (su un Mac): tools/mcp_test/run.sh  → prove e immagini delle formule in tools/mcp_test/out
set -uo pipefail
cd "$(dirname "$0")"
cp ../../idle-pro.swiftpm/{MCPClient,MCPAuth,MathText}.swift Sources/mcptest/
mkdir -p out
python3 server.py & S=$!
trap 'kill $S' EXIT
swift build 2>&1 | grep -E "error|warning: var|Compiling|Build" | tail -30
sleep 1
"$(swift build --show-bin-path)/mcptest"
