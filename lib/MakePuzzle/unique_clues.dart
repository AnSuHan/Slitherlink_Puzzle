import 'dart:math';
import 'dart:typed_data';

import '../provider/square_propagation_core.dart';
import 'HexagonGenerator.dart';
import 'TriangleGenerator.dart';
import 'TrihexGenerator.dart';

// ---------------------------------------------------------------------------
// 정답이 하나뿐인 단서 배치 만들기.
//
// 방식: 정답 고리의 단서를 전부 공개한 상태에서 출발해, "추측 없이 논리만으로
// 끝까지 풀린다"는 성질이 유지될 때만 단서를 지운다. 논리 추론의 각 단계는
// 모든 해에서 성립하는 사실만 확정하므로(건전한 규칙), 논리로 끝까지 풀린
// 단서 배치는 해가 정확히 하나다. 그 해는 단서를 만든 정답 고리와 같다.
//
// 지울 때는 셀을 무작위로 섞어 묶음 단위로 지워 보고, 실패하면 묶음을 반으로
// 나눠 다시 시도한다. 목표 공개 비율에 닿거나 더 지울 수 없으면 멈춘다.
// 시간 예산을 넘겨도 그때까지의 (이미 검증된) 배치를 돌려주므로, 결과는 언제나
// 정답이 하나뿐이다 — 다만 큰 판에서는 목표보다 단서가 많이 남을 수 있다.
// ---------------------------------------------------------------------------

/// 앱에서 단서 배치를 만들 때 쓰는 시간 예산. 넘기면 그때까지 지운 배치를 쓴다
/// (정답은 여전히 하나뿐이고, 큰 판에서 단서가 목표보다 조금 많이 남을 뿐이다).
const Duration kClueCarveBudget = Duration(seconds: 3);

/// 단서 배치가 "논리로 끝까지 풀리는가"를 판정하는 함수. 숨긴 단서는 -1.
typedef ClueCheck = bool Function(List<int> clues);

/// [full] 의 단서를 [target] 개만 남도록 지운다. [ok] 가 참인 상태만 받아들인다.
///
/// - 단서를 전부 공개해도 [ok] 가 거짓이면 null (이 고리는 버리고 새로 만든다).
/// - [budget] 을 넘기면 그때까지의 배치를 그대로 돌려준다 (여전히 [ok] 를 만족).
/// - [candidates] 를 주면 그 위치만 지우기 후보로 쓴다 (기본: 전체).
List<int>? carveClues(
  List<int> full,
  int target,
  Random rnd,
  ClueCheck ok, {
  Duration? budget,
  List<int>? candidates,
}) {
  final List<int> cur = List<int>.of(full);
  if (!ok(cur)) return null;
  final Stopwatch sw = Stopwatch()..start();
  bool overBudget() => budget != null && sw.elapsed > budget;

  final List<int> idx = candidates != null
      ? List<int>.of(candidates)
      : List<int>.generate(full.length, (i) => i);
  idx.shuffle(rnd);
  int left = 0;
  for (final v in cur) {
    if (v >= 0) left++;
  }
  if (target < 0) target = 0;

  void rec(List<int> g) {
    if (g.isEmpty || left <= target || overBudget()) return;
    if (g.length > left - target) g = g.sublist(0, left - target);
    for (final i in g) {
      cur[i] = -1;
    }
    if (ok(cur)) {
      left -= g.length;
      return;
    }
    for (final i in g) {
      cur[i] = full[i];
    }
    if (g.length == 1) return;
    final int m = g.length ~/ 2;
    rec(g.sublist(0, m));
    rec(g.sublist(m));
  }

  final int b = max(1, idx.length ~/ 8);
  for (int i = 0; i < idx.length; i += b) {
    if (left <= target || overBudget()) break;
    rec(idx.sublist(i, min(idx.length, i + b)));
  }
  return cur;
}

/// 공개할 단서 개수. 비율이 1 이상이면 전부.
int revealTarget(int cellCount, double ratio) {
  if (ratio >= 1.0) return cellCount;
  return (cellCount * ratio).round();
}

