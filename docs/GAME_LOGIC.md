# 게임 로직 상세 문서

## 1. 슬리더링크 규칙

각 셀의 숫자(0~4)는 해당 셀 주위에 그려야 하는 선의 수를 나타냅니다.
목표: 모든 숫자 조건을 만족하는 **단일 폐루프**를 완성하는 것.

---

## 2. 선(Line) 배치 로직

> 본 절은 4종 도형(Square / Triangle / Hexagon / Trihex) 공통의 변(edge)
> 상태·탭·색상 전파를 설명한다. 시스템이 자동으로 비활성(-1)시키는
> **제약 전파(auto-disable) 규칙**의 전체 정의는 `docs/constraint_lookahead.md`
> 를 참조.

### 2.1 변 상태 값 (모든 도형 공통)

각 변은 하나의 정수로 상태를 표현한다. Square 는 `submit` 그리드에,
Triangle/Hexagon 은 셀의 `edgeN`/`edges[]` 에, Trihex 는 `edgeState[edgeId]` 맵에
저장하지만 **값의 의미는 동일**하다.

| 값 | 의미 |
|----|------|
| `0` | 미정 (빈 상태) |
| `1 ~ 15` | 사용자가 그은 선 (숫자 = chain 색상 id) |
| `-1` | 시스템이 자동 비활성화한 변 (제약 전파 결과, "여긴 절대 못 그음") |
| `-2` | 사용자가 자동 비활성(-1) 변을 탭해 "동의 안 함"으로 마킹한 변 (빨강) |
| `-3` | 힌트 — 그려야 하는 올바른 선 (깜빡임) |
| `-4` | 사용자 X 표시 ("여긴 선 없음"으로 직접 잠금) |
| `-5` | 힌트 — 잘못 그은 선 (깜빡임) |

### 2.2 탭 처리 (히트 영역)

셀의 어느 변을 탭했는지 판정하는 방식은 도형마다 다르지만, **모두 셀 면을
넉넉히 눌러도 가장 가까운 변이 선택**되도록 구현돼 있다.

| 도형 | 판정 방식 |
|------|-----------|
| Square | 셀(50×50) 전체를 두 대각선으로 4분할 → 상/하/좌/우 최근접 변. `SquareBox` 의 투명 오버레이가 `SquareProvider.updateSquareBox(row, col, {up, down, left, right})` 호출 |
| Triangle | 삼각형 면 전체 → 세 변 중 최근접 변(`pickClosestEdge`) |
| Hexagon | 육각형 면 전체 → 중심각 6분할로 최근접 변 |
| Trihex | 단일 캔버스에서 탭 지점 기준 최근접 변 midpoint (허용 반경 40px) |

### 2.3 선 상태 전환 (탭 순환)

각 위젯의 `_cycleEdge` / `_cycleEdgeValue` 가 탭 대상 변의 현재 값에 따라
다음 값을 정한다 (4종 도형 동일):

```
0  또는 -3  → 새 chain 색상 (1~15 랜덤)   // 빈 변/힌트 자리에 선 긋기
≥1 또는 -5  → -4 (X 표시)                 // 그은 선/오답힌트 → X 로
-4          → 0                           // X 해제
-1          → -2                          // 자동 비활성 변에 "동의 안 함"(빨강)
-2          → -1                          // 다시 자동 비활성으로 복귀
```

- `-1`(자동 비활성) 변을 탭하면 삭제가 아니라 `-2`(빨강)로만 마킹되고, 다시
  탭하면 `-1`로 되돌아간다. `-2`는 시각 마킹일 뿐 제약 전파의 전제가 되지
  않는다(`docs/constraint_lookahead.md` §4).
- 탭 직후 Provider 는 `updateEdge`/`updateSquareBox` → `_applyConstraints`
  로 제약 전파를 재실행해 `-1` 집합을 갱신한다.

### 2.4 색상(chain) 배정과 전파

새 선을 그릴 때 인접한 선들의 색상을 확인해 하나의 chain 으로 잇는다:

| 상황 | 처리 |
|------|------|
| 인접 선 없음 | 랜덤 색상 (1~15) 배정 |
| 인접 선 1가지 색상 | 같은 색상 사용 |
| 인접 선 여러 색상 | 하나의 색상으로 통일 (전파) |

Square 기준 흐름:

