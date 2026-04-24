#!/usr/bin/env bash
#
# Vendor the wimlib-imagex binary into the app bundle.
#
# Run once on a dev machine (or in CI before `build-release.sh`) to
# populate Winbake/Resources/Vendor/. The resulting files get embedded
# into Winbake.app/Contents/Resources/Vendor/.
#
# Strategy:
#   1. Ensure Homebrew has wimlib installed.
#   2. Copy wimlib-imagex + the libraries it links to.
#   3. Rewrite the dylib install_names so the binary can find them at
#      `@executable_path/./libFoo.dylib` — this way the bundle is
#      self-contained and doesn't rely on Homebrew at runtime.
#   4. Re-codesign each artifact locally so the build doesn't fail on
#      signature mismatches from otool's install_name_tool.
#
# This isn't a universal binary fetch — on an Apple Silicon Mac you get
# arm64; on an Intel Mac you get x86_64. For universal releases CI needs
# to run on both archs and `lipo` the results. For now it's arch-native.

set -euo pipefail

cd "$(dirname "$0")/.."

DEST="Winbake/Resources/Vendor"
mkdir -p "$DEST"

echo "==> Ensuring wimlib is installed via Homebrew"
if ! command -v brew >/dev/null; then
  echo "error: Homebrew is required (https://brew.sh)" >&2
  exit 1
fi
if ! brew list wimlib >/dev/null 2>&1; then
  brew install wimlib
fi

PREFIX=$(brew --prefix wimlib)
SRC_BIN="$PREFIX/bin/wimlib-imagex"

if [ ! -x "$SRC_BIN" ]; then
  echo "error: wimlib-imagex not found at $SRC_BIN" >&2
  exit 1
fi

echo "==> Copying wimlib-imagex from $SRC_BIN"
cp "$SRC_BIN" "$DEST/wimlib-imagex"
chmod +x "$DEST/wimlib-imagex"

# Resolve linked dylibs and bring them along. We walk otool -L output,
# pick the Homebrew-provided ones, copy, rewrite IDs + install names.
fixup_binary() {
  local target="$1"
  local otool_out
  otool_out=$(otool -L "$target" | tail -n +2 | awk '{print $1}')
  while IFS= read -r dep; do
    # Only ship deps that live under the Homebrew prefix — system libs
    # stay on the system.
    case "$dep" in
      "$PREFIX"/*|/opt/homebrew/Cellar/*|/usr/local/Cellar/*|/opt/homebrew/opt/*|/usr/local/opt/*)
        local base
        base=$(basename "$dep")
        if [ ! -f "$DEST/$base" ]; then
          echo "    bundling $base"
          # Resolve symlinks to get the real file.
          local real
          real=$(readlink -f "$dep" 2>/dev/null || python3 -c "import os,sys;print(os.path.realpath(sys.argv[1]))" "$dep")
          cp "$real" "$DEST/$base"
          chmod +w "$DEST/$base"
          # Fix its own install_name (id) to be loader-relative.
          install_name_tool -id "@loader_path/$base" "$DEST/$base" 2>/dev/null || true
          fixup_binary "$DEST/$base"
        fi
        # Rewrite reference in the target so loader finds the copied one.
        install_name_tool -change "$dep" "@loader_path/$base" "$target" 2>/dev/null || true
        ;;
    esac
  done <<< "$otool_out"
}

echo "==> Rewriting install names for self-contained loading"
fixup_binary "$DEST/wimlib-imagex"

# Re-codesign with ad-hoc so the loader accepts the modified binaries.
# Real release signing happens in build-release.sh.
echo "==> Ad-hoc signing vendored binaries"
for f in "$DEST"/*; do
  codesign --force --sign - --timestamp=none "$f" >/dev/null 2>&1 || true
done

echo "==> Verifying"
"$DEST/wimlib-imagex" --version || {
  echo "warning: wimlib-imagex didn't run cleanly after fixup" >&2
}

echo "==> Done. Vendored files:"
ls -la "$DEST"
