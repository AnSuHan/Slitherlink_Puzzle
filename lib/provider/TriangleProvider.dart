// ignore_for_file: file_names
import 'dart:convert';

import 'package:flutter/material.dart';

import 'dense_solution_search.dart';

import '../Platform/ExtractData.dart'
  if (dart.library.html) '../Platform/ExtractDataWeb.dart';
import '../ThemeColor.dart';
import '../User/UserInfo.dart';
import '../l10n/app_localizations.dart';
import '../widgets/MainUI.dart';
import '../widgets/TriangleBox.dart';

/// State + constraint engine for the equilateral-triangle zigzag Slitherlink.
///
/// The geometry is shared with `TrianglePuzzle` / `TriangleGenerator`:
///   • `isUp(r, i) = (r + i).isEven` — orientation flips every row AND column,
///     giving the ▲▽▲▽ / ▽▲▽▲ zigzag that tiles without gaps.
///   • Vertex grid: v(vr, vi) with `vi ∈ [0, triPerRow + 1]`, positioned at
///     `(vi * w/2, vr * h)`. A vertex exists only when `vr + vi` is odd.
///   • Edge indices (matching the painter):
///       Up:   e0=base,   e1=left-diagonal, e2=right-diagonal
///       Down: e0=top,    e1=left-diagonal, e2=right-diagonal
class TriangleProvider with ChangeNotifier {
  late BuildContext context;
  final String loadKey;
  bool shutdown = false;
  bool isContinue = false;

  TriangleProvider({
    this.isContinue = false,
    required this.context,
    required this.loadKey,
  });

  ThemeColor themeColor = ThemeColor();

  int rows = 0;
  int cols = 0;
  int get triPerRow => 2 * cols;

  bool isUp(int row, int idx) => (row + idx).isEven;

  /// puzzle[row][idx] = TriangleBox widget
  List<List<TriangleBox>> puzzle = [];

  /// Answer edge data: answer[row] has triPerRow*3 ints (3 edges per triangle)
  late List<List<int>> answer;
  /// Clue data: clue[row][idx] holds the displayed hint number; `-1` means the
  /// clue is hidden (no number drawn, and no cell-rule constraint applied).
  late List<List<int>> clue;
  /// User's current submission (same format as answer)
  late List<List<int>> submit;

  /// Widget list for display
  List<Widget> triangleField = [];

  /// Undo/redo stacks
  final List<List<List<int>>> _undoStack = [];
  final List<List<List<int>>> _redoStack = [];

  /// Canvas position (inside InteractiveViewer's child, including the
  /// scene's outer Padding(20)) of the most recently placed hint, or null
  /// if no hint is currently active.
  Offset? _hintCanvasPos;
  Offset? getHintCanvasPos() => _hintCanvasPos;

  /// Canvas-space midpoint of edge `e` of triangle (r, i). Mirrors
  /// `_buildPuzzle`: each triangle's box top-left is at
  /// (i·w/2, r·h) inside a Stack wrapped in Padding(20).
  Offset _triEdgeMidpoint(int r, int i, int e) {
    const double w = TriangleBoxState.cellSize;
    const double h = TriangleBoxState.cellSize * TriangleBoxState.heightRatio;
    const double scenePadding = 20.0;
    final double bx = scenePadding + i * w / 2;
    final double by = scenePadding + r * h;
    final bool up = isUp(r, i);
    // See painter `vertices`/edge layout:
    //   Up:   e0 base (p1-p2), e1 left (p0-p1), e2 right (p0-p2)
    //   Down: e0 top (p0-p1),  e1 left (p0-p2), e2 right (p1-p2)
    if (up) {
      switch (e) {
        case 0: return Offset(bx + w / 2, by + h);     // base
        case 1: return Offset(bx + w / 4, by + h / 2); // left
        case 2: return Offset(bx + 3 * w / 4, by + h / 2);
      }
    } else {
      switch (e) {
        case 0: return Offset(bx + w / 2, by);
        case 1: return Offset(bx + w / 4, by + h / 2);
        case 2: return Offset(bx + 3 * w / 4, by + h / 2);
      }
    }
    return Offset(bx + w / 2, by + h / 2);
  }

  void setAnswer(List<List<int>> answer) {
    this.answer = answer;
    rows = answer.length;
    cols = answer[0].length ~/ 6; // triPerRow * 3 = 6 * cols
  }

  void setClue(List<List<int>> clue) {
    this.clue = clue;
  }

  void setSubmit(List<List<int>> submit) {
    this.submit = submit;
  }

  Future<void> init() async {
    // 새 보드를 올린다 — 이전 보드에서 돌던 힌트 탐색 결과는 버린다.
    _hintToken++;
    _wrongHintRestore.clear();
    _hintCanvasPos = null;
    _buildPuzzle();
    // 갓 로드된 보드는 단서만 보여준다. _applyConstraints 의 look-ahead 추론까지
    // 돌리면 풀 수 없는 대량의 edge 가 즉시 -1 로 칠해지며 정답 라인이 첫
    // 화면에 드러난다(스포일러). 자명한 직접규칙(_propagateDirect)만 적용하고,
    // 깊은 추론은 사용자 첫 수에 updateEdge → _applyConstraints 에서 나타난다.
    _propagateDirect();
    notifyListeners();
  }

