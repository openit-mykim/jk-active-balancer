#!/usr/bin/env bash
# Build and run the iOS app on a networked Mac over SSH (no Mac in CI needed
# for local checks). Host and key come from the environment - nothing
# machine-specific is stored in the repository.
#
#   MAC_HOST=user@mac.local MAC_KEY=~/.ssh/key scripts/ios-mac.sh sim [simulator-udid]
#
# Mac prerequisites (user level, no sudo): Node in ~/.local/node,
# bundler 2.4.22 in ~/.gem (system Ruby 2.6), Xcode in DEVELOPER_DIR.
# Device builds need an Apple ID in Xcode and must run in the GUI session
# (keychain); see the Hermes skill "ios-device-development".
set -euo pipefail
: "${MAC_HOST:?set MAC_HOST=user@host}"
: "${MAC_KEY:?set MAC_KEY=path/to/ssh/key}"
MODE="${1:-sim}"
SIM="${2:-}"
REMOTE_DIR="${MAC_DIR:-dev/jk-active-balancer}"
XCODE_DIR="${MAC_DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SSH=(ssh -o BatchMode=yes -i "$MAC_KEY" "$MAC_HOST")

rsync -az --delete -e "ssh -o BatchMode=yes -i $MAC_KEY" \
  --exclude node_modules --exclude .git --exclude 'apps/mobile/android' --exclude 'apps/mobile/ios/Pods' \
  --exclude 'apps/mobile/ios/build' --exclude 'apps/mobile/vendor' --exclude 'apps/web/dist' \
  "$ROOT/" "$MAC_HOST:$REMOTE_DIR/"

"${SSH[@]}" "bash -s" <<REMOTE
set -euo pipefail
export GEM_HOME=\$HOME/.gem/ruby/2.6.0 PATH=\$HOME/.gem/ruby/2.6.0/bin:\$HOME/.local/node/bin:\$PATH LANG=en_US.UTF-8
export DEVELOPER_DIR="$XCODE_DIR"
cd ~/$REMOTE_DIR/apps/mobile
npm ci --no-audit --no-fund >/dev/null
bundle _2.4.22_ config set --local path vendor/bundle >/dev/null
bundle _2.4.22_ install >/dev/null
(cd ios && bundle _2.4.22_ exec pod install >/tmp/jk-pod.log 2>&1)
if [ "$MODE" = sim ]; then
  SIM_ID="${SIM}"
  [ -n "\$SIM_ID" ] || SIM_ID=\$(xcrun simctl list devices available | grep -m1 -oE 'iPhone[^()]*\(([0-9A-F-]{36})\)' | grep -oE '[0-9A-F-]{36}')
  cd ios
  xcodebuild -workspace jkActiveBalancer.xcworkspace -scheme jkActiveBalancer -configuration Release \
    -sdk iphonesimulator -destination "platform=iOS Simulator,id=\$SIM_ID" -derivedDataPath /tmp/jk-dd-sim build >/tmp/jk-sim-build.log 2>&1 \
    || { grep -E "error:" /tmp/jk-sim-build.log | head; echo "** BUILD FAILED **"; exit 1; }
  echo "** BUILD SUCCEEDED **"
  xcrun simctl boot "\$SIM_ID" 2>/dev/null || true
  xcrun simctl bootstatus "\$SIM_ID" -b >/dev/null
  xcrun simctl install "\$SIM_ID" /tmp/jk-dd-sim/Build/Products/Release-iphonesimulator/jkActiveBalancer.app
  xcrun simctl launch "\$SIM_ID" com.jkactivebalancer
  sleep 6
  xcrun simctl io "\$SIM_ID" screenshot /tmp/jk-sim.png >/dev/null
  echo "screenshot: /tmp/jk-sim.png on the Mac"
fi
REMOTE
