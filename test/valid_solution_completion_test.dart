import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slitherlink_project/MakePuzzle/HexagonGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/SlitherlinkGenerator.dart'
    show Difficulty;
import 'package:slitherlink_project/MakePuzzle/TriangleGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TrihexGenerator.dart';
import 'package:slitherlink_project/provider/HexagonProvider.dart';
import 'package:slitherlink_project/provider/TriangleProvider.dart';
import 'package:slitherlink_project/provider/TrihexProvider.dart';

/// 완료 판정 규칙: "닫힌 고리 하나 + 보이는 단서 전부 충족" 이면 완료.
///
/// 단서를 가린(난이도 마스킹) 퍼즐은 해가 여러 개인 경우가 많다. 예전에는 저장된
/// 정답과 똑같이 그어야만 완료로 인정해서, 규칙에 맞는 다른 풀이를 완성해도
/// 완료가 뜨지 않았고 Triangle 자동풀기는 그런 보드에서 "막힘"으로 끝났다.
///
/// 여기서는 앱과 같은 방식으로 만든 보드를 실제 자동풀기로 풀고,
///   • 자동풀기가 끝까지 풀어내는지 (solver_done)
///   • 완료 처리가 실제로 호출되는지 (showComplete 가 shutdown 을 true 로 만든다)
///   • 정답과 다른 풀이로 끝난 보드가 실제로 포함돼 있는지
/// 를 확인한다.

List<List<int>> zerosLike(List<List<int>> grid) =>
    grid.map((r) => List<int>.filled(r.length, 0)).toList();

/// 그어진 변(>=1)의 집합이 정답(==1)과 같은지.
bool sameAsAnswer(List<List<int>> submit, List<List<int>> answer) {
  for (int r = 0; r < answer.length; r++) {
    for (int k = 0; k < answer[r].length; k++) {
      if ((submit[r][k] >= 1) != (answer[r][k] == 1)) return false;
    }
  }
  return true;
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

  testWidgets('Triangle: 단서를 가린 보드도 자동풀기가 완료하고 완료 처리된다',
      (tester) async {
    final ctx = await pumpContext(tester);
    int different = 0;
    await tester.runAsync(() async {
      for (final diff in [Difficulty.easy, Difficulty.normal, Difficulty.hard]) {
        for (int seed = 1; seed <= 8; seed++) {
          final puzzle =
              TriangleGenerator(6, 6, seed: seed).generate(difficulty: diff);
          final answer = puzzle.toEdgeFormat();
          final p = TriangleProvider(
              context: ctx, loadKey: 'triangle_generate_6x6');
          p.setAnswer(answer);
          p.setClue(puzzle.clue);
          p.setSubmit(zerosLike(answer));
          await p.init();
          expect(p.shutdown, isFalse, reason: '빈 보드는 완료가 아니다');

          await p.solveHumanLike();
          final String id = 'Triangle 6x6 ${diff.name} seed=$seed';
          expect(p.solverStatus, 'solver_done', reason: id);
          expect(p.shutdown, isTrue, reason: '$id: 완료 처리가 호출돼야 한다');
          if (!sameAsAnswer(p.snapshotSubmit(), answer)) different++;
        }
      }
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(different, greaterThan(0),
        reason: '정답과 다른 풀이로 완료된 보드가 하나도 없으면 이 테스트가 규칙 변경을 검증하지 못한다');
  }, timeout: timeout);

  testWidgets('Hexagon: 정답과 다른 올바른 풀이도 완료 처리된다', (tester) async {
    final ctx = await pumpContext(tester);
    int different = 0;
    await tester.runAsync(() async {
      for (int seed = 1; seed <= 8; seed++) {
        final puzzle = HexagonGenerator(6, 6, seed: seed).generateSolution();
        final answer = puzzle.toEdgeFormat();
        final p =
            HexagonProvider(context: ctx, loadKey: 'hexagon_generate_6x6');
        p.setAnswer(answer);
        p.setDifficulty('hard');
        p.setSubmit(zerosLike(answer));
        await p.init();
        expect(p.shutdown, isFalse, reason: '빈 보드는 완료가 아니다');

        await p.solveHumanLike();
        final String id = 'Hexagon 6x6 hard seed=$seed';
        expect(p.solverStatus, 'solver_done', reason: id);
        expect(p.shutdown, isTrue, reason: '$id: 완료 처리가 호출돼야 한다');
        if (!sameAsAnswer(p.snapshotSubmit(), answer)) different++;
      }
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(different, greaterThan(0));
  }, timeout: timeout);

  testWidgets('Trihex: 정답과 다른 올바른 풀이도 완료 처리된다', (tester) async {
    final ctx = await pumpContext(tester);
    int different = 0;
    await tester.runAsync(() async {
      for (int seed = 1; seed <= 6; seed++) {
        final gen = TrihexGenerator(5, 5, seed: seed);
        final puzzle = gen.generateSolution();
        final answer = puzzle.toAnswerFormat(gen);
        // answer[4] = 육각 셀 변, answer[5] = 삼각형 변 (submit 과 같은 배치)
        final List<List<int>> answerEdges = [answer[4], answer[5]];
        final p = TrihexProvider(context: ctx, loadKey: 'trihex_generate_5x5');
        p.setAnswer(answer);
        p.setDifficulty('hard');
        p.setSubmit(zerosLike(answerEdges));
        await p.init();
        expect(p.shutdown, isFalse, reason: '빈 보드는 완료가 아니다');

        await p.solveHumanLike();
        final String id = 'Trihex 5x5 hard seed=$seed';
        expect(p.solverStatus, 'solver_done', reason: id);
        expect(p.shutdown, isTrue, reason: '$id: 완료 처리가 호출돼야 한다');
        if (!sameAsAnswer(p.snapshotSubmit(), answerEdges)) different++;
      }
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(different, greaterThan(0));
  }, timeout: timeout);

  testWidgets('고리가 완성되지 않은 상태는 완료가 아니다', (tester) async {
    final ctx = await pumpContext(tester);
    await tester.runAsync(() async {
      // 정답에서 변 하나를 뺀 상태로 시작하면 (닫힌 고리가 아님) 완료 처리되지 않는다.
      final puzzle = HexagonGenerator(4, 4, seed: 1).generateSolution();
      final answer = puzzle.toEdgeFormat();
      final List<List<int>> partial =
          answer.map((r) => List<int>.from(r)).toList();
      outer:
      for (int r = 0; r < partial.length; r++) {
        for (int k = 0; k < partial[r].length; k++) {
          if (partial[r][k] == 1) {
            partial[r][k] = 0;
            break outer;
          }
        }
      }
      final p = HexagonProvider(context: ctx, loadKey: 'hexagon_generate_4x4');
      p.setAnswer(answer);
      p.setDifficulty('easy');
      p.setSubmit(partial);
      await p.init();
      // 아무 변이나 한 번 다시 설정해 완료 검사를 돌린다 (이미 그어진 변을 같은 값으로).
      outer2:
      for (int r = 0; r < partial.length; r++) {
        for (int k = 0; k < partial[r].length; k++) {
          if (partial[r][k] == 1) {
            await p.updateEdge(r, k ~/ 6, k % 6, 1);
            break outer2;
          }
        }
      }
      expect(p.shutdown, isFalse);
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
  }, timeout: timeout);
}
