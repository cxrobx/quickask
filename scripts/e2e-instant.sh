#!/bin/bash
# Instant commands end to end: a fixture app, then Chrome and Zen on throwaway profiles, all behind
# your front app. Your own browser windows are untouched. Needs Accessibility and Screen Recording
# for the terminal running it. Under a minute once built.
#
#   bash scripts/e2e-instant.sh [--no-browsers]
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/quickask-e2e-instant.XXXXXX")"
pids=()
cleanup() { for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null || true; done; sleep 1; rm -rf "$scratch"; }
trap cleanup EXIT
app="$project_dir/build/InstantE2E.app"; binary="$app/Contents/MacOS/InstantE2E"
if [[ ! -x "$binary" || -n "$(find "$project_dir/Sources" "$project_dir/Tests/E2E/InstantE2E.swift" -newer "$binary" -name '*.swift' | head -1)" ]]; then
  if [[ -d /Library/Developer/CommandLineTools/SDKs ]]; then export DEVELOPER_DIR=/Library/Developer/CommandLineTools; fi
  sdk="$(/usr/bin/xcrun --show-sdk-path)"
  [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk ]] && sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk
  sources=()
  for file in "$project_dir"/Sources/QuickAsk/*.swift; do [[ "$(basename "$file")" == Main.swift ]] || sources+=("$file"); done
  mkdir -p "$app/Contents/MacOS"
  "$(/usr/bin/xcrun --find swiftc)" -swift-version 5 -parse-as-library -sdk "$sdk" -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$project_dir/build/e2e-cache" "${sources[@]}" "$project_dir/Tests/E2E/InstantE2E.swift" -o "$binary"
  # The app list and the runner's identity check need a bundle identifier.
  cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.quickask.instant-e2e</string><key>CFBundleName</key><string>InstantE2E</string><key>CFBundleExecutable</key><string>InstantE2E</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
fi
[[ "${1:-}" == --build ]] && exit 0
args=()
if [[ "${1:-}" != --no-browsers ]]; then
  page="file://$project_dir/Tests/E2E/instant-page.html"
  if [[ -d "/Applications/Google Chrome.app" ]]; then
    open -g -n -a "Google Chrome" --args --user-data-dir="$scratch/chrome" --no-first-run --no-default-browser-check \
      --window-size=800,600 --window-position=80,80 "$page?p=1" "$page?p=2"
  else echo "SKIP Chrome: not installed"; fi
  if [[ -d "/Applications/Zen.app" ]]; then
    mkdir -p "$scratch/zen"
    printf '%s\n' 'user_pref("zen.welcome-screen.seen", true);' 'user_pref("browser.aboutwelcome.enabled", false);' \
      'user_pref("browser.shell.checkDefaultBrowser", false);' 'user_pref("datareporting.policy.dataSubmissionEnabled", false);' \
      'user_pref("app.update.auto", false);' 'user_pref("zen.urlbar.replace-newtab", false);' "user_pref(\"browser.startup.homepage\", \"$page?p=1|$page?p=2\");" 'user_pref("browser.startup.homepage_override.mstone", "ignore");' > "$scratch/zen/user.js"
    open -g -n -a Zen --args -profile "$scratch/zen" -no-remote
  else echo "SKIP Zen: not installed"; fi
  sleep 8
  for name in chrome zen; do
    pid="$(pgrep -f -- "$scratch/$name" | head -1 || true)"
    [[ -n "$pid" ]] && { pids+=("$pid"); args+=("--$name" "$pid"); }
  done
fi
"$binary" "$binary" ${args[@]+"${args[@]}"}
