import 'package:flutter/foundation.dart';

/// AdMob 설정 (앱 ID / 광고 단위 ID) — 이 파일 한 곳에서만 관리한다.
///
/// 현재는 Google 공식 "테스트 ID" 이다. 실제 광고를 내보내려면:
///  1) AdMob 콘솔에서 앱(Android/iOS)과 "보상형" 광고 단위를 만든다.
///  2) 아래 [rewardedHintAdUnitIdAndroid] / [rewardedHintAdUnitIdIos] 를
///     실제 광고 단위 ID 로 교체한다.
///  3) 앱 ID 는 AndroidManifest.xml 의 APPLICATION_ID meta-data 와
///     ios/Runner/Info.plist 의 GADApplicationIdentifier 에도 넣는다
///     (네이티브 설정에서 읽히므로 두 파일도 함께 교체).
/// 자세한 내용은 docs/ADS.md 참고.
class AdConfig {
  AdConfig._();

  /// (참고용) AdMob 앱 ID — 실제 값은 네이티브 파일에서 읽힌다.
  static const String androidAppId = 'ca-app-pub-3940256099942544~3347511713';
  static const String iosAppId = 'ca-app-pub-3940256099942544~1458002511';

  /// 힌트용 보상형 광고 단위 ID (테스트).
  static const String rewardedHintAdUnitIdAndroid =
      'ca-app-pub-3940256099942544/5224354917';
  static const String rewardedHintAdUnitIdIos =
      'ca-app-pub-3940256099942544/1712485313';

  /// 현재 플랫폼의 보상형 광고 단위 ID. 미지원 플랫폼이면 null.
  static String? get rewardedHintAdUnitId {
    if (kIsWeb) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return rewardedHintAdUnitIdAndroid;
      case TargetPlatform.iOS:
        return rewardedHintAdUnitIdIos;
      default:
        return null;
    }
  }
}
