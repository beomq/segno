# 재생 성능과 배터리를 확인하는 방법

악보를 펴 놓고 연주하지 않을 때와 재생하면서 다음 장을 기다릴 때는 필요한 작업이 다르다. **재생을 멈추면 반복 확인도 끝나고, 다시 눌렀을 때는 같은 위치에서 이어져야 한다.** 자체 서버가 없어도 화면 밝기, PDF 그리기, 오디오, 영상 디코딩, 네트워크와 반복 작업은 전력을 사용한다.

## 무엇을 바꿨나

| 상황 | 14번 | [15번 내부 TestFlight](../.omo/evidence/segno-internal-20261223/README.md) |
| --- | --- | --- |
| MR을 열고 일시정지 | 재생 상태와 관계없이 80ms 간격으로 음원 위치 확인 | [AVPlayer 관찰](../TabTurn/Infrastructure/Media/AudioPlaybackObserver.swift)로 재생 시각과 상태·길이 변화를 전달한다. 관찰이 끝나면 시간 관찰자와 상태 관찰자를 해제한다. |
| YouTube 일시정지 | 100ms마다 영상 상태를 읽고 같은 상태여도 약 1초에 한 번 앱에 전달 | [영상 연결부](../TabTurn/Features/Playback/VideoPlayerBridge.swift)가 재생·배속 변경 이벤트를 받는다. 재생 중과 탐색이 끝날 때까지 다음 확인을 하나만 예약한다. 조작 직후에는 한 번 더 확인한다. |
| 영상 탐색 실패 | 다음 재생 표본이 와야 시간 초과를 감지 | 탐색을 시작할 때 5초 제한을 둔다. 새 탐색, 성공, 닫기와 오류 시 기존 대기를 취소한다. |
| 재생 시각 변화 | 상위 반주 조작부가 현재 시각을 직접 읽음 | [시간 표시·슬라이더](../TabTurn/Features/Playback/PlaybackPosition.swift)와 [기록 버튼·곡 상태](../TabTurn/Features/Playback/BackingControls.swift)가 각자 필요한 값을 읽는다. 재생·설정 버튼을 묶은 상위 화면은 시각 표시용 값을 구독하지 않는다. |

기기에서 MR을 재생할 때 80ms는 **음원 안의 시간**이다. 속도를 바꾸면 벽시계상의 간격은 달라질 수 있다. [BackingSession](../TabTurn/Features/Playback/BackingSession.swift)은 기록 버튼을 누른 시점에 음원 위치를 직접 읽고, 탐색 중에는 요청한 위치를 쓴다. 다른 곡으로 바뀐 뒤 도착한 이전 탐색의 응답은 무시한다.

음원 없이 악보만 재생할 때는 기존 50ms 갱신을 유지한다. [단조 시계의 경과 시간](../TabTurn/Features/Playback/BackingSession.swift)에 배속을 반영하므로 작업이 늦게 실행돼도 지연을 계속 더하지 않는다. 일시정지하면 작업을 취소한다. 화면을 계속 켜 두는 옵션이 켜지면 일시정지 상태에서도 화면 자체는 전력을 사용한다.

