# Swift를 처음 읽는 사람을 위한 Segno 안내

**한 장 넘기는 동작부터 따라간다.** Xcode에서 `TabTurn` 그룹을 열고 아래 순서로 파일을 읽는다. 이름을 클릭하면 구현으로 이동한다.

1. [TabTurnApp](../TabTurn/App/TabTurnApp.swift)의 `@main`이 앱의 시작이다. 시작 화면 아래에 [Reader](../TabTurn/Features/Reader/Reader.swift)를 준비한다.
2. Reader가 가진 `book`은 [Repertoire](../TabTurn/App/Repertoire.swift) 한 개다. PDF가 없을 때는 [내 악보](../TabTurn/Features/Library/MyScores.swift)를 보여 준다. 곡을 고르면 `open`이 해당 곡의 문서와 반주 상태를 연결한다.
3. 다음 쪽 버튼과 악보를 넘기는 손짓은 `book.turn`으로 모인다. 페달은 [Remote](../TabTurn/Infrastructure/Input/Remote.swift)의 설정을 거쳐 `book.perform`에 들어간다. `layout(for:)`에서 현재 화면에 들어가는 줄을 찾는다.
4. [SheetView](../TabTurn/Features/Reader/SheetView.swift)가 현재 쪽과 강조할 줄을 받고, [SheetRenderer](../TabTurn/Features/Reader/SheetRenderer.swift)가 필요한 PDF 영역의 그림을 준비한다. 같은 화면에서 강조 줄만 바뀌면 표시만 이동한다.
5. [연주 테스트](../TabTurnTests/PerformanceTests.swift)의 `testPedalAcrossARepeatNeverStartsPlayback`에서 페달로 반복 구간을 넘겨도 재생이 시작되지 않는 조건을 읽어 본다.

## 폴더를 나눈 기준

기능별 폴더와 **MVVM**의 역할 구분을 함께 쓴다. View는 무엇을 보여 줄지, ViewModel은 사용자 동작에 따라 어떤 상태가 될지, Model은 악보와 시각의 규칙을 맡는다. `Repertoire`와 `BackingSession`이 여러 화면이 공유하는 ViewModel 역할을 한다. 한 화면에서만 쓰는 팝업이나 손가락으로 슬라이더를 끄는 중의 값은 그 화면에 둔다.

| 폴더 | 책임 | 변경 예시 |
| --- | --- | --- |
| [App](../TabTurn/App) | 시작, 선택한 악보, 화면 전환, 여러 기능을 연결하는 상태 | 다른 곡을 고를 때 이전 곡의 위치를 기억하는 방식 |
| [Features](../TabTurn/Features) | 보관함 Library, 악보 Reader, 편집 Editor, 반주 Playback, 설정 Settings | 연주 버튼 위치, 타이밍 편집, 동의 화면 |
| [Core/Score](../TabTurn/Core/Score) | 악보 데이터, PDF 판독, 줄과 반복 순서, 화면별 배치 | 첫 마디 위 BPM 보존, 이전 줄을 가져올 조건 |
| [Core/Tab](../TabTurn/Core/Tab) | 기타 프로 파일 읽기, 앱의 타브 모형, 파일 박자의 시각, 너비에 맞춘 그리기 | 음절이 겹치지 않게 마디를 넓히는 방식 |
| [Core/Timing](../TabTurn/Core/Timing) | 시각과 연주 순서의 연결, 배속, 동기화 데이터와 충돌 판단 | 어떤 줄에서 다음 장으로 넘어갈지 계산 |
| [Infrastructure](../TabTurn/Infrastructure) | 파일 보관, AVPlayer 관찰, iCloud 저장소, 페달과 음량 입력 | 앱에 복사한 파일을 읽거나 재생 위치를 받는 방법 |
| [Shared](../TabTurn/Shared) | 번역, 시간 표기, 심벌, 화면 공통 동작 | 65.2초를 1분 5.2초로 표시하는 방식 |

```text
App · Features   화면과 사용자의 의도를 연결
      │
      ├──→ Infrastructure   저장소와 기기 이벤트
      │           │
      └───────────┴──→ Core   악보와 시간 계산
```

이 그림은 **소스를 참조하는 방향**이다. 실제 이벤트는 반대로 화면에 올라오기도 한다. 예를 들어 [AudioPlaybackObserver](../TabTurn/Infrastructure/Media/AudioPlaybackObserver.swift)는 변화가 생겼다고 알리고, [BackingSession](../TabTurn/Features/Playback/BackingSession.swift)이 현재 음원을 확인하고 다음 쪽을 결정한다. 관찰 코드는 어떤 버튼이 있는지 알 필요가 없다.

현재 앱은 Swift 모듈 하나다. App과 Features는 서로 연결된 부분이 있다. Core는 공통 번역·시간 표기와 Apple의 문서 처리·모델 실행 기능을 쓴다. [의존성 검사](../Scripts/check-layers.sh)는 Core만 먼저 컴파일 검사하고, 그다음 Infrastructure를 함께 검사한다. 예를 들어 저장할 수 있는 배속을 화면 코드에 넣으면 이 검사에서 걸린다. 그래서 로컬 배속 목록은 [ScoreTiming.localRates](../TabTurn/Core/Timing/ScoreTiming.swift)에 둔다.

## 자주 보이는 Swift 표현

