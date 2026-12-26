import 'package:flutter/foundation.dart';

/// AdMob 설정 (앱 ID / 광고 단위 ID) — 이 파일 한 곳에서만 관리한다.
///
/// Android: 실제 AdMob 앱("Slitherlink Puzzle", 2026-12-02 등록)과 보상형 광고 단위
/// "hint_rewarded" 를 쓴다. 단, 릴리스 빌드에서만 실제 광고 단위를 쓰고 디버그·프로파일
/// 빌드는 Google 테스트 광고 단위를 쓴다(개발 중 실제 광고를 누르면 무효 트래픽으로
/// 계정이 제재될 수 있다).
/// iOS: 보류 중이라 테스트 ID 그대로다. 출시할 때 AdMob 에 iOS 앱과 광고 단위를 만들고
/// 아래 iOS 값과 ios/Runner/Info.plist 의 GADApplicationIdentifier 를 바꾼다.
/// 앱 ID 는 네이티브 파일(AndroidManifest.xml 의 APPLICATION_ID meta-data,
/// Info.plist 의 GADApplicationIdentifier)에서 읽히므로 함께 바꾼다.
/// 자세한 내용은 docs/ADS.md 참고.
class AdConfig {
  AdConfig._();

  /// (참고용) AdMob 앱 ID — 실제 값은 네이티브 파일에서 읽힌다.
  static const String androidAppId = 'ca-app-pub-7187962267823593~4078700906';
  static const String iosAppId = 'ca-app-pub-3940256099942544~1458002511';

  /// 힌트용 보상형 광고 단위 ID. Android 는 실제 값, iOS 는 아직 테스트 값.
  static const String rewardedHintAdUnitIdAndroid =
      'ca-app-pub-7187962267823593/5432145178';
  static const String rewardedHintAdUnitIdIos =
      'ca-app-pub-3940256099942544/1712485313';

  /// Google 공식 테스트 보상형 광고 단위 (디버그·프로파일 빌드용).
  static const String testRewardedAndroid = 'ca-app-pub-3940256099942544/5224354917';
  static const String testRewardedIos = 'ca-app-pub-3940256099942544/1712485313';

  /// 현재 플랫폼의 보상형 광고 단위 ID. 미지원 플랫폼이면 null.
  static String? get rewardedHintAdUnitId {
    if (kIsWeb) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return kReleaseMode ? rewardedHintAdUnitIdAndroid : testRewardedAndroid;
      case TargetPlatform.iOS:
        return kReleaseMode ? rewardedHintAdUnitIdIos : testRewardedIos;
      default:
        return null;
    }
  }
}
