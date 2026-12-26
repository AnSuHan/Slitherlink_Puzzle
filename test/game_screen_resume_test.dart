import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../integration_test/device_checks.dart';

/// 기기 점검(integration_test/device_checks.dart)과 같은 화면 점검을 테스트 환경에서
/// 7x7 로 돌린다: 4개 도형 x 3개 난이도 새 게임 → 저장된 단서와 보드 단서가 같은지,
/// 정답이 하나인지 → 선 하나 긋고 저장 → 이어하기로 다시 열어 단서·선 유지 확인.
///
/// 한 testWidgets 안에서 화면을 차례로 연다. 테스트 환경에서는 testWidgets 를 나눠
/// 게임 화면을 두 번째로 열면 판이 뜨지 않는 문제가 있다 (puzzleType 에서도 같음).
void main() {
  testWidgets('게임 화면: 새 게임과 이어하기 (4개 도형 x 3개 난이도)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    ignoreKnownOverflow(tester, report);
    final fails = <String>[];
    for (final shape in kShapes) {
      for (final diff in kDifficulties) {
        final r = await checkGameScreen(tester, shape, 7, diff, (l) => report('SCENE $shape 7x7 $diff: $l'));
        report('SCENE $shape 7x7 $diff: ${r == null ? 'PASS' : 'FAIL $r'}');
        if (r != null) fails.add('$shape $diff');
      }
    }
    expect(fails, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));
  test('생성 계산이 정답 하나짜리를 만든다 (7x7 어려움)', () {
    for (final s in kShapes) {
      final g = generateLikeApp(s, 7, 'hard', countLimit: 500000);
      report('TIMING $s 7x7 hard: ${g.ms}ms ${g.shown}/${g.total} ${solutionsLabel(g.solutions)}');
      expect(g.solutions, 1, reason: s);
    }
  });
}
