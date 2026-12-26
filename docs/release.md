# Segno App Store 출시 점검표

2026년 12월 23일 기준으로 **내부 테스트는 계속하고, 정식 제출은 아래 필수 항목을 해결한 뒤 진행**하는 것을 권한다. 현재 설치할 수 있는 빌드는 [1.0(16) 내부 TestFlight](../.omo/evidence/segno-duo-20261223/README.md)다. 15번의 폴더 정리와 재생 효율 개선에 듀오 화면 배치를 더했다.

## 1. 제출 전에 해결할 사항

| 해야 할 일 | 현재 확인한 내용 | 완료 기준 |
| --- | --- | --- |
| 서비스 문의 경로 마련 | [앱의 개인정보 안내](../TabTurn/Features/Settings/RightsNotice.swift)에 YouTube·Google 링크가 있다. Segno 지원 연락처와 자체 정책 링크는 앱에서 찾지 못했다. | 실제 연락 가능한 지원 페이지와 Segno 개인정보처리방침을 공개한다. 앱 설정과 스토어 양쪽에서 열고 문의가 도착하는지 확인한다. [Apple 지침 1.5, 5.1.1](https://developer.apple.com/app-store/review/guidelines/) |
| App Privacy 답변 검증 | [매니페스트](../TabTurn/PrivacyInfo.xcprivacy)는 추적을 하지 않는다고 선언하고 수집 데이터 목록은 비어 있다. 선택형 iCloud와 YouTube가 있다. | 아래 데이터 흐름을 실제 전송·보관과 비교해 스토어 답변, 앱 안내, 공개 정책을 일치시킨다. [Apple 개인정보 공개 기준](https://developer.apple.com/app-store/app-privacy-details/) |
| 콘텐츠 사용 범위와 재생 방식 확인 | 개인 PDF와 음원을 배포 패키지에서 제외했다. 앱은 웹 검색과 IFrame으로 YouTube 영상을 재생한다. | 자체 제작 또는 사용 허가를 받은 자료로 스크린샷·심사용 예시를 준비한다. YouTube 표시와 저장 정책을 확인한다. [Apple 지침 5.2](https://developer.apple.com/app-store/review/guidelines/#intellectual-property) |
| 제출 가능한 빌드 준비 | 16번은 내부 테스트 전용으로 전송했다. [현재 내보내기 설정](../Distribution/TestFlight.plist)에도 `testFlightInternalTestingOnly`가 켜져 있다. | 다음 사용 가능한 빌드 번호로 App Store 배포용 아카이브를 올린다. 내부 전용 옵션을 끈 [GitHub의 출시 작업](#6-github에서-올리기)을 사용하고 App Store Connect에서 심사 후보로 선택되는지 확인한다. [내부 전용 빌드의 범위](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/) |
| 스토어 정보와 심사 자료 확인 | [App Store Connect](https://appstoreconnect.apple.com/apps/6846696147)에서 실제 입력값은 로그인 후 확인해야 한다. | 이름·카테고리·설명·키워드·저작권, 지원 URL, 연령 등급, 가격과 출시 국가, 콘텐츠 권리, 수출 규정 답변, 개인정보, iPhone·iPad 사용 화면, 심사 연락처와 메모를 확인한다. [버전별 등록 정보](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/) · [심사 제출 순서](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/) |

14번과 15번을 같은 조건에서 비교해 [실기기 전력](performance.md)을 기록한다. 정식 제출용 빌드를 전송할 때는 버전·빌드 번호와 배포 대상을 다시 확인한다. 기존 내부 테스터와 빌드는 그대로 유지할 수 있다.

## 2. 자체 서버가 없는 앱의 데이터 흐름

| 사용자가 하는 일 | 기기와 외부 서비스에서 일어나는 일 | 검증할 사항 |
| --- | --- | --- |
| PDF·MR 가져오기 | 선택한 파일의 사본, 표지, 배치, 시각을 기기에 저장한다. 마이크 녹음은 쓰지 않는다. | 파일 제공자와 기기 백업 설정, 원본 보존, 악보 삭제와 반주만 삭제할 때의 차이 |
| iCloud 켜기 | [전송 항목](../TabTurn/Core/Timing/SharedTurns.swift)은 PDF 식별값, 줄·순서, 시각, 속도와 변경 이력 등이다. PDF·제목·영상 링크·음원은 제외한다. | 양쪽 기기에서 같은 PDF를 준비해야 한다. 기기 안의 악보를 지워도 동기화 기록은 남는다. 전체 시각을 비운 뒤 예전 기록이 되살아나지 않는지 확인한다. |
| YouTube 검색과 연결 | [검색창](../TabTurn/Features/Playback/YouTubeSearch.swift)에 악보 제목을 미리 채우고 사용자가 검색하면 검색어를 보낸다. 영상 재생은 Google·YouTube에 연결한다. | 동의 전 요청이 없는지, 개인 정보가 든 제목을 고칠 수 있는지, 동의를 철회하면 영상이 닫히는지, 기기에 남은 반주와 기록을 지우는 방법 |
| 영상 닫기와 다시 열기 | 영상 ID, 반주명과 경우에 따라 재생 길이를 저장한다. 사용자가 찍은 시각은 별도로 보존한다. | 사용자가 정한 값과 YouTube API에서 받은 값을 구분한다. [YouTube 개발자 정책 III.E.4](https://developers.google.com/youtube/terms/developer-policies)에서 저장 기간·갱신·삭제 대상에 해당하는지 확인하고, 해당하면 30일 내 갱신 또는 삭제를 구현한다. |

Apple은 앱이 제공하는 특정 웹 화면의 데이터 수집도 검토 대상으로 본다. 검색 화면은 [YouTube 관련 도메인으로 제한](../TabTurn/Features/Playback/YouTubeSearch.swift)된다. 비영구 웹 저장소를 써도 상대 서비스에서 유지하는 데이터가 있을 수 있다. Google의 실제 처리 항목, 목적, 추적 여부와 동의 필요성을 확인하기 전에는 **데이터 수집 없음**을 확정하지 않는다. 참고할 기준은 [Apple의 웹 보기와 수집 정의](https://developer.apple.com/app-store/app-privacy-details/)와 [YouTube 개인정보·사용자 동의 정책](https://developers.google.com/youtube/terms/developer-policies)이다.

## 3. 심사 위험과 출시 범위

- **음량으로 넘기기**는 기본으로 꺼져 있고 [실제 음량 변화](../TabTurn/Infrastructure/Input/VolumeInput.swift)를 관찰한다. 시스템의 음량 조절은 유지한다. [Apple 지침 2.5.9](https://developer.apple.com/app-store/review/guidelines/#software-requirements)는 표준 스위치의 기능 변경이나 비활성화를 제한한다. 이 구현이 반려된다는 뜻은 아니다. 첫 공개 버전에서는 방향키와 Page Up/Down 페달을 우선 제공하는 방안을 권한다. 유지한다면 기본 동작과 선택 조건을 심사 메모에 설명한다.
- **YouTube**는 [화면에서 최소 200×200 크기](../TabTurn/Features/Reader/Reader.swift)를 지정한다. 작은 창, 분할 화면, 회전 후 실제 영상과 조작부가 온전히 보이는지 확인한다. 영상 위를 가리지 않고 닫기·백그라운드 전환 후 소리가 멈춰야 한다. [플레이어 최소 요건](https://developers.google.com/youtube/terms/required-minimum-functionality)과 [콘텐츠 처리 정책](https://developers.google.com/youtube/terms/developer-policies)을 적용한다. 검증이 끝나지 않으면 PDF와 로컬 MR을 먼저 공개하는 선택지가 있다.
- **악보 자동 인식**은 알려진 두 판본과 처음 보는 일반 PDF의 결과를 구분한다. [전용 배치](../TabTurn/Core/Score/Score.swift)와 [일반 판독 평가](../Training/README.md)가 있다. 두 곡이 잘 맞는 결과를 전체 스캔본의 인식률로 홍보하지 않는다. 틀리면 기존 배치와 편집 화면에서 복구할 수 있어야 한다.

## 4. 실제 연주로 확인할 출시 기준

아래는 Segno에 권장하는 판정 기준이다. [Apple 지침 2.1](https://developer.apple.com/app-store/review/guidelines/#app-completeness)도 제출 전 실제 기기에서 안정성을 확인하도록 요구한다.

- [ ] 이전 빌드에서 편집하고 시각을 찍은 악보를 남긴 채 업데이트한다. 원본, 수정한 순서, 연습용 사본과 기록이 유지된다.
- [ ] 새 기기에서 처음 사용하는 사람이 스스로 PDF를 가져와 한 곡을 연주한다. 스캔본의 첫 코드와 BPM, 한 줄·두 줄 자동 배치, 도돌이표, 마지막 마디를 확인한다.
- [ ] iPhone과 iPad에서 같은 PDF를 열고, 한쪽에서 찍은 시각을 다른 화면 배치로 재생한다. 오프라인에서 서로 수정한 뒤 두 기록을 모두 보존할 수 있다. iCloud가 꺼졌을 때도 로컬 연주는 가능하다.
- [ ] 실제 페달, 화면 잠금·해제, 오디오 출력 전환, 다른 앱 전환, 회전, 탐색과 반복 재생을 시험한다. 한 번 누를 때 한 번만 넘어가며 돌아왔을 때 소리나 기록이 중복되지 않는다.
- [ ] [반주 조작부](../TabTurn/Features/Playback/BackingControls.swift)와 [위치 슬라이더](../TabTurn/Features/Playback/PlaybackPosition.swift)에는 읽을 이름이 있다. VoiceOver로 순서대로 이동해 재생, 정지, 탐색, 다음 장까지 남은 시간과 기록 여부를 구분한다. 큰 글자와 좁은 가로 화면에서도 버튼이 가려지지 않고 시간 변화가 안내를 계속 끊지 않는지 확인한다.
- [ ] 비행기 모드에서 PDF와 로컬 MR로 완주한다. 영상 연결 실패 뒤에도 저장한 시각을 다시 쓸 수 있다. 저사양 기기에서 대용량 PDF를 읽고 곡을 여러 번 바꿔 [전력과 메모리](performance.md)를 비교한다.

**공개를 보류할 신호**는 재현되는 기록 손실, 연주 중 강제 종료, 사용자 입력 없이 두 장 넘김, 첫 코드 누락을 복구할 수 없는 경우다. 화면에 문제가 보이면 원본·기존 배치 → 자동 배치와 수동 자르기 → 기록한 시각과 실제 재생 위치 순서로 비교한다. 사용자 문제를 접수할 때는 앱 빌드, 기기·OS, 악보 종류와 문제 마디, 재현 순서를 먼저 받는다. 원본 악보나 개인 음원은 기본 수집 항목에서 제외한다.

## 5. 심사와 출시 운영

1. [연습용 PDF](../output/demo/Five%20Lines.pdf)와 별도 제공할 사용 허가된 MR을 준비한다. 심사 담당자에게 파일을 제공할 수 있는 위치와 PDF 가져오기 → 자동 배치 → 줄별 기록 → 되감기 → 재생 순서를 적는다. YouTube 동의를 거절해도 기본 기능을 쓸 수 있다는 점도 설명한다.
2. 새 후보 빌드를 내부 테스트에서 확인하고 가능하면 실제 연주자에게 외부 테스트를 맡긴다. 심사 승인 후에는 지원 요청에 바로 대응할 수 있는 시점에 수동 공개하는 방식을 권한다.
3. 소스, 프로젝트 설정과 모델은 비공개 GitHub 저장소에서 관리한다. 저장소에 넣지 않는 공개 후보의 아카이브와 심벌 파일은 버전과 함께 복원 가능한 형태로 따로 보관한다. 개인 악보, 서명 자료, 테스트용 개인 파일은 공개 저장소에 포함하지 않는다.
4. 출시 뒤 강제 종료·멈춤, 저장 실패와 동기화 충돌, 연주 중 넘김 오류를 우선 분류한다. 고객에게 재설치를 먼저 권하면 기기 안 기록을 잃을 수 있다. 재현되는 빌드와 정상 빌드를 비교하고 저장 데이터를 유지하는 수정 빌드를 준비한다.

## 6. GitHub에서 올리기

GitHub Actions에서 직접 실행할 때만 움직인다. 코드를 푸시하거나 태그를 만드는 것만으로는 시작하지 않는다.

1. `main`에 있는 커밋에 `v1.0.1+17`처럼 버전과 빌드 번호를 적은 태그를 만든다. 빌드 번호는 이미 올린 번호보다 커야 한다. 프로젝트 파일의 버전은 고치지 않는다.
2. **Actions → Release → Run workflow**에서 그 태그를 골라 실행한다. 단위 검사를 통과하면 서명해서 TestFlight에 올린다.
3. TestFlight에서 확인한 뒤 심사에 넣으려면 **Review**를 `main`에서 실행하고 버전, 빌드 번호, 달라진 점을 한국어와 영어로 적는다. 스토어의 한국어가 아닌 언어에는 모두 영어 글이 들어간다. 첫 버전에는 달라진 점을 적을 수 없어서 건너뛰고, 스토어 페이지에 빈 곳이 있으면 무엇이 비었는지 알려 주고 멈춘다. 다른 버전이 심사 중이면 건드리지 않는다.
4. 승인되면 App Store Connect에서 직접 출시한다. 승인만으로 공개되지 않는다.

처음 한 번, 저장소의 **Settings → Secrets and variables → Actions → Repository secrets**에 아래 값을 넣는다. 파일이나 이슈, 실행 입력에는 적지 않는다.

| 이름 | 어디서 얻나 |
| --- | --- |
| `ASC_KEY_ID` | [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api)의 사용자 및 액세스 → 통합 → App Store Connect API → 팀 키에서 만든 키의 ID |
| `ASC_ISSUER_ID` | 같은 화면 위쪽의 Issuer ID |
| `ASC_KEY_P8` | 같은 키를 만들 때 한 번만 받을 수 있는 `.p8` 파일의 내용 전체 |
| `APPLE_TEAM_ID` | [Apple Developer](https://developer.apple.com/account)의 멤버십 세부사항에 있는 팀 ID |

키의 역할은 **관리자**여야 한다. 배포 인증서를 저장하지 않고 이 키로 Apple의 클라우드 서명을 받기 때문이다. 팀 키는 같은 팀의 모든 앱에 쓸 수 있다.

서명과 업로드 전까지는 Mac에서 키 없이 확인할 수 있다. 작업과 같은 Xcode 27.3을 쓴다.

```sh
VERSION=1.0.1 BUILD=17 Scripts/archive.sh /tmp/Segno.xcarchive
```
