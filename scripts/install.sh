#!/bin/bash
# Builds ChatDock and installs it to /Applications, restarting it if it is running.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"

if pgrep -x ChatDock >/dev/null; then
  osascript -e 'tell application id "vn.chatdock.ChatDock" to quit' || true
  for _ in $(seq 1 20); do pgrep -x ChatDock >/dev/null || break; sleep 0.25; done
  # Quit is refused while a sheet or alert is open; settings are saved on every change anyway.
  if pgrep -x ChatDock >/dev/null; then
    pkill -TERM -x ChatDock || true
    for _ in $(seq 1 20); do pgrep -x ChatDock >/dev/null || break; sleep 0.25; done
  fi
fi

rm -rf /Applications/ChatDock.app
cp -R "$ROOT/build/ChatDock.app" /Applications/ChatDock.app
# CHATDOCK_OPEN_ARGS go to `open` (e.g. -g); CHATDOCK_APP_ARGS go to the app (e.g. -debugOpen settings:storage).
# shellcheck disable=SC2086
open ${CHATDOCK_OPEN_ARGS:-} /Applications/ChatDock.app ${CHATDOCK_APP_ARGS:+--args $CHATDOCK_APP_ARGS}
echo "Installed /Applications/ChatDock.app"
