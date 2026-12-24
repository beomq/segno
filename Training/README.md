# 도돌이표 인식 모델 v3

일반 PDF를 가져오면 줄과 반복을 읽고 바로 연주 화면을 연다. [첫 안내](../.omo/evidence/segno-lines-20261220/screens/new-score.png)를 닫지 않고도 장을 넘길 수 있다. 직접 확인할 때는 **편집**이나 **악보 → 연주 순서 편집**에서 눈 모양을 누른다. 기존 악보는 열 때 다시 나누지 않는다.

## 워터마크와 혼합 편성의 줄 나눔

`PageGeometry.lineBreaks`가 가로 360픽셀에서 찾은 경계를 `ScoreScan.analyze`가 반복 판독에 쓰는 2,000픽셀 그림과 대조한다. `PageScan`은 연한 선의 위아래 대비를 살핀다. `systemBreaks`는 세로선으로 연결된 파트를 보존하고 공통 악기나 간격이 비슷한 단 사이에서 빈 띠를 찾는다. 가사 한 줄이 따로 있으면 그 양옆의 경계를 보존한다. 반복만 다시 읽을 때는 `ScoreScan.read`가 사용자가 정한 경계를 그대로 쓴다.

[검증 기록](../.omo/evidence/segno-lines-20261220/README.md)에서 각 단을 구분했는지와 여분의 카드까지 포함한 실제 줄 수가 맞는지를 따로 비교했다. 원본 공개 판본 129개의 단은 이전에도 서로 다른 카드에 있었다. 제목과 끝의 안내문까지 합친 뒤 인쇄된 단 수와 맞은 판본은 118개에서 129개로 늘었다. 인위적으로 회색 띠를 겹친 시험은 워터마크에 대한 내성을 보는 용도다. 새 판본이나 사진 스캔에서의 정확도는 아직 모른다. 모델과 가중치는 그대로다.

## 무엇이 좋아졌나

공개 PDF 129개를 같은 조건에서 비교했다. 기호 178개는 이전 모델도 모두 찾았다. **음악 단을 방문하는 순서는 111/122에서 122/122로 늘었다.** D.C.와 Fine을 반영한 10개, 반복 시작과 끝이 같은 카드에 묶였던 슈만 Op.68 12번이 차이를 만들었다. 아래 수치는 조정에 쓴 악보까지 포함한 재검사 결과다.

| 공개 판본과 조판기 시험 | v2 | 가중치만 교체 | 판독 코드만 교체 | v3 전체 |
|---|---:|---:|---:|---:|
| 공개 판본에서 방향과 단 위치까지 맞힌 기호 | 178/178 | 178/178 | 178/178 | 178/178 |
| 모든 음악 단이 서로 다른 카드에 담긴 판본 | 126/129 | 126/129 | 129/129 | 129/129 |
| D.C.와 Fine을 포함한 10개 판본의 방문 순서 | 0/10 | 0/10 | 10/10 | 10/10 |
| 채점한 전체 판본의 방문 순서 | 111/122 | 111/122 | 122/122 | 122/122 |
| alphaTab과 Verovio에서 맞힌 기호 | 390/390 | 390/390 | 390/390 | 390/390 |