```
updateSquareBox(row, col, {up|down|left|right})
  ├─ getNearColor(row, col, dir)         ← 인접 변 색상 집합 수집
  ├─ 충돌 없음 → 그대로 배정
  ├─ 충돌 있음
  │     ├─ getOldColorList(row, col, dir, now)  ← 병합 대상 변 목록 (DFS)
  │     │     └─ getContinueOld(...)             ← 같은 색 연결 변 재귀 수집
  │     └─ 해당 변들 모두 newColor 로 통일
  └─ _applyConstraints()                 ← 제약 전파(-1 자동 비활성) 재실행
```

Triangle/Hexagon/Trihex 도 `updateEdge` 안에서 동일하게 인접 변 색을 계승·병합한다.

### 2.5 제약 자동 추론 (자동 비활성 `-1`)

라인 계산의 핵심. 시스템이 슬리더링크 규칙(셀 quota + 꼭짓점 차수 0/2)으로 **더
이상 그어질 수 없는 변을 `-1`로 자동 비활성화**한다. 직접 추론(direct) + 1-step
look-ahead(가설 시뮬레이션)로 구성되며, 정답을 참조하지 않는다. 규칙 전체 정의·
안전 가드·도형별 자료구조 차이는 `docs/constraint_lookahead.md` 참조.

**핵심 타이밍 규칙([[project_init_no_lookahead]]):**

- **첫 화면(init)은 단서만.** init 에서는 자명한 **직접 규칙(`_propagateDirect`
  — 0-clue 셀/starved 꼭짓점 등)만** 적용하고 **look-ahead 는 절대 돌리지 않는다.**
  init 에 look-ahead 를 넣으면 풀 수 없는 변이 대량으로 -1 이 되며 남은 후보(=정답
  라인)가 첫 화면에 드러나는 스포일러가 된다. (Square init 은 직접 규칙도 생략하고
  `clearLineForStart` 의 0-clue 프리마킹만.)
- **사용자가 첫 수를 둔 뒤** `updateEdge`/`updateSquareBox` → `_applyConstraints`
  에서 **직접 추론 + look-ahead** 가 함께 돌아, 그 수에서 논리적으로 따라오는
  자동 비활성이 자연스럽게 나타난다. undo/redo/restart, `HowToPlay` 도 동일.
- **4개 도형 모두 이 규칙을 지킨다 — init 에 `_applyConstraints`(look-ahead)를
  다시 넣지 말 것.**

- **-2 는 propagation 의 hard premise 가 아니다:** 사용자가 -1 을 탭해 만든 빨강
  (-2)은 전파 전 0 으로 clear 후, 재도출된 -1 자리에만 복원한다.
- **hidden clue(`num < 0`)는 모든 propagator 에서 스킵**([[feedback_constraint_skip_masked_clues]]).
- **force-draw 는 영구 기록하지 않는다** — 가설이 "반드시 그어야 함"을 도출해도
  자동으로 선을 그어 주지 않는다(풀이 경험 보존).
- **솔버(`canAutoSolve`/`isLogicSolvable`/on-screen 솔버)** 도 같은 추론을 쓰되
  정답을 참조하지 않고 추측+백트래킹으로 완주한다([[project_solver_answerfree_architecture]]).

---

## 3. 힌트 시스템

4개 도형 모두 같은 규칙을 쓴다 (2026-11-14 변경). 진입점은 각 provider 의 `showHint()`.

**힌트는 저장된 정답이 아니라 "지금 그려 둔 선에서 이어지는 풀이" 를 기준으로 한다.**
단서를 가린 퍼즐은 해가 여러 개일 수 있어서(4절), 정답 기준 힌트는 다른 올바른 풀이로
가던 플레이어에게 지금 선들과 충돌하는 변을 알려 주었다 (측정: Hexagon hard 10/10,
Triangle normal 9/9 보드).

### 동작 순서

1. 기존 힌트 표시 제거
2. 현재 상태(그어 둔 선, X 표시, 자동 비활성)를 그대로 둔 채 풀이를 하나 탐색
   - Triangle/Hexagon/Trihex: `_searchSolutionFromCurrent()` — 자동풀기와 같은 추론 + 추측 + 백트래킹
   - Square: `solveSquareFromState()` (square_propagation_core)
   - 시간 예산은 3초이고, 탐색하는 동안에도 화면은 멈추지 않는다 (사용자가 계속 입력할 수 있다)
     - Triangle/Hexagon/Trihex: `searchDenseSolution()` (dense_solution_search.dart) 이 보드의
       사본 배열 위에서만 탐색하고, 약 8ms 마다 UI 에 한 번씩 양보한다 (잘게 나눠 돌기)
     - Square: `compute()` 로 백그라운드 isolate 에서 돈다 (웹은 compute 가 메인 스레드에서
       동기로 돌므로 예산 600ms)
