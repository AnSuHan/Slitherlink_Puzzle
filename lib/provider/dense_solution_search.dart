/// 힌트용 풀이 탐색 (Triangle / Hexagon / Trihex 공용).
///
/// 보드의 변 값을 복사한 배열 위에서만 동작하므로 화면에 보이는 보드 상태를
/// 건드리지 않는다. 그래서 탐색을 잘게 나눠 중간중간 UI 에 양보할 수 있고
/// (화면이 멈추지 않음), 탐색 도중 사용자가 입력하면 결과를 버리기만 하면 된다.
///
/// 방식은 Square 의 `_SquareDfs` 와 같다: 전파 → 모순이면 가지치기 → 미정 변
/// 하나를 골라 "긋는다 / 안 긋는다" 로 분기 (완전 백트래킹).
library;

class DenseSearchResult {
  const DenseSearchResult.solved(List<int> this.solution)
      : inconclusive = false,
        cancelled = false;
  const DenseSearchResult.unsolvable()
      : solution = null,
        inconclusive = false,
        cancelled = false;
  const DenseSearchResult.inconclusive()
      : solution = null,
        inconclusive = true,
        cancelled = false;
  const DenseSearchResult.cancelled()
      : solution = null,
        inconclusive = true,
        cancelled = true;

  /// 찾은 풀이 (변 값 배열). 못 찾았으면 null.
  final List<int>? solution;

  /// 시간 예산 안에 결론을 못 냈거나 취소됨. [solution] 이 null 이고 이 값이
  /// false 면 "이 상태에서는 풀이가 없다" 는 뜻이다.
  final bool inconclusive;

  /// 탐색 도중 [isCancelled] 가 true 가 되어 중단됨.
  final bool cancelled;
}

/// 두 변 값 배열이 같은지. 힌트 탐색이 끝난 뒤, 지금 보드가 탐색을 시작한
/// 시점의 스냅샷과 그대로인지 확인하는 데 쓴다. 다르면 (그 사이 입력·되돌리기·
/// 다시 시작 등으로 보드가 바뀜) 탐색 결과는 낡은 것이므로 버려야 한다.
bool denseValsEqual(List<int> a, List<int> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// [start] 상태(그은 변 >= 1, 그을 수 없는 변 < 0, 미정 0)에서 이어지는 풀이를
/// 하나 찾는다. [start] 는 변경하지 않는다.
///
/// - [propagate]  : 배열을 직접 바꾸며 규칙을 고정점까지 적용. 모순이면 true.
/// - [isSolved]   : 미정 변이 없는 배열이 올바른 풀이인지.
/// - [pickBranch] : 분기할 미정 변의 슬롯 번호. 없으면 -1.
/// - [assign]     : 슬롯에 값(1 또는 -1)을 넣는다 (공유 변이면 양쪽 슬롯 모두).
/// - [probeSlots] : 가설 검사 대상 슬롯 (공유 변은 대표 슬롯 하나씩).
/// - [sliceBudget]: 이 시간만큼 일한 뒤 UI 에 한 번 양보한다. null 이면 양보하지
///   않고 끝까지 동기로 돈다.
///
/// 분기하기 전에 미정 변마다 "긋는다 / 안 긋는다" 를 가정해 전파해 보고, 한쪽이
/// 모순이면 반대쪽으로 확정한다 (자동풀기의 모순 기반 forced draw/disable 과 같은
/// 추론). 이 단계가 없으면 단서가 적은 hard 보드에서 탐색이 크게 불어난다.
Future<DenseSearchResult> searchDenseSolution({
  required List<int> start,
  required bool Function(List<int> vals) propagate,
  required bool Function(List<int> vals) isSolved,
  required int Function(List<int> vals) pickBranch,
  required void Function(List<int> vals, int slot, int value) assign,
  required List<int> probeSlots,
  required Duration budget,
  Duration? sliceBudget = const Duration(milliseconds: 8),
  bool Function()? isCancelled,
}) async {
  final Stopwatch total = Stopwatch()..start();
  final Stopwatch slice = Stopwatch()..start();
  // 아직 탐색하지 않은 상태들 (LIFO → 깊이 우선).
  final List<List<int>> pending = [List<int>.from(start)];
  final List<int> work = List<int>.filled(start.length, 0);

  // 0 = 계속, 1 = 시간 예산 소진, 2 = 취소됨
  Future<int> checkpoint() async {
    if (total.elapsed > budget) return 1;
    if (sliceBudget != null && slice.elapsed > sliceBudget) {
      await Future<void>.delayed(Duration.zero);
      if (isCancelled != null && isCancelled()) return 2;
      slice
        ..reset()
        ..start();
    }
    return 0;
  }

  while (pending.isNotEmpty) {
    final List<int> vals = pending.removeLast();

    // 전파 + 가설 검사를 더 확정되는 변이 없을 때까지 반복.
    bool dead = false;
    bool changed = true;
    while (changed && !dead) {
      changed = false;
      if (propagate(vals)) {
        dead = true;
        break;
      }
      for (final int slot in probeSlots) {
        if (vals[slot] != 0) continue;
        final int stop = await checkpoint();
        if (stop == 1) return const DenseSearchResult.inconclusive();
        if (stop == 2) return const DenseSearchResult.cancelled();

        work.setAll(0, vals);
        assign(work, slot, 1);
        final bool drawContradicts = propagate(work);
        work.setAll(0, vals);
        assign(work, slot, -1);
        final bool skipContradicts = propagate(work);

        if (drawContradicts && skipContradicts) {
          dead = true;
          break;
        }
        if (drawContradicts || skipContradicts) {
          assign(vals, slot, drawContradicts ? -1 : 1);
          changed = true;
          if (propagate(vals)) {
            dead = true;
            break;
          }
        }
      }
    }
    if (dead) continue; // 모순 → 이 가지 버림

    final int stop = await checkpoint();
    if (stop == 1) return const DenseSearchResult.inconclusive();
    if (stop == 2) return const DenseSearchResult.cancelled();

    final int slot = pickBranch(vals);
    if (slot < 0) {
      if (isSolved(vals)) return DenseSearchResult.solved(vals);
      continue;
    }

    // "긋는다" 를 먼저 탐색하도록 나중에 넣는다.
    final List<int> off = List<int>.from(vals);
    assign(off, slot, -1);
    pending.add(off);
    assign(vals, slot, 1);
    pending.add(vals);
  }
  return const DenseSearchResult.unsolvable();
}
