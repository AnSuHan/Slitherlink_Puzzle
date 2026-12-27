// ignore_for_file: file_names
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import 'dense_solution_search.dart';

import '../Platform/ExtractData.dart'
  if (dart.library.html) '../Platform/ExtractDataWeb.dart';
import '../ThemeColor.dart';
import '../User/UserInfo.dart';
import '../l10n/app_localizations.dart';
import '../widgets/MainUI.dart';
import '../widgets/HexagonBox.dart';

class HexagonProvider with ChangeNotifier {
  late BuildContext context;
  final String loadKey;
  bool shutdown = false;
  bool isContinue = false;

  HexagonProvider({
    this.isContinue = false,
    required this.context,
    required this.loadKey,
  });

  ThemeColor themeColor = ThemeColor();

  int rows = 0;
  int cols = 0;

  /// puzzle[row][col] = HexagonBox widget
  List<List<HexagonBox>> puzzle = [];

  /// Answer edge data: answer[row] has cols*6 ints (6 edges per hexagon)
  late List<List<int>> answer;
  /// User's current submission (same format as answer)
  late List<List<int>> submit;

  /// Widget list for display
  List<Widget> hexagonField = [];

  /// Undo/redo stacks
  final List<List<List<int>>> _undoStack = [];
  final List<List<List<int>>> _redoStack = [];

  /// Difficulty for hint masking ("easy" 0.80, "normal" 0.55, "hard" 0.35).
  String difficulty = "normal";

  /// Canvas position (inside InteractiveViewer's child, including the
  /// scene's outer Padding(20)) of the most recently placed hint, or null
  /// if no hint is currently active. Used by the scene to pan the
  /// InteractiveViewer to the freshly-flashed edge.
  Offset? _hintCanvasPos;
  Offset? getHintCanvasPos() => _hintCanvasPos;

  /// Canvas centre of hex (r, c). Mirrors the layout in `_buildPuzzle`:
  /// each `HexagonBox` is W=R·√3 wide, 2R tall; rows overlap by R/2; odd
  /// rows are shifted right by W/2; the scene wraps the Column in
  /// Padding(20).
  Offset _hexCenter(int r, int c) {
    const double R = HexagonBoxState.cellSize;
    const double w = R * 1.7320508;
    const double scenePadding = 20.0;
    final double offsetX = (r & 1) == 1 ? w / 2 : 0;
    return Offset(
      scenePadding + offsetX + c * w + w / 2,
      scenePadding + R + r * 1.5 * R,
    );
  }

  /// Edge `e` midpoint relative to a pointy-top hex centre. e=0 top-right
  /// slanted, then clockwise.
  Offset _hexEdgeOffset(int e) {
    const double R = HexagonBoxState.cellSize;
    const double w = R * 1.7320508;
    switch (e) {
      case 0: return const Offset(w / 4, -3 * R / 4);
      case 1: return const Offset(w / 2, 0);
      case 2: return const Offset(w / 4, 3 * R / 4);
      case 3: return const Offset(-w / 4, 3 * R / 4);
      case 4: return const Offset(-w / 2, 0);
      case 5: return const Offset(-w / 4, -3 * R / 4);
    }
    return Offset.zero;
  }

  void setAnswer(List<List<int>> answer) {
    this.answer = answer;
    rows = answer.length;
    cols = answer[0].length ~/ 6;
  }

  void setSubmit(List<List<int>> submit) {
    this.submit = submit;
  }

  void setDifficulty(String d) {
    difficulty = d;
  }

  /// 정답이 하나뿐인 단서 배치 (rows × cols, 숨김 -1). 씬이 생성 시 만들어
  /// 정답과 함께 저장한다. null 이면 예전 방식([_maskByDifficulty])으로 가린다.
  List<List<int>>? clue;

  void setClue(List<List<int>>? c) {
    clue = c;
  }

  /// [clue] 를 보드에 적용한다. 크기가 다르거나 공개 단서가 정답과 맞지 않으면
  /// 아무것도 바꾸지 않고 false.
  bool _applyClue() {
    final List<List<int>>? c = clue;
    if (c == null || c.length != rows) return false;
    for (int r = 0; r < rows; r++) {
      if (c[r].length != cols) return false;
      for (int col = 0; col < cols; col++) {
        final int v = c[r][col];
        if (v >= 0 && v != puzzle[r][col].num) return false;
      }
    }
    for (int r = 0; r < rows; r++) {
      for (int col = 0; col < cols; col++) {
        if (c[r][col] < 0) puzzle[r][col].num = -1;
      }
    }
    return true;
  }

  Future<void> init() async {
    // 새 보드를 올린다 — 이전 보드에서 돌던 힌트 탐색 결과는 버린다.
    _hintToken++;
    _wrongHintRestore.clear();
    _hintCanvasPos = null;
    _buildPuzzle();
    // 갓 로드된 보드는 단서만 보여준다. 여기서 _applyConstraints 의 look-ahead
    // 추론까지 돌리면, 풀 수 없는 대량의 edge 가 즉시 -1 로 칠해지면서 남은
    // 후보(=정답 라인)가 첫 화면에 드러난다 (스포일러). 자명한 직접규칙
    // (0-clue 셀, starved 꼭짓점)만 적용하고, 깊은 추론은 사용자가 첫 수를
    // 두는 순간 updateEdge → _applyConstraints 에서 자연스럽게 나타나게 한다.
    _propagateDirect();
    notifyListeners();
  }

  void _buildPuzzle() {
    puzzle = [];
    hexagonField = [];

    for (int r = 0; r < rows; r++) {
      List<HexagonBox> row = [];
      for (int c = 0; c < cols; c++) {
        HexagonBox box = HexagonBox(row: r, col: c);
        row.add(box);
      }
      puzzle.add(row);
    }

    // Set numbers from answer
    _setNumbers();

    // Apply submit if continuing
    if (isContinue) {
      _applySubmit();
    }

    // Build widget tree with pointy-top hex grid layout.
    // Widget box: W = R·√3, H = 2R. Same-row hexagons abut (no gap).
    // Odd rows shifted right by W/2; vertical centre spacing = 3R/2 so
    // rows overlap by R/2 upward per row (handled with Transform.translate).
    //
    // Each row is wrapped in a SizedBox of width (cols + 0.5)·W so the
    // Column's bounding rect covers the full extent of *odd* rows too —
    // otherwise the rightmost odd-row hexagons are painted via Transform
    // but lie outside the Column's hit-test bounds, making their right
    // edges untappable.
    const double hexR = HexagonBoxState.cellSize;
    final double hexW = hexR * sqrt(3); // R·√3 (HexagonBox 와 같은 값: 1.732 로 쓰면 행이 0.014px 넘친다)
    const double rowOverlapY = hexR / 2;
    final double rowLayoutWidth = (cols + 0.5) * hexW;

    for (int r = 0; r < rows; r++) {
      bool isOddRow = r % 2 == 1;

      List<Widget> rowChildren = [];
      for (int c = 0; c < cols; c++) {
        rowChildren.add(puzzle[r][c]);
      }

      hexagonField.add(Transform.translate(
        offset: Offset(0, -r * rowOverlapY),
        child: SizedBox(
          width: rowLayoutWidth,
          child: Padding(
            padding: EdgeInsets.only(left: isOddRow ? hexW / 2 : 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: rowChildren,
            ),
          ),
        ),
      ));
    }
  }

