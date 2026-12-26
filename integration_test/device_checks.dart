// ignore_for_file: use_build_context_synchronously
// 기기(에뮬레이터·폰)에서 돌리는 정답 하나짜리 퍼즐 점검.
// tools/run_device_checks.bat 이 integration_test/unique_puzzle_device_test.dart
// 를 통해 실행하고, 결과 줄(TIMING / SCENE / SUMMARY)을 txt 로 남긴다.
//
// 저장소는 setUp 에서 메모리 전용(SharedPreferences.setMockInitialValues)으로
// 바꾸므로 기기에 남아 있는 실제 이어하기 저장본은 건드리지 않는다.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slitherlink_project/MakePuzzle/HexagonGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/ReadSquare.dart';
import 'package:slitherlink_project/MakePuzzle/SlitherlinkGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TriangleGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/TrihexGenerator.dart';
import 'package:slitherlink_project/MakePuzzle/unique_clues.dart';
import 'package:slitherlink_project/Scene/GameSceneHexagon.dart';
import 'package:slitherlink_project/Scene/GameSceneSquare.dart';
import 'package:slitherlink_project/Scene/GameSceneTriangle.dart';
import 'package:slitherlink_project/Scene/GameSceneTrihex.dart';
import 'package:slitherlink_project/l10n/app_localizations.dart';
import 'package:slitherlink_project/provider/HexagonProvider.dart';
import 'package:slitherlink_project/provider/SquareProvider.dart';
import 'package:slitherlink_project/provider/TriangleProvider.dart';
import 'package:slitherlink_project/provider/TrihexProvider.dart';
import 'package:slitherlink_project/widgets/HexagonBox.dart';
import 'package:slitherlink_project/widgets/MainUI.dart';
import 'package:slitherlink_project/widgets/SquareBox.dart';
import 'package:slitherlink_project/widgets/TriangleBox.dart';
import 'package:slitherlink_project/widgets/TrihexBox.dart';

const List<String> kShapes = ['square', 'hexagon', 'triangle', 'trihex'];
const List<String> kDifficulties = ['easy', 'normal', 'hard'];

/// 결과 한 줄을 출력한다. bat 파일이 이 접두어로 요약을 뽑는다.
void report(String line) {
  // ignore: avoid_print
  print(line);
}

// ---------------------------------------------------------------------------
// 1. 생성 시간 (화면 없이, 앱이 새 게임에서 하는 것과 같은 계산)
// ---------------------------------------------------------------------------

class GenResult {
  GenResult(this.ms, this.shown, this.total, this.solutions);
  final int ms;
  final int shown;
  final int total;

  /// 1 = 정답 하나, 2 = 여러 개, 0 = 없음, -1 = 확인 탐색 한도 초과(미결), null = 안 셈.
  final int? solutions;
}

/// 앱의 새 게임 생성과 같은 단계(고리 생성 + 단서 배치, 3초 예산)를 재고,
/// [countLimit] 가 있으면 독립 탐색으로 해의 개수를 센다.
GenResult generateLikeApp(String shape, int n, String diff, {int? countLimit}) {
  final double ratio = Difficulty.fromName(diff).hintRatio;
  final sw = Stopwatch()..start();
  late List<int> flat;
  late LoopGraph Function() graph;
  switch (shape) {
    case 'square':
      List<List<int>>? clue;
      for (int i = 0; i < 30 && clue == null; i++) {
        final ans = SlitherlinkGenerator(n, n).generateSolution().toEdgeFormat();
        clue = carveSquareClues(ans, ratio, budget: kClueCarveBudget);
      }
      flat = [for (final r in clue!) ...r];
      graph = () => squareGraph(n, n);
      break;
    case 'hexagon':
      List<List<int>>? clue;
      for (int i = 0; i < 30 && clue == null; i++) {
        final ans = HexagonGenerator(n, n).generateSolution().toEdgeFormat();
        clue = carveHexagonClues(ans, ratio, budget: kClueCarveBudget);
      }
      flat = [for (final r in clue!) ...r];
      graph = () => hexagonGraph(n, n);
      break;
    case 'triangle':
      final p = TriangleGenerator(n, n).generate(difficulty: Difficulty.fromName(diff));
      flat = [for (final r in p.clue) ...r];
      graph = () => triangleGraph(n, n);
      break;
    default:
      final p = TrihexGenerator(n, n).generate(difficulty: Difficulty.fromName(diff));
      flat = [
        for (final r in p.hexClue) ...r,
        for (final id in p.triangleIds) p.triClue[id]!,
      ];
      graph = () => trihexGraph(n, n);
  }
  final int ms = sw.elapsedMilliseconds;
  int? solutions;
  if (countLimit != null) {
    solutions = GraphLogicSolver(graph(), flat)
        .countSolutions(cap: 2, nodeLimit: countLimit);
  }
  return GenResult(ms, flat.where((v) => v >= 0).length, flat.length, solutions);
}