3. **풀이를 찾음** → 그 풀이에서 아직 안 그은 변 하나에 `-3` (그어야 할 선) 표시
4. **풀이가 없음** (지금 선들로는 풀 수 없음) → 저장된 정답에 없는 그어 둔 변에 `-5` (잘못된 선) 표시
5. **시간 안에 결론을 못 냄** (큰 보드) 또는 4에서 표시할 변이 없음 →
   논리적으로 확정되는 변(`_findForcedDrawByContradiction`)을 `-3` 으로 표시하고,
   그것도 없으면 예전처럼 저장된 정답의 변을 표시 (미정인 변 우선)
   - Square 는 4·5 를 묶어 예전 방식(`checkCompletePuzzleCompletely`: 정답과 비교해
     잘못된 선 / 빠진 선 표시)으로 처리한다

### 힌트 초기화

다음 사용자 입력에서 힌트 표시가 사라진다 (`removeHintLine()` / `_clearHintMarks()`).
Triangle/Hexagon/Trihex 는 `-5` 로 표시했던 변의 원래 값(색)을 기억해 두었다가 되돌린다 —
표시가 사라져도 그어 둔 선은 지워지지 않는다.

### 낡은 탐색 결과 버리기

탐색이 최대 3초 동안 화면을 막지 않고 돌기 때문에, 그 사이 보드가 바뀔 수 있다.
탐색이 끝났을 때 바뀌기 전 보드 기준의 결과를 그대로 칠하면, 사용자가 그은 선이 `-3` 으로
덮였다가 힌트가 사라질 때 `0` 으로 지워지거나(되돌리기 기록에도 남지 않음), 맞는 선이
`-5` 로 표시될 수 있다. 그래서 두 겹으로 막는다.

1. **세대 번호** — Triangle/Hexagon/Trihex 는 `_hintToken`, Square 는 `_hintGeneration`.
   힌트 표시를 지울 때(`_clearHintMarks()` / `removeHintLine()`)마다 올라가고, 탐색은
   자기 번호가 바뀌었으면 중간에 멈추거나 결과를 버린다. Triangle/Hexagon/Trihex 에서 보드를 바꾸는 진입점은 모두
   힌트 표시를 먼저 지운다: 사용자 입력(`updateEdge`), `undo()`, `redo()`, `restart()`,
   책갈피 불러오기(`applyBookmarkSubmit`), 자동풀기 시작(`solveHumanLike`).
   새 보드를 올리는 `init()` 도 번호를 올린다.
2. **보드 비교** — 결과를 쓰기 직전에 지금 보드를 탐색 시작 시점의 스냅샷(`base`)과 비교해
   하나라도 다르면 버린다 (Triangle/Hexagon/Trihex: `denseValsEqual(_readDenseVals(), base)`,
   Square: `buildWorkingFromEdges` 결과 비교). 1번을 거치지 않는 경로로 보드가 바뀌어도
   낡은 결과가 칠해지지 않는다.

또한 Triangle/Hexagon 은 힌트 표시를 지울 때 `submit` 배열에 남아 있던 `-3`/`-5` 도 보드
값으로 되돌린다. 남겨 두면 다음 입력이 그 값을 되돌리기 스택에 넣어, 되돌리기 때 지난 힌트
표시가 되살아난다.

자동풀기(`solveHumanLike`)는 시작할 때 힌트 표시를 지운다. 남겨 두면 첫 추론이 `-3` 을
"그을 수 없는 변" 으로 취급하고, 솔버 시작 스냅샷에 담겨 실패 복원 때 힌트 표시가 되살아난다.

### 응답 시간과 한계

예산(3초)을 다 쓰면 5번으로 넘어간다. 즉 큰 보드에서는 "이어지는 풀이" 대신
"확정되는 변 → 저장된 정답" 순서의 대체 경로가 쓰일 수 있고, 마지막 단계는 예전 힌트와
같은 한계를 가진다. 휴대폰은 PC 보다 느려 더 작은 보드에서도 예산을 넘길 수 있다.
(참고: 예산이 동기 600ms 이던 때의 PC 측정 — 빈 보드 힌트 한 번이 6x6 은 전 도형 200ms 미만,
10x10 은 Hexagon 200~240, Square 60 이하, Triangle 260~600, Trihex 600, 15x15 는 대부분 예산 소진.)