Apple의 [타이머 사용 줄이기](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/EnergyGuide-iOS/MinimizeTimerUse.html), [AVPlayer 시간 관찰](https://developer.apple.com/documentation/avfoundation/avplayer/addperiodictimeobserver%28forinterval:queue:using:%29), [SwiftUI 성능과 의존성](https://developer.apple.com/videos/play/wwdc2023/10160/) 및 [YouTube IFrame 이벤트](https://developers.google.com/youtube/iframe_api_reference#Events)를 기준으로 검토했다.

## 그림과 메모리

- [Repertoire.layout](../TabTurn/App/Repertoire.swift)은 같은 크기와 배치 옵션에서 계산한 페이지를 재사용한다. 화면에 남긴 이전 줄을 새로 연주할 줄 수에 또 포함하지 않는다.
- [SheetView](../TabTurn/Features/Reader/SheetView.swift)는 현재 줄 표시를 별도로 움직인다. [SheetRenderer](../TabTurn/Features/Reader/SheetRenderer.swift)는 문서, 그릴 영역, 크기, 배율이 맞으면 기존 그림을 사용한다. 최근에 사용한 순서로 보관하며 그림 예산은 렌더러당 64MiB다. 메모리 경고를 받으면 비운다.
- [표지 생성](../TabTurn/Infrastructure/Storage/ScoreCoverEncoder.swift)과 [보관함 표지 표시](../TabTurn/Features/Library/ScoreCover.swift)를 분리했다. 보관함은 작은 표지 파일을 읽는다. 표지 캐시의 비용 제한은 24MiB다. 두 수치는 앱 전체 메모리 상한을 뜻하지 않는다.

## 위로 흐르는 악보

[FlowSheetView](../TabTurn/Features/Reader/FlowSheetView.swift)는 이미 그린 줄의 그림만 옮긴다. 화면에 보이는 줄과 위아래로 화면 절반만큼의 줄만 들고 있고, 새 줄은 보이기 전에 한 프레임에 하나씩 그린다. 그림은 넘기는 화면과 같은 SheetRenderer 캐시를 쓴다. 재생을 멈추면 화면 갱신 요청(CADisplayLink)을 없앤다.

한 쪽 악보의 연주 순서를 40번 이어 붙인 320줄 악보를 390×844 창에서 12초씩 재생해 비교했다. iPhone 17e 시뮬레이터(iOS 27.3), 디버그 빌드다.

| 상황 | 한 장씩 넘기기 | 위로 흐르기 |
| --- | --- | --- |
| 재생 중 앱의 CPU 사용 | 3.2% | 3.4% |
| 25ms를 넘긴 프레임 | 716개 중 1개 | 721개 중 0개 |
| 앱 메모리, 열기 전 → 재생 중 최고값 | 29 → 53MB | 37 → 61MB |
| 일시 정지 중 앱의 CPU 사용 | 0.05% | 0.03% |

한 장씩 넘기기를 먼저 재고 같은 앱에서 이어서 위로 흐르기를 쟀다. 그래서 시작값이 다르며, 늘어난 양은 둘 다 24MB다.

종이를 옮기고 화면에 반영하는 데 프레임당 평균 0.05ms가 걸렸다. 새 줄을 그리는 프레임이 가장 길었고 5.0ms였다. 60초 동안 PDF는 여는 순간을 포함해 6번 그렸다. 실제 아이폰의 배터리와 발열은 재지 않았다.

## 재현할 수 있는 검사

- [AudioMatchTests](../TabTurnTests/AudioMatchTests.swift)의 `testPausedAudioSleepsUntilASeekOrAPlaybackChange`는 실제 AVPlayer에 합성한 무음 WAV를 연결한다. 준비 후 정지 상태를 0.48초간 비교했을 때 수정 전 관찰 횟수는 3회에서 9회로 늘었다. 변경 후 같은 구간의 **증가량은 0회**였다. 정지 중 탐색, 다시 재생, 재정지와 관찰 취소도 검사한다.
- [PerformanceTests](../TabTurnTests/PerformanceTests.swift)의 `testVideoOnlySamplesWhilePlayingOrWaitingForASeek`는 앱에 들어간 JavaScript를 모의 플레이어와 가상 타이머로 실행한다. 정지·종료 후 예약 0개, 재생 중 1개, 연속 탐색 시 최종 위치까지 확인한다. 실제 YouTube 내부에서 사용하는 타이머 수는 이 검사에 포함되지 않는다.
- [ScoreFlowTests](../TabTurnTests/ScoreFlowTests.swift)의 `testFramesMoveFinishedRowsAndHoldOnlyThoseNearby`는 300줄 악보를 60초 흘려보내며 PDF를 그린 횟수, 들고 있는 줄 수, 멈췄을 때 화면 갱신이 끝나는지를 확인한다.
- [RenderingTests](../TabTurnTests/RenderingTests.swift)는 같은 페이지 재사용, 확대 중 현재 줄 표시, 메모리 경고, 캐시 한도와 문서 해제 등을 확인한다. 같은 그림을 재사용했는지와 SwiftUI가 화면 구성을 몇 번 계산했는지는 다른 지표다.

### 조작부 전체가 다시 계산되는 횟수

14번 소스와 수정본을 임시로 복사해 같은 iPhone 17 시뮬레이터에서 비교했다. 한 페이지를 유지하면서 시각을 0.1초씩 30번 바꾸고 매번 경과 시간이 실제 화면 구성에 반영됐는지 확인했다.

| 상황 | 14번 상위 조작부 | 수정본 상위 조작부 | 경과 시간 표시 |
| --- | --- | --- | --- |
| 줄별 기록을 준비하는 화면 | 30회 | 0회 | 두 버전 모두 30회 |
| 저장한 시각으로 재생하는 화면 | 30회 | 0회 | 두 버전 모두 30회 |

**0회**는 [BackingControls](../TabTurn/Features/Playback/BackingControls.swift)의 `body`가 재생 시각만 바뀔 때 추가로 실행되지 않았다는 뜻이다. 시간 표시와 슬라이더는 계속 움직이며 재생·정지나 화면 전환이 일어나면 필요한 부분이 다시 계산된다. GPU가 그린 프레임 수나 배터리 절감률과는 별개다. [실험 조건과 전체 검증 기록](../.omo/evidence/segno-performance-20261222/README.md)에 측정 범위를 적었다.

### 영상 상태를 읽는 횟수 비교

14번과 작업본의 재생 위치 확인 코드를 같은 가상 시계와 모의 플레이어에서 실행했다. 시작 시 한 번의 응답을 제외하고, 탐색이나 추가 사용자 입력 없이 60초가 흐르는 동안 앱이 요청한 조회와 앱으로 보낸 메시지를 셌다.

| 상태 | 14번 조회 / 메시지 | 작업본 조회 / 메시지 |
| --- | --- | --- |
| 일시정지 | 600 / 60 | 0 / 0 |
| 재생 | 600 / 600 | 600 / 600 |
| 재생 종료 | 600 / 60 | 0 / 0 |

재생 중에는 기존 100ms 표본 간격을 유지했다. 표는 앱이 제어하는 코드에 한정한 모의 실험이다. 실제 영상 디코딩, 통신량, WebKit의 다른 작업과 기기 전체 전력은 별도로 측정한다.

## 실기기에서 전력을 비교하려면

아직 기기에서 소비 전력이나 배터리 감소율을 측정하지 않았다. 다음은 측정 제안이다.

1. 같은 iPhone 또는 iPad에서 14번과 15번을 동일한 밝기, 방향, 음량, 화면 켜두기, 저전력 모드, 네트워크로 비교한다. 충전 상태와 발열 조건을 맞추고 백그라운드 앱의 영향을 줄인다.
2. [연습용 악보](../output/demo/Five%20Lines.pdf)로 정지 악보, 일시정지한 MR, 악보만 재생, MR 재생, YouTube 일시정지와 재생을 각각 분리한다. 예를 들어 조건마다 10분씩 3회 시행하고 중앙값과 편차를 남긴다. 짧은 곡은 같은 구간을 반복한다.
3. Xcode Instruments의 Time Profiler에서 정지 중 반복 호출과 CPU 사용 시간을, SwiftUI 도구에서 시간 표시·조작부·Reader의 갱신을, Allocations에서 곡 전환 후 메모리를 비교한다. 전력 기록과 배터리 잔량을 함께 본다.
4. 움직이지 않는 악보에서 새 PDF 그리기가 계속되거나 정지한 음원에서 앱이 일정 간격으로 깨어나면 원인을 찾는다. 재생 시에는 표시 누락, 한 번에 두 장 넘김, 끊김, 탐색 뒤 잘못된 위치가 없는지도 함께 확인한다.

이상이 있으면 **재생·정지 상태 → 음원 또는 영상 시각 → 저장한 줄별 시각 → 현재 페이지와 강조 줄 → PDF 캐시** 순서로 확인한다. 예를 들어 정지 중에는 조용하지만 재생 중 다음 장이 늦으면 먼저 실제 재생 시각과 기록한 경계가 일치하는지 비교한다.