/// 정답에서 결정적으로 뽑은 시드. 같은 정답 + 같은 비율이면 같은 배치가 나온다.
int clueSeed(List<List<int>> answer, double ratio) {
  int h = (ratio * 1000).round();
  for (final row in answer) {
    for (final v in row) {
      h = (h * 31 + v) & 0x7FFFFFFF;
    }
  }
  return h;
}

// ---------------------------------------------------------------------------
// 사각형: 앱의 자동풀기와 같은 전파 엔진(square_propagation_core)을 쓴다.
// ---------------------------------------------------------------------------

/// 사각형 보드가 보이는 단서만으로 추측 없이 끝까지 풀리는지.
///
/// 직접규칙 + 안팎 색칠 전파를 돌리고, 미정 변마다 "그어 본다 / 지워 본다"
/// 가설을 세워 모순이 나면 반대로 확정한다. 확정할 것이 없을 때까지 반복해
/// 모든 변이 정해지고 하나의 닫힌 고리가 되면 참.
bool isSquareUniqueByLogic(List<List<int>> nums, int rows, int cols) {
  final List<List<int>> w = emptyWorkingGrid(rows, cols);
  bool prop() {
    propagateDirectAndColoringSquare(w, rows, cols, nums);
    return isWorkingStateConsistent(w, rows, cols, nums) &&
        !hasInconsistentLoopTopology(w, rows, cols);
  }

  if (!prop()) return false;
  final List<int> ch = <int>[];
  bool hyp(int i, int j, int v) {
    ch
      ..clear()
      ..add(i * 1024 + j);
    w[i][j] = v;
    final bool contradiction =
        propagateHypothesisSquare(w, rows, cols, nums, changes: ch);
    for (final p in ch) {
      w[p ~/ 1024][p & 1023] = 0;
    }
    return contradiction;
  }

  bool progress = true;
  while (progress) {
    progress = false;
    for (int i = 0; i < w.length; i++) {
      for (int j = 0; j < w[i].length; j++) {
        if (w[i][j] != 0) continue;
        if (hyp(i, j, 1)) {
          w[i][j] = -1;
        } else if (hyp(i, j, -1)) {
          w[i][j] = 1;
        } else {
          continue;
        }
        if (!prop()) return false;
        progress = true;
      }
    }
  }
  for (final row in w) {
    for (final v in row) {
      if (v == 0) return false;
    }
  }
  return isSingleClosedLoop(w, rows, cols) &&
      isWorkingStateConsistent(w, rows, cols, nums);
}

/// 사각형 정답(앱의 edge 형식: 짝수 행 가로변, 홀수 행 세로변)에서 셀별 단서.
List<List<int>> squareCluesFromAnswer(List<List<int>> answer) {
  final int rows = answer.length ~/ 2;
  final int cols = answer.isEmpty ? 0 : answer[0].length;
  return List.generate(
      rows,
      (r) => List.generate(cols, (c) {
            int n = 0;
            if (answer[2 * r][c] == 1) n++;
            if (answer[2 * r + 2][c] == 1) n++;
            if (answer[2 * r + 1][c] == 1) n++;
            if (answer[2 * r + 1][c + 1] == 1) n++;
            return n;
          }));
}

/// 사각형 정답에 대해 정답이 하나뿐인 단서 배치(rows × cols, 숨김 -1)를 만든다.
/// 단서를 전부 보여도 논리로 안 풀리는 고리면 null.
List<List<int>>? carveSquareClues(
  List<List<int>> answer,
  double ratio, {
  int? seed,
  Duration? budget,
}) {
  final List<List<int>> full2d = squareCluesFromAnswer(answer);
  final int rows = full2d.length;
  if (rows == 0) return null;
  final int cols = full2d[0].length;
  final List<int> full = [for (final row in full2d) ...row];
  final List<int>? flat = carveClues(
    full,
    revealTarget(full.length, ratio),
    Random(seed ?? clueSeed(answer, ratio)),
    (c) => isSquareUniqueByLogic(_unflatten(c, rows, cols), rows, cols),
    budget: budget,
  );
  if (flat == null) return null;
  return _unflatten(flat, rows, cols);
}

List<List<int>> _unflatten(List<int> flat, int rows, int cols) =>
    List.generate(rows, (r) => flat.sublist(r * cols, r * cols + cols));

