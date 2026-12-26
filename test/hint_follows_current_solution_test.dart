import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slitherlink_project/MakePuzzle/HexagonGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/SlitherlinkGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TriangleGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TrihexGenerator.dart';
import 'package:slitherlink_project/User/UserInfo.dart';
import 'package:slitherlink_project/provider/HexagonProvider.dart';
import 'package:slitherlink_project/provider/SquareProvider.dart';
import 'package:slitherlink_project/provider/TriangleProvider.dart';
import 'package:slitherlink_project/provider/TrihexProvider.dart';
import 'package:slitherlink_project/provider/square_propagation_core.dart';

import 'support/legacy_masks.dart';

/// 힌트 규칙: 저장된 정답이 아니라 "지금 그려 둔 선에서 이어지는 풀이" 를 기준으로
/// 알려 준다.
///
/// 단서를 가린 퍼즐은 해가 여러 개일 수 있다. 예전 힌트는 "저장된 정답에서 아직 안
/// 그은 첫 변" 을 보여 줘서, 정답과 다른 올바른 풀이(alt)를 변 하나만 남기고 그린
/// 플레이어에게 그 풀이에 없는 변을 알려 주었다 (Hexagon hard 10/10 보드).
///
/// 값: -3 = 힌트(그어야 할 변), -5 = 잘못된 선.

List<List<int>> zerosLike(List<List<int>> grid) =>
    grid.map((r) => List<int>.filled(r.length, 0)).toList();

List<List<int>> drawn(List<List<int>> g) =>
    g.map((r) => r.map((v) => v >= 1 ? 1 : 0).toList()).toList();

bool sameGrid(List<List<int>> a, List<List<int>> b) {
  for (int r = 0; r < a.length; r++) {
    for (int k = 0; k < a[r].length; k++) {
      if (a[r][k] != b[r][k]) return false;
    }
  }
  return true;
}

/// 값이 [value] 인 슬롯들의 (r, k) 목록.
List<List<int>> slotsWith(List<List<int>> g, int value) => [
      for (int r = 0; r < g.length; r++)
        for (int k = 0; k < g[r].length; k++)
          if (g[r][k] == value) [r, k]
    ];

/// alt 에는 있고 answer 에는 없는 첫 변.
List<int>? firstAltOnlyEdge(List<List<int>> alt, List<List<int>> answer) {
  for (int r = 0; r < alt.length; r++) {
    for (int k = 0; k < alt[r].length; k++) {
      if (alt[r][k] == 1 && answer[r][k] == 0) return [r, k];
    }
  }
  return null;
}

