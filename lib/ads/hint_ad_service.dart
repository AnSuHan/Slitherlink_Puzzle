import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_config.dart';

/// 보상형 광고 표시 결과.
enum RewardedShowResult {
  /// 광고를 끝까지 시청해 보상을 받음.
  earned,

  /// 보상 없이 닫음.
  dismissed,

  /// 표시할 광고가 없거나 표시 실패.
  unavailable,
}

/// 실제 광고 SDK 와의 접점. 테스트에서는 가짜로 교체한다.
abstract class RewardedAdDriver {
  /// 이 플랫폼에서 광고를 지원하는가 (Android/iOS 만).
  bool get supported;

  /// 광고 SDK 초기화.
  Future<void> initialize();

  /// 광고 한 건을 미리 로드 (이미 있으면 무시).
  void preload();

  /// 로드된 광고가 있는가.
  bool get isLoaded;

  /// 로드된 광고를 표시하고 결과를 돌려준다. 끝나면 다음 광고를 로드한다.
  Future<RewardedShowResult> show();
}

/// "힌트 보기 전 보상형 광고" 판단 로직.
///  - 미지원 플랫폼 / 광고 미로드 / 표시 실패 → true (fail-open, 사용자를 막지 않음)
///  - 광고 시청 완료 → true
///  - 보상 없이 중간에 닫음 → false
///  - 광고 표시 중 재진입 → false
class HintAdService {
  HintAdService({RewardedAdDriver? driver}) : _driver = driver ?? AdMobDriver();

  static final HintAdService instance = HintAdService();

  final RewardedAdDriver _driver;
  bool _showing = false;

  /// 앱 시작 시 한 번 호출 (await 하지 않아도 된다).
  Future<void> init() async {
    if (!_driver.supported) return;
    try {
      await _driver.initialize();
      _driver.preload();
    } catch (e) {
      debugPrint('[Ads] init 실패: $e');
    }
  }

  /// 힌트를 보여줘도 되면 true.
  Future<bool> showRewardedForHint() async {
    if (!_driver.supported) return true;
    if (_showing) return false;
    _showing = true;
    try {
      if (!_driver.isLoaded) {
        _driver.preload(); // 다음을 위해 재로드, 이번엔 통과
        return true;
      }
      final r = await _driver.show();
      switch (r) {
        case RewardedShowResult.earned:
        case RewardedShowResult.unavailable:
          return true;
        case RewardedShowResult.dismissed:
          return false;
      }
    } catch (e) {
      debugPrint('[Ads] 표시 오류(통과 처리): $e');
      return true;
    } finally {
      _showing = false;
    }
  }
}

/// google_mobile_ads 기반 실제 구현.
class AdMobDriver implements RewardedAdDriver {
  RewardedAd? _ad;
  bool _loading = false;

  @override
  bool get supported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  @override
  Future<void> initialize() async {
    await MobileAds.instance.initialize();
  }

  @override
  bool get isLoaded => _ad != null;

  @override
  void preload() {
    final unitId = AdConfig.rewardedHintAdUnitId;
    if (unitId == null || _ad != null || _loading) return;
    _loading = true;
    RewardedAd.load(
      adUnitId: unitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _loading = false;
          _ad = ad;
        },
        onAdFailedToLoad: (err) {
          _loading = false;
          debugPrint('[Ads] 로드 실패: $err');
        },
      ),
    );
  }

  @override
  Future<RewardedShowResult> show() {
    final ad = _ad;
    if (ad == null) return Future.value(RewardedShowResult.unavailable);
    _ad = null;
    final completer = Completer<RewardedShowResult>();
    var earned = false;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (a) {
        a.dispose();
        preload();
        if (!completer.isCompleted) {
          completer.complete(
              earned ? RewardedShowResult.earned : RewardedShowResult.dismissed);
        }
      },
      onAdFailedToShowFullScreenContent: (a, err) {
        debugPrint('[Ads] 표시 실패: $err');
        a.dispose();
        preload();
        if (!completer.isCompleted) {
          completer.complete(RewardedShowResult.unavailable);
        }
      },
    );
    ad.show(onUserEarnedReward: (_, __) => earned = true);
    return completer.future;
  }
}
