#!/usr/bin/env bash
# Archive FinBites for iOS and upload it to TestFlight from the shell, no Xcode account needed: xcodebuild signs in the
# cloud with the App Store Connect API key that `asc` uses. Raise CURRENT_PROJECT_VERSION in Config/Base.xcconfig first.
#
#   apple/testflight.sh
#
# Needs the key file at ~/.appstoreconnect/private_keys/AuthKey_<key id>.p8 (or ASC_KEY_PATH), a key with Admin
# access (cloud-managed distribution certificates), and `asc auth login` done. ASC_APP_ID, ASC_KEY_ID, ASC_ISSUER_ID and
# TESTFLIGHT_OUT (where the IPA goes, default build/testflight) override the defaults.
set -euo pipefail
cd "$(dirname "$0")"

APP_ID=${ASC_APP_ID:-6848143250}
KEY_ID=${ASC_KEY_ID:-$(asc auth status | python3 -c 'import json, sys; print(next(c["keyId"] for c in json.load(sys.stdin)["credentials"] if c.get("isDefault")))')}
KEY_PATH=${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8}
ISSUER_ID=${ASC_ISSUER_ID:-$(asc auth issuer-id)}
VERSION=$(sed -n 's/^MARKETING_VERSION = //p' Config/Base.xcconfig)
BUILD=$(sed -n 's/^CURRENT_PROJECT_VERSION = //p' Config/Base.xcconfig)
OUT=${TESTFLIGHT_OUT:-build/testflight}
ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%F)/FinBites $VERSION ($BUILD).xcarchive"
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID")

[[ -f $KEY_PATH ]] || { echo "No API key at $KEY_PATH" >&2; exit 1; }
echo "FinBites $VERSION ($BUILD) → TestFlight"

xcodegen generate --quiet
xcodebuild archive -project FinBites.xcodeproj -scheme FinBites -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" "${AUTH[@]}" -quiet
mkdir -p "$OUT"
FLAGS=(); for f in "${AUTH[@]}"; do FLAGS+=("--xcodebuild-flag=$f"); done
asc xcode export --archive-path "$ARCHIVE" --ipa-path "$OUT/FinBites.ipa" --overwrite --output table "${FLAGS[@]}"
asc builds upload --app "$APP_ID" --ipa "$OUT/FinBites.ipa" --wait --output table
rm -f "$OUT/FinBites.ipa" "${ARCHIVE%.xcarchive}"-ExportOptions-*.plist
