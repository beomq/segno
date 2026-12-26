#!/bin/bash
# 서명하지 않은 App Store용 보관본을 만든다. 키가 필요 없다.
#
#   VERSION=1.0.1 BUILD=17 Scripts/archive.sh <보관본.xcarchive>
#
# 버전은 태그에만 적는다. 프로젝트 파일의 값은 쓰지 않는다.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

archive="${1:?보관본 경로를 지정하세요.}"
: "${VERSION:?}" "${BUILD:?}"

xcodebuild archive -quiet \
  -project "$root/TabTurn.xcodeproj" \
  -scheme TabTurn \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive" \
  CODE_SIGNING_ALLOWED=NO \
  "MARKETING_VERSION=$VERSION" \
  "CURRENT_PROJECT_VERSION=$BUILD"

app="$archive/Products/Applications/Segno.app"
for info in "$app/Info.plist"; do
  found="$(plutil -extract CFBundleShortVersionString raw "$info")+$(plutil -extract CFBundleVersion raw "$info")"
  if [ "$found" != "$VERSION+$BUILD" ]; then
    echo "${info#"$app/"}의 버전이 $VERSION+$BUILD 가 아니라 $found 입니다." >&2
    exit 1
  fi
done
