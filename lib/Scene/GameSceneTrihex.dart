// ignore_for_file: file_names
import '../ads/hint_ad_service.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:slitherlink_project/l10n/app_localizations.dart';

import '../MakePuzzle/SlitherlinkGenerator.dart' show Difficulty;
import '../MakePuzzle/TrihexGenerator.dart';
import '../Platform/ExtractData.dart'
  if (dart.library.html) '../Platform/ExtractDataWeb.dart';
import '../ThemeColor.dart';
import '../User/UserInfo.dart';
import '../provider/TrihexProvider.dart';
import '../provider/auto_solve_dispatcher.dart';
import '../widgets/PuzzleAppBar.dart';
import '../widgets/TrihexBox.dart';

/// Step 2 scene: appbar / zoom / bookmark plumbing copied from
/// GameSceneHexagon, body swapped for the single-canvas TrihexBox.
/// Cell rules and chain colouring still arrive in step 3 — this scene
/// only handles loading, taps via the box, and saving progress.
/// 퍼즐 생성 직후 자동풀기 검증(안 풀리면 재생성)을 켤지 여부.
/// 사용자 요청으로 비활성화됨 — true 로 바꾸면 다시 매 생성마다 검증한다.
bool _verifyOnGenerate = false;

class GameSceneTrihex extends StatefulWidget {
  final bool isContinue;
  final String loadKey;

  const GameSceneTrihex({
    super.key,
    required this.isContinue,
    required this.loadKey,
  });

  @override
  GameStateTrihex createState() => GameStateTrihex();
}