- [기존 87개](benchmark/scores.tsv) 중 71개는 원래 순서 기준을 유지했다. [이동 지시 10개](benchmark/directions.tsv)를 추가하고 [줄리아니·슈만 42개](benchmark/independent.tsv) 중 41개를 더 채점했다. 끝이 불분명한 반복 6개와 Fine만 확인되는 1개는 기호와 분리만 비교했다.
- 순서는 실제 카드가 가리키는 원본 음악 단 번호를 펼쳐 대조했다. 제목·꼬리말만 있는 카드는 제외했다. 한 카드에 두 단이 붙어도 순서는 맞을 수 있어 분리를 따로 센다. 줄 중간에서 돌아가면 해당 줄 전체를 표시한다.
- 추가 악보를 처음 돌렸을 때는 줄리아니 Op.50 7번과 슈만 Op.68 12번에서 단이 합쳐졌다. 슈만 14번의 정답표에는 7단의 시작 표시가 누락돼 인쇄본과 조판 원본으로 확인하고 양쪽 버전을 다시 채점했다. [원래 정답과 정정 기록](../.omo/evidence/repeat-v3-20261215/README.md)을 보존했다.
- 수평선과 시작도 전용 배치를 빼고 일반 PDF로 비교했다. 두 곡 모두 마디 순서와 쉼이 맞았다. 수평선은 22–25와 26–29마디가 각각 한 카드가 됐다. 이 곡은 과거 합성 범위 조정에도 참고했다. 다른 출판사나 기울어진 사진의 정확도는 별도 검증이 필요하다.

## 재학습과 오인식

[학습 스크립트](repeat_sign.py)가 그린 조각 38만 4천 장을 사용했다. 기본 16만, 작은 점 12만, 세 점·굵은 겹마디선 등 4만, 음표 머리·꼬리·이음줄이 가까이 붙은 예 6만 4천 장이다. 반복이 있는 경우와 없는 경우 양쪽에 방해되는 표시를 넣었다. 구매 PDF와 공개 판본은 훈련에 사용하지 않았다.

- 합성곱 4층과 6×6 격자를 유지했다. 48×48 잉크 농도 한 장을 받아 마디선 아님, 보통, 시작, 끝, 양쪽 순으로 다섯 확률을 낸다. Core ML 가중치는 416,960바이트다. 앱에서는 CPU로 기기 안에서 처리한다.
- 배치 256, AdamW, 12에폭, 학습 시드 7·9·11·13, 검증 시드 8·10·12·14다. 좌우로 뒤집을 때는 시작·끝 정답도 교환한다. `training_loss`는 보통 마디선의 손실에 1.5배를 적용하고 배치 전체 평균에 가장 어려운 1/8의 평균을 1/8만큼 더한다. 라벨 스무딩은 0.05다.
- [SignReader.reviewed](../TabTurn/Core/Score/ScoreScan.swift)는 최대 확률이 0.85 미만일 때만 원본·좌우 반전·상하좌우 한 픽셀 이동을 평균한다. 반전 결과의 시작·끝을 복구한다. 여러 오선에서는 같은 후보의 분류별 평균이 0.5 이상이어야 반복으로 채택한다.
- `RepeatContext`는 시작이 인쇄되지 않은 반복도 허용한다. 다만 열린 구간이 없고 한 오선뿐이면 재검사 여섯 번 중 세 번 이상 같은 방향이어야 닫는다. 단 맨 앞에서 끝만 나온 경우는 무시하고 양쪽이면 시작만 쓴다.

### 후보를 고른 뒤 새로 그린 조각

각 유형 24,000장씩, 시작 시드 46260301이다. [내보낸 두 Core ML의 결과](../.omo/evidence/repeat-v3-20261215/selected-new.txt)를 같은 조각에서 비교했다. 각 칸은 **잘못 추가 / 놓침 / 방향 오류** 건수다. 방향 오류에는 양쪽과 한쪽을 바꾼 경우도 포함한다.

| 유형 | v2 | v3 한 번 판독 | v3 재검사 포함 |
|---|---:|---:|---:|
| 기본·작은 점·대체 표기 72,000장 | 146 / 115 / 6 | 94 / 121 / 5 | 84 / 108 / 4 |
| 음표가 가까운 24,000장 | 198 / 1,573 / 379 | 202 / 299 / 37 | 170 / 285 / 24 |

기존 세 유형에서 재검사한 1,016장 중 57건을 바로잡았고 33건은 새로 틀렸다. 표는 반복 시작을 앞에서 본 경우다. 시작이 없다면 음표가 가까운 묶음의 놓침이 285건에서 289건으로 늘어난다. 합성 조각에는 실제 단의 경계나 여러 오선의 정보가 없다. 같은 생성기로 그린 시험이므로 이 비율을 곡 전체의 성공률로 쓰지 않는다.

