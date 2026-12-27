// ignore_for_file: file_names
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:slitherlink_project/l10n/app_localizations.dart';

import '../MakePuzzle/PuzzleCache.dart';
import '../MakePuzzle/clue_store.dart';
import '../MakePuzzle/unique_clues.dart';
import '../MakePuzzle/ReadSquare.dart';
import '../MakePuzzle/SlitherlinkGenerator.dart';
import '../ThemeColor.dart';
import '../User/UserInfo.dart';
import '../provider/SquareProvider.dart';
import '../widgets/GameUI.dart';
import 'package:slitherlink_project/dev_log.dart';

/// 퍼즐 생성 직후 자동풀기 검증(안 풀리면 재생성)을 켤지 여부.
/// 사용자 요청으로 비활성화됨 — true 로 바꾸면 다시 매 생성마다 검증한다.
bool _verifyOnGenerate = false;

class GameSceneSquare extends StatefulWidget {
  //to access to parameter with Navigator push, variable should be final
  final bool isContinue;
  final String loadKey;
  final bool testMode;
  final bool forceNewPuzzle;

  const GameSceneSquare({
    super.key, required this.isContinue, required this.loadKey, this.testMode = false, this.forceNewPuzzle = false,
  });

  @override
  GameStateSquare createState() => GameStateSquare();
}

enum DisplayType {
  smallLand,
  smallPortrait,
  bigLand,
  bigPortrait,
}

class GameStateSquare extends State<GameSceneSquare> with WidgetsBindingObserver {
  ///ONLY-DEBUG variables
  bool extractData = false;
  final FocusNode _focusNode = FocusNode();
  bool useKeyInput = false;
  ///ONLY-DEBUG variables

  //provider for using setState in other class
  late SquareProvider _provider;
  late ReadSquare readSquare;

  GameStateSquare({this.isContinue = false, this.loadKey = ""});

  //check complete puzzle;
  bool isComplete = false;
  bool isContinue = false;
  String loadKey = "";
  late List<List<int>> answer;
  late List<List<int>> submit;

  //UI
  late Size screenSize;
  late String appbarMode;
  bool showAppbar = true;
  GameUI? uiNullable;
  late GameUI ui;
  Map<String, Color> settingColor = ThemeColor().getColor();
  late DisplayType displayType;

  //puzzle generation state
  bool _isGenerating = false;
  String _generationStatus = '';
  String _debugPuzzleInfo = '';

  //for moving interactive Viewer
  late TransformationController _transformationController;

  void debugSetting() {
    extractData = UserInfo.debugMode["enable_extract"]!;
    useKeyInput = UserInfo.debugMode["use_KeyInput"]!;
  }

  @override
  void initState() {
    debugSetting();

    isContinue = widget.isContinue;
    appbarMode = UserInfo.getAppbarMode();
    _focusNode.requestFocus();

    //devLog("GameSceneStateSquareProvider is start, isContinue : ${widget.isContinue}");
    super.initState();
    _provider = SquareProvider(isContinue: isContinue, context: context, gameStateSquare: this, loadKey: widget.loadKey);
    readSquare = ReadSquare(squareProvider: _provider, context: context);
    loadPuzzle();


    _transformationController = TransformationController();
    _transformationController.addListener(_syncZoomFromController);
    WidgetsBinding.instance.addObserver(this);
  }

  double _zoomSlider = 1.0;
  bool _suppressZoomSync = false;

