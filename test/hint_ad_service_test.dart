import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slitherlink_project/ads/hint_ad_service.dart';

class _FakeDriver implements RewardedAdDriver {
  _FakeDriver({
    this.supported = true,
    this.isLoaded = true,
    this.result = RewardedShowResult.earned,
  });

  @override
  bool supported;
  @override
  bool isLoaded;
  RewardedShowResult result;
  int preloads = 0;
  int shows = 0;
  Completer<RewardedShowResult>? gate;

  @override
  Future<void> initialize() async {}

  @override
  void preload() => preloads++;

  @override
  Future<RewardedShowResult> show() {
    shows++;
    return gate?.future ?? Future.value(result);
  }
}

void main() {
  test('미지원 플랫폼이면 광고 없이 즉시 힌트 허용', () async {
    final d = _FakeDriver(supported: false);
    expect(await HintAdService(driver: d).showRewardedForHint(), isTrue);
    expect(d.shows, 0);
  });

  test('광고 미로드면 fail-open 으로 허용하고 재로드 요청', () async {
    final d = _FakeDriver(isLoaded: false);
    expect(await HintAdService(driver: d).showRewardedForHint(), isTrue);
    expect(d.shows, 0);
    expect(d.preloads, 1);
  });

  test('보상 획득 시 허용', () async {
    final d = _FakeDriver();
    expect(await HintAdService(driver: d).showRewardedForHint(), isTrue);
    expect(d.shows, 1);
  });

  test('보상 없이 닫으면 힌트 불허', () async {
    final d = _FakeDriver(result: RewardedShowResult.dismissed);
    expect(await HintAdService(driver: d).showRewardedForHint(), isFalse);
  });

  test('표시 실패(unavailable)는 fail-open 허용', () async {
    final d = _FakeDriver(result: RewardedShowResult.unavailable);
    expect(await HintAdService(driver: d).showRewardedForHint(), isTrue);
  });

  test('광고 표시 중 재진입은 불허, 끝나면 다시 가능', () async {
    final d = _FakeDriver()..gate = Completer<RewardedShowResult>();
    final s = HintAdService(driver: d);
    final first = s.showRewardedForHint();
    expect(await s.showRewardedForHint(), isFalse);
    d.gate!.complete(RewardedShowResult.earned);
    expect(await first, isTrue);
    d.gate = null;
    expect(await s.showRewardedForHint(), isTrue);
    expect(d.shows, 2);
  });
}