// ---------------------------------------------------------------------------
// 일반 그래프 솔버: 육각형·삼각형·트리헥스 공용.
//
// 판을 "면(단서 셀) - 변 - 꼭짓점" 그래프로 바꿔 같은 규칙을 적용한다.
//   • 면 규칙: 그은 변 수 == 단서면 나머지는 X, 그은 변 + 미정 == 단서면 전부 선.
//   • 꼭짓점 규칙: 차수는 0 또는 2.
//   • 고리 규칙: 닫힌 고리가 생겼는데 다른 선이 남아 있으면 모순. 고리 하나가
//     모든 선을 담으면 나머지 변은 전부 X.
//   • 가설: 미정 변을 그어 보고/지워 보고 모순이면 반대로 확정 (1단계 앞보기).
// 모든 규칙이 건전하므로 끝까지 풀리면 해는 하나뿐이다.
// ---------------------------------------------------------------------------

class LoopGraph {
  LoopGraph._(this.vertexCount, this.edgeA, this.edgeB, this.faceEdges,
      this.edgeFaces, this.vertexEdges);

  final int vertexCount;
  final Int32List edgeA;
  final Int32List edgeB;

  /// faceEdges[f]: 면 f 를 이루는 변 번호 (단서 셀 순서와 같은 면 번호).
  final List<Int32List> faceEdges;
  final List<Int32List> edgeFaces;
  final List<Int32List> vertexEdges;

  int get edgeCount => edgeA.length;
  int get faceCount => faceEdges.length;

  /// 면마다 (꼭짓점 키 a, b) 쌍 목록을 받아 그래프를 만든다. 꼭짓점 키는 아무
  /// 정수나 되며, 같은 키는 같은 꼭짓점, 같은 무순서 쌍은 같은 변이다.
  ///
  /// [faceEdgeIds] 가 주어지면 각 면의 i 번째 쌍이 몇 번 변인지 채워 넣는다
  /// (정답의 셀별 변 순서를 그래프 변 번호로 옮길 때 쓴다).
  factory LoopGraph.fromFaces(List<List<List<int>>> faces,
      {List<List<int>>? faceEdgeIds}) {
    final Map<int, int> vIndex = {};
    final Map<int, int> eIndex = {};
    final List<int> ea = [];
    final List<int> eb = [];
    final List<List<int>> fe = [];
    final List<List<int>> ef = [];
    for (int f = 0; f < faces.length; f++) {
      final List<int> ids = [];
      for (final pair in faces[f]) {
        final int a = vIndex.putIfAbsent(pair[0], () => vIndex.length);
        final int b = vIndex.putIfAbsent(pair[1], () => vIndex.length);
        final int lo = min(a, b), hi = max(a, b);
        final int key = lo * 4194304 + hi;
        final int e = eIndex.putIfAbsent(key, () {
          ea.add(lo);
          eb.add(hi);
          ef.add(<int>[]);
          return ea.length - 1;
        });
        ids.add(e);
        if (!ef[e].contains(f)) ef[e].add(f);
      }
      fe.add(ids);
      faceEdgeIds?.add(ids);
    }
    final int nv = vIndex.length;
    final List<List<int>> ve = List.generate(nv, (_) => <int>[]);
    for (int e = 0; e < ea.length; e++) {
      ve[ea[e]].add(e);
      ve[eb[e]].add(e);
    }
    return LoopGraph._(
      nv,
      Int32List.fromList(ea),
      Int32List.fromList(eb),
      [for (final l in fe) Int32List.fromList(l)],
      [for (final l in ef) Int32List.fromList(l)],
      [for (final l in ve) Int32List.fromList(l)],
    );
  }
}

/// [LoopGraph] 위의 추측 없는 논리 솔버. 변 값: 0 미정, 1 선, -1 X.
class GraphLogicSolver {
  GraphLogicSolver(this.g, this.clues)
      : vals = Int8List(g.edgeCount),
        _trail = Int32List(g.edgeCount + 1),
        _faceQueued = Uint8List(g.faceCount),
        _vertexQueued = Uint8List(g.vertexCount),
        _parent = Int32List(g.vertexCount),
        _deg = Int32List(g.vertexCount),
        _state = Int8List(g.vertexCount);

  final LoopGraph g;

