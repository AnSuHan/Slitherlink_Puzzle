import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Crashlytics 를 지원하는 플랫폼인가 (Android·iOS 만. 웹·데스크톱은 SDK 가 없다).
bool get crashReportingSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Firebase.initializeApp 직후 한 번 호출한다.
///  - Flutter 프레임워크 오류(FlutterError)와 잡히지 않은 비동기 오류(PlatformDispatcher)를 Crashlytics 로 보낸다.
///  - 디버그 빌드에서는 수집하지 않는다(개발 중 오류가 대시보드를 채우지 않게).
/// 보내는 정보: 오류 내용·스택, 기기 모델·OS 버전, 앱 버전. 개인정보(이메일 등)는 넣지 않는다.
void setupCrashReporting() {
  if (!crashReportingSupported) return;
  final crashlytics = FirebaseCrashlytics.instance;
  crashlytics.setCrashlyticsCollectionEnabled(!kDebugMode);
  FlutterError.onError = crashlytics.recordFlutterFatalError;
  PlatformDispatcher.instance.onError = (error, stack) {
    crashlytics.recordError(error, stack, fatal: true);
    return true;
  };
}
