#!/usr/bin/env bash
#
# Submit a .dmg (or .app.zip) to Apple's notary service, wait for the
# result, and staple the ticket on success.
#
# Requires an app-specific password stored in the keychain under a
# profile name. One-time setup:
#
#   xcrun notarytool store-credentials "winbake-notary" \
#     --apple-id "you@example.com" \
#     --team-id  "ABCD123456" \
#     --password "app-specific-password"
#
# Usage:
#   ./scripts/notarize.sh path/to/Winbake.dmg
#
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "usage: $0 <path-to-dmg-or-zip>" >&2
  exit 1
fi

ARTIFACT="$1"
PROFILE="${NOTARY_PROFILE:-winbake-notary}"

if [ ! -f "$ARTIFACT" ]; then
  echo "error: $ARTIFACT does not exist" >&2
  exit 1
fi

echo "==> Submitting $ARTIFACT to notary service using profile '$PROFILE'"
xcrun notarytool submit "$ARTIFACT" \
  --keychain-profile "$PROFILE" \
  --wait

echo "==> Stapling ticket"
xcrun stapler staple "$ARTIFACT"

echo "==> Verifying"
xcrun stapler validate "$ARTIFACT"
spctl --assess --type open --context context:primary-signature -vv "$ARTIFACT" || true

echo "==> Done."
