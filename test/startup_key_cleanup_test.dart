import 'package:flutter_test/flutter_test.dart';

import 'package:slitherlink_project/Front/Splash.dart';

void main() {
  test('앱 시작 정리에서 보존해야 하는 키', () {
    for (final key in [
      'puzzle_seen_hashes',
      'puzzle_cache_5x5',
      'puzzle_cache_20x20',
      'continuePuzzle',
      'continuePuzzleDate',
      'completed',
      'setting',
      'progress',
      'square_generate_10x10_normal',
      'square_generate_10x10_normal_continue',
      'square_small_3',
      'triangle_generate_5x5',
      'hexagon_generate_5x5',
      'trihex_generate_5x5',
      'square_small_3_doValue',
      // 정답 하나짜리 단서 배치 (ClueStore)
      'square_generate_10x10_hard_clue',
      'square_small_3_clue',
      'hexagon_generate_5x5_normal_clue',
      'triangle_generate_5x5_clue',
    ]) {
      expect(SplashState.shouldKeepKey(key), isTrue, reason: key);
    }
  });

  test('그 외 키는 정리 대상이다', () {
    for (final key in ['flutter.someOldKey', 'tmp', 'puzzle', 'cache_5x5']) {
      expect(SplashState.shouldKeepKey(key), isFalse, reason: key);
    }
  });
}