| 표현 | 이 앱에서 읽는 법 |
| --- | --- |
| `struct` | 값을 복사해 다룬다. [ArrangementDraft](../TabTurn/Features/Editor/ArrangementDraft.swift)는 `SavedScore`의 원래 값과 편집한 값을 따로 관리한다. |
| `@State` | 화면 인스턴스가 소유하는 상태다. 예를 들어 Reader가 설정을 열었는지 기억한다. |
| `@Binding` | 부모가 소유한 값을 자식도 변경할 수 있다. 재생 막대를 끄는 동안 임시 위치를 공유한다. |
| `@Observable` | 화면이 읽은 속성이 바뀌면 SwiftUI가 해당 부분을 다시 계산할 수 있다. 시간을 어디에서 읽는지가 중요하다. |
| `@MainActor` | 화면과 연동된 상태의 접근 순서를 맞춘다. 여기에 오래 걸리는 계산을 추가할 때 주의한다. |
| `actor`, `await` | [ScoreLibrary](../TabTurn/Infrastructure/Storage/ScoreLibrary.swift)가 파일 작업을 관리한다. 호출자는 기다리는 동안 다른 작업에 실행을 양보할 수 있다. |
| `extension` | 같은 타입에 다른 책임의 기능을 더한다. [SavedScore](../TabTurn/Core/Score/SavedScore.swift)는 저장할 값, ScoreLibrary 파일의 확장은 파일 위치를 정의한다. |

## 고치고 싶은 동작으로 찾기

| 증상 | 먼저 읽을 코드 | 비교할 검사 |
| --- | --- | --- |
| 스캔본에서 첫 코드가 가려진다 | [PrintedDirections](../TabTurn/Core/Score/PrintedDirections.swift) → [ScoreScan](../TabTurn/Core/Score/ScoreScan.swift) → [PDFLayout](../TabTurn/Core/Score/PDFLayout.swift) | [LibraryTests](../TabTurnTests/LibraryTests.swift) |
| 한 줄만 보이거나 이전 줄이 안 남는다 | [ResponsiveLayout](../TabTurn/Core/Score/ResponsiveLayout.swift)과 [ScoreDisplay](../TabTurn/Features/Reader/ScoreDisplay.swift) | [ResponsiveLayoutTests](../TabTurnTests/ResponsiveLayoutTests.swift) |
| 반주 없이도 잘못된 때에 넘어간다 | BackingSession의 `tick` → `update` → `follow`, [RowTiming](../TabTurn/Core/Timing/RowTiming.swift) | [BackingTests](../TabTurnTests/BackingTests.swift) |
| 기타 프로 파일이 안 열리거나 음이 다르다 | [TabFile](../TabTurn/Core/Tab/TabFile.swift) → [GuitarProArchive](../TabTurn/Core/Tab/GuitarProArchive.swift) 또는 [GuitarProStream](../TabTurn/Core/Tab/GuitarProStream.swift) → [TabTune](../TabTurn/Core/Tab/TabTune.swift) | [TabFileTests](../TabTurnTests/TabFileTests.swift) |
| 음에 색이 늦게 들어온다 | [TabMarks](../TabTurn/Features/Reader/TabMarks.swift)와 [TabPage](../TabTurn/Core/Tab/TabPage.swift)의 `marks` | [TabReaderTests](../TabTurnTests/TabReaderTests.swift) |
| 동기화가 안 된다 | [TurnSync](../TabTurn/App/TurnSync.swift) → [CloudTurnStore](../TabTurn/Infrastructure/Sync/CloudTurnStore.swift) → [SharedTurns](../TabTurn/Core/Timing/SharedTurns.swift) | [TurnSyncTests](../TabTurnTests/TurnSyncTests.swift) |

## 의존성과 파일 관리

- 앱은 Apple 프레임워크와 자체 모델을 사용한다. [project.yml](../project.yml)에 외부 Swift 패키지 의존성은 없다. XcodeGen은 Xcode 프로젝트를 다시 만드는 개발 도구다. 소스 파일을 추가하거나 이동했다면 루트에서 `xcodegen generate --spec project.yml`을 실행한다.
- YouTube는 [웹 검색](../TabTurn/Features/Playback/YouTubeSearch.swift)과 [IFrame 연결](../TabTurn/Features/Playback/VideoPlayerBridge.swift)을 쓴다. 이 코드는 재생 상태와 WebKit 화면이 함께 동작해 Playback에 둔다. iCloud 동기화는 선택 사항이다.
- [Training](../Training/README.md)은 모델 학습과 비교용이다. 앱은 이미 만든 `RepeatSign.mlpackage`를 사용한다. 새 코드가 기기나 네트워크에 의존한다면 기존 저장소·관찰 경계를 먼저 확인한다. 예를 들어 iCloud를 대체하는 테스트는 `TurnStorage`를 통해 별도 저장소를 주입한다.
- 이전 빌드의 검사 기록에는 이동 전 경로가 남아 있다. Xcode의 **Open Quickly**에서 같은 파일 이름으로 찾는다. 기존 `TabTurnApp.swift`의 연주 화면은 `Reader.swift`, `ScoreMenu.swift`의 앱 상태는 `Repertoire.swift`, 반주 파일 입출력은 [BackingStore.swift](../TabTurn/Infrastructure/Storage/BackingStore.swift)로 옮겼다.