  void _syncZoomFromController() {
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
  /// the hint button so the freshly-flashed line is on-screen.
  void panToCanvasPoint(Offset p) {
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
    // 타이머 취소
    _transformationController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void loadPuzzle() async {
    isComplete = false;
    List<String> tokens = widget.loadKey.split("_");
    bool isGenerate = tokens.length >= 3 && tokens[1] == "generate";
    final String diff = tokens.length >= 4 ? tokens[3] : "normal";
    final double ratio = Difficulty.fromName(diff).hintRatio;

    // 이번 판에 보여 줄 단서 배치 (숨김 -1). null 이면 예전 방식으로 가린다
    // (정답 하나짜리 생성 이전의 이어하기 저장본, 테스트 퍼즐 등).
    List<List<int>>? clue;

    //load test answer
    if(widget.testMode && tokens.length > 3 && tokens[3].compareTo("test") == 0) {
      answer = await readSquare.loadPuzzle(widget.loadKey);
      submit = List.generate(answer.length, (row) =>
          List.filled(answer[row].length, 0),
      );
    }
    else if(widget.isContinue) {
      answer = await readSquare.loadPuzzle(widget.loadKey);
      submit = await readSquare.loadPuzzle("${widget.loadKey}_continue");
      clue = await ClueStore.load(widget.loadKey);
    }
    else if (isGenerate) {
      List<String> sizeParts = tokens[2].split("x");
      int genRows = int.parse(sizeParts[0]);
      int genCols = int.parse(sizeParts[1]);

      if (mounted) {
        setState(() {
          _isGenerating = true;
          _generationStatus = '0%';
        });
      }

      // Try cache first for instant loading (skip cache if forceNewPuzzle)
      List<List<int>>? cached;
      if (!widget.forceNewPuzzle) {
        cached = await PuzzleCache.instance.getPuzzle(genRows, genCols);
      }

      if (cached != null) {
        if (mounted) setState(() => _generationStatus = '30%');
        // 캐시는 정답 고리만 들고 있으므로 단서 배치는 여기서 만든다.
        clue = await compute(_carveSquareIsolate, {
          'answer': cached,
          'ratio': ratio,
        });
        if (clue != null) answer = cached;
      }

      if (clue == null) {
        if (mounted) setState(() => _generationStatus = '20%');
        // Run heavy generation in a separate isolate
        final gen = await compute(_generateUniqueIsolate, {
          'rows': genRows,
          'cols': genCols,
          'ratio': ratio,
        });
        answer = gen.answer;
        clue = gen.clue;
      }

      if (mounted) setState(() => _generationStatus = '90%');

      submit = List.generate(answer.length, (row) =>
          List.filled(answer[row].length, 0),
      );

      // 생성된 퍼즐 정답과 단서 배치를 저장 (이어하기 시 복원용)
      await readSquare.saveAnswer(widget.loadKey, answer);
      await ClueStore.save(widget.loadKey, clue);
      // 중복 방지를 위해 해시를 seen 집합에 등록
      await PuzzleCache.instance.markPuzzleSeen(answer);
    }
    else {
      answer = await readSquare.loadPuzzle(widget.loadKey);
      submit = List.generate(answer.length, (row) =>
          List.filled(answer[row].length, 0),
      );
      // 미리 만든 퍼즐(정답 고정)도 정답 하나짜리 단서 배치를 만든다. 이 고리로는
      // 안 되면 예전 방식으로 가린다.
      if (answer.isNotEmpty) {
        clue = await compute(_carveSquareIsolate, {
          'answer': answer,
          'ratio': ratio,
        });
      }
      await ClueStore.save(widget.loadKey, clue);
    }

    if (!mounted) return;

    // Debug: compute puzzle hash to verify uniqueness
    int puzzleHash = 0;
    for (int i = 0; i < answer.length; i++) {
      for (int j = 0; j < answer[i].length; j++) {
        puzzleHash = (puzzleHash * 31 + answer[i][j]) & 0x7FFFFFFF;
      }
    }
    int activeEdges = 0;
    for (var row in answer) {
      for (var v in row) {
        if (v == 1) activeEdges++;
      }
    }
    _debugPuzzleInfo = 'Hash: $puzzleHash | Edges: $activeEdges | Force: ${widget.forceNewPuzzle}';
    if (kDebugMode) {
      devLog('PUZZLE DEBUG: $_debugPuzzleInfo | Key: ${widget.loadKey}');
    }

    _provider.setAnswer(answer);
    _provider.setSubmit(submit);
    _provider.setDifficulty(diff);
    _provider.setClue(clue);
    _provider.init();
    _provider.setGameField(this);

    // 백그라운드 검증: 생성된 퍼즐이 자동풀기(추측+백트래킹 완전탐색)로 실제
    // 풀리는지 확인하고, 안 풀리면 풀리는 퍼즐이 나올 때까지 재생성한다.
    // 완전탐색 솔버라 정상 보드는 거의 항상 첫 시도에 통과한다.
    if (_verifyOnGenerate && isGenerate) {
      final List<String> sp = tokens[2].split("x");
      final int gRows = int.parse(sp[0]);
      final int gCols = int.parse(sp[1]);
      int attempts = 0;
      const int maxAttempts = 25;
      bool regenerated = false;
      while (mounted && attempts < maxAttempts) {
        attempts++;
        if (mounted) {
          setState(() {
            _isGenerating = true;
            _generationStatus = '검증 중';
          });
        }
        // "검증 중" 오버레이가 먼저 그려지도록 한 프레임 양보.
        await Future.delayed(const Duration(milliseconds: 16));
        if (await _provider.canAutoSolve()) break;
        regenerated = true;
        if (mounted) setState(() => _generationStatus = '재생성 중');
        final gen = await compute(_generateUniqueIsolate, {
          'rows': gRows,
          'cols': gCols,
          'ratio': ratio,
        });
        answer = gen.answer;
        clue = gen.clue;
        submit = List.generate(
            answer.length, (row) => List.filled(answer[row].length, 0));
        _provider.setAnswer(answer);
        _provider.setSubmit(submit);
        _provider.setDifficulty(diff);
        _provider.setClue(clue);
        _provider.init();
      }
      if (regenerated) {
        await readSquare.saveAnswer(widget.loadKey, answer);
        await ClueStore.save(widget.loadKey, clue);
        await PuzzleCache.instance.markPuzzleSeen(answer);
      }
    }

    if (mounted) {
      setState(() {
        _generationStatus = '100%';
        _isGenerating = false;
      });
    }

    // Auto-fit puzzle to screen after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fitPuzzleToScreen();
    });
  }