  /// 면별 단서 (숨김 -1). 길이는 g.faceCount.
  final List<int> clues;
  final Int8List vals;

  final Int32List _trail;
  int _trailLen = 0;
  final List<int> _faceQ = [];
  final List<int> _vertexQ = [];
  final Uint8List _faceQueued;
  final Uint8List _vertexQueued;
  final Int32List _parent;
  final Int32List _deg;
  final Int8List _state;

  void _enqueueEdge(int e) {
    for (final f in g.edgeFaces[e]) {
      if (_faceQueued[f] == 0) {
        _faceQueued[f] = 1;
        _faceQ.add(f);
      }
    }
    _enqueueVertex(g.edgeA[e]);
    _enqueueVertex(g.edgeB[e]);
  }

  void _enqueueVertex(int v) {
    if (_vertexQueued[v] == 0) {
      _vertexQueued[v] = 1;
      _vertexQ.add(v);
    }
  }

  /// 변 [e] 를 [v] 로 정한다. 이미 반대로 정해져 있으면 false (모순).
  bool _set(int e, int v) {
    final int cur = vals[e];
    if (cur == v) return true;
    if (cur != 0) return false;
    vals[e] = v;
    _trail[_trailLen++] = e;
    _enqueueEdge(e);
    return true;
  }

  void _clearQueues() {
    for (final f in _faceQ) {
      _faceQueued[f] = 0;
    }
    for (final v in _vertexQ) {
      _vertexQueued[v] = 0;
    }
    _faceQ.clear();
    _vertexQ.clear();
  }

  void _undoTo(int mark) {
    while (_trailLen > mark) {
      vals[_trail[--_trailLen]] = 0;
    }
    _clearQueues();
  }

  /// 처음 한 번: 모든 면과 꼭짓점을 검사 대상으로 올린다.
  void _enqueueAll() {
    for (int f = 0; f < g.faceCount; f++) {
      if (_faceQueued[f] == 0) {
        _faceQueued[f] = 1;
        _faceQ.add(f);
      }
    }
    for (int v = 0; v < g.vertexCount; v++) {
      if (_vertexQueued[v] == 0) {
        _vertexQueued[v] = 1;
        _vertexQ.add(v);
      }
    }
  }

  bool _face(int f) {
    final int k = clues[f];
    if (k < 0) return true;
    final Int32List es = g.faceEdges[f];
    int on = 0, un = 0;
    for (final e in es) {
      final int v = vals[e];
      if (v == 1) {
        on++;
      } else if (v == 0) {
        un++;
      }
    }
    if (on > k || on + un < k) return false;
    if (un == 0) return true;
    int fill;
    if (on == k) {
      fill = -1;
    } else if (on + un == k) {
      fill = 1;
    } else {
      return true;
    }
    for (final e in es) {
      if (vals[e] == 0 && !_set(e, fill)) return false;
    }
    return true;
  }

  bool _vertex(int vtx) {
    final Int32List es = g.vertexEdges[vtx];
    int on = 0, un = 0, lastUn = -1;
    for (final e in es) {
      final int v = vals[e];
      if (v == 1) {
        on++;
      } else if (v == 0) {
        un++;
        lastUn = e;
      }
    }
    if (on > 2) return false;
    if (on == 1 && un == 0) return false;
    if (un == 0) return true;
    if (on == 2 || (on == 0 && un == 1)) {
      for (final e in es) {
        if (vals[e] == 0 && !_set(e, -1)) return false;
      }
    } else if (on == 1 && un == 1) {
      if (!_set(lastUn, 1)) return false;
    }
    return true;
  }

  int _find(int x) {
    int root = x;
    while (_parent[root] != root) {
      root = _parent[root];
    }
    while (_parent[x] != root) {
      final int next = _parent[x];
      _parent[x] = root;
      x = next;
    }
    return root;
  }