void main() {
  const timeout = Timeout(Duration(minutes: 5));

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<BuildContext> pumpContext(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    return ctx;
  }

  group('Hexagon', () {
    Future<HexagonProvider> newBoard(
        BuildContext ctx, List<List<int>> answer, String difficulty) async {
      final p = HexagonProvider(context: ctx, loadKey: 'hexagon_generate_6x6');
      p.setAnswer(answer);
      p.setDifficulty(difficulty);
      p.setSubmit(zerosLike(answer));
      await p.init();
      return p;
    }

    testWidgets('다른 올바른 풀이를 변 하나 남긴 상태: 힌트를 따라가면 그은 선을 지우지 않고 완성된다',
        (tester) async {
      final ctx = await pumpContext(tester);
      int altBoards = 0;
      await tester.runAsync(() async {
        for (int seed = 1; seed <= 12; seed++) {
          final answer =
              HexagonGenerator(6, 6, seed: seed).generateSolution().toEdgeFormat();
          final solver = await newBoard(ctx, answer, 'hard');
          await solver.solveHumanLike();
          final alt = drawn(solver.snapshotSubmit());
          final altOnly = firstAltOnlyEdge(alt, answer);
          if (altOnly == null) continue; // 풀이가 정답과 같음
          altBoards++;

          final p = await newBoard(ctx, answer, 'hard');
          await p.applyBookmarkSubmit(alt.map((r) => List<int>.from(r)).toList());
          expect(sameGrid(drawn(p.snapshotSubmit()), alt), isTrue,
              reason: 'seed=$seed: 보드 상태가 올라가야 한다');
          await p.updateEdge(altOnly[0], altOnly[1] ~/ 6, altOnly[1] % 6, 0);

          final before = drawn(p.snapshotSubmit());

          await p.showHint(ctx);
          final after = p.snapshotSubmit();
          var hints = slotsWith(after, -3);
          expect(hints, isNotEmpty, reason: 'seed=$seed: 힌트가 나와야 한다');
          expect(slotsWith(after, -5), isEmpty,
              reason: 'seed=$seed: 올바른 선을 잘못됐다고 표시하면 안 된다');

          // 힌트를 계속 따라가면, 그어 둔 선을 하나도 지우지 않고 완성돼야 한다.
          // (남은 변을 잇는 방법이 하나가 아닐 수 있어 "지운 그 변" 이라고 못박지 않는다)
          int steps = 0;
          while (!p.shutdown && steps < 60) {
            expect(hints, isNotEmpty, reason: 'seed=$seed step=$steps: 힌트가 나와야 한다');
            final h = hints.first;
            await p.updateEdge(h[0], h[1] ~/ 6, h[1] % 6, 1);
            steps++;
            if (p.shutdown) break;
            await p.showHint(ctx);
            final marked = p.snapshotSubmit();
            expect(slotsWith(marked, -5), isEmpty,
                reason: 'seed=$seed step=$steps: 올바른 선을 잘못됐다고 표시하면 안 된다');
            hints = slotsWith(marked, -3);
          }
          expect(p.shutdown, isTrue, reason: 'seed=$seed: 힌트를 따라가면 완성돼야 한다');
          final end = drawn(p.snapshotSubmit());
          for (int r = 0; r < before.length; r++) {
            for (int k = 0; k < before[r].length; k++) {
              if (before[r][k] == 1) {
                expect(end[r][k], 1, reason: 'seed=$seed: 그어 둔 선 ($r,$k) 이 유지돼야 한다');
              }
            }
          }
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(altBoards, greaterThan(0));
    }, timeout: timeout);

    testWidgets('빈 보드에서 힌트를 따라가기만 해도 완성된다', (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        for (final difficulty in ['normal', 'hard']) {
          for (int seed = 1; seed <= 3; seed++) {
            final answer = HexagonGenerator(5, 5, seed: seed)
                .generateSolution()
                .toEdgeFormat();
            final p = await newBoard(ctx, answer, difficulty);
            int steps = 0;
            while (!p.shutdown && steps < 400) {
              await p.showHint(ctx);
              final hints = slotsWith(p.snapshotSubmit(), -3);
              expect(hints, isNotEmpty,
                  reason: '$difficulty seed=$seed step=$steps: 힌트가 나와야 한다');
              final h = hints.first;
              await p.updateEdge(h[0], h[1] ~/ 6, h[1] % 6, 1);
              steps++;
            }
            expect(p.shutdown, isTrue,
                reason: '$difficulty seed=$seed: 힌트만 따라가면 완성돼야 한다');
          }
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);

    testWidgets('풀 수 없게 그은 상태: 잘못된 선을 표시하고, 힌트가 사라지면 선은 그대로 남는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final answer =
            HexagonGenerator(5, 5, seed: 2).generateSolution().toEdgeFormat();
        final p = await newBoard(ctx, answer, 'easy');
        // 정답에 없는 변 세 개를 한 꼭짓점 주변에 그어 풀 수 없는 상태를 만든다:
        // 정답에 없는 변을 찾아 그 셀의 이웃한 변 두 개까지 그린다 (꼭짓점 차수 3).
        List<int>? bad;
        for (int r = 0; r < answer.length && bad == null; r++) {
          for (int k = 0; k < answer[r].length; k++) {
            if (answer[r][k] == 0) {
              bad = [r, k];
              break;
            }
          }
        }
        final int r = bad![0], c = bad[1] ~/ 6, e = bad[1] % 6;
        await p.updateEdge(r, c, e, 1);
        await p.updateEdge(r, c, (e + 1) % 6, 1);
        await p.updateEdge(r, c, (e + 2) % 6, 1);
        await p.updateEdge(r, c, (e + 3) % 6, 1);
        await p.updateEdge(r, c, (e + 4) % 6, 1);
        await p.updateEdge(r, c, (e + 5) % 6, 1);
        // 한 셀을 완전히 둘러싼 작은 고리 — 다른 단서들이 남아 있어 풀 수 없다.
        final before = drawn(p.snapshotSubmit());

        await p.showHint(ctx);
        final marked = p.snapshotSubmit();
        final wrong = slotsWith(marked, -5);
        expect(wrong, isNotEmpty, reason: '잘못된 선이 표시돼야 한다');
        for (final w in wrong) {
          expect(before[w[0]][w[1]], 1, reason: '표시된 변은 그어 둔 변이어야 한다');
          expect(answer[w[0]][w[1]], 0, reason: '표시된 변은 정답에 없는 변이어야 한다');
        }

        await p.removeHintLine();
        expect(sameGrid(drawn(p.snapshotSubmit()), before), isTrue,
            reason: '힌트가 사라져도 그어 둔 선은 지워지지 않는다');
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);

    testWidgets('힌트 탐색 도중 되돌리기·다시 실행: 낡은 결과로 그은 선을 덮거나 표시를 남기지 않는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final answer =
            HexagonGenerator(5, 5, seed: 1).generateSolution().toEdgeFormat();
        final p = await newBoard(ctx, answer, 'normal');
        List<List<int>> marks(int v) => slotsWith(p.snapshotSubmit(), v);

        /// 지금 상태의 힌트 변 하나 (표시는 지운다).
        Future<List<int>> hint() async {
          await p.showHint(ctx);
          final hs = marks(-3);
          expect(hs, isNotEmpty);
          final h = hs.first;
          await p.removeHintLine();
          return h;
        }

        Future<void> draw(List<int> s) => p.updateEdge(s[0], s[1] ~/ 6, s[1] % 6, 1);

        final a = await hint();
        await draw(a);
        final h = await hint(); // 상태 {a} 에서의 힌트
        await draw(h); // 상태 {a, h}

        // (1) 탐색 시작(기다리지 않음) → 되돌리기. base={a, h} 기준 결과는 버려져야 한다.
        final pendingUndo = p.showHint(ctx);
        await p.undo(); // 상태 {a}
        await pendingUndo;
        expect(marks(-3), isEmpty, reason: '되돌린 뒤 낡은 힌트가 칠해지면 안 된다');
        expect(marks(-5), isEmpty, reason: '되돌린 뒤 낡은 잘못된 선 표시가 나오면 안 된다');
        expect(p.snapshotSubmit()[a[0]][a[1]], greaterThanOrEqualTo(1));

        // (2) 탐색 시작(기다리지 않음) → 다시 실행. base={a} 기준 결과는 h 를 -3 으로
        //     표시하려 하지만, 그 사이 h 는 다시 그어진 사용자 선이다.
        final pendingRedo = p.showHint(ctx);
        await p.redo(); // 상태 {a, h}
        await pendingRedo;
        expect(marks(-3), isEmpty, reason: '다시 실행 뒤 낡은 힌트가 칠해지면 안 된다');
        expect(marks(-5), isEmpty);
        expect(p.snapshotSubmit()[h[0]][h[1]], greaterThanOrEqualTo(1),
            reason: '사용자가 그은 선이 힌트 표시로 덮이면 안 된다');
        await p.removeHintLine();
        expect(p.snapshotSubmit()[h[0]][h[1]], greaterThanOrEqualTo(1),
            reason: '힌트를 지운 뒤에도 사용자가 그은 선이 남아 있어야 한다');

        // (3) 탐색 시작 → 사용자 입력. 입력한 선이 유지되고 낡은 표시가 없어야 한다.
        await p.undo(); // 상태 {a}
        final pendingInput = p.showHint(ctx);
        await draw(h);
        await pendingInput;
        expect(marks(-3), isEmpty);
        expect(marks(-5), isEmpty);
        expect(p.snapshotSubmit()[h[0]][h[1]], greaterThanOrEqualTo(1));
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);
  });

  group('Triangle', () {
    Future<TriangleProvider> newBoard(BuildContext ctx, TrianglePuzzle puzzle) async {
      final answer = puzzle.toEdgeFormat();
      final p = TriangleProvider(context: ctx, loadKey: 'triangle_generate_6x6');
      p.setAnswer(answer);
      p.setClue(puzzle.clue);
      p.setSubmit(zerosLike(answer));
      await p.init();
      return p;
    }

    testWidgets('다른 올바른 풀이를 변 하나 남긴 상태: 힌트를 따라가면 그은 선을 지우지 않고 완성된다',
        (tester) async {
      final ctx = await pumpContext(tester);
      int altBoards = 0;
      await tester.runAsync(() async {
        for (int seed = 1; seed <= 12; seed++) {
          // 해가 여러 개일 수 있는 옛 방식 보드 (옛 이어하기 저장본과 같은 조건).
          final puzzle = legacyTrianglePuzzle(
              6, 6, seed, Difficulty.normal.legacyHintRatio);
          final answer = puzzle.toEdgeFormat();
          final solver = await newBoard(ctx, puzzle);
          await solver.solveHumanLike();
          final alt = drawn(solver.snapshotSubmit());
          final altOnly = firstAltOnlyEdge(alt, answer);
          if (altOnly == null) continue;
          altBoards++;

          final p = await newBoard(ctx, puzzle);
          await p.applyBookmarkSubmit(alt.map((r) => List<int>.from(r)).toList());
          expect(sameGrid(drawn(p.snapshotSubmit()), alt), isTrue,
              reason: 'seed=$seed: 보드 상태가 올라가야 한다');
          await p.updateEdge(altOnly[0], altOnly[1] ~/ 3, altOnly[1] % 3, 0);

          final before = drawn(p.snapshotSubmit());

          await p.showHint(ctx);
          final after = p.snapshotSubmit();
          var hints = slotsWith(after, -3);
          expect(hints, isNotEmpty, reason: 'seed=$seed: 힌트가 나와야 한다');
          expect(slotsWith(after, -5), isEmpty,
              reason: 'seed=$seed: 올바른 선을 잘못됐다고 표시하면 안 된다');

          // 힌트를 계속 따라가면, 그어 둔 선을 하나도 지우지 않고 완성돼야 한다.
          // (남은 변을 잇는 방법이 하나가 아닐 수 있어 "지운 그 변" 이라고 못박지 않는다)
          int steps = 0;
          while (!p.shutdown && steps < 60) {
            expect(hints, isNotEmpty, reason: 'seed=$seed step=$steps: 힌트가 나와야 한다');
            final h = hints.first;
            await p.updateEdge(h[0], h[1] ~/ 3, h[1] % 3, 1);
            steps++;
            if (p.shutdown) break;
            await p.showHint(ctx);
            final marked = p.snapshotSubmit();
            expect(slotsWith(marked, -5), isEmpty,
                reason: 'seed=$seed step=$steps: 올바른 선을 잘못됐다고 표시하면 안 된다');
            hints = slotsWith(marked, -3);
          }
          expect(p.shutdown, isTrue, reason: 'seed=$seed: 힌트를 따라가면 완성돼야 한다');
          final end = drawn(p.snapshotSubmit());
          for (int r = 0; r < before.length; r++) {
            for (int k = 0; k < before[r].length; k++) {
              if (before[r][k] == 1) {
                expect(end[r][k], 1, reason: 'seed=$seed: 그어 둔 선 ($r,$k) 이 유지돼야 한다');
              }
            }
          }
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(altBoards, greaterThan(0));
    }, timeout: timeout);

    testWidgets('빈 보드에서 힌트를 따라가기만 해도 완성된다', (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        for (final difficulty in [Difficulty.normal, Difficulty.hard]) {
          for (int seed = 1; seed <= 3; seed++) {
            final puzzle = TriangleGenerator(5, 5, seed: seed)
                .generate(difficulty: difficulty);
            final p = await newBoard(ctx, puzzle);
            int steps = 0;
            while (!p.shutdown && steps < 400) {
              await p.showHint(ctx);
              final hints = slotsWith(p.snapshotSubmit(), -3);
              expect(hints, isNotEmpty,
                  reason: '${difficulty.name} seed=$seed step=$steps: 힌트가 나와야 한다');
              final h = hints.first;
              await p.updateEdge(h[0], h[1] ~/ 3, h[1] % 3, 1);
              steps++;
            }
            expect(p.shutdown, isTrue,
                reason: '${difficulty.name} seed=$seed: 힌트만 따라가면 완성돼야 한다');
          }
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);

    testWidgets('풀 수 없게 그은 상태: 잘못된 선을 표시하고, 힌트가 사라지면 선은 그대로 남는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final puzzle = TriangleGenerator(5, 5, seed: 2)
            .generate(difficulty: Difficulty.easy);
        final answer = puzzle.toEdgeFormat();
        final p = await newBoard(ctx, puzzle);
        // 세 변이 모두 정답에 있지는 않은 삼각형 하나를 완전히 둘러싼다 (작은 고리).
        int tr = -1, ti = -1;
        outer:
        for (int r = 0; r < answer.length; r++) {
          for (int i = 0; i < answer[r].length ~/ 3; i++) {
            final int n =
                answer[r][i * 3] + answer[r][i * 3 + 1] + answer[r][i * 3 + 2];
            if (n < 3) {
              tr = r;
              ti = i;
              break outer;
            }
          }
        }
        for (int e = 0; e < 3; e++) {
          await p.updateEdge(tr, ti, e, 1);
        }
        final before = drawn(p.snapshotSubmit());

        await p.showHint(ctx);
        final marked = p.snapshotSubmit();
        final wrong = slotsWith(marked, -5);
        expect(wrong, isNotEmpty, reason: '잘못된 선이 표시돼야 한다');
        for (final w in wrong) {
          expect(before[w[0]][w[1]], 1, reason: '표시된 변은 그어 둔 변이어야 한다');
          expect(answer[w[0]][w[1]], 0, reason: '표시된 변은 정답에 없는 변이어야 한다');
        }

        await p.removeHintLine();
        expect(sameGrid(drawn(p.snapshotSubmit()), before), isTrue,
            reason: '힌트가 사라져도 그어 둔 선은 지워지지 않는다');
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);

    testWidgets('힌트 탐색 도중 되돌리기·다시 실행: 낡은 결과로 그은 선을 덮거나 표시를 남기지 않는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final puzzle = TriangleGenerator(5, 5, seed: 1)
            .generate(difficulty: Difficulty.normal);
        final p = await newBoard(ctx, puzzle);
        List<List<int>> marks(int v) => slotsWith(p.snapshotSubmit(), v);

        /// 지금 상태의 힌트 변 하나 (표시는 지운다).
        Future<List<int>> hint() async {
          await p.showHint(ctx);
          final hs = marks(-3);
          expect(hs, isNotEmpty);
          final h = hs.first;
          await p.removeHintLine();
          return h;
        }

        Future<void> draw(List<int> s) => p.updateEdge(s[0], s[1] ~/ 3, s[1] % 3, 1);

        final a = await hint();
        await draw(a);
        final h = await hint(); // 상태 {a} 에서의 힌트
        await draw(h); // 상태 {a, h}

        // (1) 탐색 시작(기다리지 않음) → 되돌리기. base={a, h} 기준 결과는 버려져야 한다.
        final pendingUndo = p.showHint(ctx);
        await p.undo(); // 상태 {a}
        await pendingUndo;
        expect(marks(-3), isEmpty, reason: '되돌린 뒤 낡은 힌트가 칠해지면 안 된다');
        expect(marks(-5), isEmpty, reason: '되돌린 뒤 낡은 잘못된 선 표시가 나오면 안 된다');
        expect(p.snapshotSubmit()[a[0]][a[1]], greaterThanOrEqualTo(1));

        // (2) 탐색 시작(기다리지 않음) → 다시 실행. base={a} 기준 결과는 h 를 -3 으로
        //     표시하려 하지만, 그 사이 h 는 다시 그어진 사용자 선이다.
        final pendingRedo = p.showHint(ctx);
        await p.redo(); // 상태 {a, h}
        await pendingRedo;
        expect(marks(-3), isEmpty, reason: '다시 실행 뒤 낡은 힌트가 칠해지면 안 된다');
        expect(marks(-5), isEmpty);
        expect(p.snapshotSubmit()[h[0]][h[1]], greaterThanOrEqualTo(1),
            reason: '사용자가 그은 선이 힌트 표시로 덮이면 안 된다');
        await p.removeHintLine();
        expect(p.snapshotSubmit()[h[0]][h[1]], greaterThanOrEqualTo(1),
            reason: '힌트를 지운 뒤에도 사용자가 그은 선이 남아 있어야 한다');

        // (3) 탐색 시작 → 사용자 입력. 입력한 선이 유지되고 낡은 표시가 없어야 한다.
        await p.undo(); // 상태 {a}
        final pendingInput = p.showHint(ctx);
        await draw(h);
        await pendingInput;
        expect(marks(-3), isEmpty);
        expect(marks(-5), isEmpty);
        expect(p.snapshotSubmit()[h[0]][h[1]], greaterThanOrEqualTo(1));
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);
  });

  group('Trihex', () {
    Future<TrihexProvider> newBoard(
        BuildContext ctx, List<List<int>> answer, String difficulty) async {
      final p = TrihexProvider(context: ctx, loadKey: 'trihex_generate_5x5');
      p.setAnswer(answer);
      p.setDifficulty(difficulty);
      p.setSubmit(zerosLike([answer[4], answer[5]]));
      await p.init();
      return p;
    }

    Set<int> drawnEdges(TrihexProvider p) =>
        {for (final e in p.edgeState.entries) if (e.value >= 1) e.key};

    List<int> edgesWith(TrihexProvider p, int value) =>
        [for (final e in p.edgeState.entries) if (e.value == value) e.key];

    testWidgets('다른 올바른 풀이를 변 하나 남긴 상태: 힌트를 따라가면 그은 선을 지우지 않고 완성된다',
        (tester) async {
      final ctx = await pumpContext(tester);
      int altBoards = 0;
      await tester.runAsync(() async {
        for (int seed = 1; seed <= 8; seed++) {
          final gen = TrihexGenerator(5, 5, seed: seed);
          final answer = gen.generateSolution().toAnswerFormat(gen);
          final solver = await newBoard(ctx, answer, 'hard');
          await solver.solveHumanLike();
          final Set<int> alt = drawnEdges(solver);
          final altOnly = alt.difference(solver.puzzle.activeEdges);
          if (altOnly.isEmpty) continue;
          altBoards++;
          final altGrid = drawn(solver.snapshotSubmit());

          final p = await newBoard(ctx, answer, 'hard');
          await p.applyBookmarkSubmit(altGrid);
          expect(drawnEdges(p), alt, reason: 'seed=$seed: 보드 상태가 올라가야 한다');
          await p.updateEdge(altOnly.first, 0);
          final before = drawnEdges(p);

          await p.showHint(ctx);
          var hints = edgesWith(p, -3);
          expect(hints, isNotEmpty, reason: 'seed=$seed: 힌트가 나와야 한다');
          expect(edgesWith(p, -5), isEmpty,
              reason: 'seed=$seed: 올바른 선을 잘못됐다고 표시하면 안 된다');

          // 힌트를 계속 따라가면, 그어 둔 선을 하나도 지우지 않고 완성돼야 한다.
          int steps = 0;
          while (!p.shutdown && steps < 60) {
            expect(hints, isNotEmpty, reason: 'seed=$seed step=$steps: 힌트가 나와야 한다');
            await p.updateEdge(hints.first, 1);
            steps++;
            if (p.shutdown) break;
            await p.showHint(ctx);
            expect(edgesWith(p, -5), isEmpty,
                reason: 'seed=$seed step=$steps: 올바른 선을 잘못됐다고 표시하면 안 된다');
            hints = edgesWith(p, -3);
          }
          expect(p.shutdown, isTrue, reason: 'seed=$seed: 힌트를 따라가면 완성돼야 한다');
          expect(drawnEdges(p).containsAll(before), isTrue,
              reason: 'seed=$seed: 그어 둔 선이 유지돼야 한다');
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(altBoards, greaterThan(0));
    }, timeout: timeout);

    testWidgets('빈 보드에서 힌트를 따라가기만 해도 완성된다', (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        for (final difficulty in ['normal', 'hard']) {
          for (int seed = 1; seed <= 2; seed++) {
            final gen = TrihexGenerator(4, 4, seed: seed);
            final answer = gen.generateSolution().toAnswerFormat(gen);
            final p = await newBoard(ctx, answer, difficulty);
            int steps = 0;
            while (!p.shutdown && steps < 400) {
              await p.showHint(ctx);
              final hints = edgesWith(p, -3);
              expect(hints, isNotEmpty,
                  reason: '$difficulty seed=$seed step=$steps: 힌트가 나와야 한다');
              await p.updateEdge(hints.first, 1);
              steps++;
            }
            expect(p.shutdown, isTrue,
                reason: '$difficulty seed=$seed: 힌트만 따라가면 완성돼야 한다');
          }
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);

    testWidgets('풀 수 없게 그은 상태: 잘못된 선을 표시하고, 힌트가 사라지면 선은 그대로 남는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final gen = TrihexGenerator(4, 4, seed: 2);
        final answer = gen.generateSolution().toAnswerFormat(gen);
        final p = await newBoard(ctx, answer, 'easy');
        // 정답과 다른 육각 셀 하나를 완전히 둘러싼다 (작은 고리).
        List<int>? cell;
        for (int r = 0; r < p.rows && cell == null; r++) {
          for (int c = 0; c < p.cols; c++) {
            final edges = p.gen.hexCellEdgesOf(r, c);
            if (!edges.every(p.puzzle.activeEdges.contains)) {
              cell = edges;
              break;
            }
          }
        }
        for (final e in cell!) {
          await p.updateEdge(e, 1);
        }
        final before = drawnEdges(p);

        await p.showHint(ctx);
        final wrong = edgesWith(p, -5);
        expect(wrong, isNotEmpty, reason: '잘못된 선이 표시돼야 한다');
        for (final w in wrong) {
          expect(before.contains(w), isTrue, reason: '표시된 변은 그어 둔 변이어야 한다');
          expect(p.puzzle.activeEdges.contains(w), isFalse,
              reason: '표시된 변은 정답에 없는 변이어야 한다');
        }

        await p.removeHintLine();
        expect(drawnEdges(p), before, reason: '힌트가 사라져도 그어 둔 선은 지워지지 않는다');
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);

    testWidgets('힌트 탐색 도중 되돌리기·다시 실행: 낡은 결과로 그은 선을 덮거나 표시를 남기지 않는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final gen = TrihexGenerator(4, 4, seed: 1);
        final answer = gen.generateSolution().toAnswerFormat(gen);
        final p = await newBoard(ctx, answer, 'normal');
        List<int> marks(int v) => edgesWith(p, v);

        /// 지금 상태의 힌트 변 하나 (표시는 지운다).
        Future<int> hint() async {
          await p.showHint(ctx);
          final hs = marks(-3);
          expect(hs, isNotEmpty);
          final h = hs.first;
          await p.removeHintLine();
          return h;
        }

        Future<void> draw(int s) => p.updateEdge(s, 1);

        final a = await hint();
        await draw(a);
        final h = await hint(); // 상태 {a} 에서의 힌트
        await draw(h); // 상태 {a, h}

        // (1) 탐색 시작(기다리지 않음) → 되돌리기. base={a, h} 기준 결과는 버려져야 한다.
        final pendingUndo = p.showHint(ctx);
        await p.undo(); // 상태 {a}
        await pendingUndo;
        expect(marks(-3), isEmpty, reason: '되돌린 뒤 낡은 힌트가 칠해지면 안 된다');
        expect(marks(-5), isEmpty, reason: '되돌린 뒤 낡은 잘못된 선 표시가 나오면 안 된다');
        expect((p.edgeState[a] ?? 0), greaterThanOrEqualTo(1));

        // (2) 탐색 시작(기다리지 않음) → 다시 실행. base={a} 기준 결과는 h 를 -3 으로
        //     표시하려 하지만, 그 사이 h 는 다시 그어진 사용자 선이다.
        final pendingRedo = p.showHint(ctx);
        await p.redo(); // 상태 {a, h}
        await pendingRedo;
        expect(marks(-3), isEmpty, reason: '다시 실행 뒤 낡은 힌트가 칠해지면 안 된다');
        expect(marks(-5), isEmpty);
        expect((p.edgeState[h] ?? 0), greaterThanOrEqualTo(1),
            reason: '사용자가 그은 선이 힌트 표시로 덮이면 안 된다');
        await p.removeHintLine();
        expect((p.edgeState[h] ?? 0), greaterThanOrEqualTo(1),
            reason: '힌트를 지운 뒤에도 사용자가 그은 선이 남아 있어야 한다');

        // (3) 탐색 시작 → 사용자 입력. 입력한 선이 유지되고 낡은 표시가 없어야 한다.
        await p.undo(); // 상태 {a}
        final pendingInput = p.showHint(ctx);
        await draw(h);
        await pendingInput;
        expect(marks(-3), isEmpty);
        expect(marks(-5), isEmpty);
        expect((p.edgeState[h] ?? 0), greaterThanOrEqualTo(1));
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }, timeout: timeout);
  });

  group('Square', () {
    /// canonical edge (i, j) 를 그린다 (SquareProvider._canonicalToPuzzle 과 같은 대응).
    Future<void> drawCanonical(SquareProvider p, int i, int j) {
      if (i.isEven) {
        if (i == 0) return p.updateSquareBox(0, j, up: 1);
        return p.updateSquareBox(i ~/ 2 - 1, j, down: 1);
      }
      final int row = (i - 1) ~/ 2;
      if (j == 0) return p.updateSquareBox(row, 0, left: 1);
      return p.updateSquareBox(row, j - 1, right: 1);
    }

    testWidgets('빈 보드에서 힌트를 따라가기만 해도 완성되고, 올바른 선을 잘못됐다고 표시하지 않는다',
        (tester) async {
      final ctx = await pumpContext(tester);
      int differentFromAnswer = 0;
      await tester.runAsync(() async {
        for (final difficulty in ['normal', 'hard']) {
          for (int seed = 1; seed <= 4; seed++) {
            final answer = SlitherlinkGenerator(5, 5, seed: seed)
                .generateSolution()
                .toEdgeFormat();
            final p =
                SquareProvider(context: ctx, loadKey: 'square_generate_5x5');
            p.setAnswer(answer);
            p.setDifficulty(difficulty);
            p.setSubmit(zerosLike(answer));
            await p.init();
            final int rows = p.puzzle.length;
            final int cols = p.puzzle[0].length;
            final nums = List.generate(
                rows, (i) => List.generate(cols, (j) => p.puzzle[i][j].num));

            final int completedBefore = UserInfo.getTotalCompleted();
            final String id = 'Square 5x5 $difficulty seed=$seed';
            int steps = 0;
            while (UserInfo.getTotalCompleted() == completedBefore &&
                steps < 200) {
              await p.showHint(ctx);
              final marked = await p.readSquare.readSubmit(p.puzzle);
              expect(slotsWith(marked, -5), isEmpty,
                  reason: '$id step=$steps: 힌트대로만 그었는데 잘못된 선이 표시되면 안 된다');
              final hints = slotsWith(marked, -3);
              expect(hints, isNotEmpty, reason: '$id step=$steps: 힌트가 나와야 한다');
              await drawCanonical(p, hints.first[0], hints.first[1]);
              steps++;
            }
            expect(UserInfo.getTotalCompleted(), completedBefore + 1,
                reason: '$id: 힌트만 따라가면 완성돼야 한다');

            final end = await p.readSquare.readSubmit(p.puzzle);
            final w = buildWorkingFromEdges(end);
            expect(isSingleClosedLoop(w, rows, cols), isTrue, reason: id);
            expect(isWorkingStateConsistent(w, rows, cols, nums), isTrue,
                reason: id);
            if (!sameGrid(drawn(end), answer)) differentFromAnswer++;
          }
        }
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      debugPrint('Square: 정답과 다른 풀이로 완성된 보드 $differentFromAnswer / 8');
    }, timeout: timeout);
  });
}
