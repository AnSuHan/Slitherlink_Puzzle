// ignore_for_file: file_names
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;
import '../Platform/ExtractData.dart'
if (dart.library.html) '../Platform/ExtractDataWeb.dart'; // 조건부 import

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, kDebugMode;

import 'AccountFlow.dart';
import 'package:slitherlink_project/dev_log.dart';

class UserInfo {
  // 디버그 전용 기능은 빌드 모드를 따른다 (릴리스 빌드에서는 항상 꺼짐)
  static bool isDebug = kDebugMode;
  static Map<String, bool> debugMode = {
    "Answer_showCycle" : false,
    "use_KeyInput" : kDebugMode,
    "enable_extract" : false,
    "debug_snackBar" : kDebugMode,
    "loadTestAnswer" : kDebugMode,      //class Answer - getTestSquare()
    "howToPlay_followSteps" : true,
    "print_isUpdating" : false,
    "print_methodName" : false,
  };

  static bool authState = false;
  static Map<String, int> progress = {
    "square_small" : 0,
    "triangle_small" : 0
  };   //finish progress
  static Map<String, int> completed = {};  //completed puzzle count by type
  //set value when pushing start button & reset when complete puzzle
  static Set<String> continuePuzzle = {};
  static Map<String, String> continuePuzzleDate = {};
  static Map<String, String> setting = {
    "theme" : "default",
    "language" : "english",
    "appbar_mode" : "fixed", //fixed | toggle
    "button_alignment" : "right"
  };
  static List<String> language = ["english", "korean"];
  /// 이어하기 목록이 바뀔 때마다 값이 증가한다 (메인 화면이 구독해 갱신)
  static final ValueNotifier<int> continueChanged = ValueNotifier<int>(0);

