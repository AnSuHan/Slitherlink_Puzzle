// 기기(에뮬레이터·폰)에서 돌리는 점검. 보통 tools/run_device_checks.bat 으로 실행한다.
//
//   flutter test integration_test/unique_puzzle_device_test.dart -d <기기 id>
//
// 출력 줄:
//   TIMING <도형> <크기> <난이도>: 평균 생성 시간, 공개 단서 비율, 해 개수 확인 결과
//   SCENE  <도형> <크기> <난이도>: 실제 게임 화면 새 게임 → 이어하기 점검 결과
//   SUMMARY ...: 마지막 요약
// 앱 저장소는 메모리 전용으로 바꿔서 기기의 실제 이어하기 저장본은 건드리지 않는다.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_checks.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('generation timing on this device', (tester) async {
    int bad = 0;
    for (final shape in kShapes) {
      for (final n in const [5, 7, 10, 15, 20]) {
        for (final diff in kDifficulties) {
          final int samples = n <= 10 ? 3 : 1;
          int totalMs = 0, shown = 0, cells = 0;
          final List<String> sols = [];
          for (int i = 0; i < samples; i++) {
            final GenResult? r = await tester.runAsync(() async => generateLikeApp(
                shape, n, diff,
                countLimit: n <= 10 ? 2000000 : null));
            totalMs += r!.ms;
            shown += r.shown;
            cells += r.total;
            sols.add(solutionsLabel(r.solutions));
            if (r.solutions == 2 || r.solutions == 0) bad++;
          }
          report('TIMING $shape ${n}x$n $diff: avg ${totalMs ~/ samples}ms '
              '(samples $samples), clues shown ${(shown * 100 / cells).toStringAsFixed(1)}%, '
              'solutions ${sols.join('/')}');
        }
      }
    }
    report('SUMMARY timing: ${bad == 0 ? 'PASS' : 'FAIL'} '
        '($bad generated puzzles with zero or multiple solutions)');
    expect(bad, 0);
  }, timeout: const Timeout(Duration(minutes: 30)));

  testWidgets('game screens: new game and resume', (tester) async {
    ignoreKnownOverflow(tester, (l) => report('NOTE $l'));
    final List<String> fails = [];
    for (final shape in kShapes) {
      for (final diff in kDifficulties) {
        final String id = '$shape 10x10 $diff';
        String? result;
        try {
          result = await checkGameScreen(tester, shape, 10, diff,
              (l) => report('SCENE $id: $l'));
        } catch (e) {
          result = 'exception: $e';
        }
        report('SCENE $id: ${result == null ? 'PASS' : 'FAIL $result'}');
        if (result != null) fails.add(id);
      }
    }
    report('SUMMARY screens: ${fails.isEmpty ? 'PASS' : 'FAIL ${fails.join(', ')}'}');
    expect(fails, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 30)));
}
