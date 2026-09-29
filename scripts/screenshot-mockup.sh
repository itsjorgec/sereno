#!/usr/bin/env bash
# Render a mockup headlessly to PNG. Usage: scripts/screenshot-mockup.sh mockups/01-canvas.html out.png [query] [WxH]
# Uses Google Chrome, Microsoft Edge, or Playwright's cached Chromium — whichever exists.
set -euo pipefail
src="${1:?html file}"; out="${2:?output png}"; query="${3:-}"; size="${4:-1440,900}"
abs="$(cd "$(dirname "$src")" && pwd)/$(basename "$src")"
url="file://${abs}${query:+?$query}"
# shellcheck disable=SC2012  # ls + tail picks the newest Playwright chromium; the path has no odd characters
for bin in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
           "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" \
           "$(ls -d "$HOME"/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-mac*/headless_shell 2>/dev/null | tail -1)"; do
  if [ -n "$bin" ] && [ -x "$bin" ]; then
    "$bin" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
      --virtual-time-budget=2500 --window-size="$size" --screenshot="$out" "$url" >/dev/null 2>&1 || true
    if [ -s "$out" ]; then echo "$out"; exit 0; fi
  fi
done
echo "no headless browser found" >&2; exit 1
