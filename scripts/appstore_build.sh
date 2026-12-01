#!/usr/bin/env bash
# Build the App Store version (signed with the developer account) and upload it to
# App Store Connect, where it appears in TestFlight after processing.
#
# Used only by .github/workflows/ios-appstore.yml (started by hand). The AltStore build
# (scripts/ci_build.sh, unsigned) is not changed by this script.
#
# Needs (GitHub Actions secrets, never written to the repository or the log):
#   ASC_ISSUER_ID     App Store Connect API key: Issuer ID
#   ASC_KEY_ID        App Store Connect API key: Key ID
#   ASC_PRIVATE_KEY   the whole content of the AuthKey_<KEY_ID>.p8 file
#   APPLE_TEAM_ID     the developer team ID (developer.apple.com → Membership)
# and APP_BUILD_NUMBER (set by the workflow; must rise with every upload).
#
# UPLOAD=false only archives and exports the .ipa (a signing check without uploading).
set -euo pipefail
cd "$(dirname "$0")/.."

missing=()
for name in ASC_ISSUER_ID ASC_KEY_ID ASC_PRIVATE_KEY APPLE_TEAM_ID APP_BUILD_NUMBER; do
  [[ -n "${!name:-}" ]] || missing+=("$name")
done
if (( ${#missing[@]} )); then
  echo "ERROR: missing ${missing[*]}."
  echo "Add the App Store Connect API key and team ID as GitHub Actions secrets"
  echo "(repository → Settings → Secrets and variables → Actions). See APPSTORE.md."
  exit 1
fi

read_setting() {
  sed -nE "s/^[[:space:]]*$1:[[:space:]]*\"?([^\"]+)\"?[[:space:]]*$/\1/p" project.yml | head -n1
}
APP_VERSION="$(read_setting MARKETING_VERSION)"
BUNDLE_ID="$(read_setting PRODUCT_BUNDLE_IDENTIFIER)"
SCHEME="DepthStudio"
BUILD_DIR="build/appstore"
ARCHIVE="$BUILD_DIR/DepthStudio.xcarchive"
LOG="$BUILD_DIR/xcodebuild-archive.log"
UPLOAD="${UPLOAD:-true}"
mkdir -p "$BUILD_DIR"
echo "App Store build: $BUNDLE_ID $APP_VERSION ($APP_BUILD_NUMBER), upload: $UPLOAD"
xcodebuild -version

# The API key goes to a temporary file outside the repository and is removed at the end.
KEY_DIR="$(mktemp -d)"
trap 'rm -rf "$KEY_DIR"' EXIT
KEY_PATH="$KEY_DIR/AuthKey_${ASC_KEY_ID}.p8"
printf '%s\n' "$ASC_PRIVATE_KEY" > "$KEY_PATH"
chmod 600 "$KEY_PATH"
AUTH=(-allowProvisioningUpdates
      -authenticationKeyPath "$KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")

if ! command -v xcodegen >/dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install xcodegen
fi
xcodegen generate --spec project.yml
xcodebuild -resolvePackageDependencies -project DepthStudio.xcodeproj -scheme "$SCHEME"

# --- Archive (signed: automatic signing with the team, certificates and the App Store
# profile are created or fetched through the API key) ---------------------------------
set +e +o pipefail
xcodebuild archive \
  -project DepthStudio.xcodeproj \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE" \
  "${AUTH[@]}" \
  MARKETING_VERSION="$APP_VERSION" \
  CURRENT_PROJECT_VERSION="$APP_BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  2>&1 | tee "$LOG" | grep --line-buffered -E ': (fatal )?error: |^error: |^\*\* [A-Z ]+ \*\*'
STATUS=${PIPESTATUS[0]}
set -e -o pipefail
if [[ "$STATUS" -ne 0 ]]; then
  echo "================ ARCHIVE FAILURE SUMMARY ================"
  grep -E ': (fatal )?error: |^error: |Signing|provisioning|certificate' "$LOG" | sort -u | head -60 || true
  exit "$STATUS"
fi

# --- Export and upload -------------------------------------------------------------
DESTINATION=export
[[ "$UPLOAD" == "true" ]] && DESTINATION=upload
cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>${DESTINATION}</string>
  <key>teamID</key><string>${APPLE_TEAM_ID}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

set +e +o pipefail
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$BUILD_DIR/export" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
  "${AUTH[@]}" 2>&1 | tee "$BUILD_DIR/xcodebuild-export.log" | grep --line-buffered -E 'error|Upload|EXPORT|succeeded|failed'
STATUS=${PIPESTATUS[0]}
set -e -o pipefail
[[ "$STATUS" -eq 0 ]] || { echo "Export/upload failed (see build/appstore/xcodebuild-export.log)"; exit "$STATUS"; }

{
  echo "APP_VERSION=$APP_VERSION"
  echo "APP_BUILD_NUMBER=$APP_BUILD_NUMBER"
  echo "BUNDLE_ID=$BUNDLE_ID"
  echo "UPLOADED=$UPLOAD"
} > "$BUILD_DIR/build-info.env"
if [[ "$UPLOAD" == "true" ]]; then
  echo "Uploaded $APP_VERSION ($APP_BUILD_NUMBER) to App Store Connect; TestFlight shows it after processing (about 5–30 minutes)."
else
  echo "Signed IPA exported to $BUILD_DIR/export (not uploaded)."
fi
