// ignore_for_file: file_names
import 'package:firebase_auth/firebase_auth.dart' hide UserInfo;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../User/UserInfo.dart';
import '../crash_reporting.dart';
import '../firebase_options.dart';
import 'EnterScene.dart';
import '../Platform/ExtractData.dart'
if (dart.library.html) '../Platform/ExtractDataWeb.dart'; // 조건부 import

class Splash extends StatefulWidget {
  const Splash({super.key});

  @override
  SplashState createState() => SplashState();
}

class SplashState extends State<Splash> {
  late Future<void> _initializeSetting;

  @override
  void initState() {
    super.initState();
    _initializeSetting = loading(); // Firebase 초기화 한 번만 호출
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: FutureBuilder(
        future: _initializeSetting,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(
                child: CircularProgressIndicator(),
              ),
            );
          } else if (snapshot.hasError) {
            return Scaffold(
              body: Center(
                child: Text('Error: ${snapshot.error}'),
              ),
            );
          } else {
            return const EnterScene(); // 초기화 완료 후 EnterScene 표시
          }
        },
      ),
    );
  }

  Future<void> loading() async {
    await firebase();
    await setUserInfo();
    await clearKeys();

    await Future.delayed(const Duration(milliseconds: 500));
  }

  Future<void> firebase() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Android 는 google-services 플러그인(Crashlytics 용)이 google-services.json 으로
      // 네이티브 [DEFAULT] 앱을 먼저 만든다. 여기서 다른 options 를 넘기면
      // [core/duplicate-app] 오류로 앱이 시작되지 않으므로 네이티브 설정을 그대로 쓴다.
      await Firebase.initializeApp();
    } else {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    setupCrashReporting();

    if(FirebaseAuth.instance.currentUser != null) {
      UserInfo.authState = true;
    }
  }

  Future<void> setUserInfo() async {
    await UserInfo.init();
  }

  Future<void> clearKeys() async {
    //remove SharedPreference's keys | web local storage's keys
    //이어하기, 설정, 진행도 등 보존이 필요한 키는 유지
    await ExtractData().removeKeyAllExcept(shouldKeepKey);
  }

  /// 앱 시작 시 정리에서 보존할 저장소 키인지 여부.
  static bool shouldKeepKey(String key) {
    return
      key.contains("_continue") ||
      key.contains("_doValue") ||
      key.contains("_doSubmit") ||
      key.contains("_do") ||
      key == "continuePuzzle" ||
      key == "continuePuzzleDate" ||
      key == "completed" ||
      key == "setting" ||
      key == "progress" ||
      key.startsWith("square_generate_") ||
      key.startsWith("square_small_") ||
      key.startsWith("triangle_generate_") ||
      key.startsWith("hexagon_generate_") ||
      key.startsWith("trihex_generate_") ||
      // PuzzleCache: 남은 캐시 퍼즐과 "이미 본 퍼즐" 해시. 지우면 실행할 때마다
      // 번들 퍼즐이 같은 순서로 다시 나오고 중복 방지가 동작하지 않는다.
      key.startsWith("puzzle_cache_") ||
      key == "puzzle_seen_hashes";
  }
}