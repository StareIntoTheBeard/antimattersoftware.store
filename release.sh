#!/bin/bash
# Builds, signs, notarizes and zips every Antimatter app into dist/, plus the bundle zip.
#
#   bash release.sh                 # all five apps, then the bundle
#   bash release.sh MyMirror        # just one app (the bundle is rebuilt from whatever is in dist/)
#
# Needs the "Developer ID Application" certificate in the login keychain and the
# notarytool keychain profile below (xcrun notarytool store-credentials).
set -euo pipefail
cd "$(dirname "$0")"

IDENTITY="${IDENTITY:-Developer ID Application: Justin Bean (PKTYMC4262)}"
PROFILE="${PROFILE:-notchhider-notary}"
PROJECTS="${PROJECTS:-$HOME/Projects}"
# NotchHider is built from this checkout (override if it moves).
NOTCHHIDER="${NOTCHHIDER:-$PROJECTS/notchhider}"
DIST="$PWD/dist"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$DIST"

APPS=("${@:-NotchHider MyFloaty MyMirror MyDrill TidyMac}")
read -r -a APPS <<< "${APPS[*]}"

# Hardened-runtime entitlements each app needs.
entitlements() {
  local f="$WORK/$1.entitlements"
  case "$1" in
    MyMirror) cat > "$f" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.device.camera</key><true/>
</dict></plist>
EOF
      echo "$f" ;;
    *) echo "" ;;
  esac
}

sign() {   # sign <bundle> <app name>
  local ent; ent=$(entitlements "$2")
  codesign --force --timestamp --options runtime ${ent:+--entitlements "$ent"} --sign "$IDENTITY" "$1"
}

build() {  # build <app name> -> prints path to the built .app
  local name=$1
  case "$name" in
    NotchHider)
      # build.sh launches the app when it finishes; quit it again so the copy in /Applications is untouched.
      ( cd "$NOTCHHIDER" && bash build.sh >&2 ) ; pkill -x NotchHider 2>/dev/null || true; pkill -x NotchShim 2>/dev/null || true
      open -g /Applications/NotchHider.app 2>/dev/null || true
      echo "$NOTCHHIDER/NotchHider.app" ;;
    *)
      ( cd "$PROJECTS/$name" && SIGN_IDENTITY="$IDENTITY" bash build.sh >&2 )
      echo "$PROJECTS/$name/$name.app" ;;
  esac
}

for name in "${APPS[@]}"; do
  echo "==> $name"
  built=$(build "$name" | tail -1)
  app="$WORK/$name.app"
  rm -rf "$app"; ditto "$built" "$app"
  # Sign nested helper apps first (NotchHider's NotchShim), then the app itself.
  if [ -d "$app/Contents/Helpers" ]; then
    for h in "$app"/Contents/Helpers/*.app; do sign "$h" "$(basename "$h" .app)"; done
  fi
  sign "$app" "$name"
  codesign --verify --deep --strict "$app"
  ditto -c -k --keepParent "$app" "$WORK/$name-notarize.zip"
  xcrun notarytool submit "$WORK/$name-notarize.zip" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$app"
  spctl --assess --type execute "$app"
  rm -f "$DIST/$name.zip"
  ditto -c -k --keepParent "$app" "$DIST/$name.zip"
  rm -rf "$DIST/$name.app"; ditto "$app" "$DIST/$name.app"
  echo "    $DIST/$name.zip"
done

# The bundle: all five notarized apps in one zip.
ALL=(NotchHider MyFloaty MyMirror MyDrill TidyMac)
missing=0
for n in "${ALL[@]}"; do [ -d "$DIST/$n.app" ] || { echo "Bundle skipped: $n not built yet"; missing=1; }; done
if [ $missing = 0 ]; then
  B="$WORK/Antimatter Bundle"; mkdir -p "$B"
  for n in "${ALL[@]}"; do ditto "$DIST/$n.app" "$B/$n.app"; done
  rm -f "$DIST/Antimatter-Bundle.zip"
  ditto -c -k --keepParent "$B" "$DIST/Antimatter-Bundle.zip"
  echo "==> $DIST/Antimatter-Bundle.zip"
fi
ls -lh "$DIST"/*.zip
