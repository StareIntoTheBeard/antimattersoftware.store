#!/bin/bash
# Builds, signs, notarizes and zips every Antimatter app into dist/, plus the bundle zip.
#
#   bash release.sh                 # all five apps, then the bundle
#   bash release.sh MyMirror        # just one app (the bundle is rebuilt from whatever is in dist/)
#   PUBLISH=1 bash release.sh MyMirror   # also upload the zip to GitHub Releases and update
#                                        # appcast/<app>.xml so installed copies offer the update
#
# Before publishing, bump VERSION and BUILD at the top of the app's build.sh.
# The Sparkle update-signing key is in the login keychain (account "antimatter";
# see shared/sparkle.sh for the tools). Without it, installed apps reject updates.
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
PUBLISH="${PUBLISH:-0}"
RELEASE_REPO="${RELEASE_REPO:-StareIntoTheBeard/antimattersoftware.store}"
. shared/sparkle.sh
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

sign_sparkle() {  # sign_sparkle <app>: Sparkle's helpers, inside out, as Sparkle's docs describe
  local fw="$1/Contents/Frameworks/Sparkle.framework"
  [ -d "$fw" ] || return 0
  local cs=(codesign --force --timestamp --options runtime --sign "$IDENTITY")
  "${cs[@]}" "$fw/Versions/B/XPCServices/Installer.xpc"
  "${cs[@]}" --preserve-metadata=entitlements "$fw/Versions/B/XPCServices/Downloader.xpc"
  "${cs[@]}" "$fw/Versions/B/Autoupdate"
  "${cs[@]}" "$fw/Versions/B/Updater.app"
  "${cs[@]}" "$fw"
}

publish() {  # publish <app name> <zip>: GitHub release + appcast entry
  local name=$1 zip=$2 lower plist ver build minos tag url sig
  lower=$(echo "$name" | tr '[:upper:]' '[:lower:]')
  plist="$DIST/$name.app/Contents/Info.plist"
  ver=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$plist")
  build=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$plist")
  minos=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$plist" 2>/dev/null || echo 13.0)
  tag="$lower-v$ver"
  if gh release view "$tag" -R "$RELEASE_REPO" >/dev/null 2>&1; then
    gh release upload "$tag" "$zip" --clobber -R "$RELEASE_REPO"
  else
    gh release create "$tag" "$zip" -R "$RELEASE_REPO" --title "$name $ver" --notes "$name $ver"
  fi
  url="https://github.com/$RELEASE_REPO/releases/download/$tag/$name.zip"
  sig=$("$SPARKLE_DIR/bin/sign_update" --account antimatter "$zip")   # sparkle:edSignature="..." length="..."
  mkdir -p appcast
  cat > "appcast/$lower.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$name</title>
    <item>
      <title>Version $ver</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$ver</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minos</sparkle:minimumSystemVersion>
      <enclosure url="$url" type="application/octet-stream" $sig/>
    </item>
  </channel>
</rss>
XML
  git add "appcast/$lower.xml"
  git commit -q -m "$name $ver appcast" -- "appcast/$lower.xml"
  git push -q
  echo "    published $url"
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
  sign_sparkle "$app"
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
  if [ "$PUBLISH" = 1 ]; then publish "$name" "$DIST/$name.zip"; fi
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