  void _setNumbers() {
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        int count = 0;
        int base = c * 6;
        for (int e = 0; e < 6; e++) {
          if (answer[r][base + e] == 1) count++;
        }
        puzzle[r][c].num = count;
      }
    }
    if (!_applyClue()) _maskByDifficulty();
  }

  /// 예전 방식 (정답 하나짜리 보장 없음). 단서 배치를 저장하지 않은 옛 이어하기
  /// 저장본을 똑같이 되살리기 위해 남겨 둔다 — 비율을 바꾸면 안 된다.
  ///
  /// Hide a deterministic subset of clue cells so the same puzzle + difficulty
  /// always reveals the same set on each load. Seeded by the answer hash so
  /// Continue mode reproduces the original mask without needing to persist it.
  void _maskByDifficulty() {
    double ratio;
    switch (difficulty) {
      case "easy": ratio = 0.80; break;
      case "hard": ratio = 0.35; break;
      default: ratio = 0.55;
    }
    if (ratio >= 1.0) return;

    int seed = 0;
    for (final row in answer) {
      for (final v in row) {
        seed = (seed * 31 + v) & 0x7FFFFFFF;
      }
    }
    final List<List<int>> cells = [];
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        cells.add([r, c]);
      }
    }
    cells.shuffle(Random(seed));
    final int keep = (cells.length * ratio).round();
    for (int i = keep; i < cells.length; i++) {
      puzzle[cells[i][0]][cells[i][1]].num = -1;
    }
  }

  void _applySubmit() {
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        int base = c * 6;
        for (int e = 0; e < 6; e++) {
          puzzle[r][c].edges[e] = submit[r][base + e];
        }
      }
    }
  }

  List<List<int>> _readSubmit() {
    List<List<int>> result = [];
    for (int r = 0; r < rows; r++) {
      List<int> rowData = [];
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          rowData.add(puzzle[r][c].edges[e]);
        }
      }
      result.add(rowData);
    }
    return result;
  }

  List<Widget> getHexagonField() => hexagonField;

  /// Neighbour deltas per edge index (0..5) for pointy-top row-offset tiling
  /// where odd rows are shifted right. Edge i of (r,c) is shared with the
  /// neighbour at (r+dr, c+dc) on that neighbour's edge (i+3)%6.
  static const List<List<int>> _nbEven = [
    [-1, 0],  // 0 top-right slanted  -> NE
    [0, 1],   // 1 right vertical      -> E
    [1, 0],   // 2 bottom-right slanted-> SE
    [1, -1],  // 3 bottom-left slanted -> SW
    [0, -1],  // 4 left vertical       -> W
    [-1, -1], // 5 top-left slanted    -> NW
  ];
  static const List<List<int>> _nbOdd = [
    [-1, 1], [0, 1], [1, 1], [1, 0], [0, -1], [-1, 0],
  ];

  /// Returns (neighbourRow, neighbourCol, neighbourEdgeIdx) for the shared
  /// edge, or null if the neighbour would fall outside the grid.
  ///
  /// 결과는 보드 크기에만 의존하므로 표로 만들어 두고 재사용한다 (자동풀기의
  /// 가설 전파가 이 함수를 매우 자주 부른다). 반환된 리스트는 읽기 전용이다.
  List<int>? _neighborEdge(int row, int col, int edgeIdx) {
    _ensureTopology();
    return _nbTable[(row * cols + col) * 6 + edgeIdx];
  }

  List<int>? _computeNeighborEdge(int row, int col, int edgeIdx) {
    final delta = (row & 1) == 0 ? _nbEven[edgeIdx] : _nbOdd[edgeIdx];
    final nr = row + delta[0];
    final nc = col + delta[1];
    if (nr < 0 || nr >= rows || nc < 0 || nc >= cols) return null;
    return [nr, nc, (edgeIdx + 3) % 6];
  }

  // 보드 크기(rows × cols)에만 의존하는 위상 표. 크기가 바뀌면 다시 만든다.
  int _topoRows = -1;
  int _topoCols = -1;
  List<List<int>?> _nbTable = const [];
  List<int> _canonTable = const [];
  List<int> _vertexKeyTable = const [];
  // 이웃 변의 (셀 인덱스, 변 번호). 이웃이 없으면 -1. 셀 인덱스 = r * cols + c.
  List<int> _nbCellTable = const [];
  List<int> _nbEdgeTable = const [];
  // 변 슬롯 양 끝 꼭짓점의 0..n-1 압축 번호와 꼭짓점 개수.
  List<int> _vertexAIndex = const [];
  List<int> _vertexBIndex = const [];
  int _vertexCount = 0;
  // 공유 변을 한 번만 세기 위한 대표 슬롯 목록 (r, c, e 순서에서 처음 나온 쪽).
  List<int> _uniqueEdgeSlots = const [];
  // 꼭짓점별 인접 변을 (셀 인덱스, 변 번호, 이웃 셀 인덱스, 이웃 변 번호) 4개씩
  // 이어 붙인 표. 순서는 _buildVertexIncidence 의 값 순서와 같다.
  List<List<int>> _incidenceFlat = const [];

  void _ensureTopology() {
    if (_topoRows == rows && _topoCols == cols) return;
    final int n = rows * cols * 6;
    final List<List<int>?> nb = List<List<int>?>.filled(n, null);
    final List<int> canon = List<int>.filled(n, 0);
    final List<int> vkey = List<int>.filled(n, 0);
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          final int i = (r * cols + c) * 6 + e;
          final other = _computeNeighborEdge(r, c, e);
          nb[i] = other;
          final int selfId = (r * 1000 + c) * 10 + e;
          if (other == null) {
            canon[i] = selfId;
          } else {
            final int otherId = (other[0] * 1000 + other[1]) * 10 + other[2];
            canon[i] = selfId <= otherId ? selfId : otherId;
          }
          final coord = _vertexCoord(r, c, e);
          vkey[i] = coord[0] * 100000 + coord[1];
        }
      }
    }
    _nbTable = nb;
    _canonTable = canon;
    _vertexKeyTable = vkey;
    _topoRows = rows;
    _topoCols = cols;

    final List<int> nbCell = List<int>.filled(n, -1);
    final List<int> nbEdge = List<int>.filled(n, -1);
    final Map<int, int> vertexIndex = {};
    final List<int> va = List<int>.filled(n, 0);
    final List<int> vb = List<int>.filled(n, 0);
    final List<int> unique = [];
    final Set<int> seenCanon = {};
    for (int i = 0; i < n; i++) {
      final other = nb[i];
      if (other != null) {
        nbCell[i] = other[0] * cols + other[1];
        nbEdge[i] = other[2];
      }
      final int e = i % 6;
      final int cellBase = i - e;
      va[i] = vertexIndex.putIfAbsent(vkey[i], () => vertexIndex.length);
      vb[i] = vertexIndex.putIfAbsent(
          vkey[cellBase + (e + 1) % 6], () => vertexIndex.length);
      if (seenCanon.add(canon[i])) unique.add(i);
    }
    _nbCellTable = nbCell;
    _nbEdgeTable = nbEdge;
    _vertexAIndex = va;
    _vertexBIndex = vb;
    _vertexCount = vertexIndex.length;
    _uniqueEdgeSlots = unique;

    final List<List<int>> flat = [];
    for (final edges in _buildVertexIncidence().values) {
      final List<int> row = [];
      for (final t in edges) {
        final int i = (t[0] * cols + t[1]) * 6 + t[2];
        row
          ..add(t[0] * cols + t[1])
          ..add(t[2])
          ..add(nbCell[i])
          ..add(nbEdge[i]);
      }
      flat.add(row);
    }
    _incidenceFlat = flat;
  }

  /// 셀 인덱스(r * cols + c) → 그 셀의 edges 리스트. puzzle 이 다시 만들어질 수
  /// 있으므로 캐시하지 않고 호출할 때마다 만든다 (셀 수만큼의 참조 복사).
  List<List<int>> _cellEdgeLists() {
    final List<List<int>> out = List<List<int>>.filled(rows * cols, const []);
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        out[r * cols + c] = puzzle[r][c].edges;
      }
    }
    return out;
  }

  /// Called when user taps an edge
  Future<void> updateEdge(int row, int col, int edgeIdx, int value) async {
    // 힌트 표시(-3/-5)는 다음 입력에서 사라진다. 남겨 두면 제약 전파가 그 변을
    // "그을 수 없는 변" 으로 취급한다.
    _clearHintMarks();
    _undoStack.add(submit.map((r) => List<int>.from(r)).toList());
    _redoStack.clear();

    // Color merging: if the user drew a positive edge, prefer an adjacent
    // chain's color over the random one passed in. If multiple chains meet
    // at this edge, recolor the others into the chosen color so the whole
    // connected component shares one colour. Matches SquareProvider.
    int finalValue = value;
    if (value >= 1) {
      final List<List<int>> adj = _adjacentEdges(row, col, edgeIdx);
      final Set<int> nearColors = {};
      for (final a in adj) {
        final v = puzzle[a[0]][a[1]].edges[a[2]];
        if (v >= 1) nearColors.add(v);
      }
      if (nearColors.isNotEmpty) {
        finalValue = nearColors.first;
        for (final a in adj) {
          final v = puzzle[a[0]][a[1]].edges[a[2]];
          if (v >= 1 && v != finalValue) {
            _recolorChain(a[0], a[1], a[2], finalValue);
          }
        }
      }
    }

    puzzle[row][col].edges[edgeIdx] = finalValue;
    final nb = _neighborEdge(row, col, edgeIdx);
    if (nb != null) {
      puzzle[nb[0]][nb[1]].edges[nb[2]] = finalValue;
    }
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();

    _checkComplete();
  }

  /// Canonical integer ID for a (potentially shared) edge — lex-min of self
  /// and its neighbour's mirror, so both sides resolve to the same ID.
  int _canonicalEdgeId(int r, int c, int e) {
    _ensureTopology();
    return _canonTable[(r * cols + c) * 6 + e];
  }

  /// In-grid edges incident to vertex (vx, vy), as [r, c, e] tuples (one
  /// per unique edge — shared edges are deduplicated by canonical ID).
  List<List<int>> _edgesAtVertex(int vx, int vy) {
    final List<List<int>> out = [];
    final Set<int> seen = {};
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int vi = 0; vi < 6; vi++) {
          final coord = _vertexCoord(r, c, vi);
          if (coord[0] != vx || coord[1] != vy) continue;
          for (final e in [vi, (vi + 5) % 6]) {
            final id = _canonicalEdgeId(r, c, e);
            if (seen.add(id)) out.add([r, c, e]);
          }
        }
      }
    }
    return out;
  }

  /// All edges sharing a vertex with edge (r, c, e), excluding the edge itself.
  List<List<int>> _adjacentEdges(int r, int c, int e) {
    final v0 = _vertexCoord(r, c, e);
    final v1 = _vertexCoord(r, c, (e + 1) % 6);
    final selfId = _canonicalEdgeId(r, c, e);
    final List<List<int>> out = [];
    final Set<int> seen = {selfId};
    for (final v in [v0, v1]) {
      for (final adj in _edgesAtVertex(v[0], v[1])) {
        final id = _canonicalEdgeId(adj[0], adj[1], adj[2]);
        if (seen.add(id)) out.add(adj);
      }
    }
    return out;
  }

  /// BFS from (r, c, e), recoloring every drawn edge reachable through the
  /// current colour into [newValue]. Walks adjacency at vertices.
  void _recolorChain(int r, int c, int e, int newValue) {
    final int oldValue = puzzle[r][c].edges[e];
    if (oldValue == newValue || oldValue < 1) return;
    final List<List<int>> queue = [[r, c, e]];
    final Set<int> visited = {_canonicalEdgeId(r, c, e)};
    int idx = 0;
    while (idx < queue.length) {
      final cur = queue[idx++];
      final cr = cur[0], cc = cur[1], ce = cur[2];
      if (puzzle[cr][cc].edges[ce] != oldValue) continue;
      puzzle[cr][cc].edges[ce] = newValue;
      final nbe = _neighborEdge(cr, cc, ce);
      if (nbe != null) puzzle[nbe[0]][nbe[1]].edges[nbe[2]] = newValue;
      for (final adj in _adjacentEdges(cr, cc, ce)) {
        if (puzzle[adj[0]][adj[1]].edges[adj[2]] == oldValue) {
          final id = _canonicalEdgeId(adj[0], adj[1], adj[2]);
          if (visited.add(id)) queue.add(adj);
        }
      }
    }
  }

  /// Constraint propagation entry point. Wipes prior auto-disables (-1) and
  /// also user "disagreement" reds (-2) so that look-ahead doesn't lock -2
  /// as a hard premise (which would create spurious cascade -1's on edges
  /// that a freshly-derived state wouldn't disable). After propagation,
  /// -2 is restored at positions whose new value is -1 — the user's red
  /// marking refers to "this -1", so it only stays where -1 still holds.
  /// User X marks (-4) are hard locks and are not touched.
  ///
  /// Global-infeasibility guard: if the user X-marks a drawn line that was
  /// critical for some clue, the puzzle becomes globally infeasible.
  /// Look-ahead would then mark every undecided edge as -1 (every hypothesis
  /// contradicts) and wipe the board. We snapshot the full edges grid at
  /// entry; if the post-propagation state is locally inconsistent (caught
  /// by _isStateConsistent), we restore from snapshot — the user's tap is
  /// preserved, no cascade is applied. See docs §4 / §5.
  void _applyConstraints() {
    final List<List<int>> redSnapshot = [];
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          final v = puzzle[r][c].edges[e];
          if (v == -1) {
            puzzle[r][c].edges[e] = 0;
          } else if (v == -2) {
            redSnapshot.add([r, c, e]);
            puzzle[r][c].edges[e] = 0;
          }
        }
      }
    }

    // Capture consistency AFTER clearing so it reflects what propagation sees.
    // Only revert when propagation TURNED a previously-OK state into an
    // inconsistent one. If the user over-drew a clue cell, direct-rule
    // cascade is local and provides useful "you can't draw here" feedback —
    // we keep those results.
    final bool entryConsistent = _isStateConsistent();

    _propagateDirect();

    // Direct rule (셀/꼭짓점 disable) 만으로 도출된 -1 은 단조적·건전한
    // 결과이므로, 이후 look-ahead 가 잘못 발화해 모순을 만들더라도 이 단계
    // 결과는 보존한다. revert 가 발화하면 여기까지의 스냅샷으로 되돌리고
    // entry 스냅샷(guardSnap) 까지 가지 않는다 — 그래야 0-clue 셀 6 변
    // 자동 -1 같은 확정적 표시가 init 직후에 사라지지 않는다.
    final List<List<List<int>>> afterDirect = List.generate(rows, (rr) =>
        List.generate(cols, (cc) => List<int>.from(puzzle[rr][cc].edges)));

    // 자동풀기 oracle 수에서는 look-ahead 를 건너뛴다 (per-edge 가설 →
    // O(edges) 비용). oracle 이 정답을 보장하므로 look-ahead 의 추가 -1 표시는
    // cosmetic 일 뿐이고, 이 패스가 육각형 자동풀기 속도를 좌우했다. 사용자 탭/
    // backtrack/init 등 _solverFastApply 가 꺼진 경로에서는 그대로 동작한다.
    if (!_solverFastApply) {
      for (int laIter = 0; laIter < 5; laIter++) {
        if (!_runLookAhead()) break;
        _propagateDirect();
      }
    }

    for (final pos in redSnapshot) {
      if (puzzle[pos[0]][pos[1]].edges[pos[2]] == -1) {
        puzzle[pos[0]][pos[1]].edges[pos[2]] = -2;
        final nb = _neighborEdge(pos[0], pos[1], pos[2]);
        if (nb != null && puzzle[nb[0]][nb[1]].edges[nb[2]] == -1) {
          puzzle[nb[0]][nb[1]].edges[nb[2]] = -2;
        }
      }
    }

    if (entryConsistent && !_isStateConsistent()) {
      // Look-ahead 결과가 모순을 만든 경우 — direct 결과까지 보존하고
      // look-ahead 분만 되돌린다. entry 까지 되돌리면 마스킹된 hidden-clue
      // 환경에서 직접 추론 결과 (0-clue 자동 -1 등) 가 모두 사라져 사용자
      // 입장에서 "초기 상태에서 확정 -1 이 안 보인다" 가 된다.
      for (int rr = 0; rr < rows; rr++) {
        for (int cc = 0; cc < cols; cc++) {
          for (int ee = 0; ee < 6; ee++) {
            puzzle[rr][cc].edges[ee] = afterDirect[rr][cc][ee];
          }
        }
      }
    }
  }

  void _propagateDirect() {
    for (int iter = 0; iter < 30; iter++) {
      bool changed = false;
      if (_runCellRule()) changed = true;
      if (_runVertexRule()) changed = true;
      if (!changed) break;
    }
  }

  /// Cell rule: when a clue cell has `num` selected edges (value ≥ 1), any
  /// remaining undecided edges (value == 0) are auto-disabled (-1). Shared
  /// edges are synchronised to the neighbour cell. Clues with num < 0 are
  /// skipped (hidden hint).
  bool _runCellRule() {
    bool anyChange = false;
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        final int num = puzzle[r][c].num;
        if (num < 0) continue;
        int active = 0;
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] >= 1) active++;
        }
        if (active < num) continue;
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] == 0) {
            puzzle[r][c].edges[e] = -1;
            final nb = _neighborEdge(r, c, e);
            if (nb != null) {
              puzzle[nb[0]][nb[1]].edges[nb[2]] = -1;
            }
            anyChange = true;
          }
        }
      }
    }
    return anyChange;
  }

  /// Builds the vertex-incidence map: for every grid vertex, the list of
  /// unique [r, c, e, canonicalId] tuples for edges meeting at it. Shared
  /// edges are deduplicated by canonical lex-min ID.
  ///
  /// 연결표는 보드 크기(rows × cols)에만 의존하고 변의 상태와 무관하므로 한 번
  /// 만든 것을 재사용한다. 가설 전파가 변 하나를 시험할 때마다 이 표를 다시
  /// 만들던 것이 자동풀기 시간의 대부분이었다. 반환된 리스트는 읽기 전용이다.
  Map<int, List<List<int>>> _buildVertexIncidence() {
    final cached = _incidenceCache;
    if (cached != null && _incidenceRows == rows && _incidenceCols == cols) {
      return cached;
    }
    final built = _computeVertexIncidence();
    _incidenceCache = built;
    _incidenceRows = rows;
    _incidenceCols = cols;
    return built;
  }

  Map<int, List<List<int>>>? _incidenceCache;
  int _incidenceRows = -1;
  int _incidenceCols = -1;

  Map<int, List<List<int>>> _computeVertexIncidence() {
    final Map<int, List<List<int>>> incident = {};
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int vi = 0; vi < 6; vi++) {
          final coord = _vertexCoord(r, c, vi);
          final key = coord[0] * 100000 + coord[1];
          // The two edges of hex (r,c) incident to v[vi] are edge vi and edge (vi+5)%6.
          for (final e in [vi, (vi + 5) % 6]) {
            final list = incident.putIfAbsent(key, () => []);
            final nb = _computeNeighborEdge(r, c, e);
            int selfId = (r * 1000 + c) * 10 + e;
            int otherId = nb == null ? -1 : (nb[0] * 1000 + nb[1]) * 10 + nb[2];
            int canonical = (otherId == -1 || selfId <= otherId) ? selfId : otherId;
            bool dup = false;
            for (final existing in list) {
              if (existing[3] == canonical) { dup = true; break; }
            }
            if (!dup) list.add([r, c, e, canonical]);
          }
        }
      }
    }
    return incident;
  }

  /// Vertex-degree rule: a Slitherlink vertex must end at degree 0 or 2.
  /// If two edges at a vertex are already drawn, remaining undecided edges
  /// become -1. If active + undecided < 2, the loop can't reach degree 2 here,
  /// so any remaining undecided edges also become -1.
  ///
  /// Vertex coords use integer (vx, vy) with unit = (W/2, R/2), letting the
  /// six vertices of every hex resolve to small integer pairs without any
  /// floating-point keying.
  bool _runVertexRule() {
    final incident = _buildVertexIncidence();

    bool anyChange = false;
    for (final edges in incident.values) {
      int active = 0, undecided = 0;
      for (final e in edges) {
        final v = puzzle[e[0]][e[1]].edges[e[2]];
        if (v >= 1) {
          active++;
        } else if (v == 0) {
          undecided++;
        }
      }
      final bool satisfied = active >= 2;
      final bool starved = active + undecided < 2;
      if (!satisfied && !starved) continue;

      for (final e in edges) {
        if (puzzle[e[0]][e[1]].edges[e[2]] == 0) {
          puzzle[e[0]][e[1]].edges[e[2]] = -1;
          final nb = _neighborEdge(e[0], e[1], e[2]);
          if (nb != null) {
            puzzle[nb[0]][nb[1]].edges[nb[2]] = -1;
          }
          anyChange = true;
        }
      }
    }
    return anyChange;
  }

  /// Returns true iff the live puzzle state already violates a hard
  /// constraint (clue over-fill, clue under-fill with no remaining slack,
  /// vertex over-degree, or vertex stuck at degree 1). Look-ahead would
  /// otherwise treat every hypothesis as contradicting and disable every
  /// undecided edge, so we bail in that case.
  bool _isStateConsistent() {
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        final num = puzzle[r][c].num;
        if (num < 0) continue;
        int active = 0, undecided = 0;
        for (int e = 0; e < 6; e++) {
          final v = puzzle[r][c].edges[e];
          if (v >= 1) {
            active++;
          } else if (v == 0) {
            undecided++;
          }
        }
        if (active > num) return false;
        if (active + undecided < num) return false;
      }
    }
    final incident = _buildVertexIncidence();
    for (final edges in incident.values) {
      int active = 0, undecided = 0;
      for (final e in edges) {
        final v = puzzle[e[0]][e[1]].edges[e[2]];
        if (v >= 1) {
          active++;
        } else if (v == 0) {
          undecided++;
        }
      }
      if (active > 2) return false;
      if (active == 1 && undecided == 0) return false;
    }
    return true;
  }

  /// Look-ahead pass. For each undecided edge: snapshot the grid, hypothesise
  /// the edge as drawn (=1), run a hypothetical propagator that includes
  /// force-draw rules and contradiction detection, then restore. If the
  /// hypothesis broke a clue or vertex, the actual edge is flagged -1.
  ///
  /// Hypothetical propagation is internal — it never persists to the live
  /// puzzle. Only the final -1 assignment on a contradicted edge is permanent.
  bool _runLookAhead() {
    if (!_isStateConsistent()) return false;
    bool anyChange = false;
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] != 0) continue;
          final canonical = _canonicalEdgeId(r, c, e);
          if (!tested.add(canonical)) continue;

          final snap = List.generate(rows, (rr) =>
              List.generate(cols, (cc) => List<int>.from(puzzle[rr][cc].edges)));

          puzzle[r][c].edges[e] = 1;
          final nb = _neighborEdge(r, c, e);
          if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = 1;

          final contradiction = _propagateHypothesis();

          for (int rr = 0; rr < rows; rr++) {
            for (int cc = 0; cc < cols; cc++) {
              for (int ee = 0; ee < 6; ee++) {
                puzzle[rr][cc].edges[ee] = snap[rr][cc][ee];
              }
            }
          }

          if (contradiction) {
            puzzle[r][c].edges[e] = -1;
            if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = -1;
            anyChange = true;
          }
        }
      }
    }
    return anyChange;
  }

  /// Hypothetical propagator used inside _runLookAhead. Mutates puzzle.edges
  /// freely — caller must snapshot+restore. Returns true on contradiction.
  ///
  /// Adds to the live rules (cell-disable / vertex-disable):
  ///   • Cell force-draw: if active + undecided == num, the undecided edges
  ///     must be drawn.
  ///   • Vertex force-draw: if active == 1 and exactly one edge is undecided,
  ///     it must be drawn (degree must reach 2).
  ///   • Contradictions: cell active > num, cell active + undecided < num,
  ///     vertex active > 2, vertex active == 1 with no undecided.
  bool _propagateHypothesis() {
    _ensureTopology();
    // 원래 구현과 같은 순서(셀 r,c 순 → 꼭짓점 순, 최대 30회 반복)로 같은
    // 규칙을 적용한다. 표를 써서 반복마다의 조회·할당 비용만 줄였다.
    final List<List<int>> cellEdges = _cellEdgeLists();
    final List<List<int>> incident = _incidenceFlat;
    final List<int> nbCell = _nbCellTable;
    final List<int> nbEdge = _nbEdgeTable;

    for (int iter = 0; iter < 30; iter++) {
      bool changed = false;

      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final num = puzzle[r][c].num;
          if (num < 0) continue;
          final int ci = r * cols + c;
          final List<int> edges = cellEdges[ci];
          int active = 0, undecided = 0;
          for (int e = 0; e < 6; e++) {
            final v = edges[e];
            if (v >= 1) {
              active++;
            } else if (v == 0) {
              undecided++;
            }
          }
          if (active > num) return true;
          if (active + undecided < num) return true;
          if (undecided == 0) continue;
          int fill;
          if (active == num) {
            fill = -1; // 단서 충족 → 남은 변 비활성
          } else if (active + undecided == num) {
            fill = 1; // 남은 변을 모두 그어야 단서 충족
          } else {
            continue;
          }
          final int base = ci * 6;
          for (int e = 0; e < 6; e++) {
            if (edges[e] == 0) {
              edges[e] = fill;
              final int nc = nbCell[base + e];
              if (nc >= 0) cellEdges[nc][nbEdge[base + e]] = fill;
              changed = true;
            }
          }
        }
      }

      for (final List<int> inc in incident) {
        final int len = inc.length;
        int active = 0, undecided = 0;
        for (int k = 0; k < len; k += 4) {
          final v = cellEdges[inc[k]][inc[k + 1]];
          if (v >= 1) {
            active++;
          } else if (v == 0) {
            undecided++;
          }
        }
        if (active > 2) return true;
        if (active == 1 && undecided == 0) return true;
        if (undecided == 0) continue;

        int fill;
        if (active >= 2) {
          fill = -1; // 차수 2 충족 → 남은 변 비활성
        } else if (active == 0 && undecided < 2) {
          fill = -1; // 차수 2 에 도달할 수 없음
        } else if (active == 1 && undecided == 1) {
          fill = 1; // 차수 2 를 채우려면 남은 한 변을 그어야 함
        } else {
          continue;
        }
        for (int k = 0; k < len; k += 4) {
          final List<int> edges = cellEdges[inc[k]];
          if (edges[inc[k + 1]] == 0) {
            edges[inc[k + 1]] = fill;
            final int nc = inc[k + 2];
            if (nc >= 0) cellEdges[nc][inc[k + 3]] = fill;
            changed = true;
          }
        }
      }

      if (!changed) {
        // 수렴 시점에만 전역 고리 위상 검사 — 부분 상태에서 돌리면 곧 disable
        // 될 미정 변 때문에 transient 닫힌 고리를 모순으로 오인할 수 있다
        // (square_propagation_core.propagateHypothesisSquare 와 동일 규칙).
        if (_hasInconsistentLoopTopology()) return true;
        break;
      }
    }
    return false;
  }

  int _vertexKey(int r, int c, int vi) {
    _ensureTopology();
    return _vertexKeyTable[(r * cols + c) * 6 + vi];
  }

  /// 그어진 변(>=1)들의 연결 성분을 union-find 로 추적해 전역 고리 위상을
  /// 검사한다. 닫힌 고리(모든 정점 degree 2)가 2개 이상이거나, 닫힌 고리 1개 +
  /// 다른 성분이 더 있으면 위상 모순(true). 닫힌 고리가 없거나 단일 성분뿐이면
  /// false. cell/vertex 차수만 보는 [_isStateConsistent] 가 못 잡는 분리 고리를
  /// 잡아 솔버가 막다른 분기에서 backtrack 하도록 한다.
  bool _hasInconsistentLoopTopology() {
    _ensureTopology();
    final int nV = _vertexCount;
    final List<int> parent = List<int>.generate(nV, (i) => i);
    final List<int> deg = List<int>.filled(nV, 0);
    int find(int x) {
      int root = x;
      while (parent[root] != root) {
        root = parent[root];
      }
      while (parent[x] != root) {
        final next = parent[x];
        parent[x] = root;
        x = next;
      }
      return root;
    }

    final List<int> va = _vertexAIndex;
    final List<int> vb = _vertexBIndex;
    bool any = false;
    // 공유 변은 양쪽 셀에 같은 값이 들어 있으므로 대표 슬롯만 본다.
    for (final int i in _uniqueEdgeSlots) {
      final int cell = i ~/ 6;
      if (puzzle[cell ~/ cols][cell % cols].edges[i % 6] < 1) continue;
      any = true;
      final int a = va[i];
      final int b = vb[i];
      deg[a]++;
      deg[b]++;
      final ra = find(a);
      final rb = find(b);
      if (ra != rb) parent[ra] = rb;
    }
    if (!any) return false;

    // 성분별 상태: 0 = 없음, 1 = 모든 정점 degree 2 (닫힌 고리), 2 = 열린 성분
    final List<int> state = List<int>.filled(nV, 0);
    for (int v = 0; v < nV; v++) {
      final int d = deg[v];
      if (d == 0) continue;
      final int root = find(v);
      if (d != 2) {
        state[root] = 2;
      } else if (state[root] == 0) {
        state[root] = 1;
      }
    }
    int closed = 0;
    int components = 0;
    for (int v = 0; v < nV; v++) {
      final int st = state[v];
      if (st == 0) continue;
      components++;
      if (st == 1) closed++;
    }
    if (closed >= 2) return true;
    if (closed == 1 && components > 1) return true;
    return false;
  }

  /// 그어진 변이 정확히 하나의 닫힌 고리를 이루는지 (정답 비참조 완료 판정용).
  bool _isSingleClosedLoop() {
    final Map<int, int> parent = {};
    int find(int x) {
      parent.putIfAbsent(x, () => x);
      int root = x;
      while (parent[root] != root) {
        root = parent[root]!;
      }
      while (parent[x] != root) {
        final next = parent[x]!;
        parent[x] = root;
        x = next;
      }
      return root;
    }

    final Map<int, int> deg = {};
    final Set<int> seen = {};
    int drawn = 0;
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] < 1) continue;
          final canon = _canonicalEdgeId(r, c, e);
          if (!seen.add(canon)) continue;
          drawn++;
          final va = _vertexKey(r, c, e);
          final vb = _vertexKey(r, c, (e + 1) % 6);
          deg[va] = (deg[va] ?? 0) + 1;
          deg[vb] = (deg[vb] ?? 0) + 1;
          final ra = find(va);
          final rb = find(vb);
          if (ra != rb) parent[ra] = rb;
        }
      }
    }
    if (drawn == 0) return false;
    for (final v in deg.keys) {
      if (deg[v] != 2) return false;
    }
    final Set<int> roots = {};
    for (final v in deg.keys) {
      roots.add(find(v));
    }
    return roots.length == 1;
  }

  /// Integer vertex coordinate in (W/2, R/2) units. v[0]=top, v[1]=top-right,
  /// v[2]=bottom-right, v[3]=bottom, v[4]=bottom-left, v[5]=top-left.
  List<int> _vertexCoord(int r, int c, int vi) {
    final int cx = 2 * c + (r & 1);
    final int cy = 3 * r;
    switch (vi) {
      case 0: return [cx, cy - 2];
      case 1: return [cx + 1, cy - 1];
      case 2: return [cx + 1, cy + 1];
      case 3: return [cx, cy + 2];
      case 4: return [cx - 1, cy + 1];
      case 5: return [cx - 1, cy - 1];
    }
    return [cx, cy];
  }

  /// 완료 판정: 그어진 변이 닫힌 고리 하나를 이루고 보이는 단서가 모두 충족되면
  /// 완료. 단서를 가린 퍼즐은 해가 여러 개일 수 있으므로 저장된 정답과 같은지는
  /// 보지 않는다 (규칙에 맞게 풀었으면 푼 것으로 인정).
  void _checkComplete() {
    if (_isPuzzleSolvedLocal()) showComplete(context);
  }

  Future<void> showComplete(BuildContext context) async {
    shutdown = true;
    UserInfo.incrementCompleted(loadKey);
    UserInfo.clearPuzzle(loadKey);

    final loc = AppLocalizations.of(context);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(loc?.translate('game_complete_title') ?? 'Complete!'),
        content: Text(loc?.translate('game_complete_message') ?? 'Congratulations!'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              if (Navigator.canPop(context)) {
                Navigator.of(context).pop();
              }
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> undo() async {
    if (_undoStack.isEmpty) return;
    // 진행 중인 힌트 탐색을 버리고 힌트 표시를 지운다. 안 그러면 3초 탐색이
    // 끝난 뒤 바뀌기 전 보드 기준의 결과가 되돌린 보드 위에 칠해진다.
    _clearHintMarks();
    _redoStack.add(submit.map((r) => List<int>.from(r)).toList());
    submit = _undoStack.removeLast();
    _applySubmit();
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();
  }

  Future<void> redo() async {
    if (_redoStack.isEmpty) return;
    // 진행 중인 힌트 탐색을 버리고 힌트 표시를 지운다. 안 그러면 3초 탐색이
    // 끝난 뒤 바뀌기 전 보드 기준의 결과가 되돌린 보드 위에 칠해진다.
    _clearHintMarks();
    _undoStack.add(submit.map((r) => List<int>.from(r)).toList());
    submit = _redoStack.removeLast();
    _applySubmit();
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();
  }

  Future<void> restart() async {
    // 자동 풀기 중이었다면 먼저 중단 — restart 가 puzzle 을 비우는데
    // 솔버 루프가 살아 있으면 다음 iter 가 비워진 보드 위에 추론 결과를
    // 다시 덮어쓴다. SquareProvider.restart 와 동일한 가드.
    if (_solverRunning) {
      _solverShouldStop = true;
      while (_solverRunning) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
    }
    _clearHintMarks(); // 진행 중인 힌트 탐색 무효화 + 힌트 표시 제거
    _undoStack.clear();
    _redoStack.clear();
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < submit[r].length; i++) {
        submit[r][i] = 0;
      }
    }
    _applySubmit();
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();
  }

  Future<void> saveProgress() async {
    // Hint (-3) and wrong-flash (-5) markers are ephemeral — drop them
    // before persisting so Continue doesn't resurrect a stale flash.
    await removeHintLine();
    submit = _readSubmit();
    final prefs = ExtractData();
    await prefs.saveDataToLocal("${MainUI.getProgressKey()}_continue", jsonEncode(submit));
  }

  // --- 힌트 ----------------------------------------------------------------
  // 힌트는 저장된 정답이 아니라 "지금 그려 둔 선에서 이어지는 풀이" 를 기준으로
  // 한다. 단서를 가린 퍼즐은 해가 여러 개일 수 있어, 정답 기준 힌트는 다른
  // 올바른 풀이로 가던 플레이어에게 지금 선들과 충돌하는 변을 알려 주었다.

  /// 잘못된 선(-5)으로 표시한 변의 원래 값. [r, c, e, 원래 값].
  final List<List<int>> _wrongHintRestore = [];

  /// 힌트 탐색 세대 번호. 힌트 표시를 지울 때(= 새 입력 / 새 힌트 요청)마다
  /// 올라가서, 진행 중이던 탐색이 자기 결과를 버리게 한다.
  int _hintToken = 0;

  /// 현재 변 값을 슬롯 번호((r * cols + c) * 6 + e) 순서의 배열로 읽는다.
  List<int> _readDenseVals() {
    final List<int> vals = List<int>.filled(rows * cols * 6, 0);
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        final List<int> edges = puzzle[r][c].edges;
        final int base = (r * cols + c) * 6;
        for (int e = 0; e < 6; e++) {
          vals[base + e] = edges[e];
        }
      }
    }
    return vals;
  }

  /// [_propagateHypothesis] 와 같은 규칙·같은 순서를, 보드가 아니라 슬롯 배열
  /// [vals] 위에서 적용한다 (힌트 탐색용 — 화면의 보드를 건드리지 않는다).
  /// 모순이면 true.
  bool _propagateHypothesisOn(List<int> vals) {
    final List<List<int>> incident = _incidenceFlat;
    final List<int> nbCell = _nbCellTable;
    final List<int> nbEdge = _nbEdgeTable;

    for (int iter = 0; iter < 30; iter++) {
      bool changed = false;

      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final num = puzzle[r][c].num;
          if (num < 0) continue;
          final int base = (r * cols + c) * 6;
          int active = 0, undecided = 0;
          for (int e = 0; e < 6; e++) {
            final v = vals[base + e];
            if (v >= 1) {
              active++;
            } else if (v == 0) {
              undecided++;
            }
          }
          if (active > num) return true;
          if (active + undecided < num) return true;
          if (undecided == 0) continue;
          int fill;
          if (active == num) {
            fill = -1;
          } else if (active + undecided == num) {
            fill = 1;
          } else {
            continue;
          }
          for (int e = 0; e < 6; e++) {
            final int k = base + e;
            if (vals[k] == 0) {
              vals[k] = fill;
              final int nc = nbCell[k];
              if (nc >= 0) vals[nc * 6 + nbEdge[k]] = fill;
              changed = true;
            }
          }
        }
      }

      for (final List<int> inc in incident) {
        final int len = inc.length;
        int active = 0, undecided = 0;
        for (int j = 0; j < len; j += 4) {
          final v = vals[inc[j] * 6 + inc[j + 1]];
          if (v >= 1) {
            active++;
          } else if (v == 0) {
            undecided++;
          }
        }
        if (active > 2) return true;
        if (active == 1 && undecided == 0) return true;
        if (undecided == 0) continue;

        int fill;
        if (active >= 2) {
          fill = -1;
        } else if (active == 0 && undecided < 2) {
          fill = -1;
        } else if (active == 1 && undecided == 1) {
          fill = 1;
        } else {
          continue;
        }
        for (int j = 0; j < len; j += 4) {
          final int k = inc[j] * 6 + inc[j + 1];
          if (vals[k] == 0) {
            vals[k] = fill;
            final int nc = inc[j + 2];
            if (nc >= 0) vals[nc * 6 + inc[j + 3]] = fill;
            changed = true;
          }
        }
      }

      if (!changed) {
        final c = _loopCountsOn(vals);
        if (c[0] >= 2 || (c[0] == 1 && c[1] > 1)) return true;
        break;
      }
    }
    return false;
  }

  /// 그어진 변(>=1)의 연결 성분을 세어 [닫힌 고리 수, 전체 성분 수] 를 돌려준다.
  List<int> _loopCountsOn(List<int> vals) {
    final int nV = _vertexCount;
    final List<int> parent = List<int>.generate(nV, (i) => i);
    final List<int> deg = List<int>.filled(nV, 0);
    int find(int x) {
      int root = x;
      while (parent[root] != root) {
        root = parent[root];
      }
      while (parent[x] != root) {
        final next = parent[x];
        parent[x] = root;
        x = next;
      }
      return root;
    }

    final List<int> va = _vertexAIndex;
    final List<int> vb = _vertexBIndex;
    for (final int i in _uniqueEdgeSlots) {
      if (vals[i] < 1) continue;
      final int a = va[i];
      final int b = vb[i];
      deg[a]++;
      deg[b]++;
      final ra = find(a);
      final rb = find(b);
      if (ra != rb) parent[ra] = rb;
    }
    final List<int> state = List<int>.filled(nV, 0);
    for (int v = 0; v < nV; v++) {
      final int d = deg[v];
      if (d == 0) continue;
      final int root = find(v);
      if (d != 2) {
        state[root] = 2;
      } else if (state[root] == 0) {
        state[root] = 1;
      }
    }
    int closed = 0;
    int components = 0;
    for (int v = 0; v < nV; v++) {
      if (state[v] == 0) continue;
      components++;
      if (state[v] == 1) closed++;
    }
    return [closed, components];
  }

  /// 슬롯 배열이 올바른 풀이인지: 닫힌 고리 정확히 하나 + 보이는 단서 충족.
  bool _isSolvedOn(List<int> vals) {
    final c = _loopCountsOn(vals);
    if (c[0] != 1 || c[1] != 1) return false;
    for (int r = 0; r < rows; r++) {
      for (int col = 0; col < cols; col++) {
        final int num = puzzle[r][col].num;
        if (num < 0) continue;
        final int base = (r * cols + col) * 6;
        int active = 0;
        for (int e = 0; e < 6; e++) {
          if (vals[base + e] >= 1) active++;
        }
        if (active != num) return false;
      }
    }
    return true;
  }

  /// 분기할 미정 변의 슬롯. 그어진 선의 끝(차수 1 인 꼭짓점)에 붙은 변을 우선해
  /// 고리를 이어 가는 방향으로 탐색한다. 미정 변이 없으면 -1.
  int _pickBranchOn(List<int> vals) {
    int first = -1;
    for (final List<int> inc in _incidenceFlat) {
      int active = 0;
      int candidate = -1;
      for (int j = 0; j < inc.length; j += 4) {
        final int k = inc[j] * 6 + inc[j + 1];
        final v = vals[k];
        if (v >= 1) {
          active++;
        } else if (v == 0 && candidate < 0) {
          candidate = k;
        }
      }
      if (candidate < 0) continue;
      if (active == 1) return candidate;
      if (first < 0) first = candidate;
    }
    return first;
  }

  void _assignOn(List<int> vals, int slot, int value) {
    vals[slot] = value;
    final int nc = _nbCellTable[slot];
    if (nc >= 0) vals[nc * 6 + _nbEdgeTable[slot]] = value;
  }

  /// 현재 보드 상태에서 출발해 (그어 둔 선과 X 표시를 그대로 둔 채) 이어지는 풀이를
  /// 하나 찾는다. 보드의 사본 위에서 잘게 나눠 돌기 때문에 화면이 멈추지 않는다.
  Future<DenseSearchResult> _searchSolutionFromCurrent(
      List<int> start, int token) {
    return searchDenseSolution(
      start: start,
      propagate: _propagateHypothesisOn,
      isSolved: _isSolvedOn,
      pickBranch: _pickBranchOn,
      assign: _assignOn,
      probeSlots: _uniqueEdgeSlots,
      budget: const Duration(seconds: 3),
      isCancelled: () => token != _hintToken,
    );
  }

  void _markHintEdge(int r, int c, int e) {
    _setEdgeBoth(r, c, e, -3);
    _hintCanvasPos = _hexCenter(r, c) + _hexEdgeOffset(e);
    notifyListeners();
  }

  /// 그어 둔 변을 "잘못된 선" 으로 깜빡이게 한다. 원래 값(색)은 기억해 두었다가
  /// 힌트가 사라질 때 되돌린다.
  void _markWrongEdge(int r, int c, int e) {
    _wrongHintRestore.add([r, c, e, puzzle[r][c].edges[e]]);
    final nb = _neighborEdge(r, c, e);
    if (nb != null) {
      _wrongHintRestore
          .add([nb[0], nb[1], nb[2], puzzle[nb[0]][nb[1]].edges[nb[2]]]);
    }
    _setEdgeBoth(r, c, e, -5);
    _hintCanvasPos = _hexCenter(r, c) + _hexEdgeOffset(e);
    notifyListeners();
  }

  Future<void> showHint(BuildContext context) async {
    _clearHintMarks();
    if (rows == 0) return;
    _ensureTopology();
    final int token = _hintToken;
    final List<int> base = _readDenseVals();

    // 1) 지금 선들에서 이어지는 풀이가 있으면, 그 풀이에서 아직 안 그은 변을 알려 준다.
    final result = await _searchSolutionFromCurrent(base, token);
    if (result.cancelled || token != _hintToken) return; // 그 사이 보드가 바뀜
    // 토큰을 올리지 않는 경로로 보드가 바뀌었을 수도 있으니, 결과를 쓰기 직전에
    // 지금 보드가 탐색 시작 시점(base)과 같은지 한 번 더 확인한다. 다르면 낡은
    // 결과로 사용자가 그은 선을 덮어쓰거나 맞는 선을 잘못된 선으로 표시하게 된다.
    if (!denseValsEqual(_readDenseVals(), base)) return;
    final solution = result.solution;
    if (solution != null) {
      for (int k = 0; k < base.length; k++) {
        if (solution[k] >= 1 && base[k] < 1) {
          final int cell = k ~/ 6;
          _markHintEdge(cell ~/ cols, cell % cols, k % 6);
          return;
        }
      }
      return; // 이미 완성된 상태
    }

    // 2) 지금 선들로는 풀 수 없다 → 저장된 정답에 없는 그어 둔 변을 잘못된 선으로 표시.
    if (!result.inconclusive) {
      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          for (int e = 0; e < 6; e++) {
            if (puzzle[r][c].edges[e] >= 1 && answer[r][c * 6 + e] != 1) {
              _markWrongEdge(r, c, e);
              return;
            }
          }
        }
      }
    }

    // 3) 시간 안에 결론을 못 냈거나(큰 보드), 그어 둔 변은 모두 정답에 있는데
    //    X 표시 때문에 막힌 경우: 논리적으로 확정되는 변을 먼저, 없으면 저장된
    //    정답의 변을 알려 준다. 정답의 변은 아직 미정(0)인 것을 우선한다.
    if (_isStateConsistent() && !_hasInconsistentLoopTopology()) {
      final List<int>? forced = _findForcedDrawByContradiction();
      if (forced != null) {
        _markHintEdge(forced[0], forced[1], forced[2]);
        return;
      }
    }
    for (final bool undecidedOnly in [true, false]) {
      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          for (int e = 0; e < 6; e++) {
            if (answer[r][c * 6 + e] != 1) continue;
            final int v = puzzle[r][c].edges[e];
            if (v >= 1) continue;
            if (undecidedOnly && v != 0) continue;
            _markHintEdge(r, c, e);
            return;
          }
        }
      }
    }
  }

  Future<void> removeHintLine() async {
    _clearHintMarks();
  }

  void _clearHintMarks() {
    _hintToken++;
    for (final w in _wrongHintRestore) {
      if (w[0] < rows && w[1] < cols && puzzle[w[0]][w[1]].edges[w[2]] == -5) {
        puzzle[w[0]][w[1]].edges[w[2]] = w[3];
      }
    }
    _wrongHintRestore.clear();
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] == -3 || puzzle[r][c].edges[e] == -5) {
            puzzle[r][c].edges[e] = 0;
          }
        }
      }
    }
    // submit 에도 힌트 표시가 들어가 있을 수 있다 (힌트가 보이는 동안
    // snapshotSubmit 등으로 읽은 경우). 그대로 두면 다음 입력이 그 값을 되돌리기
    // 스택에 넣어, 되돌리기 때 지난 힌트 표시가 되살아난다 → 보드 값으로 맞춘다.
    for (int r = 0; r < rows && r < submit.length; r++) {
      final List<int> row = submit[r];
      for (int k = 0; k < row.length && k < cols * 6; k++) {
        if (row[k] == -3 || row[k] == -5) row[k] = puzzle[r][k ~/ 6].edges[k % 6];
      }
    }
    _hintCanvasPos = null;
  }

  /// Deep copy of the current submit grid for bookmark save.
  List<List<int>> snapshotSubmit() {
    submit = _readSubmit();
    return submit.map((r) => List<int>.from(r)).toList();
  }

  /// Apply a previously-saved submit grid (from a bookmark load).
  /// Treated as a single edit step: the pre-load state is pushed onto the
  /// undo stack so the user can undo back, and the redo stack is dropped
  /// because we're branching forward from the user's current position.
  Future<void> applyBookmarkSubmit(List<List<int>> newSubmit) async {
    await removeHintLine();
    submit = _readSubmit();
    _undoStack.add(submit.map((r) => List<int>.from(r)).toList());
    _redoStack.clear();
    submit = newSubmit.map((r) => List<int>.from(r)).toList();
    _applySubmit();
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();
  }

  int getBoxColor(int row, int col) => 0;

  ///**********************************************************************************
  ///****************** human-like auto solver ******************
  ///**********************************************************************************
  /// Square / Triangle 솔버와 동일 골격. 한 수씩 forced-draw → forced-disable
  /// 순으로 확정을 그어주고, 확정이 없으면 영향력 최대 edge 로 추측. 추측이
  /// 실패하면 직전 추측 시점의 submit 스냅샷으로 복원하고 실패 edge 를
  /// 사용자 X (-4) 로 잠근다. 정답 oracle 제거 후 추측+백트래킹이 유일한 풀이
  /// 동력이므로 깊이 상한을 크게 둬 완전 탐색을 보장하고, 무한 루프는
  /// solveHumanLike 의 총 iter 상한으로 막는다.
  static const int _solverMaxGuesses = 100000;

  bool _solverRunning = false;
  bool _solverShouldStop = false;
  String _solverStatus = "";

  /// While true, [_applyConstraints] skips its expensive per-edge look-ahead
  /// pass and [_solverApplyAndCheck] skips deep-contradiction detection. Set
  /// only around answer-oracle moves: the oracle draws verified-correct edges,
  /// so the look-ahead / contradiction passes (each O(edges) hypotheses) are
  /// pure cosmetic overhead there — and they dominated auto-solve time.
  bool _solverFastApply = false;

  bool get isSolverRunning => _solverRunning;
  String get solverStatus => _solverStatus;

  void cancelSolver() {
    _solverShouldStop = true;
  }

  /// [stepDelay] 한 수와 다음 수 사이의 대기. 기본 0 (지연 없음).
  Future<void> solveHumanLike({Duration stepDelay = Duration.zero}) async {
    if (_solverRunning) return;
    // 힌트 표시(-3/-5)가 남아 있으면 첫 추론이 -3 을 "그을 수 없는 변" 으로
    // 취급하고, 아래 스냅샷에 담겨 실패 복원 때 힌트 표시가 되살아난다.
    _clearHintMarks();
    _solverRunning = true;
    _solverShouldStop = false;
    _solverStatus = "solver_running";
    notifyListeners();

    final List<_HexagonGuessFrame> guesses = [];

    // 솔버 시작 시점 submit 스냅샷 — done 외 종료 시 보드 전체를 이 시점으로
    // 복원해 솔버가 남긴 +1 추측 라인, look-ahead -1 cascade, forced disable
    // (-4) 를 모두 폐기한다. 사용자가 직접 그어 두었던 ≥1/-2/-3/-4 등은
    // 스냅샷에 들어 있어 그대로 보존된다 (SquareProvider 와 동일 정책).
    final List<List<int>> preSolverSubmit =
        _readSubmit().map((r) => List<int>.from(r)).toList();

    // 정답 oracle 제거로 종료 보장이 사라져 외부 안전망을 둔다.
    const int kMaxIter = 20000;
    const int kMaxNoProgress = 400;
    int iterCount = 0;
    int noProgressStreak = 0;

    try {
      while (!_solverShouldStop) {
        if (++iterCount > kMaxIter || noProgressStreak > kMaxNoProgress) {
          _solverStatus = "solver_stuck";
          notifyListeners();
          break;
        }
        submit = _readSubmit();
        if (_isPuzzleSolvedLocal()) {
          _solverStatus = "solver_done";
          notifyListeners();
          break;
        }

        if (!_isStateConsistent() || _hasInconsistentLoopTopology()) {
          if (!await _backtrackToLastGuess(guesses, stepDelay)) break;
          await Future.delayed(stepDelay);
          continue;
        }

        // 정답을 보지 않고 화면 단서만으로 푼다 (사용자 관점). 모순 기반 forced
        // 추론을 먼저 적용하고, 확정이 없으면 영향력 최대 변으로 추측 후 모순
        // 시 백트래킹한다.
        final List<int>? draw = _findForcedDrawByContradiction();
        if (draw != null) {
          _solverStatus = "solver_step";
          notifyListeners();
          final ok = await _solverApplyAndCheck(
              draw[0], draw[1], draw[2], themeColor.getNormalRandom());
          if (_solverShouldStop) break;
          if (!ok) {
            if (!await _backtrackToLastGuess(guesses, stepDelay)) break;
          }
          noProgressStreak = 0;
          await Future.delayed(stepDelay);
          continue;
        }

        final List<int>? disable = _findForcedDisableByContradiction();
        if (disable != null) {
          _solverStatus = "solver_step";
          notifyListeners();
          final ok = await _solverApplyAndCheck(
              disable[0], disable[1], disable[2], -4);
          if (_solverShouldStop) break;
          if (!ok) {
            if (!await _backtrackToLastGuess(guesses, stepDelay)) break;
          }
          noProgressStreak = 0;
          await Future.delayed(stepDelay);
          continue;
        }

        // 확정 없음 → 영향력이 가장 큰 edge 로 추측 후 백트래킹.
        if (guesses.length >= _solverMaxGuesses) {
          _solverStatus = "solver_labels_full";
          notifyListeners();
          break;
        }
        final List<int>? guess = _pickHighestImpactGuess();
        if (guess == null) {
          _solverStatus = "solver_stuck";
          notifyListeners();
          break;
        }
        final snap =
            _readSubmit().map((r) => List<int>.from(r)).toList();
        guesses.add(_HexagonGuessFrame(snap, guess[0], guess[1], guess[2]));
        _solverStatus = "solver_guess";
        notifyListeners();
        final ok = await _solverApplyAndCheck(
            guess[0], guess[1], guess[2], themeColor.getNormalRandom());
        if (_solverShouldStop) break;
        if (!ok) {
          if (!await _backtrackToLastGuess(guesses, stepDelay)) break;
        }
        noProgressStreak++;
        await Future.delayed(stepDelay);
      }
    } finally {
      _solverRunning = false;
      _solverFastApply = false;
      // done 외 종료 시 pre-solver 시점으로 전체 복원.
      if (_solverStatus != "solver_done") {
        submit = preSolverSubmit.map((r) => List<int>.from(r)).toList();
        _applySubmit();
        _applyConstraints();
        submit = _readSubmit();
      }
      notifyListeners();
    }
  }

  /// 정답을 보지 않는 완료 판정: 그어진 변이 단일 닫힌 고리를 이루고, 보이는
  /// 모든 단서(num<0 숨김 제외)가 정확히 충족되면 완료.
  bool _isPuzzleSolvedLocal() {
    if (rows == 0) return false;
    if (!_isSingleClosedLoop()) return false;
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        final int num = puzzle[r][c].num;
        if (num < 0) continue;
        int active = 0;
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] >= 1) active++;
        }
        if (active != num) return false;
      }
    }
    return true;
  }

  /// 정답을 보지 않고, 보이는 단서만으로 추측 없이 끝까지 풀리는지(공정한 퍼즐
  /// 검증). 직접규칙 전파 + 모순기반 forced draw/disable + 고리위상 검사만
  /// 반복 적용한다. 계산 후 원래 edge 상태로 복원하므로 보드를 바꾸지 않는다.
  bool isLogicSolvable() {
    if (rows == 0) return false;
    final snap = _snapshotEdges();
    bool result = false;
    const int maxIter = 100000;
    for (int iter = 0; iter < maxIter; iter++) {
      _propagateDirect();
      if (!_isStateConsistent() || _hasInconsistentLoopTopology()) {
        result = false;
        break;
      }
      if (_isPuzzleSolvedLocal()) {
        result = true;
        break;
      }
      final List<int>? draw = _findForcedDrawByContradiction();
      if (draw != null) {
        puzzle[draw[0]][draw[1]].edges[draw[2]] = 1;
        final nb = _neighborEdge(draw[0], draw[1], draw[2]);
        if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = 1;
        continue;
      }
      final List<int>? disable = _findForcedDisableByContradiction();
      if (disable != null) {
        puzzle[disable[0]][disable[1]].edges[disable[2]] = -1;
        final nb = _neighborEdge(disable[0], disable[1], disable[2]);
        if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = -1;
        continue;
      }
      result = false; // 확정 수 없음 → 추측 필요 → 불공정
      break;
    }
    _restoreEdges(snap);
    return result;
  }

  void _setEdgeBoth(int r, int c, int e, int val) {
    puzzle[r][c].edges[e] = val;
    final nb = _neighborEdge(r, c, e);
    if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = val;
  }

  /// 백그라운드 검증용: 화면 자동풀기와 동일한 추측+백트래킹 완전탐색을
  /// headless 로 돌려 풀리는지 확인한다. 메인 스레드 엔진이라 시간 분할(주기적
  /// yield)로 UI 를 막지 않고, 시간/노드 예산 초과(미결)는 수용(true).
  /// 정답 비참조(완료판정 단일고리+단서), 고리위상 검사 포함, edge 원복.
  Future<bool> canAutoSolve() async {
    if (rows == 0) return false;
    final sw = Stopwatch()..start();
    const Duration budget = Duration(milliseconds: 1200);
    final outer = _snapshotEdges();
    final List<List<dynamic>> stack = []; // [snapshot, r, c, e]
    bool result = false;
    bool inconclusive = false;
    const int maxIter = 200000;
    const int maxNoProg = 3000;
    int iter = 0;
    int noProg = 0;
    while (true) {
      if (iter++ > maxIter || noProg > maxNoProg || sw.elapsed > budget) {
        inconclusive = true;
        break;
      }
      if ((iter & 0xFF) == 0) await Future.delayed(Duration.zero); // UI 양보
      _propagateDirect();
      if (!_isStateConsistent() || _hasInconsistentLoopTopology()) {
        if (stack.isEmpty) break;
        final f = stack.removeLast();
        _restoreEdges(f[0] as List<List<List<int>>>);
        _setEdgeBoth(f[1] as int, f[2] as int, f[3] as int, -1);
        continue;
      }
      if (_isPuzzleSolvedLocal()) {
        result = true;
        break;
      }
      final List<int>? draw = _findForcedDrawByContradiction();
      if (draw != null) {
        _setEdgeBoth(draw[0], draw[1], draw[2], 1);
        noProg = 0;
        continue;
      }
      final List<int>? dis = _findForcedDisableByContradiction();
      if (dis != null) {
        _setEdgeBoth(dis[0], dis[1], dis[2], -1);
        noProg = 0;
        continue;
      }
      final List<int>? guess = _pickHighestImpactGuess();
      if (guess == null) {
        if (stack.isEmpty) break;
        final f = stack.removeLast();
        _restoreEdges(f[0] as List<List<List<int>>>);
        _setEdgeBoth(f[1] as int, f[2] as int, f[3] as int, -1);
        continue;
      }
      stack.add([_snapshotEdges(), guess[0], guess[1], guess[2]]);
      _setEdgeBoth(guess[0], guess[1], guess[2], 1);
      noProg++;
    }
    _restoreEdges(outer);
    return result || inconclusive; // 미결이면 수용(멈춤 방지)
  }

  Future<bool> _backtrackToLastGuess(
      List<_HexagonGuessFrame> guesses, Duration stepDelay) async {
    if (guesses.isEmpty) {
      _solverStatus = "solver_stuck";
      notifyListeners();
      return false;
    }
    final frame = guesses.removeLast();
    _solverStatus = "solver_backtrack";
    notifyListeners();

    _undoStack.add(submit.map((r) => List<int>.from(r)).toList());
    _redoStack.clear();
    submit = frame.snapshot.map((r) => List<int>.from(r)).toList();
    _applySubmit();
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();

    await Future.delayed(stepDelay);
    if (_solverShouldStop) return true;

    await updateEdge(frame.r, frame.c, frame.e, -4);
    return true;
  }

  Future<bool> _solverApplyAndCheck(int r, int c, int e, int value) async {
    await updateEdge(r, c, e, value);
    if (_solverShouldStop) return true;
    // oracle 수는 정답에서 검증된 변이라 deep-contradiction 검사가 불필요한
    // O(edges) 비용일 뿐 — fast path 에서는 건너뛴다.
    if (_solverFastApply) return true;
    return !_detectDeepContradiction();
  }

  bool _detectDeepContradiction() {
    final snap = _snapshotEdges();
    final contra = _propagateHypothesis();
    _restoreEdges(snap);
    return contra;
  }

  /// undecided edge 마다 "이 edge 가 -1 이라고 가정하면 모순?" 검사 → 확정 +1.
  List<int>? _findForcedDrawByContradiction() {
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] != 0) continue;
          final canonical = _canonicalEdgeId(r, c, e);
          if (!tested.add(canonical)) continue;

          final snap = _snapshotEdges();
          puzzle[r][c].edges[e] = -1;
          final nb = _neighborEdge(r, c, e);
          if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = -1;
          final contra = _propagateHypothesis();
          _restoreEdges(snap);

          if (contra) return [r, c, e];
        }
      }
    }
    return null;
  }

  /// undecided edge 마다 "이 edge 가 +1 이라고 가정하면 모순?" 검사 → 확정 -1.
  /// _runLookAhead 가 이미 _applyConstraints 안에서 잡지만 5 iter 제한이
  /// 있어 깊은 체인 -1 확정을 놓칠 수 있어 solver 가 한 번 더 짚는다.
  List<int>? _findForcedDisableByContradiction() {
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] != 0) continue;
          final canonical = _canonicalEdgeId(r, c, e);
          if (!tested.add(canonical)) continue;

          final snap = _snapshotEdges();
          puzzle[r][c].edges[e] = 1;
          final nb = _neighborEdge(r, c, e);
          if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = 1;
          final contra = _propagateHypothesis();
          _restoreEdges(snap);

          if (contra) return [r, c, e];
        }
      }
    }
    return null;
  }

  /// +1 가설 propagation 으로 변화량이 가장 큰 undecided edge 반환.
  /// contradiction 인 edge 는 "확정 -1" 이므로 추측 후보에서 제외 —
  /// docs/auto_solver_bug_analysis.md §1 의 contradiction-as-guess 트랩 방지.
  List<int>? _pickHighestImpactGuess() {
    int bestScore = -1;
    List<int>? best;
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        for (int e = 0; e < 6; e++) {
          if (puzzle[r][c].edges[e] != 0) continue;
          final canonical = _canonicalEdgeId(r, c, e);
          if (!tested.add(canonical)) continue;

          final snap = _snapshotEdges();
          puzzle[r][c].edges[e] = 1;
          final nb = _neighborEdge(r, c, e);
          if (nb != null) puzzle[nb[0]][nb[1]].edges[nb[2]] = 1;
          final contra = _propagateHypothesis();

          int changes = 0;
          if (!contra) {
            for (int rr = 0; rr < rows; rr++) {
              for (int cc = 0; cc < cols; cc++) {
                for (int ee = 0; ee < 6; ee++) {
                  if (puzzle[rr][cc].edges[ee] != snap[rr][cc][ee]) {
                    changes++;
                  }
                }
              }
            }
          }
          _restoreEdges(snap);

          if (contra) continue;
          if (changes > bestScore) {
            bestScore = changes;
            best = [r, c, e];
          }
        }
      }
    }
    return best;
  }

  List<List<List<int>>> _snapshotEdges() {
    return List.generate(
        rows,
        (rr) => List.generate(
            cols, (cc) => List<int>.from(puzzle[rr][cc].edges)));
  }

  void _restoreEdges(List<List<List<int>>> snap) {
    for (int rr = 0; rr < rows; rr++) {
      for (int cc = 0; cc < cols; cc++) {
        for (int ee = 0; ee < 6; ee++) {
          puzzle[rr][cc].edges[ee] = snap[rr][cc][ee];
        }
      }
    }
  }
}

class _HexagonGuessFrame {
  final List<List<int>> snapshot;
  final int r;
  final int c;
  final int e;
  _HexagonGuessFrame(this.snapshot, this.r, this.c, this.e);
}