  ///load data from firestore
  static Future<void> init() async {
    FirebaseFirestore db = FirebaseFirestore.instance;
    User? user = FirebaseAuth.instance.currentUser;

    if(user != null) {
      authState = true;
      // Fetch the document for the current user.
      // 오프라인/권한 오류/응답 지연으로 실패해도 앱 시작(Splash)이 막히면 안 되므로
      // 예외를 삼키고 현재 메모리 값으로 계속 진행한다. (완료 횟수는
      // incrementCompleted 가 서버 측 increment 로 기록하므로 덮어쓰지 않는다)
      DocumentSnapshot? snapshot;
      try {
        snapshot = await db.collection("users").doc(user.email).get()
            .timeout(const Duration(seconds: 8));
      } catch (e) {
        devLog('UserInfo.init remote load failed: $e');
      }

      if (snapshot == null) {
        // 원격 로드 실패: 기존 값 유지
      } else {
        Map<String, dynamic>? data =
            snapshot.exists ? snapshot.data() as Map<String, dynamic>? : null;
        if (data != null && data['progress'] is Map) {
          Map<String, dynamic> instProgress = Map<String, dynamic>.from(data['progress']);
          progress["square_small"] = (instProgress['square_small'] as num?)?.toInt() ?? 0;
          progress["triangle_small"] = (instProgress['triangle_small'] as num?)?.toInt() ?? 0;
        } else {
          progress = {"square_small": 0, "triangle_small": 0};
        }
        Map<String, int> remoteCompleted = {};
        if (data != null && data['completed'] is Map) {
          Map<String, dynamic> instCompleted = Map<String, dynamic>.from(data['completed']);
          remoteCompleted = instCompleted.map((k, v) => MapEntry(k, (v as num).toInt()));
        }

        // 가입은 됐는데 문서 생성이 실패했던 계정 복구: 문서가 없으면 만들고,
        // 계정으로 옮기지 못한 로컬 완료 이력이 남아 있으면 함께 반영한다.
        final plan = planUserDocSync(
          exists: snapshot.exists,
          remoteCompleted: remoteCompleted,
          pendingLocal: await _readLocalCompleted(),
          fromCache: snapshot.metadata.isFromCache,
        );
        completed = plan.completed;
        // 캐시에서 온 "문서 없음" 은 믿지 않는다 (서버 문서를 덮어쓸 수 있음)
        final bool canCreate = !snapshot.metadata.isFromCache;
        if (plan.needsWrite && (!plan.createDoc || canCreate)) {
          try {
            final ref = db.collection("users").doc(user.email);
            if (plan.createDoc) {
              await ref.set(buildUserDoc(user.email, plan.completed))
                  .timeout(const Duration(seconds: 8));
            } else {
              await ref.set({
                "completed": {
                  for (final e in plan.increments.entries)
                    e.key: FieldValue.increment(e.value),
                },
              }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
            }
            await clearLocalCompleted();
          } catch (e) {
            // 실패하면 로컬 이력을 남겨 두고 다음 실행 때 다시 시도한다
            devLog('UserInfo.init user doc sync failed: $e');
          }
        }
      }
    } else {
      // 로그아웃 상태: 로컬에서만 완료 이력 로드
      await loadCompleted();
    }

    //remember setting (첫 화면이 언어를 읽기 전에 끝나도록 기다린다)
    await loadSetting();
    loadContinuePuzzle();
  }

  ///shape`_`size
  static int getProgress(String puzzleType) {
    if(progress.containsKey(puzzleType)) {
      return progress[puzzleType]!;
    }
    else {
      return -1;
    }
  }

  static String getAllProgress() {
    StringBuffer buffer = StringBuffer();
    progress.forEach((key, value) {
      buffer.write('$key : $value\n');
    });
    return buffer.toString().trim();
  }

  static void clearPuzzle(String key) {
    devLog("in clearPuzzle : $key");
    continuePuzzle.remove(key);
    continuePuzzleDate.remove(key);
    saveContinuePuzzle();
    continueChanged.value++;
  }

  /// save at start in EnterScene.dart & pop at GameSceneStateSquare.dart when complete
  /// input should be "puzzleShape`_`puzzleSize`_`puzzleLevel
  static void addContinuePuzzle(String input) {
    continuePuzzle.add(input);
    saveContinuePuzzle();
  }

  /// increment completed count when puzzle is solved
  static void incrementCompleted(String loadKey) {
    var token = loadKey.split("_");
    String category;
    if (token.length >= 3 && token[1] == "generate") {
      category = "${token[0]}_${token[2]}"; // e.g. "square_10x10"
    } else {
      category = "${token[0]}_${token[1]}"; // e.g. "square_small"
    }
    completed[category] = (completed[category] ?? 0) + 1;

    final User? user = authState ? FirebaseAuth.instance.currentUser : null;
    if (user != null) {
      // 로그인 상태: 메모리 값 전체를 덮어쓰지 않고 해당 항목만 서버에서 +1.
      // 시작 시 원격 로드에 실패해 메모리 값이 0 부터 시작했더라도 서버에
      // 쌓여 있던 완료 횟수를 잃지 않는다.
      FirebaseFirestore.instance
          .collection("users")
          .doc(user.email)
          .set({"completed": {category: FieldValue.increment(1)}}, SetOptions(merge: true))
          .catchError((e) {
        devLog('incrementCompleted remote failed: $e');
      });
    } else {
      saveCompleted();
    }
  }

  static Future<void> saveCompleted() async {
    if (authState) {
      // 로그인 상태: Firestore 에 저장 (기기 변경 시에도 유지)
      User? user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        try {
          await FirebaseFirestore.instance
              .collection("users")
              .doc(user.email)
              .set({"completed": completed}, SetOptions(merge: true));
        } catch (e) {
          devLog('saveCompleted remote failed: $e');
        }
      }
    } else {
      // 비로그인 상태: 로컬에만 저장
      await ExtractData().saveDataToLocal("completed", jsonEncode(completed));
    }
  }

  static Future<void> loadCompleted() async {
    completed = await _readLocalCompleted() ?? {};
  }