  void _buildPuzzle() {
    puzzle = [];
    triangleField = [];

    for (int r = 0; r < rows; r++) {
      final List<TriangleBox> row = [];
      for (int i = 0; i < triPerRow; i++) {
        final TriangleBox box = TriangleBox(row: r, idx: i, isUp: isUp(r, i));
        row.add(box);
      }
      puzzle.add(row);
    }

    _setNumbers();
    if (isContinue) _applySubmit();

    // Equilateral zigzag layout: triangle (r, i) occupies the box at
    // (i * w/2, r * h). Overlap between Up and Down at adjacent i is handled
    // by the painter's hitTest so taps on triangle-exterior pixels fall
    // through to the underlying neighbour.
    const double w = TriangleBoxState.cellSize;
    const double h = TriangleBoxState.cellSize * TriangleBoxState.heightRatio;
    final double stackWidth = (triPerRow + 1) * w / 2;
    final double stackHeight = rows * h;

    final List<Widget> positioned = [];
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        positioned.add(Positioned(
          left: i * w / 2,
          top: r * h,
          width: w,
          height: h,
          child: puzzle[r][i],
        ));
      }
    }

    triangleField.add(SizedBox(
      width: stackWidth,
      height: stackHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: positioned,
      ),
    ));
  }

  void _setNumbers() {
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        // `clue[r][i]` is -1 when the hint is hidden by difficulty.
        puzzle[r][i].num = clue[r][i];
      }
    }
  }

  void _applySubmit() {
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        final int base = i * 3;
        puzzle[r][i].edge0 = submit[r][base];
        puzzle[r][i].edge1 = submit[r][base + 1];
        puzzle[r][i].edge2 = submit[r][base + 2];
      }
    }
  }

  List<List<int>> _readSubmit() {
    final List<List<int>> result = [];
    for (int r = 0; r < rows; r++) {
      final List<int> rowData = [];
      for (int i = 0; i < triPerRow; i++) {
        rowData.add(puzzle[r][i].edge0);
        rowData.add(puzzle[r][i].edge1);
        rowData.add(puzzle[r][i].edge2);
      }
      result.add(rowData);
    }
    return result;
  }

  List<Widget> getTriangleField() => triangleField;

  /// Called when user taps an edge
  Future<void> updateEdge(int row, int idx, int edgeIdx, int value) async {
    // 힌트 표시(-3/-5)는 다음 입력에서 사라진다. 남겨 두면 제약 전파가 그 변을
    // "그을 수 없는 변" 으로 취급한다.
    _clearHintMarks();
    _undoStack.add(submit.map((r) => List<int>.from(r)).toList());
    _redoStack.clear();

    // Color merging: if a positive (drawn) edge is added, prefer an adjacent
    // chain's color over the random one passed in. If multiple chains meet at
    // this edge's vertices, recolor the others into the chosen color so the
    // whole connected component shares one colour. Matches Hexagon/Trihex/Square.
    int finalValue = value;
    if (value >= 1) {
      final List<List<int>> adj = _adjacentEdges(row, idx, edgeIdx);
      final Set<int> nearColors = {};
      for (final a in adj) {
        final v = _getEdge(a[0], a[1], a[2]);
        if (v >= 1) nearColors.add(v);
      }
      if (nearColors.isNotEmpty) {
        finalValue = nearColors.first;
        for (final a in adj) {
          final v = _getEdge(a[0], a[1], a[2]);
          if (v >= 1 && v != finalValue) {
            _recolorChain(a[0], a[1], a[2], finalValue);
          }
        }
      }
    }

    _setEdgeValue(row, idx, edgeIdx, finalValue);
    final mirror = _sharedEdge(row, idx, edgeIdx);
    if (mirror != null) {
      _setEdgeValue(mirror[0], mirror[1], mirror[2], finalValue);
    }

    _applyConstraints();

    submit = _readSubmit();
    notifyListeners();

    _checkComplete();
  }

  int _getEdge(int row, int idx, int edgeIdx) {
    switch (edgeIdx) {
      case 0: return puzzle[row][idx].edge0;
      case 1: return puzzle[row][idx].edge1;
      case 2: return puzzle[row][idx].edge2;
    }
    return 0;
  }

  /// Constraint propagation entry point. Wipes prior auto-disables (-1) and
  /// then iterates the cell rule and vertex-degree rule until a fixed point,
  /// followed by a 1-step look-ahead pass: each undecided edge is hypothetically
  /// drawn and propagated; if the hypothesis triggers a contradiction (a clue
  /// would over-fill, or a vertex would exceed degree 2) the edge is flagged
  /// -1.
  ///
  /// User red marks (-2) are also cleared to 0 alongside -1 so look-ahead
  /// doesn't lock them as hard premises (which would cascade-disable
  /// adjacent edges). After propagation, -2 is restored at positions whose
  /// new value is -1. User X marks (-4) are hard locks and not touched.
  ///
  /// Global-infeasibility guard: if the user X-marks a critical drawn line,
  /// the puzzle becomes globally infeasible; look-ahead would then mark
  /// every undecided edge -1 and wipe the board. We snapshot the full
  /// edge grid at entry and restore it if the post-propagation state is
  /// inconsistent. See docs/constraint_lookahead.md §4 / §5.
  void _applyConstraints() {
    final List<List<int>> redSnapshot = [];
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        for (int e = 0; e < 3; e++) {
          final v = _getEdge(r, i, e);
          if (v == -1) {
            _setEdgeValue(r, i, e, 0);
          } else if (v == -2) {
            redSnapshot.add([r, i, e]);
            _setEdgeValue(r, i, e, 0);
          }
        }
      }
    }

    // Capture consistency AFTER clearing so it reflects what propagation sees.
    // Only revert when propagation TURNED a previously-OK state into an
    // inconsistent one (e.g. critical X-mark + look-ahead wiping). If the
    // user over-drew a clue cell, direct-rule cascade is local and gives
    // useful "you can't draw here" feedback — we keep those results.
    final bool entryConsistent = _isStateConsistent();

    _propagateDirect();

    // Direct rule 결과는 단조적·건전한 deduction 이므로 보존한다.
    // 이후 look-ahead 가 hidden-clue 환경에서 잘못 발화해 모순을 만들면
    // revert 는 여기까지로만 되돌린다. entry (guardSnap) 까지 가면 0-clue
    // 셀 자동 -1 같은 확정 표시가 init 직후 사라진다.
    final List<List<List<int>>> afterDirect = List.generate(rows, (rr) =>
        List.generate(triPerRow, (ii) => [
              puzzle[rr][ii].edge0,
              puzzle[rr][ii].edge1,
              puzzle[rr][ii].edge2,
            ]));

    // 자동풀기 oracle 수에서는 look-ahead 를 건너뛴다 (per-edge 가설 →
    // O(edges) 비용). oracle 이 정답을 보장하므로 look-ahead 의 추가 -1 표시는
    // cosmetic 일 뿐이고, 이 패스가 삼각형 자동풀기 속도를 좌우했다. 사용자 탭/
    // backtrack/init 등 _solverFastApply 가 꺼진 경로에서는 그대로 동작한다.
    if (!_solverFastApply) {
      for (int laIter = 0; laIter < 5; laIter++) {
        if (!_runLookAhead()) break;
        _propagateDirect();
      }
    }

    for (final pos in redSnapshot) {
      if (_getEdge(pos[0], pos[1], pos[2]) == -1) {
        _setEdgeValue(pos[0], pos[1], pos[2], -2);
        final m = _sharedEdge(pos[0], pos[1], pos[2]);
        if (m != null && _getEdge(m[0], m[1], m[2]) == -1) {
          _setEdgeValue(m[0], m[1], m[2], -2);
        }
      }
    }

    if (entryConsistent && !_isStateConsistent()) {
      // Look-ahead 가 만든 모순만 되돌리고 direct 결과는 유지.
      for (int rr = 0; rr < rows; rr++) {
        for (int ii = 0; ii < triPerRow; ii++) {
          puzzle[rr][ii].edge0 = afterDirect[rr][ii][0];
          puzzle[rr][ii].edge1 = afterDirect[rr][ii][1];
          puzzle[rr][ii].edge2 = afterDirect[rr][ii][2];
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

  /// Cell rule: if drawn edge count (value ≥ 1) reaches the clue number,
  /// remaining undecided (value 0) edges become -1. Hidden clues (`num < 0`)
  /// carry no constraint and are skipped.
  bool _runCellRule() {
    bool anyChange = false;
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        final int num = puzzle[r][i].num;
        if (num < 0) continue;
        int active = 0;
        for (int e = 0; e < 3; e++) {
          if (_getEdge(r, i, e) >= 1) active++;
        }
        if (active < num) continue;
        for (int e = 0; e < 3; e++) {
          if (_getEdge(r, i, e) == 0) {
            _setEdgeValue(r, i, e, -1);
            final m = _sharedEdge(r, i, e);
            if (m != null) _setEdgeValue(m[0], m[1], m[2], -1);
            anyChange = true;
          }
        }
      }
    }
    return anyChange;
  }

  /// Vertex-degree rule: a Slitherlink vertex must end at degree 0 or 2.
  /// If two edges at a vertex are already drawn, remaining undecided edges
  /// become -1. If fewer than two edges can possibly be drawn (active +
  /// undecided < 2), the remaining undecided edges also become -1.
  bool _runVertexRule() {
    bool anyChange = false;
    for (int vr = 0; vr <= rows; vr++) {
      for (int vi = 0; vi <= triPerRow + 1; vi++) {
        if ((vr + vi).isEven) continue; // only vr+vi odd are real vertices
        final edges = _incidentEdges(vr, vi);
        if (edges.isEmpty) continue;

        int active = 0, undecided = 0;
        for (final e in edges) {
          final v = _getEdge(e[0], e[1], e[2]);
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
          if (_getEdge(e[0], e[1], e[2]) == 0) {
            _setEdgeValue(e[0], e[1], e[2], -1);
            final m = _sharedEdge(e[0], e[1], e[2]);
            if (m != null) _setEdgeValue(m[0], m[1], m[2], -1);
            anyChange = true;
          }
        }
      }
    }
    return anyChange;
  }

  /// Returns canonical id for an edge so shared edges resolve to a single
  /// representative (used by look-ahead to avoid double-testing).
  int _canonicalEdgeId(int r, int i, int e) {
    if (r >= 0 && r < rows && i >= 0 && i < triPerRow) {
      _ensureTopology();
      return _canonTable[(r * triPerRow + i) * 3 + e];
    }
    return _computeCanonicalEdgeId(r, i, e);
  }

  int _computeCanonicalEdgeId(int r, int i, int e) {
    final selfId = (r * 1000 + i) * 10 + e;
    final m = _computeSharedEdge(r, i, e);
    if (m == null) return selfId;
    final otherId = (m[0] * 1000 + m[1]) * 10 + m[2];
    return selfId <= otherId ? selfId : otherId;
  }

  // --- 위상 표 --------------------------------------------------------------
  // 공유 변, 대표 변 ID, 꼭짓점별 인접 변은 보드 크기(rows, triPerRow)에만
  // 의존하고 변의 상태와 무관하다. 가설 전파가 변 하나를 시험할 때마다 이 값들을
  // 새 리스트로 다시 계산하던 것이 자동풀기·look-ahead 시간의 큰 부분이었으므로
  // 한 번만 계산해 재사용한다. 표에서 꺼낸 리스트는 읽기 전용이다.
  int _topoRows = -1;
  int _topoTriPerRow = -1;
  List<List<int>?> _sharedTable = const [];
  List<int> _canonTable = const [];
  List<List<List<int>>> _incidentTable = const [];
  // 변 슬롯 번호 = (r * triPerRow + i) * 3 + e. 공유 변의 슬롯(없으면 -1).
  List<int> _sharedSlotTable = const [];
  // 실제 꼭짓점(vr + vi 가 홀수이고 인접 변이 있는 것)별로, 인접 변의
  // (슬롯, 공유 슬롯) 을 2개씩 이어 붙인 표. 순서는 vr, vi 순회 순서와 같다.
  List<List<int>> _incidentSlotTable = const [];
  // 고리 검사용: 공유 변을 한 번만 세기 위한 대표 슬롯 목록과, 각 대표 슬롯의
  // 양 끝 꼭짓점 번호(_incidentSlotTable 의 인덱스). 끝점을 못 찾으면 -1.
  List<int> _uniqueEdgeSlots = const [];
  List<int> _edgeEndA = const [];
  List<int> _edgeEndB = const [];
  int _vertexCount = 0;

  void _ensureTopology() {
    if (_topoRows == rows && _topoTriPerRow == triPerRow) return;
    final int tpr = triPerRow;
    final int n = rows * tpr * 3;
    final List<List<int>?> shared = List<List<int>?>.filled(n, null);
    final List<int> canon = List<int>.filled(n, 0);
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < tpr; i++) {
        for (int e = 0; e < 3; e++) {
          final int k = (r * tpr + i) * 3 + e;
          shared[k] = _computeSharedEdge(r, i, e);
          canon[k] = _computeCanonicalEdgeId(r, i, e);
        }
      }
    }
    final int vCols = tpr + 2;
    final List<List<List<int>>> incident =
        List<List<List<int>>>.filled((rows + 1) * vCols, const []);
    for (int vr = 0; vr <= rows; vr++) {
      for (int vi = 0; vi < vCols; vi++) {
        incident[vr * vCols + vi] = _computeIncidentEdges(vr, vi);
      }
    }
    _sharedTable = shared;
    _canonTable = canon;
    _incidentTable = incident;
    _topoRows = rows;
    _topoTriPerRow = tpr;

    final List<int> sharedSlot = List<int>.filled(n, -1);
    for (int k = 0; k < n; k++) {
      final m = shared[k];
      if (m != null) sharedSlot[k] = (m[0] * tpr + m[1]) * 3 + m[2];
    }
    final List<List<int>> incidentSlots = [];
    for (int vr = 0; vr <= rows; vr++) {
      for (int vi = 0; vi <= tpr + 1; vi++) {
        if ((vr + vi).isEven) continue; // only vr+vi odd are real vertices
        final edges = incident[vr * vCols + vi];
        if (edges.isEmpty) continue;
        final List<int> row = [];
        for (final t in edges) {
          final int k = (t[0] * tpr + t[1]) * 3 + t[2];
          row
            ..add(k)
            ..add(sharedSlot[k]);
        }
        incidentSlots.add(row);
      }
    }
    _sharedSlotTable = sharedSlot;
    _incidentSlotTable = incidentSlots;

    final Map<int, List<int>> endsByCanon = {};
    for (int v = 0; v < incidentSlots.length; v++) {
      final row = incidentSlots[v];
      for (int j = 0; j < row.length; j += 2) {
        (endsByCanon[canon[row[j]]] ??= []).add(v);
      }
    }
    final List<int> unique = [];
    final List<int> endA = [];
    final List<int> endB = [];
    final Set<int> seenCanon = {};
    for (int k = 0; k < n; k++) {
      if (!seenCanon.add(canon[k])) continue;
      final ends = endsByCanon[canon[k]] ?? const <int>[];
      unique.add(k);
      endA.add(ends.isNotEmpty ? ends[0] : -1);
      endB.add(ends.length > 1 ? ends[1] : -1);
    }
    _uniqueEdgeSlots = unique;
    _edgeEndA = endA;
    _edgeEndB = endB;
    _vertexCount = incidentSlots.length;
  }

  /// 현재 변 값을 슬롯 번호 순서의 배열로 읽는다.
  List<int> _readDenseVals() {
    final int tpr = triPerRow;
    final List<int> vals = List<int>.filled(rows * tpr * 3, 0);
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < tpr; i++) {
        final box = puzzle[r][i];
        final int base = (r * tpr + i) * 3;
        vals[base] = box.edge0;
        vals[base + 1] = box.edge1;
        vals[base + 2] = box.edge2;
      }
    }
    return vals;
  }

  /// 그어진 변(>=1)의 연결 성분을 세어 [닫힌 고리 수, 전체 성분 수] 를 돌려준다.
  /// 닫힌 고리 = 모든 꼭짓점의 차수가 2 인 성분.
  List<int> _loopComponents(List<int> vals) {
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

    final List<int> slots = _uniqueEdgeSlots;
    for (int u = 0; u < slots.length; u++) {
      if (vals[slots[u]] < 1) continue;
      final int a = _edgeEndA[u];
      final int b = _edgeEndB[u];
      if (a < 0 || b < 0) continue;
      deg[a]++;
      deg[b]++;
      final ra = find(a);
      final rb = find(b);
      if (ra != rb) parent[ra] = rb;
    }

    // 성분별 상태: 0 = 없음, 1 = 닫힌 고리, 2 = 열린 성분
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

  /// 전역 고리 위상 모순: 닫힌 고리가 2개 이상이거나, 닫힌 고리 1개 외에 다른
  /// 성분이 더 있으면 하나의 고리로 완성될 수 없다. 셀/꼭짓점 차수만 보는
  /// [_isStateConsistent] 가 못 잡는 분리 고리를 잡는다 (Hexagon/Trihex 와 동일).
  bool _loopTopologyInconsistent(List<int> vals) {
    final c = _loopComponents(vals);
    if (c[0] >= 2) return true;
    if (c[0] == 1 && c[1] > 1) return true;
    return false;
  }

  bool _hasInconsistentLoopTopology() {
    _ensureTopology();
    return _loopTopologyInconsistent(_readDenseVals());
  }

  // --- Color chain adjacency (vertex-shared edges) ------------------------
  // Inverse of [_incidentEdges]: canonical edge id -> its (≤2) endpoint
  // vertices. Built once per board geometry; rebuilt if rows/triPerRow change
  // (restart / new game with a different size). Drives the color-merging in
  // [updateEdge] so a connected line shares one colour.
  Map<int, List<List<int>>>? _edgeVertCache;
  int _edgeVertCacheKey = -1;

  Map<int, List<List<int>>> _edgeVertices() {
    final int key = rows * 100000 + triPerRow;
    final cached = _edgeVertCache;
    if (cached != null && _edgeVertCacheKey == key) return cached;
    final Map<int, List<List<int>>> map = {};
    for (int vr = 0; vr <= rows; vr++) {
      for (int vi = 0; vi <= triPerRow + 1; vi++) {
        if ((vr + vi).isEven) continue; // only vr+vi odd are real vertices
        for (final e in _incidentEdges(vr, vi)) {
          final id = _canonicalEdgeId(e[0], e[1], e[2]);
          (map[id] ??= []).add([vr, vi]);
        }
      }
    }
    _edgeVertCache = map;
    _edgeVertCacheKey = key;
    return map;
  }

  /// All edges sharing a vertex with edge (r, i, e), excluding the edge itself.
  /// One representative [r, i, e] per unique (canonical) edge.
  List<List<int>> _adjacentEdges(int r, int i, int e) {
    final int selfId = _canonicalEdgeId(r, i, e);
    final verts = _edgeVertices()[selfId] ?? const [];
    final List<List<int>> out = [];
    final Set<int> seen = {selfId};
    for (final v in verts) {
      for (final adj in _incidentEdges(v[0], v[1])) {
        final id = _canonicalEdgeId(adj[0], adj[1], adj[2]);
        if (seen.add(id)) out.add(adj);
      }
    }
    return out;
  }

  /// BFS from (r, i, e), recoloring every drawn edge reachable through the
  /// current colour into [newValue]. Walks adjacency at shared vertices.
  void _recolorChain(int r, int i, int e, int newValue) {
    final int oldValue = _getEdge(r, i, e);
    if (oldValue == newValue || oldValue < 1) return;
    final List<List<int>> queue = [
      [r, i, e]
    ];
    final Set<int> visited = {_canonicalEdgeId(r, i, e)};
    int idx = 0;
    while (idx < queue.length) {
      final cur = queue[idx++];
      if (_getEdge(cur[0], cur[1], cur[2]) != oldValue) continue;
      _setEdgeValue(cur[0], cur[1], cur[2], newValue);
      final m = _sharedEdge(cur[0], cur[1], cur[2]);
      if (m != null) _setEdgeValue(m[0], m[1], m[2], newValue);
      for (final adj in _adjacentEdges(cur[0], cur[1], cur[2])) {
        if (_getEdge(adj[0], adj[1], adj[2]) == oldValue) {
          final id = _canonicalEdgeId(adj[0], adj[1], adj[2]);
          if (visited.add(id)) queue.add(adj);
        }
      }
    }
  }

  /// Returns true iff the live puzzle state already violates a hard
  /// constraint. See HexagonProvider._isStateConsistent for the rationale.
  bool _isStateConsistent() {
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        final num = puzzle[r][i].num;
        if (num < 0) continue;
        int active = 0, undecided = 0;
        for (int e = 0; e < 3; e++) {
          final v = _getEdge(r, i, e);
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
    for (int vr = 0; vr <= rows; vr++) {
      for (int vi = 0; vi <= triPerRow + 1; vi++) {
        if ((vr + vi).isEven) continue;
        final edges = _incidentEdges(vr, vi);
        if (edges.isEmpty) continue;
        int active = 0, undecided = 0;
        for (final e in edges) {
          final v = _getEdge(e[0], e[1], e[2]);
          if (v >= 1) {
            active++;
          } else if (v == 0) {
            undecided++;
          }
        }
        if (active > 2) return false;
        if (active == 1 && undecided == 0) return false;
      }
    }
    return true;
  }

  /// Look-ahead pass. For each undecided edge: snapshot the grid, hypothesise
  /// the edge as drawn (=1), run a hypothetical propagator that adds force-draw
  /// rules and contradiction detection, then restore. If the hypothesis broke
  /// a clue or vertex constraint, the actual edge is flagged -1.
  bool _runLookAhead() {
    if (!_isStateConsistent()) return false;
    bool anyChange = false;
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        for (int e = 0; e < 3; e++) {
          if (_getEdge(r, i, e) != 0) continue;
          final canonical = _canonicalEdgeId(r, i, e);
          if (!tested.add(canonical)) continue;

          final snap = List.generate(rows, (rr) =>
              List.generate(triPerRow, (ii) => [
                puzzle[rr][ii].edge0,
                puzzle[rr][ii].edge1,
                puzzle[rr][ii].edge2,
              ]));

          _setEdgeValue(r, i, e, 1);
          final m = _sharedEdge(r, i, e);
          if (m != null) _setEdgeValue(m[0], m[1], m[2], 1);

          final contradiction = _propagateHypothesis();

          for (int rr = 0; rr < rows; rr++) {
            for (int ii = 0; ii < triPerRow; ii++) {
              _setEdgeValue(rr, ii, 0, snap[rr][ii][0]);
              _setEdgeValue(rr, ii, 1, snap[rr][ii][1]);
              _setEdgeValue(rr, ii, 2, snap[rr][ii][2]);
            }
          }

          if (contradiction) {
            _setEdgeValue(r, i, e, -1);
            if (m != null) _setEdgeValue(m[0], m[1], m[2], -1);
            anyChange = true;
          }
        }
      }
    }
    return anyChange;
  }

  /// Hypothetical propagator used inside _runLookAhead. Mutates puzzle.edges
  /// freely — caller must snapshot+restore. Returns true on contradiction.
  bool _propagateHypothesis() {
    _ensureTopology();
    final int tpr = triPerRow;
    final int n = rows * tpr * 3;

    // 변 값을 평평한 배열로 옮겨 놓고 계산한 뒤, 끝날 때 바뀐 값만 puzzle 에
    // 되돌려 쓴다. 규칙과 적용 순서(셀 r,i 순 → 꼭짓점 vr,vi 순, 최대 30회
    // 반복)는 원래 구현과 같다.
    final List<int> vals = _readDenseVals();
    final List<int> before = List<int>.from(vals);
    final bool contradiction = _propagateHypothesisOn(vals);
    for (int k = 0; k < n; k++) {
      if (vals[k] != before[k]) {
        final int cell = k ~/ 3;
        _setEdgeValue(cell ~/ tpr, cell % tpr, k % 3, vals[k]);
      }
    }
    return contradiction;
  }

  bool _propagateHypothesisOn(List<int> vals) {
    final int tpr = triPerRow;
    final List<int> sharedSlot = _sharedSlotTable;
    final List<List<int>> incident = _incidentSlotTable;

    for (int iter = 0; iter < 30; iter++) {
      bool changed = false;

      for (int r = 0; r < rows; r++) {
        for (int i = 0; i < tpr; i++) {
          final num = puzzle[r][i].num;
          if (num < 0) continue;
          final int base = (r * tpr + i) * 3;
          int active = 0, undecided = 0;
          for (int e = 0; e < 3; e++) {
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
            fill = -1; // 단서 충족 → 남은 변 비활성
          } else if (active + undecided == num) {
            fill = 1; // 남은 변을 모두 그어야 단서 충족
          } else {
            continue;
          }
          for (int e = 0; e < 3; e++) {
            final int k = base + e;
            if (vals[k] == 0) {
              vals[k] = fill;
              final int m = sharedSlot[k];
              if (m >= 0) vals[m] = fill;
              changed = true;
            }
          }
        }
      }

      for (final List<int> inc in incident) {
        final int len = inc.length;
        int active = 0, undecided = 0;
        for (int j = 0; j < len; j += 2) {
          final v = vals[inc[j]];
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
        for (int j = 0; j < len; j += 2) {
          final int k = inc[j];
          if (vals[k] == 0) {
            vals[k] = fill;
            final int m = inc[j + 1];
            if (m >= 0) vals[m] = fill;
            changed = true;
          }
        }
      }

      if (!changed) {
        // 수렴 시점에만 전역 고리 위상 검사 — 부분 상태에서 돌리면 곧 disable
        // 될 미정 변 때문에 transient 닫힌 고리를 모순으로 오인할 수 있다
        // (HexagonProvider._propagateHypothesis 와 동일 규칙).
        if (_loopTopologyInconsistent(vals)) return true;
        break;
      }
    }
    return false;
  }

  /// One (row, idx, edgeIdx) representative per unique edge incident to v(vr, vi).
  /// Up to six edges for an interior vertex; fewer at the boundary.
  ///
  /// Six possible directions (prefers the "lower/nearer" triangle; falls back
  /// to the other representative when the first is out of bounds):
  ///   1. up-right diagonal  → Up(vr-1, vi).e1      | Down(vr-1, vi-1).e2
  ///   2. right horizontal   → Down(vr, vi).e0      | Up(vr-1, vi).e0
  ///   3. down-right diagonal→ Down(vr, vi).e1      | Up(vr, vi-1).e2
  ///   4. down-left diagonal → Up(vr, vi-1).e1      | Down(vr, vi-2).e2
  ///   5. left horizontal    → Down(vr, vi-2).e0    | Up(vr-1, vi-2).e0
  ///   6. up-left diagonal   → Down(vr-1, vi-1).e1  | Up(vr-1, vi-2).e2
  List<List<int>> _incidentEdges(int vr, int vi) {
    if (vr >= 0 && vr <= rows && vi >= 0 && vi <= triPerRow + 1) {
      _ensureTopology();
      return _incidentTable[vr * (triPerRow + 2) + vi];
    }
    return _computeIncidentEdges(vr, vi);
  }

  List<List<int>> _computeIncidentEdges(int vr, int vi) {
    final List<List<int>> out = [];

    // 1. up-right
    if (vr >= 1) {
      if (vi < triPerRow) {
        out.add([vr - 1, vi, 1]);
      } else if (vi - 1 >= 0 && vi - 1 < triPerRow) {
        out.add([vr - 1, vi - 1, 2]);
      }
    }

    // 2. right horizontal
    if (vi + 2 <= triPerRow + 1) {
      if (vr < rows && vi < triPerRow) {
        out.add([vr, vi, 0]);
      } else if (vr >= 1 && vi < triPerRow) {
        out.add([vr - 1, vi, 0]);
      }
    }

    // 3. down-right
    if (vr < rows) {
      if (vi < triPerRow) {
        out.add([vr, vi, 1]);
      } else if (vi - 1 >= 0 && vi - 1 < triPerRow) {
        out.add([vr, vi - 1, 2]);
      }
    }

    // 4. down-left
    if (vr < rows && vi >= 1) {
      if (vi - 1 < triPerRow) {
        out.add([vr, vi - 1, 1]);
      } else if (vi - 2 >= 0 && vi - 2 < triPerRow) {
        out.add([vr, vi - 2, 2]);
      }
    }

    // 5. left horizontal
    if (vi >= 2) {
      if (vr < rows && vi - 2 < triPerRow) {
        out.add([vr, vi - 2, 0]);
      } else if (vr >= 1 && vi - 2 < triPerRow) {
        out.add([vr - 1, vi - 2, 0]);
      }
    }

    // 6. up-left
    if (vr >= 1 && vi >= 1) {
      if (vi - 1 < triPerRow) {
        out.add([vr - 1, vi - 1, 1]);
      } else if (vi - 2 >= 0 && vi - 2 < triPerRow) {
        out.add([vr - 1, vi - 2, 2]);
      }
    }

    return out;
  }

  /// Write a single triangle-local edge value without side effects.
  void _setEdgeValue(int row, int idx, int edgeIdx, int value) {
    switch (edgeIdx) {
      case 0: puzzle[row][idx].edge0 = value; break;
      case 1: puzzle[row][idx].edge1 = value; break;
      case 2: puzzle[row][idx].edge2 = value; break;
    }
  }

  /// Map a triangle-local edge to the neighbouring triangle's equivalent edge.
  /// Geometry (matches the painter, `isUp = (r+i).isEven`):
  ///   Up:   e0=base  (r+1 side) ↔ Down(r+1, i).e0
  ///         e1=left-diag         ↔ Down(r, i-1).e2
  ///         e2=right-diag        ↔ Down(r, i+1).e1
  ///   Down: e0=top   (r-1 side) ↔ Up(r-1, i).e0
  ///         e1=left-diag         ↔ Up(r, i-1).e2
  ///         e2=right-diag        ↔ Up(r, i+1).e1
  /// Returns null when the neighbour is off-grid.
  List<int>? _sharedEdge(int row, int idx, int edgeIdx) {
    if (row >= 0 && row < rows && idx >= 0 && idx < triPerRow &&
        edgeIdx >= 0 && edgeIdx < 3) {
      _ensureTopology();
      return _sharedTable[(row * triPerRow + idx) * 3 + edgeIdx];
    }
    return _computeSharedEdge(row, idx, edgeIdx);
  }

  List<int>? _computeSharedEdge(int row, int idx, int edgeIdx) {
    if (isUp(row, idx)) {
      switch (edgeIdx) {
        case 0:
          if (row + 1 < rows) return [row + 1, idx, 0];
          return null;
        case 1:
          if (idx - 1 >= 0) return [row, idx - 1, 2];
          return null;
        case 2:
          if (idx + 1 < triPerRow) return [row, idx + 1, 1];
          return null;
      }
    } else {
      switch (edgeIdx) {
        case 0:
          if (row - 1 >= 0) return [row - 1, idx, 0];
          return null;
        case 1:
          if (idx - 1 >= 0) return [row, idx - 1, 2];
          return null;
        case 2:
          if (idx + 1 < triPerRow) return [row, idx + 1, 1];
          return null;
      }
    }
    return null;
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

  /// 잘못된 선(-5)으로 표시한 변의 원래 값. [r, i, e, 원래 값].
  final List<List<int>> _wrongHintRestore = [];

  /// 힌트 탐색 세대 번호. 힌트 표시를 지울 때(= 새 입력 / 새 힌트 요청)마다
  /// 올라가서, 진행 중이던 탐색이 자기 결과를 버리게 한다.
  int _hintToken = 0;

  /// 슬롯 배열이 올바른 풀이인지: 닫힌 고리 정확히 하나 + 보이는 단서 충족.
  bool _isSolvedOn(List<int> vals) {
    final c = _loopComponents(vals);
    if (c[0] != 1 || c[1] != 1) return false;
    final int tpr = triPerRow;
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < tpr; i++) {
        final int num = puzzle[r][i].num;
        if (num < 0) continue;
        final int base = (r * tpr + i) * 3;
        int active = 0;
        for (int e = 0; e < 3; e++) {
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
    for (final List<int> inc in _incidentSlotTable) {
      int active = 0;
      int candidate = -1;
      for (int j = 0; j < inc.length; j += 2) {
        final v = vals[inc[j]];
        if (v >= 1) {
          active++;
        } else if (v == 0 && candidate < 0) {
          candidate = inc[j];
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
    final int m = _sharedSlotTable[slot];
    if (m >= 0) vals[m] = value;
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

  void _markHintEdge(int r, int i, int e) {
    _setEdgeBoth(r, i, e, -3);
    _hintCanvasPos = _triEdgeMidpoint(r, i, e);
    notifyListeners();
  }

  /// 그어 둔 변을 "잘못된 선" 으로 깜빡이게 한다. 원래 값(색)은 기억해 두었다가
  /// 힌트가 사라질 때 되돌린다.
  void _markWrongEdge(int r, int i, int e) {
    _wrongHintRestore.add([r, i, e, _getEdge(r, i, e)]);
    final m = _sharedEdge(r, i, e);
    if (m != null) {
      _wrongHintRestore.add([m[0], m[1], m[2], _getEdge(m[0], m[1], m[2])]);
    }
    _setEdgeBoth(r, i, e, -5);
    _hintCanvasPos = _triEdgeMidpoint(r, i, e);
    notifyListeners();
  }

  Future<void> showHint(BuildContext context) async {
    _clearHintMarks();
    if (rows == 0) return;
    _ensureTopology();
    final int token = _hintToken;
    final int tpr = triPerRow;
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
          final int cell = k ~/ 3;
          _markHintEdge(cell ~/ tpr, cell % tpr, k % 3);
          return;
        }
      }
      return; // 이미 완성된 상태
    }

    // 2) 지금 선들로는 풀 수 없다 → 저장된 정답에 없는 그어 둔 변을 잘못된 선으로 표시.
    if (!result.inconclusive) {
      for (int r = 0; r < rows; r++) {
        for (int i = 0; i < triPerRow; i++) {
          for (int e = 0; e < 3; e++) {
            if (_getEdge(r, i, e) >= 1 && answer[r][i * 3 + e] != 1) {
              _markWrongEdge(r, i, e);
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
        for (int i = 0; i < triPerRow; i++) {
          for (int e = 0; e < 3; e++) {
            if (answer[r][i * 3 + e] != 1) continue;
            final int v = _getEdge(r, i, e);
            if (v >= 1) continue;
            if (undecidedOnly && v != 0) continue;
            _markHintEdge(r, i, e);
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
      if (w[0] < rows && w[1] < triPerRow && _getEdge(w[0], w[1], w[2]) == -5) {
        _setEdgeValue(w[0], w[1], w[2], w[3]);
      }
    }
    _wrongHintRestore.clear();
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        if (puzzle[r][i].edge0 == -3 || puzzle[r][i].edge0 == -5) puzzle[r][i].edge0 = 0;
        if (puzzle[r][i].edge1 == -3 || puzzle[r][i].edge1 == -5) puzzle[r][i].edge1 = 0;
        if (puzzle[r][i].edge2 == -3 || puzzle[r][i].edge2 == -5) puzzle[r][i].edge2 = 0;
      }
    }
    // submit 에도 힌트 표시가 들어가 있을 수 있다 (힌트가 보이는 동안
    // snapshotSubmit 등으로 읽은 경우). 그대로 두면 다음 입력이 그 값을 되돌리기
    // 스택에 넣어, 되돌리기 때 지난 힌트 표시가 되살아난다 → 보드 값으로 맞춘다.
    for (int r = 0; r < rows && r < submit.length; r++) {
      final List<int> row = submit[r];
      for (int k = 0; k < row.length && k < triPerRow * 3; k++) {
        if (row[k] == -3 || row[k] == -5) row[k] = _getEdge(r, k ~/ 3, k % 3);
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

  int getBoxColor(int row, int idx) => 0;

  ///**********************************************************************************
  ///****************** human-like auto solver ******************
  ///**********************************************************************************
  /// SquareProvider.solveHumanLike 와 동일한 골격으로, 매 iter 한 수씩 100%
  /// 확정 라인 (forced-draw / forced-disable) 을 찾아 사용자 탭처럼 그어준다.
  /// 확정이 없으면 영향력이 가장 큰 undecided edge 를 추측 후보로 골라 그어보고,
  /// 모순이 발생하면 직전 추측 시점의 submit 스냅샷으로 복원한 뒤 실패 edge 를
  /// 사용자 X (-4) 로 잠가 같은 분기를 다시 시도하지 않게 한다. 정답 oracle 을
  /// 제거한 뒤로는 추측+백트래킹이 유일한 풀이 동력이므로 깊이 상한을 크게 둬
  /// 완전 탐색(complete search)을 보장한다. 무한 루프는 solveHumanLike 의 총
  /// iter 상한으로 막는다. 사용자가 [cancelSolver]/restart 하면 즉시 종료.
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

    final List<_TriangleGuessFrame> guesses = [];

    // 솔버 시작 시점 submit 스냅샷 — done 외 종료 시 보드 전체를 이 시점으로
    // 복원해 솔버가 남긴 +1 추측 라인, look-ahead -1 cascade, forced
    // disable (-4) 를 모두 폐기한다. 사용자가 직접 그어 두었던 ≥1/-2/-3/-4
    // 등은 스냅샷에 들어 있어 그대로 보존된다.
    final List<List<int>> preSolverSubmit =
        _readSubmit().map((r) => List<int>.from(r)).toList();

    // 정답 oracle 을 제거했으므로 종료를 보장할 외부 안전망이 필요하다.
    // (a) 총 iter 상한, (b) 결정적 진행 없는 연속 추측 streak 상한.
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

        // 진입 시점 상태가 이미 모순이면 마지막 추측이 잘못된 것.
        if (!_isStateConsistent() || _hasInconsistentLoopTopology()) {
          if (!await _backtrackToLastGuess(guesses, stepDelay)) break;
          await Future.delayed(stepDelay);
          continue;
        }

        // 정답을 보지 않고 화면 단서만으로 푼다 (사용자 관점). 모순 기반 forced
        // 추론(반드시 그어야 할 변 → 반드시 비울 변) 을 먼저 적용하고, 확정이
        // 없으면 영향력 최대 변으로 추측한 뒤 모순 시 백트래킹한다.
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
        guesses.add(_TriangleGuessFrame(snap, guess[0], guess[1], guess[2]));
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
      // done 외 종료 시 pre-solver 시점으로 전체 복원. 솔버가 추가한 +1/-1/-4
      // 가 다음 사용자 탭의 propagation seed 가 되어 잘못된 cascade 를 만드는
      // 사고를 막는다 (SquareProvider 와 동일 정책).
      if (_solverStatus != "solver_done") {
        submit = preSolverSubmit.map((r) => List<int>.from(r)).toList();
        _applySubmit();
        _applyConstraints();
        submit = _readSubmit();
      }
      notifyListeners();
    }
  }

  bool _isPuzzleSolvedLocal() {
    if (rows == 0) return false;
    _ensureTopology();
    final List<int> vals = _readDenseVals();
    final c = _loopComponents(vals);
    if (c[0] != 1 || c[1] != 1) return false; // 닫힌 고리 정확히 하나
    final int tpr = triPerRow;
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < tpr; i++) {
        final int num = puzzle[r][i].num;
        if (num < 0) continue;
        final int base = (r * tpr + i) * 3;
        int active = 0;
        for (int e = 0; e < 3; e++) {
          if (vals[base + e] >= 1) active++;
        }
        if (active != num) return false;
      }
    }
    return true;
  }

  /// 정답을 보지 않고, 보이는 단서만으로 추측 없이 끝까지 풀리는지(공정한 퍼즐
  /// 검증). 직접규칙 전파 + 모순기반 forced draw/disable 만 반복 적용한다.
  /// blank 상태에서 시작해 계산 후 원래 edge 상태로 복원하므로 보드를 바꾸지
  /// 않는다. init() 직후(보드 blank) 호출한다.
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
        _setEdgeValue(draw[0], draw[1], draw[2], 1);
        final m = _sharedEdge(draw[0], draw[1], draw[2]);
        if (m != null) _setEdgeValue(m[0], m[1], m[2], 1);
        continue;
      }
      final List<int>? disable = _findForcedDisableByContradiction();
      if (disable != null) {
        _setEdgeValue(disable[0], disable[1], disable[2], -1);
        final m = _sharedEdge(disable[0], disable[1], disable[2]);
        if (m != null) _setEdgeValue(m[0], m[1], m[2], -1);
        continue;
      }
      result = false; // 확정 수 없음 → 추측 필요 → 불공정
      break;
    }
    _restoreEdges(snap);
    return result;
  }

  void _setEdgeBoth(int r, int i, int e, int val) {
    _setEdgeValue(r, i, e, val);
    final m = _sharedEdge(r, i, e);
    if (m != null) _setEdgeValue(m[0], m[1], m[2], val);
  }

  /// 백그라운드 검증용: 화면 자동풀기와 동일한 추측+백트래킹 완전탐색을
  /// headless 로 돌려 풀리는지 확인한다. 메인 스레드 엔진이라 isolate 대신
  /// 시간 분할(주기적 yield)로 UI 를 막지 않고, 시간/노드 예산을 둬 큰 보드에서
  /// 멈추지 않는다. 예산 초과(미결)는 수용(true) — 생성 보드는 정답이 해라
  /// 풀 수 있음. 완전탐색이 끝났는데 해가 없을 때만 false(→재생성).
  /// 계산 후 edge 상태를 원복하므로 보드를 바꾸지 않는다.
  Future<bool> canAutoSolve() async {
    if (rows == 0) return false;
    final sw = Stopwatch()..start();
    const Duration budget = Duration(milliseconds: 1200);
    final outer = _snapshotEdges();
    final List<List<dynamic>> stack = []; // [snapshot, r, i, e]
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

  /// 마지막 추측 frame 을 pop 해 스냅샷 시점으로 복원하고, 실패 edge 를
  /// 사용자 X (-4) 로 잠가 같은 분기를 다시 시도하지 않게 한다. guesses 가
  /// 비어 있으면 false 를 반환해 호출자가 솔버를 멈추게 한다.
  Future<bool> _backtrackToLastGuess(
      List<_TriangleGuessFrame> guesses, Duration stepDelay) async {
    if (guesses.isEmpty) {
      _solverStatus = "solver_stuck";
      notifyListeners();
      return false;
    }
    final frame = guesses.removeLast();
    _solverStatus = "solver_backtrack";
    notifyListeners();

    // 사용자가 undo 한 번에 추측 직전으로 되돌릴 수 있게 현재 submit 을
    // _undoStack 에 push 한 뒤 스냅샷을 복원한다.
    _undoStack.add(submit.map((r) => List<int>.from(r)).toList());
    _redoStack.clear();
    submit = frame.snapshot.map((r) => List<int>.from(r)).toList();
    _applySubmit();
    _applyConstraints();
    submit = _readSubmit();
    notifyListeners();

    await Future.delayed(stepDelay);
    if (_solverShouldStop) return true;

    await updateEdge(frame.r, frame.i, frame.e, -4);
    return true;
  }

  /// 사용자 click 과 동일한 경로(updateEdge) 로 솔버 수를 두고, 적용 후 보드가
  /// 일관 상태인지 deep propagation 으로 재검증한다. _applyConstraints 의
  /// guard 가 cascade-disable 모순을 조용히 revert 했을 때 솔버 입장에선
  /// state 가 "직접 OK" 로 보이는 함정을 막는다 — false 가 반환되면 호출자는
  /// 즉시 backtrack 해야 한다.
  Future<bool> _solverApplyAndCheck(int r, int i, int e, int value) async {
    await updateEdge(r, i, e, value);
    if (_solverShouldStop) return true;
    // oracle 수는 정답에서 검증된 변이라 deep-contradiction 검사가 불필요한
    // O(edges) 비용일 뿐 — fast path 에서는 건너뛴다.
    if (_solverFastApply) return true;
    return !_detectDeepContradiction();
  }

  /// 현재 board state 에서 _propagateHypothesis 를 한 번 굴려 모순이 도출되는지
  /// 본다. propagation 은 edge 들을 변경하므로 snapshot/restore 로 감싼다.
  bool _detectDeepContradiction() {
    final snap = _snapshotEdges();
    final contra = _propagateHypothesis();
    _restoreEdges(snap);
    return contra;
  }

  /// undecided edge 마다 "이 edge 가 -1 이라고 가정하면 모순?" 을 검사.
  /// 모순이면 해당 edge 는 반드시 +1 이어야 한다.
  List<int>? _findForcedDrawByContradiction() {
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        for (int e = 0; e < 3; e++) {
          if (_getEdge(r, i, e) != 0) continue;
          final canonical = _canonicalEdgeId(r, i, e);
          if (!tested.add(canonical)) continue;

          final snap = _snapshotEdges();
          _setEdgeValue(r, i, e, -1);
          final m = _sharedEdge(r, i, e);
          if (m != null) _setEdgeValue(m[0], m[1], m[2], -1);
          final contra = _propagateHypothesis();
          _restoreEdges(snap);

          if (contra) return [r, i, e];
        }
      }
    }
    return null;
  }

  /// undecided edge 마다 "이 edge 가 +1 이라고 가정하면 모순?" 을 검사.
  /// 모순이면 해당 edge 는 반드시 -1 (X) 이어야 한다. 기존 _runLookAhead 가
  /// _applyConstraints 안에서 동일 역할을 하지만 5 iter 제한이 있어 깊은
  /// 체인을 놓칠 수 있어 solver 루프에서 한 번 더 짚는다.
  List<int>? _findForcedDisableByContradiction() {
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        for (int e = 0; e < 3; e++) {
          if (_getEdge(r, i, e) != 0) continue;
          final canonical = _canonicalEdgeId(r, i, e);
          if (!tested.add(canonical)) continue;

          final snap = _snapshotEdges();
          _setEdgeValue(r, i, e, 1);
          final m = _sharedEdge(r, i, e);
          if (m != null) _setEdgeValue(m[0], m[1], m[2], 1);
          final contra = _propagateHypothesis();
          _restoreEdges(snap);

          if (contra) return [r, i, e];
        }
      }
    }
    return null;
  }

  /// +1 가설 propagation 으로 변화량이 가장 큰 undecided edge 를 반환.
  /// contradiction 이 발생하는 edge 는 "확정 -1" 이므로 추측 후보에서 제외 —
  /// docs/auto_solver_bug_analysis.md §1 의 contradiction-as-guess 트랩 방지.
  List<int>? _pickHighestImpactGuess() {
    int bestScore = -1;
    List<int>? best;
    final Set<int> tested = {};
    for (int r = 0; r < rows; r++) {
      for (int i = 0; i < triPerRow; i++) {
        for (int e = 0; e < 3; e++) {
          if (_getEdge(r, i, e) != 0) continue;
          final canonical = _canonicalEdgeId(r, i, e);
          if (!tested.add(canonical)) continue;

          final snap = _snapshotEdges();
          _setEdgeValue(r, i, e, 1);
          final m = _sharedEdge(r, i, e);
          if (m != null) _setEdgeValue(m[0], m[1], m[2], 1);
          final contra = _propagateHypothesis();

          int changes = 0;
          if (!contra) {
            for (int rr = 0; rr < rows; rr++) {
              for (int ii = 0; ii < triPerRow; ii++) {
                for (int ee = 0; ee < 3; ee++) {
                  if (_getEdge(rr, ii, ee) != snap[rr][ii][ee]) changes++;
                }
              }
            }
          }
          _restoreEdges(snap);

          if (contra) continue;
          if (changes > bestScore) {
            bestScore = changes;
            best = [r, i, e];
          }
        }
      }
    }
    return best;
  }

  List<List<List<int>>> _snapshotEdges() {
    return List.generate(
        rows,
        (rr) => List.generate(triPerRow, (ii) => [
              puzzle[rr][ii].edge0,
              puzzle[rr][ii].edge1,
              puzzle[rr][ii].edge2,
            ]));
  }

  void _restoreEdges(List<List<List<int>>> snap) {
    for (int rr = 0; rr < rows; rr++) {
      for (int ii = 0; ii < triPerRow; ii++) {
        _setEdgeValue(rr, ii, 0, snap[rr][ii][0]);
        _setEdgeValue(rr, ii, 1, snap[rr][ii][1]);
        _setEdgeValue(rr, ii, 2, snap[rr][ii][2]);
      }
    }
  }
}

class _TriangleGuessFrame {
  final List<List<int>> snapshot;
  final int r;
  final int i;
  final int e;
  _TriangleGuessFrame(this.snapshot, this.r, this.i, this.e);
}
