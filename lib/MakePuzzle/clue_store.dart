import 'dart:convert';

import '../Platform/ExtractData.dart'
    if (dart.library.html) '../Platform/ExtractDataWeb.dart';

/// 새 퍼즐의 단서 배치(숨김 -1)를 정답과 함께 저장해 이어하기에서 그대로 복원한다.
///
/// 키는 "{loadKey}_clue". loadKey 가 "square_generate_", "square_small_",
/// "hexagon_generate_" 등으로 시작하므로 앱 시작 시 정리(Splash.shouldKeepKey)
/// 에서도 남는다. 키가 없으면(정답 하나짜리 생성 이전의 저장본) 호출자는 예전
/// 방식(정답 해시로 가리기)으로 단서를 만든다.
class ClueStore {
  static String keyFor(String loadKey) => "${loadKey}_clue";

  /// [clue] 가 null 이면 키를 지운다 (예전 방식으로 가린다는 뜻).
  static Future<void> save(String loadKey, List<List<int>>? clue) async {
    final ExtractData prefs = ExtractData();
    if (clue == null) {
      if (await prefs.containsKey(keyFor(loadKey))) {
        await prefs.removeKey(keyFor(loadKey));
      }
      return;
    }
    await prefs.saveDataToLocal(keyFor(loadKey), jsonEncode(clue));
  }

  static Future<List<List<int>>?> load(String loadKey) async {
    final ExtractData prefs = ExtractData();
    final dynamic raw = await prefs.getDataFromLocal(keyFor(loadKey));
    if (raw == null) return null;
    try {
      final List<dynamic> decoded = jsonDecode(raw.toString());
      final List<List<int>> out = decoded
          .map<List<int>>((row) => (row as List).map((v) => (v as num).toInt()).toList())
          .toList();
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }
}