앞서 살펴본 48,000장에서는 오류 166건 중 107건을 고치고 49건이 새로 생겼다. 작은 점이 있는 시작과 양쪽 반복 예는 맞았지만, 점 하나가 붙은 겹마디선은 여전히 반복 끝으로 분류했다. 실제 단 첫머리라는 정보가 있으면 위의 규칙이 잘못된 이동을 막는다. [사례별 출력](../.omo/evidence/repeat-v3-20261215/old-errors-d.tsv)과 [이전 버전의 비교](../.omo/evidence/repeat-20261215/README.md)도 남겼다.

## 글자와 줄 경계

[PrintedDirections](../TabTurn/Core/Score/PrintedDirections.swift)는 PDFKit으로 원문의 문구와 첫 글자 위치를 읽는다. 줄 전체를 선택하면 줄바꿈 때문에 범위가 온 쪽으로 넓어지는 PDF가 있었다. 회전과 잘린 영역을 반영한 좌표로 어느 단의 지시인지 확인한다.

- 마지막 단 오른쪽에 `D.C.`, `D. C.` 또는 `Da Capo`가 분명하면 첫 음악 줄로 한 번 돌아간다. 앞에 별도 `Fine` 또는 `Fin.`이 있으면 거기까지, 없으면 끝까지 표시한다. `al Fine`이 붙으면 앞의 종료 표시가 반드시 필요하다.
- 세뇨, `To Coda`, `D.S. al Coda`, 코다의 위치가 인쇄 순서대로 한 곳씩 확인되면 `D.S. al Coda`에서 세뇨로 한 번 돌아간다. 처음에는 `To Coda`를 지나치고, 돌아온 뒤에만 그곳에서 코다로 건너뛴다.
- [RepeatOrder.rows](../TabTurn/Core/Score/RepeatOrder.swift)는 돌아간 구간에서 이미 펼친 반복을 다시 적용하지 않는다. 줄 중간에서 이동해도 해당 줄을 통째로 보여 준다. 같은 줄에 `D.S. al Coda`와 코다가 있으면 돌아가기 전과 코다에 도착했을 때 그 줄을 각각 표시한다. 목적지가 여러 곳이거나 어느 단인지 불분명하거나 단이 잘리거나 중복되면 자동 복귀를 생략한다. 사진 속 글자를 읽는 OCR은 없다.
- [PageGeometry.lineBreaks](../TabTurn/Core/Score/PDFLayout.swift)는 360픽셀 축소본에서 오선을 잇는 세로선과 단 사이 잉크를 확인한다. 규칙적인 두 오선의 바깥쪽은 음표 꼬리로 늘 수 있어 최대 두 픽셀을 허용한다. 4줄 TAB은 바로 위 오선과 마디선이 이어졌을 때만 좁은 틈을 자르는 근거로 쓴다. 독립된 오선이 규칙적으로 반복된 쪽에서만 틈의 잉크를 최대 5%까지 허용한다.

## 연구와 구현을 연결한 근거