String solutionsLabel(int? s) {
  switch (s) {
    case null:
      return 'not-counted';
    case 1:
      return 'unique';
    case 2:
      return 'MULTIPLE';
    case 0:
      return 'NONE';
    default:
      return 'inconclusive';
  }
}

// ---------------------------------------------------------------------------
// 2. 실제 게임 화면: 새 게임 → 단서 확인 → 선 하나 긋고 저장 → 이어하기
// ---------------------------------------------------------------------------

Widget testApp(Widget home) => MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en'), Locale('ko')],
      locale: const Locale('ko'),
      home: home,
    );

Future<void> realWait(WidgetTester tester, int ms) async {
  await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
}

/// 보드가 그려지고 생성 중 표시('%', '검증 중')가 사라질 때까지 기다린 시간(ms). 실패 -1.
Future<int> waitForBoard(WidgetTester tester, Type boxType,
    {int maxMs = 120000}) async {
  final sw = Stopwatch()..start();
  final Finder board = find.byType(boxType);
  while (sw.elapsedMilliseconds < maxMs) {
    await realWait(tester, 50);
    await tester.pump(const Duration(milliseconds: 16));
    if (board.evaluate().isNotEmpty &&
        find.textContaining('%').evaluate().isEmpty &&
        find.text('검증 중').evaluate().isEmpty) {
      return sw.elapsedMilliseconds;
    }
  }
  return -1;
}

List<List<int>> _decodeGrid(String? s) => s == null
    ? const []
    : (jsonDecode(s) as List).map((r) => (r as List).cast<int>()).toList();

List<int>? _firstOne(List<List<int>> grid) {
  for (int i = 0; i < grid.length; i++) {
    for (int j = 0; j < grid[i].length; j++) {
      if (grid[i][j] == 1) return [i, j];
    }
  }
  return null;
}

