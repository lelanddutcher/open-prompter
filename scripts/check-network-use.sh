#!/bin/bash
# Keeps two promises that anyone can check:
#   1. The app has no network client. Only the device remote may use the network.
#   2. The app contains only the packages listed here. No analytics, no SDKs.
# Usage: scripts/check-network-use.sh [--require-resolved]
#   --require-resolved: fail when Package.resolved is missing (use it after a build).
# A legitimate new use goes on a list below, with its reason, in a reviewed change.
set -euo pipefail
cd "$(dirname "$0")/.."

SOURCES="OpenPrompter OpenPrompterLiveActivity OpenPrompterWatch"

# Files that may use the network, and why. Extended regular expressions on the path.
#   Features/DeviceRemote/   control between two paired devices; off until the user turns it on
ALLOWED_FILES='^OpenPrompter/Features/DeviceRemote/'

# Packages that may be in the app, and why.
#   swift-markdown      parses the scripts (Apple)
#   swift-cmark         the parser inside swift-markdown
#   swift-collections   data structures (Apple)
ALLOWED_PACKAGES='https://github.com/apple/swift-markdown
https://github.com/swiftlang/swift-cmark
https://github.com/apple/swift-collections'

NETWORK='URLSession|NSURLConnection|WKWebView|SFSafariViewController|ASWebAuthenticationSession|AsyncImage'
NETWORK="$NETWORK|import +([a-z]+ +)?(Network|WebKit|SafariServices|CFNetwork|MultipeerConnectivity)([^A-Za-z]|\$)"
NETWORK="$NETWORK|(^|[^A-Za-z])NW(Listener|Connection|Browser|Endpoint|Parameters|Path|Protocol)|(^|[^A-Za-z])nw_[a-z]"
NETWORK="$NETWORK|CFSocket|CFStreamCreatePair|getStreamsToHost"

failed=0

# Whole-line comments may name these types.
hits=$(grep -rnE "$NETWORK" $SOURCES --include='*.swift' --include='*.m' --include='*.mm' --include='*.c' --include='*.h' \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -vE "$ALLOWED_FILES" || true)
if [ -n "$hits" ]; then
  echo "Network use outside the device remote:"; echo "$hits"; failed=1
fi

check_packages() { # $1 = file, stdin = package addresses
  local url
  while read -r url; do
    [ -n "$url" ] || continue
    if ! grep -qxF "${url%.git}" <<<"$ALLOWED_PACKAGES"; then
      echo "Package not on the list in $1: $url"; failed=1
    fi
  done
}

# Every package in project.yml needs an address from the list. A local path or
# another way to name a package has no address, so it is counted and refused.
block=$(awk '/^packages:/{on=1; next} /^[^ #]/{on=0} on' project.yml)
names=$(grep -cE '^  [^ #][^:]*:' <<<"$block" || true)
urls=$(sed -nE 's/^    url: *"?([^" ]+)"?.*/\1/p' <<<"$block")
if [ "$names" != "$(grep -c . <<<"$urls" || true)" ]; then
  echo "A package in project.yml has no 'url:' line."; failed=1
fi
check_packages project.yml <<<"$urls"

if grep -nE '^ *-? *(framework|carthage):' project.yml; then
  echo "A prebuilt framework in project.yml is not allowed."; failed=1
fi

resolved=OpenPrompter.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
if [ -f "$resolved" ]; then
  locations=$(sed -nE 's/.*"location" *: *"([^"]+)".*/\1/p' "$resolved")
  [ -n "$locations" ] || { echo "No packages found in Package.resolved."; failed=1; }
  check_packages Package.resolved <<<"$locations"
elif [ "${1:-}" = "--require-resolved" ]; then
  echo "Package.resolved is missing."; failed=1
fi

[ "$failed" = 0 ] && echo "Network use and packages: ok"
exit "$failed"