  /// 고리 규칙. 모순이면 false. 새로 정한 변이 있으면 큐에 올라간다.
  bool _loopRule() {
    final int nv = g.vertexCount;
    for (int v = 0; v < nv; v++) {
      _parent[v] = v;
      _deg[v] = 0;
      _state[v] = 0;
    }
    final int ne = g.edgeCount;
    int drawn = 0;
    for (int e = 0; e < ne; e++) {
      if (vals[e] != 1) continue;
      drawn++;
      final int a = g.edgeA[e], b = g.edgeB[e];
      _deg[a]++;
      _deg[b]++;
      final int ra = _find(a), rb = _find(b);
      if (ra != rb) _parent[ra] = rb;
    }
    if (drawn == 0) return true;
    // state: 1 = 지금까지 본 꼭짓점이 모두 차수 2 (닫힌 고리 후보), 2 = 열린 경로.
    for (int v = 0; v < nv; v++) {
      if (_deg[v] == 0) continue;
      final int r = _find(v);
      if (_deg[v] != 2) {
        _state[r] = 2;
      } else if (_state[r] == 0) {
        _state[r] = 1;
      }
    }
    int closed = 0, comps = 0;
    for (int v = 0; v < nv; v++) {
      if (_state[v] == 0) continue;
      comps++;
      if (_state[v] == 1) closed++;
    }
    if (closed >= 2 || (closed == 1 && comps > 1)) return false;
    if (closed == 1) {
      // 고리가 완성됐다 → 남은 변은 전부 X.
      for (int e = 0; e < ne; e++) {
        if (vals[e] == 0 && !_set(e, -1)) return false;
      }
      return true;
    }
    if (comps > 1) {
      // 같은 경로의 두 끝을 잇는 변은 다른 선을 남긴 채 고리를 닫으므로 X.
      for (int e = 0; e < ne; e++) {
        if (vals[e] != 0) continue;
        final int a = g.edgeA[e], b = g.edgeB[e];
        if (_deg[a] == 1 && _deg[b] == 1 && _find(a) == _find(b)) {
          if (!_set(e, -1)) return false;
        }
      }
    }
    return true;
  }

  /// 큐가 빌 때까지 규칙을 적용한다. 모순이면 false.
  bool _propagate() {
    while (true) {
      while (_faceQ.isNotEmpty || _vertexQ.isNotEmpty) {
        if (_faceQ.isNotEmpty) {
          final int f = _faceQ.removeLast();
          _faceQueued[f] = 0;
          if (!_face(f)) {
            _clearQueues();
            return false;
          }
        } else {
          final int v = _vertexQ.removeLast();
          _vertexQueued[v] = 0;
          if (!_vertex(v)) {
            _clearQueues();
            return false;
          }
        }
      }
      final int before = _trailLen;
      if (!_loopRule()) {
        _clearQueues();
        return false;
      }
      if (_trailLen == before) return true;
    }
  }

  /// 변 [e] 를 [v] 로 가정하면 모순인지. 상태는 원래대로 되돌린다.
  bool _contradicts(int e, int v) {
    final int mark = _trailLen;
    final bool bad = !_set(e, v) || !_propagate();
    _undoTo(mark);
    return bad;
  }

  bool _isComplete() {
    for (final v in vals) {
      if (v == 0) return false;
    }
    for (int f = 0; f < g.faceCount; f++) {
      final int k = clues[f];
      if (k < 0) continue;
      int on = 0;
      for (final e in g.faceEdges[f]) {
        if (vals[e] == 1) on++;
      }
      if (on != k) return false;
    }
    // 꼭짓점 차수 0/2 와 고리 하나는 _propagate 가 보장하지만 한 번 더 확인.
    _clearQueues();
    if (!_loopRule()) return false;
    int drawn = 0;
    for (final v in vals) {
      if (v == 1) drawn++;
    }
    if (drawn == 0) return false;
    for (int v = 0; v < g.vertexCount; v++) {
      if (_deg[v] != 0 && _deg[v] != 2) return false;
    }
    int closed = 0;
    for (int v = 0; v < g.vertexCount; v++) {
      if (_state[v] == 1) closed++;
    }
    return closed == 1;
  }

  /// 추측 없이 끝까지 풀리면 true (이때 해는 하나뿐이다).
  bool solveByLogic() {
    _undoTo(0);
    _enqueueAll();
    if (!_propagate()) return false;
    bool progress = true;
    while (progress) {
      progress = false;
      for (int e = 0; e < g.edgeCount; e++) {
        if (vals[e] != 0) continue;
        int forced = 0;
        if (_contradicts(e, 1)) {
          forced = -1;
        } else if (_contradicts(e, -1)) {
          forced = 1;
        }
        if (forced == 0) continue;
        if (!_set(e, forced) || !_propagate()) return false;
        progress = true;
      }
    }
    return _isComplete();
  }