/// 한 도형·난이도의 화면 점검. 실패 이유를 돌려주고, 통과면 null.
/// [log] 에 "생성 ms, 공개 비율" 을 남긴다.
Future<String?> checkGameScreen(WidgetTester tester, String shape, int n,
    String diff, void Function(String) log) async {
  final String key = '${shape}_generate_${n}x${n}_$diff';
  MainUI.progressKey = key;
  final prefs = await SharedPreferences.getInstance();

  Widget scene(bool cont) {
    switch (shape) {
      case 'square':
        return GameSceneSquare(isContinue: cont, loadKey: key, forceNewPuzzle: !cont);
      case 'hexagon':
        return GameSceneHexagon(isContinue: cont, loadKey: key);
      case 'triangle':
        return GameSceneTriangle(isContinue: cont, loadKey: key);
      default:
        return GameSceneTrihex(isContinue: cont, loadKey: key);
    }
  }

  final Type box = {
    'square': SquareBox,
    'hexagon': HexagonBox,
    'triangle': TriangleBox,
    'trihex': TrihexBox,
  }[shape]!;

  // --- 새 게임
  await tester.pumpWidget(testApp(scene(false)));
  final int ms = await waitForBoard(tester, box);
  if (ms < 0) return 'new game: board did not appear within 120s';
  final BuildContext ctx = tester.element(find.byType(box).first);

  List<int> flatClues;
  List<List<int>> shownGrid;
  LoopGraph graph;
  Future<void> Function() drawAndSave;
  Future<String?> Function(BuildContext) verifyResumed;

  switch (shape) {
    case 'square':
      final p = Provider.of<SquareProvider>(ctx, listen: false);
      shownGrid = [for (final r in p.puzzle) [for (final b in r) b.num]];
      final saved = _decodeGrid(prefs.getString('${key}_clue'));
      if (jsonEncode(saved) != jsonEncode(shownGrid)) {
        return 'new game: board clues differ from saved clues';
      }
      graph = squareGraph(n, n);
      final answer = _decodeGrid(prefs.getString(key));
      final first = _firstOne(answer)!;
      drawAndSave = () async {
        // 정답 선 하나를 그은 이어하기 저장본(_continue)을 남긴다. 다시 열 때는
        // 앱의 이어하기 경로(GameSceneSquare isContinue)로 읽는다.
        final sub = [for (final r in answer) List<int>.filled(r.length, 0)];
        sub[first[0]][first[1]] = 1;
        await prefs.setString('${key}_continue', jsonEncode(sub));
      };
      verifyResumed = (c) async {
        final p2 = Provider.of<SquareProvider>(c, listen: false);
        final grid = [for (final r in p2.puzzle) [for (final b in r) b.num]];
        if (jsonEncode(grid) != jsonEncode(shownGrid)) return 'resume: clues changed';
        final sub = await ReadSquare(squareProvider: p2, context: c).readSubmit(p2.puzzle);
        if (sub[first[0]][first[1]] < 1) return 'resume: drawn line was lost';
        return null;
      };
      break;
    case 'hexagon':
      final p = Provider.of<HexagonProvider>(ctx, listen: false);
      shownGrid = [for (final r in p.puzzle) [for (final b in r) b.num]];
      final saved = _decodeGrid(prefs.getString('${key}_clue'));
      if (jsonEncode(saved) != jsonEncode(shownGrid)) {
        return 'new game: board clues differ from saved clues';
      }
      graph = hexagonGraph(n, n);
      final first = _firstOne(p.answer)!;
      drawAndSave = () async {
        await tester.runAsync(() => p.updateEdge(first[0], first[1] ~/ 6, first[1] % 6, 1));
        await tester.runAsync(() => p.saveProgress());
      };
      verifyResumed = (c) async {
        final p2 = Provider.of<HexagonProvider>(c, listen: false);
        final grid = [for (final r in p2.puzzle) [for (final b in r) b.num]];
        if (jsonEncode(grid) != jsonEncode(shownGrid)) return 'resume: clues changed';
        if (p2.snapshotSubmit()[first[0]][first[1]] < 1) return 'resume: drawn line was lost';
        return null;
      };
      break;
    case 'triangle':
      final p = Provider.of<TriangleProvider>(ctx, listen: false);
      shownGrid = [for (final r in p.puzzle) [for (final b in r) b.num]];
      final saved = _decodeGrid(prefs.getString('${key}_clue'));
      if (jsonEncode(saved) != jsonEncode(shownGrid)) {
        return 'new game: board clues differ from saved clues';
      }
      graph = triangleGraph(n, n);
      final first = _firstOne(p.answer)!;
      drawAndSave = () async {
        await tester.runAsync(() => p.updateEdge(first[0], first[1] ~/ 3, first[1] % 3, 1));
        await tester.runAsync(() => p.saveProgress());
      };
      verifyResumed = (c) async {
        final p2 = Provider.of<TriangleProvider>(c, listen: false);
        final grid = [for (final r in p2.puzzle) [for (final b in r) b.num]];
        if (jsonEncode(grid) != jsonEncode(shownGrid)) return 'resume: clues changed';
        if (p2.snapshotSubmit()[first[0]][first[1]] < 1) return 'resume: drawn line was lost';
        return null;
      };
      break;
    default:
      final p = Provider.of<TrihexProvider>(ctx, listen: false);
      if (!p.puzzle.cluesCarved) return 'new game: trihex clues were not carved';
      shownGrid = [for (final r in p.puzzle.hexClue) List<int>.of(r)];
      final triIds = List<int>.of(p.puzzle.triangleIds);
      final triClues = [for (final id in triIds) p.puzzle.triClue[id]!];
      shownGrid = [...shownGrid, triClues];
      graph = trihexGraph(n, n);
      final e0 = p.puzzle.activeEdges.first;
      drawAndSave = () async {
        await tester.runAsync(() => p.updateEdge(e0, 1));
        await tester.runAsync(() => p.saveProgress());
      };
      verifyResumed = (c) async {
        final p2 = Provider.of<TrihexProvider>(c, listen: false);
        final grid = [
          for (final r in p2.puzzle.hexClue) List<int>.of(r),
          [for (final id in triIds) p2.puzzle.triClue[id]!],
        ];
        if (jsonEncode(grid) != jsonEncode(shownGrid)) return 'resume: clues changed';
        if ((p2.edgeState[e0] ?? 0) < 1) return 'resume: drawn line was lost';
        return null;
      };
  }

  flatClues = [for (final r in shownGrid) ...r];
  final int sol = await tester.runAsync(() async =>
          GraphLogicSolver(graph, flatClues).countSolutions(cap: 2, nodeLimit: 3000000)) ??
      -1;
  final int shown = flatClues.where((v) => v >= 0).length;
  log('board ${ms}ms, shown ${(shown * 100 / flatClues.length).toStringAsFixed(1)}%, '
      'solutions ${solutionsLabel(sol)}');
  if (sol == 2) return 'new game: puzzle has more than one solution';
  if (sol == 0) return 'new game: puzzle has no solution';

  // --- 선 하나 긋고 저장 → 화면 닫기 → 이어하기
  await drawAndSave();
  await tester.pumpWidget(const SizedBox());
  await realWait(tester, 300);
  await tester.pumpWidget(testApp(scene(true)));
  if (await waitForBoard(tester, box) < 0) return 'resume: board did not appear';
  final String? resumed =
      await verifyResumed(tester.element(find.byType(box).first));
  await tester.pumpWidget(const SizedBox());
  await realWait(tester, 300);
  return resumed;
}

/// 육각형 행이 0.02px 넘치는 기존 레이아웃 경고(puzzleType 에도 있음)는 점검
/// 실패로 세지 않고 한 번만 기록한다.
void ignoreKnownOverflow(WidgetTester tester, void Function(String) note) {
  final orig = FlutterError.onError;
  bool noted = false;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) {
      if (!noted) {
        noted = true;
        note('known layout warning (ignored): ${d.exceptionAsString().split('\n').first}');
      }
      return;
    }
    orig?.call(d);
  };
  addTearDown(() => FlutterError.onError = orig);
}
