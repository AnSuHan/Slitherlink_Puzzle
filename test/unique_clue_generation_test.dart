import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slitherlink_project/MakePuzzle/HexagonGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/SlitherlinkGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TriangleGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TrihexGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/clue_store.dart';
import 'package:slitherlink_project/MakePuzzle/unique_clues.dart';
import 'package:slitherlink_project/provider/HexagonProvider.dart';
import 'package:slitherlink_project/provider/SquareProvider.dart';
import 'package:slitherlink_project/provider/TrihexProvider.dart';
import 'package:slitherlink_project/provider/square_propagation_core.dart';

/// 정답 하나짜리 단서 배치 회귀 테스트.
///
/// 생성 쪽(unique_clues.dart)은 "논리로 끝까지 풀린다 → 해가 하나" 에 기대므로,
/// 여기서는 그와 독립적인 완전 탐색으로 해의 개수를 세어 확인한다.
///   • 사각형: 앱의 자동풀기 DFS (verifySquareFromClues)
///   • 그 외: GraphLogicSolver.countSolutions (규칙 전파 + 분기 탐색)
/// 그래프 솔버의 규칙이 건전한지는 사각형 판에서 두 탐색 결과를 맞대어 본다.

int shownCount(List<List<int>> clue) =>
    clue.expand((r) => r).where((v) => v >= 0).length;