class GameStateTrihex extends State<GameSceneTrihex>
    with WidgetsBindingObserver {
  late TrihexProvider _provider;

  bool _isGenerating = false;
  String _generationStatus = '';
  String _debugPuzzleInfo = '';

  late TransformationController _transformationController;
  double _zoomSlider = 1.0;
  bool _suppressZoomSync = false;
  Map<String, Color> settingColor = ThemeColor().getColor();
  bool showAppbar = true;

  final List<String> _labelState = ["save", "save", "save"];

  @override
  void initState() {
    super.initState();
    _provider = TrihexProvider(
      isContinue: widget.isContinue,
      context: context,
      loadKey: widget.loadKey,
    );
    _initLabelState();
    _loadPuzzle();


    _transformationController = TransformationController();
    _transformationController.addListener(_syncZoom);
    WidgetsBinding.instance.addObserver(this);
  }

  void _syncZoom() {
    if (_suppressZoomSync) return;
    final s = _transformationController.value.getMaxScaleOnAxis();
    if ((s - _zoomSlider).abs() > 0.001) {
      if (mounted) setState(() => _zoomSlider = s.clamp(0.3, 2.0));
    }
  }

  void _applyZoom(double newScale) {
    newScale = newScale.clamp(0.3, 2.0);
    final old = _transformationController.value.clone();
    final oldScale = old.getMaxScaleOnAxis();
    if (oldScale == 0) return;
    final factor = newScale / oldScale;
    final size = MediaQuery.of(context).size;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final updated = Matrix4.identity()
      ..translateByDouble(cx, cy, 0, 1)
      ..scaleByDouble(factor, factor, factor, 1)
      ..translateByDouble(-cx, -cy, 0, 1)
      ..multiply(old);
    _suppressZoomSync = true;
    _transformationController.value = updated;
    _suppressZoomSync = false;
    setState(() => _zoomSlider = newScale);
  }

  /// Pan (without zoom) so that [p] — given in InteractiveViewer-child
  /// coordinates — sits at the centre of the available body area. Used by
  /// the hint button so the freshly-flashed edge is on-screen.
  void _panToCanvasPoint(Offset p) {
    if (!mounted) return;
    final size = MediaQuery.of(context).size;
    final ah = size.height - kToolbarHeight - 56;
    final old = _transformationController.value.clone();
    final s = old.getMaxScaleOnAxis();
    if (s == 0) return;
    final tx = size.width / 2 - s * p.dx;
    final ty = ah / 2 - s * p.dy;
    final m = Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(s, s, s, 1);
    _suppressZoomSync = true;
    _transformationController.value = m;
    _suppressZoomSync = false;
  }

  @override
  void dispose() {
    _transformationController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused) {
      _provider.saveProgress();
    }
  }

  void _loadPuzzle() async {
    List<String> tokens = widget.loadKey.split("_");

    List<List<int>> answer;
    List<List<int>> submit;

    if (widget.isContinue) {
      answer = await _loadSavedPuzzle(widget.loadKey);
      // Stale Continue entry: the answer key was wiped (e.g. by a previous
      // build whose Splash.clearKeys allowlist didn't preserve this puzzle
      // type). Drop the entry and pop so the user isn't stuck on a blank screen.
      if (answer.isEmpty) {
        UserInfo.clearPuzzle(widget.loadKey);
        if (mounted && Navigator.canPop(context)) Navigator.of(context).pop();
        return;
      }
      submit = await _loadSavedPuzzle("${widget.loadKey}_continue");
    } else {
      if (mounted) {
        setState(() {
        _isGenerating = true;
        _generationStatus = '20%';
      });
      }

      List<String> sizeParts = tokens[2].split("x");
      int genRows = int.parse(sizeParts[0]);
      int genCols = int.parse(sizeParts[1]);

      answer = await compute(_generateIsolate, {
        'rows': genRows,
        'cols': genCols,
        'difficulty': tokens.length >= 4 ? tokens[3] : "normal",
      });

      if (mounted) setState(() => _generationStatus = '90%');

      // Empty submit; provider treats this as a fresh board.
      submit = [];

      final prefs = ExtractData();
      await prefs.saveDataToLocal(widget.loadKey, jsonEncode(answer));
    }

    if (!mounted) return;

    int puzzleHash = 0;
    for (var row in answer) {
      for (var v in row) {
        puzzleHash = (puzzleHash * 31 + v) & 0x7FFFFFFF;
      }
    }
    int activeEdges = 0;
    if (answer.length >= 5) {
      for (final v in answer[4]) {
        if (v == 1) activeEdges++;
      }
    }
    if (answer.length >= 6) {
      for (final v in answer[5]) {
        if (v == 1) activeEdges++;
      }
    }
    _debugPuzzleInfo = 'Hash: $puzzleHash | Edges: $activeEdges';

    final List<String> diffTokens = widget.loadKey.split("_");
    final String diffStr2 =
        diffTokens.length >= 4 ? diffTokens[3] : "normal";
    _provider.setAnswer(answer);
    _provider.setSubmit(submit);
    _provider.setDifficulty(diffStr2);
    _provider.init();

    // 백그라운드 검증: 생성된 퍼즐이 자동풀기(추측+백트래킹 완전탐색)로 실제
    // 풀리는지 확인하고, 안 풀리면 풀리는 퍼즐이 나올 때까지 재생성한다.
    if (_verifyOnGenerate && !widget.isContinue) {
      final List<String> sp = tokens[2].split("x");
      final int gRows = int.parse(sp[0]);
      final int gCols = int.parse(sp[1]);
      int attempts = 0;
      const int maxAttempts = 25;
      while (mounted && attempts < maxAttempts) {
        attempts++;
        if (mounted) {
          setState(() {
            _isGenerating = true;
            _generationStatus = '검증 중';
          });
        }
        await Future.delayed(const Duration(milliseconds: 16));
        if (await _provider.canAutoSolve()) break;
        if (mounted) setState(() => _generationStatus = '재생성 중');
        answer = await compute(_generateIsolate, {
          'rows': gRows,
          'cols': gCols,
          'difficulty': diffStr2,
        });
        submit = [];
        final prefs = ExtractData();
        await prefs.saveDataToLocal(widget.loadKey, jsonEncode(answer));
        _provider.setAnswer(answer);
        _provider.setSubmit(submit);
        _provider.setDifficulty(diffStr2);
        _provider.init();
      }
    }

    if (mounted) {
      setState(() {
      _generationStatus = '100%';
      _isGenerating = false;
    });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => _fitToScreen());
  }

  Future<List<List<int>>> _loadSavedPuzzle(String key) async {
    final prefs = ExtractData();
    String? data = await prefs.getDataFromLocal(key);
    if (data != null) {
      List<dynamic> decoded = jsonDecode(data);
      return decoded
          .map((row) => (row as List).map((v) => v as int).toList())
          .toList();
    }
    return [];
  }

  /// compute() 진입점: 정답이 하나뿐인 단서 배치까지 만든 퍼즐을 저장 형식으로
  /// 돌려준다. 단서 배치는 저장 형식 안에 들어 있어(header 의 표시값 1) 이어하기도
  /// 그대로 복원된다. 표시값이 없는 옛 저장본은 provider 가 예전 방식으로 가린다.
  static List<List<int>> _generateIsolate(Map<String, dynamic> params) {
    final int rows = params['rows'];
    final int cols = params['cols'];
    final generator = TrihexGenerator(rows, cols);
    final puzzle = generator.generate(
        difficulty: Difficulty.fromName(params['difficulty'] as String?));
    return puzzle.toAnswerFormat(generator);
  }

  void _fitToScreen() {
    if (!mounted) return;
    final size = MediaQuery.of(context).size;

    // Mirror _TrihexLayout.build: cellSize = 30, w = R * sqrt(3).
    const double R = TrihexBox.cellSize;
    const double w = R * 1.7320508;
    const double padding = R;

    final double puzzleWidth =
        padding * 2 + w * _provider.cols + w / 2 + 40;
    final double puzzleHeight =
        padding * 2 + R * 1.5 * _provider.rows + R * 0.5 + 40;

    double availH = size.height - kToolbarHeight - 56;
    double scaleX = size.width / puzzleWidth;
    double scaleY = availH / puzzleHeight;
    double fit = (scaleX < scaleY ? scaleX : scaleY).clamp(0.3, 4.0);

    double dx = (size.width - puzzleWidth * fit) / 2;
    double dy = (availH - puzzleHeight * fit) / 2;
    if (dx < 0) dx = 0;
    if (dy < 0) dy = 0;

    _transformationController.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(fit, fit, fit, 1);
  }

  Future<bool> _onWillPop() async {
    if (!_isGenerating) {
      await _provider.saveProgress();
    }
    return true;
  }

  Future<void> _initLabelState() async {
    final prefs = ExtractData();
    for (int i = 0; i < PuzzleAppBar.colorNames.length; i++) {
      final key = "${widget.loadKey}_${PuzzleAppBar.colorNames[i]}";
      if (await prefs.containsKey(key)) {
        _labelState[i] = "load";
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveBookmark(int idx) async {
    final color = PuzzleAppBar.colorNames[idx];
    final key = "${widget.loadKey}_$color";
    final prefs = ExtractData();
    final snapshot = _provider.snapshotSubmit();
    await prefs.saveDataToLocal(key, jsonEncode(snapshot));
    setState(() => _labelState[idx] = "load");
  }

  Future<void> _loadBookmark(int idx) async {
    final color = PuzzleAppBar.colorNames[idx];
    final key = "${widget.loadKey}_$color";
    final prefs = ExtractData();
    final raw = await prefs.getDataFromLocal(key);
    if (raw == null) return;
    final List<dynamic> decoded = jsonDecode(raw.toString());
    final List<List<int>> saved = decoded
        .map<List<int>>(
            (row) => (row as List).map<int>((v) => v as int).toList())
        .toList();
    await _provider.applyBookmarkSubmit(saved);
  }

  Future<void> _clearBookmark(int idx) async {
    final color = PuzzleAppBar.colorNames[idx];
    final key = "${widget.loadKey}_$color";
    final prefs = ExtractData();
    if (await prefs.containsKey(key)) {
      await prefs.removeKey(key);
    }
    setState(() => _labelState[idx] = "save");
  }

  Future<void> _onExit() async {
    if (!_isGenerating) {
      await _provider.saveProgress();
    }
    if (mounted && Navigator.canPop(context)) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _onNewGame() async {
    await _provider.removeHintLine();
    final prefs = ExtractData();
    for (final suffix in ["", "_continue"]) {
      final k = "${widget.loadKey}$suffix";
      if (await prefs.containsKey(k)) {
        await prefs.removeKey(k);
      }
    }
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => GameSceneTrihex(
          isContinue: false,
          loadKey: widget.loadKey,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final screenSize = MediaQuery.of(context).size;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) async {
        if (didPop) return;
        final bool shouldPop = await _onWillPop();
        if (shouldPop && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: ChangeNotifierProvider(
        create: (_) => _provider,
        child: Consumer<TrihexProvider>(
          builder: (context, provider, child) {
            return Scaffold(
              appBar: !showAppbar || loc == null
                  ? null
                  : PuzzleAppBar.build(
                      context: context,
                      appbarColor: settingColor["appBar"]!,
                      iconColor: settingColor["appIcon"]!,
                      appLocalizations: loc,
                      labelState: _labelState,
                      onExit: () async {
                        await _onExit();
                      },
                      onRestart: () => provider.restart(),
                      onNewGame: () async {
                        await _onNewGame();
                      },
                      onHint: () async {
                        if (!await HintAdService.instance.showRewardedForHint()) return;
                        if (!context.mounted) return;
                        await provider.showHint(context);
                        final p = provider.getHintCanvasPos();
                        if (p != null) _panToCanvasPoint(p);
                      },
                      onSaveBookmark: _saveBookmark,
                      onLoadBookmark: _loadBookmark,
                      onClearBookmark: _clearBookmark,
                      onAutoSolve: () {
                        // 사각형/삼각형/육각형/Trihex 공용 박싱 디스패처.
                        runAutoSolve(provider);
                      },
                    ),
              body: Stack(
                children: [
                  Container(
                    color: settingColor["background"],
                    child: _isGenerating
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const CircularProgressIndicator(strokeWidth: 3),
                                const SizedBox(height: 24),
                                Text(_generationStatus,
                                    style: TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.bold,
                                        color: settingColor["number"] ??
                                            Colors.white)),
                                const SizedBox(height: 8),
                                Text('Generating puzzle...',
                                    style: TextStyle(
                                        fontSize: 14,
                                        color:
                                            (settingColor["number"] ?? Colors.white)
                                                .withValues(alpha: 0.6))),
                              ],
                            ),
                          )
                        : InteractiveViewer(
                            transformationController: _transformationController,
                            minScale: 0.3,
                            maxScale: 2.0,
                            boundaryMargin: EdgeInsets.symmetric(
                              horizontal: screenSize.width * 0.5,
                              vertical: screenSize.height * 0.5,
                            ),
                            constrained: false,
                            child: const Padding(
                              padding: EdgeInsets.all(20),
                              child: TrihexBox(),
                            ),
                          ),
                  ),
                  if (UserInfo.isDebug && _debugPuzzleInfo.isNotEmpty)
                    Positioned(
                      top: 10,
                      left: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        color: Colors.black54,
                        child: Text(_debugPuzzleInfo,
                            style: const TextStyle(
                                color: Colors.yellow, fontSize: 11)),
                      ),
                    ),
                  Positioned(
                    width: 70,
                    height: 70,
                    left: UserInfo.getButtonAlignment()
                        ? 20
                        : screenSize.width - 90,
                    bottom: 110,
                    child: ElevatedButton(
                      onPressed: () => provider.undo(),
                      child: const Icon(Icons.undo),
                    ),
                  ),
                  Positioned(
                    width: 70,
                    height: 70,
                    left: UserInfo.getButtonAlignment()
                        ? 20
                        : screenSize.width - 90,
                    bottom: 20,
                    child: ElevatedButton(
                      onPressed: () => provider.redo(),
                      child: const Icon(Icons.redo),
                    ),
                  ),
                  Positioned(
                    width: 40,
                    height: 220,
                    left: UserInfo.getButtonAlignment()
                        ? 20
                        : screenSize.width - 60,
                    bottom: 290,
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: Slider(
                        min: 0.3,
                        max: 2.0,
                        value: _zoomSlider.clamp(0.3, 2.0),
                        onChanged: (v) => _applyZoom(v),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