검증: `test/hint_follows_current_solution_test.dart` (탐색 도중 되돌리기·다시 실행·입력 시
낡은 결과를 버리는지 포함), `test/dense_solution_search_test.dart` (풀이 있음 / 없음 /
시간 초과 / 취소)

---

## 3-1. 정답 하나짜리 단서 배치 (2026-12-26)

새로 만드는 퍼즐은 4개 도형 모두 해가 정확히 하나다. 코드: `lib/MakePuzzle/unique_clues.dart`.

- 방식: 정답 고리의 단서를 전부 공개한 상태에서 출발해, "추측 없이 논리로 끝까지
  풀린다"가 유지될 때만 단서를 지운다 (`carveClues`, 묶음으로 지우고 실패하면 반으로).
  논리 규칙(면·꼭짓점·고리 규칙 + 미정 변 하나를 그어/지워 보는 1단계 가설)은 모두
  건전하므로, 끝까지 풀리면 해는 하나뿐이다. 판정은 도형 공통 `GraphLogicSolver`.
- 단서를 전부 보여도 논리로 안 풀리는 고리는 버리고 새로 만든다.
- 공개 비율 목표: `Difficulty.hintRatio` (쉬움 80 / 보통 55 / 어려움 45%). 어려움은
  예전 35% 였지만 정답 하나짜리로는 거의 닿지 않아 45% 로 올렸다. 이 값만 바꾸면 된다.
- 시간 예산 `kClueCarveBudget`(3초)을 넘기면 그때까지 지운 배치를 쓴다. 해는 여전히
  하나지만 큰 판(사각형 20x20 어려움, 트리헥스 15x15 이상)은 목표보다 단서가 많이 남는다.
- 저장: 사각형·육각형은 `{loadKey}_clue` (`ClueStore`), 삼각형은 기존 `{loadKey}_clue`,
  트리헥스는 저장 형식 안(header 네 번째 값 1 = 이미 가린 단서).
- 옛 이어하기 저장본(단서 배치 없음)은 예전 방식(정답 해시로 무작위 가림, 어려움 35%)
  으로 똑같이 되살린다 (`_maskByDifficulty`, `Difficulty.legacyHintRatio`).
- 회귀 테스트: `test/unique_clue_generation_test.dart` (해 개수를 독립 탐색으로 확인).

---

## 4. 완성 감지

4개 도형 모두 같은 규칙을 쓴다 (2026-11-14 변경).

**완성 = 그어진 변이 닫힌 고리 하나를 이루고 + 보이는 단서가 모두 충족됨.**
저장된 정답(answer)과 같은지는 보지 않는다.

- 단서를 가린(난이도 마스킹) 퍼즐은 해가 여러 개인 경우가 많았다 (3-1 이전 생성분과
  그 이어하기 저장본)
  (측정: Hexagon hard 10/12, Trihex normal 8/12 · hard 12/12 보드에서 자동풀기가 찾은
  올바른 풀이가 저장된 정답과 달랐다). 예전에는 정답과 똑같이 그어야만 완성으로
  인정해서, 규칙에 맞는 다른 풀이를 완성해도 완성이 뜨지 않았다.
- 결정: 해가 하나가 아니어도 규칙대로 풀었으면 푼 것으로 한다.
- 가려진 단서(num < 0)는 검사하지 않는다.

| 도형 | 진입점 | 판정 함수 |
|---|---|---|
| Square | `SquareProvider.checkCompletePuzzle()` | `_isPuzzleSolvedLocal()` |
| Triangle | `TriangleProvider._checkComplete()` | `_isPuzzleSolvedLocal()` |
| Hexagon | `HexagonProvider._checkComplete()` | `_isPuzzleSolvedLocal()` |
| Trihex | `TrihexProvider._checkComplete()` | `_isPuzzleSolvedLocal()` |

자동풀기(`solveHumanLike`)의 종료 판정도 같은 함수를 쓴다. Triangle 은 예전에 자동풀기
종료를 정답 비교로 판단해 해가 여러 개인 보드에서 `solver_stuck` 으로 끝났고, 분리된
고리를 걸러내는 검사(`_hasInconsistentLoopTopology`)도 없었다 — 둘 다 Hexagon/Trihex 와
같게 맞췄다.