| 읽은 자료 | 이번에 적용한 판단 |
|---|---|
| [Ringwalt 외, NIME 2015, 3.2·3.3·4.2절](https://www.cs.cmu.edu/~rbd/papers/Optical-Recognition-NIME-2015.pdf) | 연주용 악보 표시에서는 오선 묶음, 마디선, 반복 기호를 따로 검사한다. 그래서 분류 결과와 실제 방문 순서를 별도로 평가했다. |
| [Tuggener 외, DeepScores, 그림 3과 III장](https://arxiv.org/abs/1804.00525) | 작은 기호는 글꼴과 주변 기호에 따라 모양이 달라진다. 합성 조각의 문맥을 유지하고 다른 조판기와 다섯 글꼴로 교차 검사했다. |
| [SMuFL 1.4의 engravingDefaults](https://www.w3.org/2021/03/smufl14/specification/engravingdefaults.html)와 [alphaTab의 BarLineRepeatDotsGlyph](https://github.com/CoderLine/alphaTab/blob/develop/packages/alphatab/src/rendering/glyphs/BarLineGlyph.ts) | 선 굵기와 점 간격은 음악 글꼴의 오선 간격 단위로 표현된다. TAB의 실제 줄 간격과 이 단위를 분리하고 홀수·짝수 줄의 점 위치를 다르게 그렸다. |
| [Audiveris의 DotFactory](https://github.com/Audiveris/audiveris/blob/master/app/src/main/java/org/audiveris/omr/sheet/symbol/DotFactory.java) | 반복점의 짝과 다른 오선의 일관성을 확인한다. 점 하나와 점 없는 겹마디선을 구분하는 시험을 넣었다. |
| [Shrivastava 외, OHEM, CVPR 2016](https://arxiv.org/abs/1604.03540) | 훈련 중 손실이 큰 예를 더 자주 학습한다는 발상을 적용했다. 이 앱에서는 쉬운 예도 전부 유지하고 어려운 조각에 가중치를 더했다. |
| [Shanmugam 외, ICCV 2021](https://openaccess.thecvf.com/content/ICCV2021/html/Shanmugam_Better_Aggregation_in_Test-Time_Augmentation_ICCV_2021_paper.html) | 여러 변환 결과를 합치면 맞던 답도 바뀔 수 있다. 재검사로 고친 건수와 새로 틀린 건수를 같이 센다. |
| [MusicXML 4.0의 sound](https://www.w3.org/2021/06/musicxml40/musicxml-reference/elements/sound/)와 [repeat](https://www.w3.org/2021/06/musicxml40/musicxml-reference/elements/repeat/), [MuseScore 이동 지시](https://handbook.musescore.org/notation/repeats/jumps-and-markers) | 복귀 위치, 종료 지점, 복귀 뒤의 반복 여부를 나눠 처리한다. 복귀 뒤 반복을 다시 펼치지 않는 건 이 앱의 기본값이다. |
| [Apple PDFPage](https://developer.apple.com/documentation/pdfkit/pdfpage)와 [PDFSelection](https://developer.apple.com/documentation/pdfkit/pdfselection), [AppStorage](https://developer.apple.com/documentation/swiftui/appstorage) | 원문과 선택 영역을 연결하고 첫 안내를 닫았는지 기기에 따로 저장한다. |

합성 비율과 픽셀 기준, 재검사 문턱은 프로젝트에서 시험해 정한 값이다. 외부 가중치를 가져오지 않았다.

## 재실행

프로젝트 루트에서 macOS, Xcode, `uv`를 사용한다. 스크립트는 Python 3.12와 의존성 버전을 지정한다. 글꼴은 Arial·Arial Bold·Times New Roman Bold·AppleGothic이 필요하다. 학습은 가능한 경우 MPS를 사용한다. 같은 Mac에서 [두 번 학습한 가중치와 파싱한 명세](../.omo/evidence/repeat-v3-20261215/reproducibility-d.txt)가 일치했다. 패키지의 UUID와 직렬화 순서는 달라질 수 있다.

```bash
work=$(mktemp -d)
base=.omo/evidence/repeat-v3-20261215/baseline/TabTurn
uv run Training/repeat_sign.py "$work/RepeatSign.mlpackage"
uv run Training/evaluate_repeat.py "$base/RepeatSign.mlpackage" TabTurn/RepeatSign.mlpackage \
    --review-last --include-crowded --seed 46260301 --count 24000
```

재학습한 모델을 시험하려면 위 비교 명령의 마지막 패키지 경로에 `"$work/RepeatSign.mlpackage"`를 쓴다. 앱에 적용할 때만 `uv run Training/repeat_sign.py TabTurn/RepeatSign.mlpackage`로 다시 쓴다. 앞의 오인식 166건은 `--seed 20261215 --count 16000`에서 첫 세 유형을 합한 값이다.

### 공개 악보와 조판기 시험

`--fetch`는 공개 판본만 내려받아 SHA-256을 확인한다. `scan.sh`는 앱의 Swift 판독 코드를 macOS용으로 컴파일해 임시 폴더에서 실행한다. 정답표와 결과를 비교할 때 새 지시까지 포함하려면 `--include-jumps`를 쓴다. 생략하면 기존 71개 순서 기준으로 비교한다.

```bash
b=Training/benchmark
python3 "$b/check.py" --fetch "$work/public"
python3 "$b/check.py" --kind independent --fetch "$work/independent"
bash "$b/scan.sh" "$work"/public/*.pdf > "$work/public.tsv"
bash "$b/scan.sh" "$work"/independent/*.pdf > "$work/independent.tsv"
python3 "$b/check.py" --details --include-jumps "$work/public.tsv"
python3 "$b/check.py" --details --kind independent "$work/independent.tsv"
```

다음 시험은 Node.js, npm, Cairo가 필요하다. 출력물과 npm 설치 경로는 임시 폴더다. alphaTab 1.9.0은 4·6줄과 오선 단독, TAB 단독, 함께 표시의 세 배치 및 다섯 너비로 출력한다. Verovio 6.4.1은 4·5·6줄과 다섯 글꼴, 네 리듬을 조합한다. 반복 없는 대조군도 포함한다.

```bash
root="$PWD"
(
    cd "$work"
    npm install --ignore-scripts --no-audit --no-fund @coderline/alphatab@1.9.0
    node "$root/Training/benchmark/alpha.cjs"
    uv run "$root/Training/benchmark/engrave.py"
)
for kind in alpha verovio; do
    bash "$b/scan.sh" "$work/$kind"/*.pdf > "$work/$kind.tsv"
    python3 "$b/check.py" --kind "$kind" "$work/$kind.tsv"
done
```

`scan.sh` 앞에 `SCAN_SOURCE="$PWD/$base"`를 붙이면 v2 판독 코드와 가중치를 쓴다. 여기에 `SCAN_MODEL="$PWD/TabTurn/RepeatSign.mlpackage"`를 추가하면 가중치만 v3가 된다. `SCAN_MODEL="$PWD/$base/RepeatSign.mlpackage"`만 지정하면 v3 판독 코드와 v2 가중치를 쓴다. 둘 다 생략하면 현재 앱의 조합이다.

## 직접 확인과 진단

1. [연습 악보](../output/demo/Five%20Lines.pdf)를 등록해 편집기 없이 연주 화면이 열리는지 확인한다. **악보 → 연주 순서 편집**에서 5줄을 확인한다. 두 번째로 일반 PDF를 가져오면 안내가 없어야 한다.
2. 수평선을 열어 사본 만들어 편집 → 줄 나누기 → 반복 → 도돌이표 자동 찾기를 누른다. **다시 연주하는 줄 2개 · 쉬는 줄 3개**를 확인한다. 기존 일반 PDF의 저장된 경계는 유지되므로 이전 판독과 비교할 때는 **줄을 다시 나눈 사본 만들기**를 쓴다.
3. 틀린 곳은 `PageGeometry.lineBreaks` → `PageScan.systems`와 `systemBreaks` → `bars`와 `SignReader.reviewed` → `PrintedDirections`의 글자 위치와 카드 소속 → `RepeatOrder.rows` 순으로 확인한다. 자동 찾기가 직접 넣은 반복을 바꾸면 편집기를 닫기 전에 실행 취소한다.

다음 평가는 조판기·출판사가 겹치지 않는 실제 TAB과 촬영본을 고정해 시작한다. 오선 자체를 못 찾은 쪽, 놓친 기호, 잘못 돌아간 곡을 따로 센다. 이번 표의 숫자는 그 시험을 대신할 수 없다.
