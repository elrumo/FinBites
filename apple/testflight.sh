#!/usr/bin/env bash
# Archive FinBites for iPhone and iPad (FinBites) and for the Mac (FinBitesMac, its own native app under the same
# bundle id) and upload both to TestFlight from the shell, no Xcode account needed: xcodebuild signs in the cloud with
# the App Store Connect API key that `asc` uses. Raise CURRENT_PROJECT_VERSION in Config/Base.xcconfig first.
#
#   apple/testflight.sh                     # both
#   FB_PLATFORMS=mac apple/testflight.sh   # only one: ios or mac
#
# Needs the key file at ~/.appstoreconnect/private_keys/AuthKey_<key id>.p8 (or ASC_KEY_PATH), a key with Admin
# access (cloud-managed distribution certificates), and `asc auth login` done. ASC_APP_ID, ASC_KEY_ID, ASC_ISSUER_ID and
# TESTFLIGHT_OUT (where the IPA and PKG go, default build/testflight) override the defaults.
set -euo pipefail
cd "$(dirname "$0")"

APP_ID=${ASC_APP_ID:-6848143250}
KEY_ID=${ASC_KEY_ID:-$(asc auth status | python3 -c 'import json, sys; print(next(c["keyId"] for c in json.load(sys.stdin)["credentials"] if c.get("isDefault")))')}
KEY_PATH=${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8}
ISSUER_ID=${ASC_ISSUER_ID:-$(asc auth issuer-id)}
VERSION=$(sed -n 's/^MARKETING_VERSION = //p' Config/Base.xcconfig)
BUILD=$(sed -n 's/^CURRENT_PROJECT_VERSION = //p' Config/Base.xcconfig)
OUT=${TESTFLIGHT_OUT:-build/testflight}
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID")

[[ -f $KEY_PATH ]] || { echo "No API key at $KEY_PATH" >&2; exit 1; }
echo "FinBites $VERSION ($BUILD) → TestFlight"

xcodegen generate --quiet
mkdir -p "$OUT"
FLAGS=(); for f in "${AUTH[@]}"; do FLAGS+=("--xcodebuild-flag=$f"); done
for platform in ${FB_PLATFORMS:-ios mac}; do
  case $platform in
    ios) SCHEME=FinBites DEST='generic/platform=iOS' KIND=ipa ;;
    mac) SCHEME=FinBitesMac DEST='generic/platform=macOS' KIND=pkg ;;
    *) echo "Unknown platform $platform (ios or mac)" >&2; exit 1 ;;
  esac
  ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%F)/$SCHEME $VERSION ($BUILD).xcarchive"
  FILE="$OUT/FinBites.$KIND"
  echo "→ $SCHEME"
  xcodebuild archive -project FinBites.xcodeproj -scheme "$SCHEME" -configuration Release \
    -destination "$DEST" -archivePath "$ARCHIVE" "${AUTH[@]}" -quiet
  asc xcode export --archive-path "$ARCHIVE" "--$KIND-path" "$FILE" --overwrite --output table "${FLAGS[@]}"
  # A Mac PKG carries no version asc can read, so both say it.
  asc builds upload --app "$APP_ID" "--$KIND" "$FILE" --version "$VERSION" --build-number "$BUILD" --wait --output table
  rm -f "$FILE" "${ARCHIVE%.xcarchive}"-ExportOptions-*.plist
done