완성되면 `showComplete()` 다이얼로그 표시, 이어하기 키 삭제, 완료 횟수 +1.

Square 는 마지막 선을 그은 뒤 자동 비활성 표시가 갱신될 때마다 완료 검사가 다시 불리므로,
완료 처리(다이얼로그, 완료 횟수 +1)가 한 번만 일어나도록 `_completionHandled` 로 막는다.

검증: `test/valid_solution_completion_test.dart`

---

## 5. 실행 취소 / 다시 실행 (Undo/Redo)

### 데이터 구조

```dart
List<List<List<int>>> doSubmit  // submit 스냅샷 배열
int doPointer                   // 현재 위치 (-1 = 초기 상태)
int doIndex                     // 최대 인덱스
```

### 동작

```
선 배치 후 setDo():
  doSubmit[doPointer + 1] = 현재 submit의 깊은 복사
  doPointer++
  doIndex = doPointer

undo():
  doPointer--
  submit = doSubmit[doPointer] 복원
  puzzle 재구성

redo():
  doPointer++
  submit = doSubmit[doPointer] 복원
  puzzle 재구성

undo 후 새 입력:
  doSubmit을 doPointer 이후 잘라냄
  새 상태 추가
```

---

## 6. 북마크 저장/불러오기

3가지 북마크(Red, Green, Blue)로 퍼즐 상태를 저장할 수 있습니다.

### 저장 (saveLabel)

```
SharedPreferences 저장 키:
  shape_size_progress_color        → submit 직렬화
  shape_size_progress_color_do     → undo 스택 메타데이터
  shape_size_progress_color_doValue → doPointer, doIndex
  shape_size_progress_color_doSubmit → undo 스택 데이터
```

### 불러오기 (loadLabel)

1. 저장된 submit 데이터 역직렬화
2. submit → puzzle 재구성
3. undo 스택 복원
4. UI 업데이트

---

## 7. 게임 종료 시 상태 보존 (Continue)

뒤로 가기 버튼 누를 시 `quitDoValue()`가 호출됩니다:

```
저장 키:
  shape_size_progress__doValue   → 현재 doPointer, doIndex
  shape_size_progress__doSubmit  → 전체 undo 스택
```

다음 번 "계속하기" 선택 시 이 데이터로 정확히 동일한 상태에서 재개합니다.

---

## 8. 퍼즐 좌표 시스템

### 셀 좌표 vs 선 좌표

퍼즐이 `n×m` 셀로 구성될 때:
- `puzzle[n][m]` - 셀 중심 데이터
- `submit[(2n+1)][가변]` - 모든 선 데이터

```
submit 배열 구조 (3x3 퍼즐 기준):

Row 0: [─00  ─01  ─02]           (수평선, 길이 3)
Row 1: [│00  │01  │02  │03]      (수직선, 길이 4)
Row 2: [─10  ─11  ─12]           (수평선, 길이 3)
Row 3: [│10  │11  │12  │13]      (수직선, 길이 4)
Row 4: [─20  ─21  ─22]
Row 5: [│20  │21  │22  │23]
Row 6: [─30  ─31  ─32]
```

홀수 행 = 수직선 (셀 수 + 1개)
짝수 행 = 수평선 (셀 수개)

### 변환 함수

- `ReadSquare.makeSubmit(puzzle)` → puzzle을 submit 형식으로 변환
- `ReadSquare.makePuzzle(submit)` → submit을 puzzle로 복원
- `SquareProvider.setLineColor(row, col, dir, color)` → submit에 색상 기록
- `SquareProvider.getLineColor(row, col, dir)` → submit에서 색상 읽기

---

## 9. 정답 데이터 형식

`Answer/Square_small.json`:
- 1410개의 퍼즐 정답 포함
- 각 정답: 10행 × 20열 boolean 배열
- `true` = 선 있음, `false` = 선 없음
- submit 형식과 동일한 구조로 변환하여 비교

```json
[
  [false, true, true, false, ...],  // row 0
  [true, false, true, true, ...],   // row 1
  ...
]
```

---

## 10. 디버그 모드

`Answer.dart`에 개발용 기능이 포함되어 있습니다:

| 기능 | 함수 | 설명 |
|------|------|------|
| 사이클 검증 | `checkCycleSquare()` | DFS로 단일 루프 확인 |
| 중복 감지 | `checkDuplicate()` | 동일 패턴 퍼즐 탐지 |
| 키 입력 | `KeyInput` | A=정답표시, F=강제완성, P=출력 |