  /// compute() 진입점: 새 고리를 만들고 정답이 하나뿐인 단서 배치를 붙인다.
  /// 단서를 전부 보여도 논리로 안 풀리는 고리는 버리고 다시 만든다.
  static ({List<List<int>> answer, List<List<int>>? clue}) _generateUniqueIsolate(
      Map<String, dynamic> params) {
    final int rows = params['rows'];
    final int cols = params['cols'];
    final double ratio = params['ratio'];
    List<List<int>> answer = const [];
    for (int attempt = 0; attempt < 30; attempt++) {
      answer = SlitherlinkGenerator(rows, cols).generateSolution().toEdgeFormat();
      final clue = carveSquareClues(answer, ratio, budget: kClueCarveBudget);
      if (clue != null) return (answer: answer, clue: clue);
    }
    // 거의 일어나지 않지만, 끝내 못 만들면 예전 방식으로 가린다.
    return (answer: answer, clue: null);
  }

  /// compute() 진입점: 주어진 정답(캐시·미리 만든 퍼즐)에 단서 배치를 만든다.
  static List<List<int>>? _carveSquareIsolate(Map<String, dynamic> params) {
    return carveSquareClues(
      (params['answer'] as List).map((r) => (r as List).cast<int>()).toList(),
      params['ratio'] as double,
      budget: kClueCarveBudget,
    );
  }

  void _fitPuzzleToScreen() {
    if (!mounted) return;
    final size = MediaQuery.of(context).size;

    // SquareBox dimensions:
    // Each cell: box(50) + rightLine(10) + gap(2.5) + dot(5) = 67.5px wide
    // First column adds: leftLine(10) extra
    // Each cell: box(50) + bottomLine(10) + dot(5) = 65px tall
    // First row adds: topLine(10) + dot(5) + gap(2.5) = 17.5px extra
    const double cellWidth = 67.5;
    const double cellHeight = 65.0;
    const double firstColExtra = 10.0;
    const double firstRowExtra = 17.5;
    const double viewPadding = 40.0;

    int cols = answer.isNotEmpty ? answer[0].length : 1;
    int rows = answer.isNotEmpty ? answer.length ~/ 2 : 1;

    double puzzleWidth = cols * cellWidth + firstColExtra + viewPadding;
    double puzzleHeight = rows * cellHeight + firstRowExtra + viewPadding;

    double availableWidth = size.width;
    double availableHeight = size.height - kToolbarHeight - 56; // appbar + status bar

    double scaleX = availableWidth / puzzleWidth;
    double scaleY = availableHeight / puzzleHeight;
    double fitScale = scaleX < scaleY ? scaleX : scaleY;

    // Clamp to reasonable range
    if (fitScale < 0.3) fitScale = 0.3;
    if (fitScale > 4.0) fitScale = 4.0;

    // Center the puzzle
    double scaledWidth = puzzleWidth * fitScale;
    double scaledHeight = puzzleHeight * fitScale;
    double dx = (size.width - scaledWidth) / 2;
    double dy = (availableHeight - scaledHeight) / 2;
    if (dx < 0) dx = 0;
    if (dy < 0) dy = 0;

    final matrix = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(fitScale, fitScale, fitScale, 1);
    _transformationController.value = matrix;
  }