  /// 해의 개수를 [cap] 개까지 센다 (완전 탐색, 검증·테스트용).
  /// [nodeLimit] 를 넘기면 -1.
  int countSolutions({int cap = 2, int nodeLimit = 2000000}) {
    _undoTo(0);
    _enqueueAll();
    if (!_propagate()) return 0;
    int found = 0;
    int nodes = 0;
    bool aborted = false;
    void dfs() {
      if (found >= cap || aborted) return;
      if (++nodes > nodeLimit) {
        aborted = true;
        return;
      }
      final int e = _pickBranch();
      if (e < 0) {
        if (_isComplete()) found++;
        return;
      }
      for (final v in const [1, -1]) {
        final int mark = _trailLen;
        if (_set(e, v) && _propagate()) dfs();
        _undoTo(mark);
        if (found >= cap || aborted) return;
      }
    }

    dfs();
    return aborted ? -1 : found;
  }

  /// 분기할 변: 선 끝(차수 1 꼭짓점)에 붙은 미정 변을 우선.
  int _pickBranch() {
    int first = -1;
    for (int v = 0; v < g.vertexCount; v++) {
      int on = 0, cand = -1;
      for (final e in g.vertexEdges[v]) {
        final int x = vals[e];
        if (x == 1) {
          on++;
        } else if (x == 0 && cand < 0) {
          cand = e;
        }
      }
      if (cand < 0) continue;
      if (on == 1) return cand;
      if (first < 0) first = cand;
    }
    return first;
  }
}

/// 그래프 판에서 정답이 하나뿐인 단서 배치를 만든다. [full] 은 면별 전체 단서.
List<int>? carveGraphClues(
  LoopGraph g,
  List<int> full,
  double ratio,
  int seed, {
  Duration? budget,
}) {
  return carveClues(
    full,
    revealTarget(full.length, ratio),
    Random(seed),
    (c) => GraphLogicSolver(g, c).solveByLogic(),
    budget: budget,
  );
}

// ---------------------------------------------------------------------------
// 도형별 그래프와 단서
// ---------------------------------------------------------------------------

/// 사각형 판 그래프 (검증·테스트용. 앱은 사각형 전용 엔진을 쓴다).
/// 면 번호 = r * cols + c, 변 순서 = 위, 아래, 왼쪽, 오른쪽.
LoopGraph squareGraph(int rows, int cols) {
  int v(int r, int c) => r * (cols + 1) + c;
  return LoopGraph.fromFaces([
    for (int r = 0; r < rows; r++)
      for (int c = 0; c < cols; c++)
        [
          [v(r, c), v(r, c + 1)],
          [v(r + 1, c), v(r + 1, c + 1)],
          [v(r, c), v(r + 1, c)],
          [v(r, c + 1), v(r + 1, c + 1)],
        ],
  ]);
}

/// 육각형 판 그래프. 면 번호 = r * cols + c, 변 순서는 정답 형식(셀당 6개)과 같다.
LoopGraph hexagonGraph(int rows, int cols) {
  final HexagonPuzzle shape = HexagonPuzzle(rows, cols);
  return LoopGraph.fromFaces([
    for (int r = 0; r < rows; r++)
      for (int c = 0; c < cols; c++) shape.getEdgeVertices(r, c),
  ]);
}

/// 육각형 정답(행마다 cols*6 개)에서 셀별 단서 (rows × cols).
List<List<int>> hexagonCluesFromAnswer(List<List<int>> answer) {
  final int rows = answer.length;
  final int cols = rows == 0 ? 0 : answer[0].length ~/ 6;
  return List.generate(
      rows,
      (r) => List.generate(cols, (c) {
            int n = 0;
            for (int e = 0; e < 6; e++) {
              if (answer[r][c * 6 + e] == 1) n++;
            }
            return n;
          }));
}

