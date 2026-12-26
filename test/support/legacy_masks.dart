import 'dart:math';

import 'package:slitherlink_project/MakePuzzle/TriangleGenerator.dart';

/// 정답 하나짜리 생성 이전 방식의 삼각형 퍼즐: 전체 단서에서 무작위로 가린다.
///
/// 새 퍼즐은 정답이 하나뿐이라 "정답과 다른 올바른 풀이" 가 생기지 않는다. 그래도
/// 옛 저장본(이어하기)에는 해가 여러 개인 보드가 남아 있을 수 있으므로, 그런 보드의
/// 완료 판정과 힌트 동작을 검증하는 테스트는 이 함수로 보드를 만든다.
TrianglePuzzle legacyTrianglePuzzle(int rows, int cols, int seed, double ratio) {
  final puzzle = TriangleGenerator(rows, cols, seed: seed).generateSolution();
  final cells = <List<int>>[];
  for (int r = 0; r < rows; r++) {
    for (int i = 0; i < puzzle.triPerRow; i++) {
      cells.add([r, i]);
      puzzle.clue[r][i] = -1;
    }
  }
  cells.shuffle(Random(seed));
  final int keep = (cells.length * ratio).round();
  for (int j = 0; j < keep; j++) {
    puzzle.clue[cells[j][0]][cells[j][1]] = puzzle.solution[cells[j][0]][cells[j][1]];
  }
  return puzzle;
}
