# Sourced by each Antimatter app's build.sh (canonical copy: antimattersoftware.store/shared/sparkle.sh).
# Downloads Sparkle once into ~/Library/Caches/Antimatter, checks its hash, and provides:
#   $SPARKLE_DIR        folder holding Sparkle.framework and bin/
#   $SPARKLE_SWIFT_FLAGS  flags for swiftc   (swiftc $SPARKLE_SWIFT_FLAGS ...)
#   $SPARKLE_SPM_FLAGS    flags for swift build
#   embed_sparkle <app>   copies Sparkle.framework into <app>/Contents/Frameworks
SPARKLE_VERSION=2.10.1
SPARKLE_SHA256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
SPARKLE_DIR="$HOME/Library/Caches/Antimatter/Sparkle-$SPARKLE_VERSION"
if [ ! -d "$SPARKLE_DIR/Sparkle.framework" ]; then
  mkdir -p "$SPARKLE_DIR"
  curl -fsSL -o "$SPARKLE_DIR/s.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
  echo "$SPARKLE_SHA256  $SPARKLE_DIR/s.tar.xz" | shasum -a 256 -c - >/dev/null
  tar -xf "$SPARKLE_DIR/s.tar.xz" -C "$SPARKLE_DIR" && rm "$SPARKLE_DIR/s.tar.xz"
fi
SPARKLE_SWIFT_FLAGS="-F $SPARKLE_DIR -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks"
SPARKLE_SPM_FLAGS="-Xswiftc -F$SPARKLE_DIR -Xlinker -F$SPARKLE_DIR -Xlinker -framework -Xlinker Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks"
embed_sparkle() {
  mkdir -p "$1/Contents/Frameworks"
  rm -rf "$1/Contents/Frameworks/Sparkle.framework"
  ditto "$SPARKLE_DIR/Sparkle.framework" "$1/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$1/Contents/Resources"
  cp "$SPARKLE_DIR/LICENSE" "$1/Contents/Resources/Sparkle-LICENSE.txt"   # MIT notice travels with the app
}
