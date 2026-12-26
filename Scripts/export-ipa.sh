#!/bin/bash
# archive.sh가 만든 보관본을 App Store에 올릴 수 있게 서명해 IPA로 내보낸다.
#
#   APPLE_TEAM_ID=... ASC_KEY_PATH=... ASC_KEY_ID=... ASC_ISSUER_ID=... \
#     Scripts/export-ipa.sh <보관본.xcarchive> <결과.ipa>
#
# 인증서와 프로필 파일을 보관하지 않는다. App Store Connect 키로 Apple의 클라우드 서명을 받는다.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

archive="${1:?보관본 경로를 지정하세요.}"
ipa="${2:?IPA 경로를 지정하세요.}"
: "${APPLE_TEAM_ID:?}" "${ASC_KEY_PATH:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"

app="$archive/Products/Applications/Segno.app"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

# 내보내기는 보관본의 서명에서 권한을 읽는다. 서명이 없으면 iCloud 동기화가
# 빠진 채로 배포되므로 권한만 담은 임시 서명을 넣어 둔다. 권한 파일의 빌드 변수는 직접 채운다.
store="$APPLE_TEAM_ID.$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
sign_with_entitlements() {
  sed "s/\$(TeamIdentifierPrefix)\$(PRODUCT_BUNDLE_IDENTIFIER)/$store/" "$1" > "$work/entitlements.plist"
  if grep -qF '$(' "$work/entitlements.plist"; then
    echo "$1에 채우지 못한 빌드 변수가 있습니다." >&2
    exit 1
  fi
  codesign --force --sign - --entitlements "$work/entitlements.plist" "$2"
}
sign_with_entitlements "$root/TabTurn/Segno.entitlements" "$app"

cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><false/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportPath "$work/export" \
  -exportOptionsPlist "$work/ExportOptions.plist" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID"

# 권한이 빠진 앱은 심사와 실행 때에야 드러나므로 올리기 전에 막는다.
exported="$(ls "$work"/export/*.ipa)"
unzip -q "$exported" -d "$work/ipa"
signed="$work/ipa/Payload/Segno.app"
require_entitlement() {
  codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -qF "$2" || {
    echo "$(basename "$1")에 $2 권한이 없습니다." >&2
    exit 1
  }
}
require_entitlement "$signed" "$store"
codesign --verify --strict "$signed"

mv "$exported" "$ipa"
