import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slitherlink_project/MakePuzzle/SlitherlinkGenerator.dart';
import 'package:slitherlink_project/provider/SquareProvider.dart';

/// 고정 값을 돌려주는 Random (nextInt 는 항상 가장 큰 값 max-1).
class _MaxRandom implements Random {
  @override
  int nextInt(int max) => max - 1;
  @override
  bool nextBool() => true;
  @override
  double nextDouble() => 0.999;
}

void main() {
  const timeout = Timeout(Duration(minutes: 3));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<BuildContext> pumpContext(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    return ctx;
  }

  Future<SquareProvider> newBoard(BuildContext ctx) async {
    final answer =
        SlitherlinkGenerator(4, 4, seed: 3).generateSolution().toEdgeFormat();
    final p = SquareProvider(context: ctx, loadKey: 'square_generate_4x4');
    p.setAnswer(answer);
    p.setDifficulty('normal');
    p.setSubmit(answer.map((r) => List<int>.filled(r.length, 0)).toList());
    await p.init();
    return p;
  }

  test('힌트 후보 선택: 마지막 항목도 뽑히고 빈 목록은 null', () {
    final items = <List<dynamic>>[
      [0, 0, 'up', false],
      [0, 1, 'up', false],
      [0, 2, 'up', false],
    ];
    expect(SquareProvider.pickHintItem(items, _MaxRandom()), items.last);
    expect(SquareProvider.pickHintItem([], _MaxRandom()), isNull);
    expect(SquareProvider.pickHintItem([items.first], _MaxRandom()),
        items.first);
  });

  testWidgets('시간 초과(reportWrong=false): 정답에 없는 선을 잘못됐다고 표시하지 않는다',
      (tester) async {
    final ctx = await pumpContext(tester);
    await tester.runAsync(() async {
      final p = await newBoard(ctx);
      // 정답에 없는 변 하나를 그린다.
      int? wi, wj;
      for (int i = 0; i < p.answer.length && wi == null; i++) {
        for (int j = 0; j < p.answer[i].length; j++) {
          if (p.answer[i][j] == 0) {
            wi = i;
            wj = j;
            break;
          }
        }
      }
      // canonical (i, j) -> puzzle 좌표 (hint 테스트의 drawCanonical 과 같은 대응)
      if (wi!.isEven) {
        if (wi == 0) {
          await p.updateSquareBox(0, wj!, up: 1);
        } else {
          await p.updateSquareBox(wi ~/ 2 - 1, wj!, down: 1);
        }
      } else {
        final row = (wi - 1) ~/ 2;
        if (wj == 0) {
          await p.updateSquareBox(row, 0, left: 1);
        } else {
          await p.updateSquareBox(row, wj! - 1, right: 1);
        }
      }

      final withWrong = await p.checkCompletePuzzleCompletely(ctx);
      expect(withWrong.any((e) => e[3] == true), isTrue,
          reason: '기본 동작: 정답에 없는 선은 잘못된 선으로 보고된다');

      final noWrong =
          await p.checkCompletePuzzleCompletely(ctx, reportWrong: false);
      expect(noWrong, isNotEmpty);
      expect(noWrong.every((e) => e[3] == false), isTrue,
          reason: '결론 없음이면 빠진 선만 보고한다');
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
  }, timeout: timeout);

  testWidgets('힌트 계산 중 dispose: 결과를 적용하지 않고 예외도 없다', (tester) async {
    final ctx = await pumpContext(tester);
    await tester.runAsync(() async {
      final p = await newBoard(ctx);
      final f = p.showHint(ctx);
      p.dispose();
      await f; // 폐기된 provider 에 notifyListeners 하면 여기서 예외가 난다
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
  }, timeout: timeout);
}
