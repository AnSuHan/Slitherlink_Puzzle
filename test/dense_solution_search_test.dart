import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:slitherlink_project/provider/dense_solution_search.dart';

/// searchDenseSolution 을 작은 가상 문제로 검사한다.
///
/// 슬롯 값: 1 = 긋는다, -1 = 안 긋는다, 0 = 미정. 문제는 "정확히 [target] 개를
/// 긋는다" 같은 단순 규칙으로 만든다.

int countWhere(List<int> vals, int value) =>
    vals.where((v) => v == value).length;

/// "정확히 [target] 개를 긋는다" 규칙의 전파. 모순이면 true.
bool Function(List<int>) exactlyDrawn(int target) => (vals) {
      final int on = countWhere(vals, 1);
      final int open = countWhere(vals, 0);
      return on > target || on + open < target;
    };

int firstUndecided(List<int> vals) => vals.indexOf(0);

void assignSlot(List<int> vals, int slot, int value) => vals[slot] = value;

void main() {
  group('searchDenseSolution', () {
    test('풀이가 있으면 미정 변 없는 풀이를 돌려주고, start 는 바꾸지 않는다', () async {
      // 4 칸 중 정확히 2 개, 0 번은 이미 그어 둠.
      final start = [1, 0, 0, 0];
      final result = await searchDenseSolution(
        start: start,
        propagate: exactlyDrawn(2),
        isSolved: (v) => countWhere(v, 1) == 2 && countWhere(v, 0) == 0,
        pickBranch: firstUndecided,
        assign: assignSlot,
        probeSlots: const [0, 1, 2, 3],
        budget: const Duration(seconds: 3),
      );
      expect(result.cancelled, isFalse);
      expect(result.inconclusive, isFalse);
      final solution = result.solution;
      expect(solution, isNotNull);
      expect(countWhere(solution!, 0), 0, reason: '미정 변이 남으면 안 된다');
      expect(countWhere(solution, 1), 2);
      expect(solution[0], 1, reason: '그어 둔 변은 그대로 유지돼야 한다');
      expect(start, [1, 0, 0, 0], reason: 'start 배열을 바꾸면 안 된다');
    });

    test('모든 가지가 막히면 unsolvable (inconclusive=false)', () async {
      // 전파로는 모순을 못 찾지만 어떤 완성 배열도 풀이가 아니다 → 2^3 가지 전부 탐색.
      int leaves = 0;
      final result = await searchDenseSolution(
        start: List<int>.filled(3, 0),
        propagate: (_) => false,
        isSolved: (_) {
          leaves++;
          return false;
        },
        pickBranch: firstUndecided,
        assign: assignSlot,
        probeSlots: const [0, 1, 2],
        budget: const Duration(seconds: 3),
      );
      expect(result.solution, isNull);
      expect(result.inconclusive, isFalse);
      expect(result.cancelled, isFalse);
      expect(leaves, 8, reason: '완전 백트래킹이면 모든 완성 배열을 한 번씩 본다');
    });

    test('전파 단계에서 바로 모순이면 unsolvable', () async {
      // 3 칸에 4 개를 그을 수는 없다.
      final result = await searchDenseSolution(
        start: List<int>.filled(3, 0),
        propagate: exactlyDrawn(4),
        isSolved: (_) => false,
        pickBranch: firstUndecided,
        assign: assignSlot,
        probeSlots: const [0, 1, 2],
        budget: const Duration(seconds: 3),
      );
      expect(result.solution, isNull);
      expect(result.inconclusive, isFalse);
    });

    test('시간 예산을 넘기면 inconclusive (cancelled=false)', () async {
      // 2^40 가지 — 예산 안에 끝날 수 없다.
      const int n = 40;
      final sw = Stopwatch()..start();
      final result = await searchDenseSolution(
        start: List<int>.filled(n, 0),
        propagate: (_) => false,
        isSolved: (_) => false,
        pickBranch: firstUndecided,
        assign: assignSlot,
        probeSlots: List<int>.generate(n, (i) => i),
        budget: const Duration(milliseconds: 100),
      );
      expect(result.solution, isNull);
      expect(result.inconclusive, isTrue);
      expect(result.cancelled, isFalse);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('탐색 도중 isCancelled 가 true 가 되면 cancelled 로 끝나고 UI 에 양보한다',
        () async {
      const int n = 40;
      bool cancel = false;
      // 탐색이 잘게 나눠 양보하지 않으면 이 타이머가 끝까지 돌지 못한다.
      Timer(const Duration(milliseconds: 50), () => cancel = true);
      final sw = Stopwatch()..start();
      final result = await searchDenseSolution(
        start: List<int>.filled(n, 0),
        propagate: (_) => false,
        isSolved: (_) => false,
        pickBranch: firstUndecided,
        assign: assignSlot,
        probeSlots: List<int>.generate(n, (i) => i),
        budget: const Duration(seconds: 30),
        isCancelled: () => cancel,
      );
      expect(result.cancelled, isTrue);
      expect(result.inconclusive, isTrue);
      expect(result.solution, isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)),
          reason: '취소 후 곧바로 끝나야 한다');
    });
  });

  group('denseValsEqual', () {
    test('길이와 값이 모두 같을 때만 true', () {
      expect(denseValsEqual([1, 0, -1], [1, 0, -1]), isTrue);
      expect(denseValsEqual([1, 0, -1], [1, 0, -3]), isFalse);
      expect(denseValsEqual([1, 0], [1, 0, 0]), isFalse);
      expect(denseValsEqual(const [], const []), isTrue);
    });
  });
}
