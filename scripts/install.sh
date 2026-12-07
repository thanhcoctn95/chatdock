#!/bin/bash
# Builds ChatDock and installs it to /Applications, restarting it if it is running.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"

if pgrep -x ChatDock >/dev/null; then
  osascript -e 'tell application id "vn.chatdock.ChatDock" to quit' || true
  for _ in $(seq 1 20); do pgrep -x ChatDock >/dev/null || break; sleep 0.25; done
fi

rm -rf /Applications/ChatDock.app
cp -R "$ROOT/build/ChatDock.app" /Applications/ChatDock.app
open /Applications/ChatDock.app
echo "Installed /Applications/ChatDock.app"
