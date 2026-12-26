import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slitherlink_project/ads/hint_ad_service.dart';

class _FakeDriver implements RewardedAdDriver {
  _FakeDriver({
    this.supported = true,
    this.isLoaded = true,
    this.result = RewardedShowResult.earned,
    this.consent = true,
  });

  @override
  bool supported;
  @override
  bool isLoaded;
  RewardedShowResult result;
  int preloads = 0;
  int shows = 0;
  Completer<RewardedShowResult>? gate;

  bool consent;
  bool privacyRequired = false;
  int initializes = 0;

  @override
  Future<bool> gatherConsent() async => consent;

  @override
  Future<bool> privacyOptionsRequired() async => privacyRequired;

  @override
  Future<bool> showPrivacyOptions() async => consent;

  @override
  Future<void> initialize() async => initializes++;

  @override
  void preload() => preloads++;

  @override
  Future<RewardedShowResult> show() {
    shows++;
    return gate?.future ?? Future.value(result);
  }
}

Future<HintAdService> _ready(_FakeDriver d) async {
  final s = HintAdService(driver: d);
  await s.init();
  return s;
}

void main() {
  test('미지원 플랫폼이면 광고 없이 즉시 힌트 허용', () async {
    final d = _FakeDriver(supported: false);
    expect(await HintAdService(driver: d).showRewardedForHint(), isTrue);
    expect(d.shows, 0);
  });

  test('광고 미로드면 fail-open 으로 허용하고 재로드 요청', () async {
    final d = _FakeDriver(isLoaded: false);
    final s = await _ready(d);
    final before = d.preloads;
    expect(await s.showRewardedForHint(), isTrue);
    expect(d.shows, 0);
    expect(d.preloads, before + 1);
  });

  test('보상 획득 시 허용', () async {
    final d = _FakeDriver();
    expect(await (await _ready(d)).showRewardedForHint(), isTrue);
    expect(d.shows, 1);
  });

  test('보상 없이 닫으면 힌트 불허', () async {
    final d = _FakeDriver(result: RewardedShowResult.dismissed);
    expect(await (await _ready(d)).showRewardedForHint(), isFalse);
  });

  test('표시 실패(unavailable)는 fail-open 허용', () async {
    final d = _FakeDriver(result: RewardedShowResult.unavailable);
    expect(await (await _ready(d)).showRewardedForHint(), isTrue);
  });

  test('광고 표시 중 재진입은 불허, 끝나면 다시 가능', () async {
    final d = _FakeDriver()..gate = Completer<RewardedShowResult>();
    final s = await _ready(d);
    final first = s.showRewardedForHint();
    expect(await s.showRewardedForHint(), isFalse);
    d.gate!.complete(RewardedShowResult.earned);
    expect(await first, isTrue);
    d.gate = null;
    expect(await s.showRewardedForHint(), isTrue);
    expect(d.shows, 2);
  });

  test('동의를 받지 못하면 SDK 를 초기화하지 않고 광고 없이 힌트', () async {
    final d = _FakeDriver(consent: false, result: RewardedShowResult.dismissed);
    final s = await _ready(d);
    expect(s.adsAllowed, isFalse);
    expect(d.initializes, 0);
    expect(d.preloads, 0);
    expect(await s.showRewardedForHint(), isTrue);
    expect(d.shows, 0);
  });

  test('개인정보 설정에서 동의하면 그때 초기화·로드하고 광고를 보여 준다', () async {
    final d = _FakeDriver(consent: false, result: RewardedShowResult.dismissed)
      ..privacyRequired = true;
    final s = await _ready(d);
    expect(await s.privacyOptionsRequired(), isTrue);
    d.consent = true;
    await s.openPrivacyOptions();
    expect(s.adsAllowed, isTrue);
    expect(d.initializes, 1);
    expect(d.preloads, 1);
    expect(await s.showRewardedForHint(), isFalse, reason: '이제 광고를 보여 주고, 보상 없이 닫으면 불허');
  });

  test('동의가 허용되면 초기화는 한 번만', () async {
    final d = _FakeDriver();
    final s = await _ready(d);
    await s.openPrivacyOptions();
    expect(d.initializes, 1);
  });

  test('미지원 플랫폼은 개인정보 설정 메뉴가 필요 없다', () async {
    final s = HintAdService(driver: _FakeDriver(supported: false)..privacyRequired = true);
    expect(await s.privacyOptionsRequired(), isFalse);
  });
}