  Future<bool> _onWillPop() async {
    if (_isGenerating) {
      // During generation, just go back without saving
      return true;
    }
    if(uiNullable != null) {
      await ui.exitGame();
    }
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused) {
      // 앱이 백그라운드로 전환될 때 실행할 메소드 호출
      ui.pauseGame();
      //devLog("앱이 백그라운드로 이동했습니다.");
    }
  }

  @override
  Widget build(BuildContext context) {
    if(uiNullable == null) {
      uiNullable = GameUI(squareProvider: _provider, context: context, appLocalizations: AppLocalizations.of(context)!);
      ui = uiNullable!;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) async {
        if (didPop) return;
        final bool shouldPop = await _onWillPop();
        if (shouldPop && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: ChangeNotifierProvider( // ChangeNotifierProvider 사용
        create: (context) => _provider, //ChangeNotifier class
        child: Consumer<SquareProvider>(
          builder: (context, provider, child) {
            screenSize = MediaQuery.of(context).size;
            ui.setScreenSize(screenSize);
            _provider = provider;

            return Scaffold(
              appBar: !showAppbar ? null : ui.getGameAppBar(context, settingColor["appBar"]!, settingColor["appIcon"]!),
              body: KeyboardListener(
                focusNode: _focusNode,
                onKeyEvent: (KeyEvent event) {
                  if(!useKeyInput) {
                    return;
                  }
                  if (event is KeyDownEvent) {
                    //apply answer to field
                    if (event.logicalKey == LogicalKeyboardKey.keyA) {
                      setState(() {
                        _provider.loadLabel(answer);
                      });
                    }
                    //clear puzzle
                    else if (event.logicalKey == LogicalKeyboardKey.keyF) {
                      setState(() {
                        _provider.showComplete(context);
                      });
                    }
                    //print submit
                    else if (event.logicalKey == LogicalKeyboardKey.keyP) {
                      setState(() {
                        _provider.readSubmit();
                      });
                    }
                  }
                },
                child: GestureDetector(
                  onTap: () {
                    setState(() {
                      if(appbarMode.compareTo("fixed") != 0) {
                        showAppbar = !showAppbar;
                      }
                    });
                  },
                  child: AbsorbPointer(
                    absorbing: isComplete,
                    child: Stack(
                      children: [
                        Container(
                          color: settingColor["background"],
                          child: _isGenerating
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const CircularProgressIndicator(
                                      strokeWidth: 3,
                                    ),
                                    const SizedBox(height: 24),
                                    Text(
                                      _generationStatus,
                                      style: TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.bold,
                                        color: settingColor["number"] ?? Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Generating puzzle...',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: (settingColor["number"] ?? Colors.white).withValues(alpha: 0.6),
                                      ),
                                    ),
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
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 20),
                              child: Column(
                                children: _provider.getSquareField().isNotEmpty
                                    ? _provider.getSquareField()
                                    : [
                                      SizedBox(
                                        width: screenSize.width,
                                        height: screenSize.height,
                                        child: const Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [CircularProgressIndicator()],
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Debug: puzzle hash overlay
                        if (UserInfo.isDebug && _debugPuzzleInfo.isNotEmpty)
                          Positioned(
                            top: 10,
                            left: 10,
                            right: 10,
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              color: Colors.black54,
                              child: Text(
                                _debugPuzzleInfo,
                                style: const TextStyle(color: Colors.yellow, fontSize: 11),
                              ),
                            ),
                          ),
                        Positioned(
                          width: 70,
                          height: 70,
                          left: UserInfo.getButtonAlignment() ? 20
                              : ui.getScreenSize().width - 90, //margin
                          bottom: 110,
                          child: ElevatedButton(
                            onPressed: () async {
                              await _provider.undo();
                            },
                            child: const Icon(Icons.undo),
                          ),
                        ),
                        Positioned(
                          width: 70,
                          height: 70,
                          left: UserInfo.getButtonAlignment() ? 20
                              : ui.getScreenSize().width - 90, //margin
                          bottom: 20,
                          child: ElevatedButton(
                            onPressed: () async {
                              await _provider.redo();
                            },
                            child: const Icon(Icons.redo),
                          ),
                        ),
                        // One-handed zoom slider (vertical)
                        Positioned(
                          width: 40,
                          height: 220,
                          left: UserInfo.getButtonAlignment() ? 20
                              : ui.getScreenSize().width - 60,
                          bottom: 290,
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 4,
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                              ),
                              child: Slider(
                                min: 0.3,
                                max: 2.0,
                                value: _zoomSlider,
                                onChanged: (v) => _applyZoom(v),
                              ),
                            ),
                          ),
                        ),
                        if(extractData)
                          Positioned(
                            width: 70,
                            height: 70,
                            left: UserInfo.getButtonAlignment() ? 20
                                : ui.getScreenSize().width - 90, //margin
                            bottom: 200,
                            child: ElevatedButton(
                              onPressed: () async {
                                await _provider.extractData();
                              },
                              child: const Icon(Icons.upload_rounded),
                            ),
                          ),
                        if (_provider.showSolverBanner)
                          Positioned(
                            top: 12,
                            left: 12,
                            right: 12,
                            child: _buildSolverBanner(context, _provider),
                          ),
                      ],
                    )
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  double boxSize = 50;
  double scale = 1.6;

  ///item => [row, col, dir, `isWrongSubmit : bool`]
  ///
  ///item => [vertical, horizontal]
  List<double> getHintPos(List<dynamic> item) {
    return [0.0, 0.0];

    /*
    //[vertical, horizontal]
    List<int> hintCount = _provider.getResolutionCount();

    //한 화면에 보이는 아이템의 최대 개수
    //[vertical, horizontal]
    List<int> inScreen = [
      screenSize.height ~/ (boxSize * scale),
      screenSize.width ~/ (boxSize * scale)
    ];

    //landscape small
    if(screenSize.width > screenSize.height && screenSize.height <= 600) {
      inScreen = [inScreen[0] - 2, inScreen[1] - 2];
      displayType = DisplayType.smallLand;
    }
    //portrait small
    else if(screenSize.width < screenSize.height && screenSize.width <= 400) {
      inScreen = [inScreen[0] - 2, inScreen[1] - 2];
      displayType = DisplayType.smallPortrait;
    }
    //landscape big ok
    else if(screenSize.width > screenSize.height && screenSize.height > 600) {
      inScreen = [inScreen[0] - 2, inScreen[1] - 2];
      displayType = DisplayType.bigLand;
    }
    //portrait big (default)
    else if((screenSize.width < screenSize.height && screenSize.width > 400) || true) {
      inScreen = [inScreen[1] - 3, inScreen[0] - 5];
      displayType = DisplayType.bigPortrait;
    }
    devLog("inScreen : $inScreen, $displayType");

    int row = int.parse(item[0].toString());
    int col = int.parse(item[1].toString());

    double xPos = 0, yPos = 0;

    //find xPos
    if(col < inScreen[1] / 2) {
      xPos = 0;
    }
    else if(col > hintCount[0] - inScreen[0] / 2) {
      xPos = -(hintCount[1] - inScreen[1]) * boxSize;
      devLog("in xPos");
    }
    else {
      xPos = -col * boxSize;
    }

    //find yPos
    if(row < inScreen[0] / 2) {
      yPos = 0;
    }
    else if(row > hintCount[1] - inScreen[1] / 2) {
      yPos = -(hintCount[0] - inScreen[0]) * boxSize;
    }
    else {
      yPos = -row * boxSize;
    }

    return [xPos, yPos];
     */
  }

  /// Auto-solver 의 상태 배너.
  /// - 솔버 실행 중: spinner + 현재 status + "Stop" 버튼 (cancelSolver)
  /// - 솔버 종료 (done 외): 최종 status 텍스트 + "OK" 버튼 (dismissSolverNotice).
  ///   사용자가 OK 누르기 전까지 유지돼 "솔버가 풀지 못해 보드를 복원했다" 를
  ///   알린다. 보드는 이미 pre-solver 시점으로 롤백된 상태.
  Widget _buildSolverBanner(BuildContext context, SquareProvider provider) {
    final l10n = AppLocalizations.of(context);
    final bool isRunning = provider.isSolverRunning;
    final String statusKey = provider.solverStatus.isEmpty
        ? 'solver_running'
        : provider.solverStatus;
    final String statusText = l10n?.translate(statusKey) ?? statusKey;
    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            if (isRunning) ...[
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                statusText,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: isRunning
                  ? provider.cancelSolver
                  : provider.dismissSolverNotice,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Text(isRunning
                  ? (l10n?.translate('solver_cancel') ?? 'Stop')
                  : (l10n?.translate('solver_ok') ?? 'OK')),
            ),
          ],
        ),
      ),
    );
  }

  ///move to position in "InteractiveViewer"
  Future<void> moveTo(List<double> pos, double scale) async {
    final matrix4 = Matrix4.identity()
      //..translateByDouble(-screenSize.width / 2, -screenSize.height / 2, 0, 1)
      ..scaleByDouble(1, 1, 1, 1);
    _transformationController.value = matrix4;
  }
}

/*
* [0,0] 좌상, [-screenSize.width * 1.2, 0] 우상, [0, -screenSize.height * 0.4] 좌하
(1280, 752) => (-770, -440) 태블릿 가로
(800, 1232) => (-1250, 0) 태블릿 세로

(726, 360) => (-1350, -770) 스마트폰 가로
(360, 752) => (-1700, -400) 스마트폰 세로

(960, 961) => (-1150, -200) 웹 화면 절반
screenSize => translate()
* */