  /// 로컬에 저장된 완료 이력. 없거나 읽을 수 없으면 null.
  static Future<Map<String, int>?> _readLocalCompleted() async {
    try {
      final data = await ExtractData().getDataFromLocal("completed");
      if (data == null) return null;
      Map<String, dynamic> map = jsonDecode(data.toString());
      return map.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return null;
    }
  }

  /// 로컬 SharedPreferences 의 completed 키를 제거
  static Future<void> clearLocalCompleted() async {
    final prefs = ExtractData();
    if (await prefs.containsKey("completed")) {
      await prefs.removeKey("completed");
    }
  }

  static String getCompletedSummary() {
    if (completed.isEmpty) return "0";
    StringBuffer buffer = StringBuffer();
    completed.forEach((key, value) {
      buffer.write('$key : $value\n');
    });
    return buffer.toString().trim();
  }

  static int getTotalCompleted() {
    int total = 0;
    completed.forEach((_, value) { total += value; });
    return total;
  }

  static Set<String> getContinuePuzzle() {
    return continuePuzzle;
  }

  static Future<void> saveContinuePuzzle() async {
    final prefs = ExtractData();
    await prefs.saveDataToLocal(
      "continuePuzzle", jsonEncode(continuePuzzle.toList()),
    );
    await prefs.saveDataToLocal(
      "continuePuzzleDate", jsonEncode(continuePuzzleDate),
    );
  }

  static Future<void> loadContinuePuzzle() async {
    final prefs = ExtractData();
    String? data = await prefs.getDataFromLocal("continuePuzzle");
    if (data != null) {
      List<dynamic> list = jsonDecode(data);
      continuePuzzle = list.map((e) => e.toString()).toSet();
    }
    String? dateData = await prefs.getDataFromLocal("continuePuzzleDate");
    if (dateData != null) {
      Map<String, dynamic> map = jsonDecode(dateData);
      continuePuzzleDate = map.map((k, v) => MapEntry(k, v.toString()));
    }
  }

  static String getPuzzleCreatedDate(String key) {
    return continuePuzzleDate[key] ?? "";
  }

  static Map<String, String> getSettingAll() {
    return setting;
  }

  static String? getSetting(String key) {
    if(setting.containsKey(key)) {
      return setting[key];
    }
    return null;
  }

  static Future<void> setSettingAll(Map<String, String> value) async {
    Iterable<String> keys = setting.keys;
    for(String key in keys) {
      if(value.containsKey(key)) {
        setting[key] = value[key]!;
      }
    }

    String settingJson = jsonEncode(setting);
    await ExtractData().saveDataToLocal("setting", settingJson);
  }

  static Future<void> loadSetting() async {
    String? settingJson = await ExtractData().getDataFromLocal("setting");

    if (settingJson != null) {
      Map<String, dynamic> loadedSettings = jsonDecode(settingJson);
      // 기본값 위에 덮어쓴다: 예전 저장본에 없는 키가 있어도 getter 가 깨지지 않는다.
      setting = <String, String>{
        ...setting,
        ...loadedSettings.map((key, value) => MapEntry(key, value.toString())),
      };
    } else {
      // 첫 실행(저장된 설정 없음): 앱 언어를 기기 언어에 맞춘다.
      setting["language"] =
          defaultLanguageFor(PlatformDispatcher.instance.locale.languageCode);
    }
    devLog("setting : $setting");
  }

  /// 기기 언어 코드 → 앱 언어 설정값. 한국어 기기는 한국어, 그 밖에는 영어.
  static String defaultLanguageFor(String languageCode) {
    return languageCode.toLowerCase() == 'ko' ? "korean" : "english";
  }

  static String getLanguage() {
    return setting["language"]!;
  }

  static void setLanguage(String lang) {
    if(language.contains(lang)) {
      setting["language"] = lang;
    }
  }

  ///true : left, false : right
  static bool getButtonAlignment() {
    return setting["button_alignment"]!.compareTo("left") == 0 ? true : false;
  }

  static String getAppbarMode() {
    return setting["appbar_mode"]!;
  }
}