/// 육각형 정답에 대해 정답이 하나뿐인 단서 배치(rows × cols, 숨김 -1). 실패 시 null.
List<List<int>>? carveHexagonClues(
  List<List<int>> answer,
  double ratio, {
  int? seed,
  Duration? budget,
}) {
  final List<List<int>> full2d = hexagonCluesFromAnswer(answer);
  final int rows = full2d.length;
  if (rows == 0) return null;
  final int cols = full2d[0].length;
  final List<int>? flat = carveGraphClues(
    hexagonGraph(rows, cols),
    [for (final row in full2d) ...row],
    ratio,
    seed ?? clueSeed(answer, ratio),
    budget: budget,
  );
  return flat == null ? null : _unflatten(flat, rows, cols);
}

/// 삼각형 판 그래프. 면 번호 = r * triPerRow + i.
LoopGraph triangleGraph(int rows, int cols) {
  final TrianglePuzzle shape = TrianglePuzzle(rows, cols);
  return LoopGraph.fromFaces([
    for (int r = 0; r < rows; r++)
      for (int i = 0; i < shape.triPerRow; i++) shape.edgeVertexPairs(r, i),
  ]);
}

/// 삼각형 퍼즐의 solution 으로 정답이 하나뿐인 clue 를 만든다. 실패 시 null.
List<List<int>>? carveTriangleClues(
  TrianglePuzzle puzzle,
  double ratio, {
  int? seed,
  Duration? budget,
}) {
  final int rows = puzzle.rows;
  final int w = puzzle.triPerRow;
  final List<int>? flat = carveGraphClues(
    triangleGraph(rows, puzzle.cols),
    [for (final row in puzzle.solution) ...row],
    ratio,
    seed ?? clueSeed(puzzle.solution, ratio),
    budget: budget,
  );
  return flat == null ? null : _unflatten(flat, rows, w);
}

/// 트리헥스 판 그래프. 면 순서: 육각형 셀 (r * cols + c) 다음에 삼각형 셀
/// (`enumerateTriangles().ids` 정렬 순).
LoopGraph trihexGraph(int rows, int cols) {
  final TrihexGenerator gen = TrihexGenerator(rows, cols);
  final tri = gen.enumerateTriangles();
  final List<List<List<int>>> faces = [];
  for (int r = 0; r < rows; r++) {
    for (int c = 0; c < cols; c++) {
      final List<int> m = gen.hexCellVerticesOf(r, c);
      faces.add([
        for (int i = 0; i < 6; i++) [m[i], m[(i + 1) % 6]],
      ]);
    }
  }
  for (final id in tri.ids) {
    final rep = tri.rep[id]!;
    final List<int> t = gen.triangleVerticesOf(rep[0], rep[1], rep[2]);
    faces.add([
      [t[0], t[1]],
      [t[0], t[2]],
      [t[1], t[2]],
    ]);
  }
  return LoopGraph.fromFaces(faces);
}

/// 트리헥스 퍼즐(전체 단서가 들어 있는 상태)의 hexClue/triClue 를 정답이 하나뿐인
/// 배치로 바꾼다. 성공하면 true, 이 고리로는 안 되면 false (퍼즐은 그대로).
bool carveTrihexClues(
  TrihexPuzzle puzzle,
  double ratio, {
  int? seed,
  Duration? budget,
}) {
  final int rows = puzzle.rows, cols = puzzle.cols;
  final List<int> full = [
    for (int r = 0; r < rows; r++)
      for (int c = 0; c < cols; c++) puzzle.hexSolution[r][c],
    for (final id in puzzle.triangleIds) puzzle.triSolution[id] ?? 0,
  ];
  int h = (ratio * 1000).round();
  for (final v in full) {
    h = (h * 31 + v) & 0x7FFFFFFF;
  }
  for (final e in (puzzle.activeEdges.toList()..sort())) {
    h = (h * 31 + (e & 0x7FFFFFFF)) & 0x7FFFFFFF;
  }
  final List<int>? flat = carveGraphClues(
    trihexGraph(rows, cols),
    full,
    ratio,
    seed ?? h,
    budget: budget,
  );
  if (flat == null) return false;
  int k = 0;
  for (int r = 0; r < rows; r++) {
    for (int c = 0; c < cols; c++) {
      puzzle.hexClue[r][c] = flat[k++];
    }
  }
  for (final id in puzzle.triangleIds) {
    puzzle.triClue[id] = flat[k++];
  }
  return true;
}