List<List<int>> zerosLike(List<List<int>> grid) =>
    grid.map((r) => List<int>.filled(r.length, 0)).toList();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('그래프 솔버 규칙이 건전하다', () {
    test('무작위 가림: 해 개수가 사각형 DFS 와 같고, 논리로 풀리면 해는 하나', () {
      int logicTrue = 0;
      for (int s = 0; s < 40; s++) {
        final int n = 5 + s % 2;
        final ans =
            SlitherlinkGenerator(n, n, seed: s).generateSolution().toEdgeFormat();
        final full = squareCluesFromAnswer(ans);
        final g = squareGraph(n, n);
        final rnd = Random(s);
        for (int k = 0; k < 4; k++) {
          final double ratio = 0.25 + rnd.nextDouble() * 0.5;
          final flat = [
            for (final r in full)
              for (final v in r) rnd.nextDouble() < ratio ? v : -1
          ];
          final nums = List.generate(n, (r) => flat.sublist(r * n, r * n + n));
          final core = verifySquareFromClues(nums, n, n, nodeLimit: 400000);
          final cnt =
              GraphLogicSolver(g, flat).countSolutions(cap: 2, nodeLimit: 400000);
          if (core != SquareVerifyResult.timeout && cnt >= 0) {
            final int expected = core == SquareVerifyResult.unique
                ? 1
                : (core == SquareVerifyResult.multiple ? 2 : 0);
            expect(cnt, expected, reason: 'seed=$s k=$k');
          }
          if (GraphLogicSolver(g, flat).solveByLogic()) {
            logicTrue++;
            expect(core, SquareVerifyResult.unique, reason: 'seed=$s k=$k');
          }
          if (isSquareUniqueByLogic(nums, n, n)) {
            expect(core, SquareVerifyResult.unique, reason: 'core seed=$s k=$k');
          }
        }
      }
      expect(logicTrue, greaterThan(0));
    });
  });

  group('새로 만든 퍼즐은 정답이 하나뿐이다', () {
    for (final diff in Difficulty.values) {
      test('사각형 ${diff.name}', () {
        for (int seed = 1; seed <= 6; seed++) {
          final int n = 5 + seed % 3;
          final ans = SlitherlinkGenerator(n, n, seed: seed)
              .generateSolution()
              .toEdgeFormat();
          final clue = carveSquareClues(ans, diff.hintRatio);
          if (clue == null) continue; // 이 고리는 앱에서 버리고 다시 만든다.
          final String id = '${n}x$n seed=$seed';
          expect(verifySquareFromClues(clue, n, n, nodeLimit: 2000000),
              SquareVerifyResult.unique,
              reason: id);
          expect(shownCount(clue),
              greaterThanOrEqualTo(revealTarget(n * n, diff.hintRatio)),
              reason: id);
          // 공개 단서는 정답의 단서와 같아야 한다.
          final full = squareCluesFromAnswer(ans);
          for (int r = 0; r < n; r++) {
            for (int c = 0; c < n; c++) {
              if (clue[r][c] >= 0) expect(clue[r][c], full[r][c], reason: id);
            }
          }
        }
      });

      test('육각형 ${diff.name}', () {
        for (int seed = 1; seed <= 6; seed++) {
          final int n = 5 + seed % 2;
          final ans =
              HexagonGenerator(n, n, seed: seed).generateSolution().toEdgeFormat();
          final clue = carveHexagonClues(ans, diff.hintRatio);
          if (clue == null) continue;
          final flat = [for (final r in clue) ...r];
          expect(GraphLogicSolver(hexagonGraph(n, n), flat).countSolutions(), 1,
              reason: 'seed=$seed');
          expect(shownCount(clue),
              greaterThanOrEqualTo(revealTarget(n * n, diff.hintRatio)));
        }
      });

      test('삼각형 ${diff.name} (TriangleGenerator.generate)', () {
        for (int seed = 1; seed <= 6; seed++) {
          final int n = 5 + seed % 2;
          final p = TriangleGenerator(n, n, seed: seed).generate(difficulty: diff);
          final flat = [for (final r in p.clue) ...r];
          expect(GraphLogicSolver(triangleGraph(n, n), flat).countSolutions(), 1,
              reason: 'seed=$seed');
          for (int r = 0; r < n; r++) {
            for (int i = 0; i < p.triPerRow; i++) {
              if (p.clue[r][i] >= 0) expect(p.clue[r][i], p.solution[r][i]);
            }
          }
        }
      });

      test('트리헥스 ${diff.name} (TrihexGenerator.generate)', () {
        for (int seed = 1; seed <= 4; seed++) {
          const int n = 5;
          final p = TrihexGenerator(n, n, seed: seed).generate(difficulty: diff);
          expect(p.cluesCarved, isTrue);
          final flat = [
            for (final r in p.hexClue) ...r,
            for (final id in p.triangleIds) p.triClue[id]!,
          ];
          expect(GraphLogicSolver(trihexGraph(n, n), flat).countSolutions(), 1,
              reason: 'seed=$seed');
        }
      });
    }
  });

  test('같은 정답 + 같은 비율이면 같은 단서 배치 (시드 고정)', () {
    final ans =
        SlitherlinkGenerator(7, 7, seed: 3).generateSolution().toEdgeFormat();
    expect(carveSquareClues(ans, 0.45), carveSquareClues(ans, 0.45));
  });

  test('시간 예산을 넘겨도 정답 하나짜리 배치를 돌려준다', () {
    final ans =
        SlitherlinkGenerator(10, 10, seed: 5).generateSolution().toEdgeFormat();
    final clue = carveSquareClues(ans, 0.45, budget: Duration.zero);
    if (clue == null) return;
    expect(verifySquareFromClues(clue, 10, 10, nodeLimit: 2000000),
        SquareVerifyResult.unique);
  });

  test('어려움 기본 비율은 45%, 옛 저장본 비율은 그대로', () {
    expect(Difficulty.hard.hintRatio, 0.45);
    expect(Difficulty.hard.legacyHintRatio, 0.35);
    expect(Difficulty.normal.legacyHintRatio, 0.55);
    expect(Difficulty.easy.legacyHintRatio, 0.80);
    expect(Difficulty.fromName('hard'), Difficulty.hard);
    expect(Difficulty.fromName(null), Difficulty.normal);
  });

  group('이어하기 저장 형식', () {
    test('ClueStore: 저장·불러오기·지우기', () async {
      const key = 'square_generate_5x5_hard';
      expect(await ClueStore.load(key), isNull);
      await ClueStore.save(key, [
        [1, -1],
        [-1, 2]
      ]);
      expect(await ClueStore.load(key), [
        [1, -1],
        [-1, 2]
      ]);
      await ClueStore.save(key, null);
      expect(await ClueStore.load(key), isNull);
    });

    test('트리헥스: 가린 단서와 표시가 저장 형식으로 그대로 오간다', () {
      final gen = TrihexGenerator(5, 5, seed: 2);
      final p = gen.generate(difficulty: Difficulty.normal);
      final back = TrihexPuzzle.fromAnswerFormat(p.toAnswerFormat(gen));
      expect(back.cluesCarved, isTrue);
      expect(back.hexClue, p.hexClue);
      for (final id in p.triangleIds) {
        expect(back.triClue[id], p.triClue[id]);
        expect(back.triSolution[id], p.triSolution[id]);
      }
      expect(back.hexSolution, p.hexSolution);
    });

    test('트리헥스: header 가 세 값인 옛 저장본은 표시가 없다', () {
      final gen = TrihexGenerator(5, 5, seed: 2);
      final data = gen.generateSolution().toAnswerFormat(gen);
      expect(data[0].length, 3);
      expect(TrihexPuzzle.fromAnswerFormat(data).cluesCarved, isFalse);
    });
  });

  group('provider 가 저장된 배치를 그대로 보여 준다', () {
    Future<BuildContext> pumpContext(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      return ctx;
    }

    testWidgets('사각형: 배치를 쓰고, 맞지 않는 배치는 예전 방식으로 가린다',
        (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final ans =
            SlitherlinkGenerator(6, 6, seed: 4).generateSolution().toEdgeFormat();
        final clue = carveSquareClues(ans, 0.45)!;

        final p = SquareProvider(context: ctx, loadKey: 'square_generate_6x6_hard');
        p.setAnswer(ans);
        p.setDifficulty('hard');
        p.setClue(clue);
        p.setSubmit(zerosLike(ans));
        await p.init();
        final nums = List.generate(
            6, (i) => List.generate(6, (j) => p.puzzle[i][j].num));
        expect(nums, clue);

        // 다른 판의 배치(공개 단서가 정답과 다름)는 무시하고 예전 방식으로 가린다.
        final wrong = clue.map((r) => r.map((v) => v >= 0 ? (v + 1) % 4 : -1).toList()).toList();
        final legacy =
            SquareProvider(context: ctx, loadKey: 'square_generate_6x6_hard');
        legacy.setAnswer(ans);
        legacy.setDifficulty('hard');
        legacy.setSubmit(zerosLike(ans));
        await legacy.init();
        final q = SquareProvider(context: ctx, loadKey: 'square_generate_6x6_hard');
        q.setAnswer(ans);
        q.setDifficulty('hard');
        q.setClue(wrong);
        q.setSubmit(zerosLike(ans));
        await q.init();
        for (int i = 0; i < 6; i++) {
          for (int j = 0; j < 6; j++) {
            expect(q.puzzle[i][j].num, legacy.puzzle[i][j].num);
          }
        }
        // 예전 방식 어려움은 35% 공개.
        final int shown = List.generate(6, (i) => i)
            .expand((i) => List.generate(6, (j) => legacy.puzzle[i][j].num))
            .where((v) => v >= 0)
            .length;
        expect(shown, (36 * 0.35).round());
      });
    });

    testWidgets('육각형: 배치를 그대로 쓴다', (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final ans =
            HexagonGenerator(5, 5, seed: 7).generateSolution().toEdgeFormat();
        final clue = carveHexagonClues(ans, 0.45)!;
        final p = HexagonProvider(context: ctx, loadKey: 'hexagon_generate_5x5_hard');
        p.setAnswer(ans);
        p.setDifficulty('hard');
        p.setClue(clue);
        p.setSubmit(zerosLike(ans));
        await p.init();
        final nums = List.generate(
            5, (i) => List.generate(5, (j) => p.puzzle[i][j].num));
        expect(nums, clue);
      });
    });

    testWidgets('트리헥스: 가려 둔 퍼즐은 다시 가리지 않는다', (tester) async {
      final ctx = await pumpContext(tester);
      await tester.runAsync(() async {
        final gen = TrihexGenerator(5, 5, seed: 3);
        final puzzle = gen.generate(difficulty: Difficulty.hard);
        final data = puzzle.toAnswerFormat(gen);
        final p = TrihexProvider(context: ctx, loadKey: 'trihex_generate_5x5_hard');
        p.setAnswer(data);
        p.setDifficulty('hard');
        p.setSubmit(zerosLike([data[4], data[5]]));
        await p.init();
        expect(p.puzzle.hexClue, puzzle.hexClue);
        for (final id in puzzle.triangleIds) {
          expect(p.puzzle.triClue[id], puzzle.triClue[id]);
        }
      });
    });
  });
}
