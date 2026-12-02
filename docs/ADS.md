# 광고 (AdMob 보상형 광고 + 힌트)

힌트를 보기 전에 **보상형 광고**를 시청하도록 한다. 패키지는 `google_mobile_ads` (Firebase 계열 AdMob).

## 구성 파일

| 파일 | 역할 |
|---|---|
| `lib/ads/ad_config.dart` | 앱 ID / 광고 단위 ID 를 모아 둔 **유일한 설정 파일** (현재 Google 테스트 ID) |
| `lib/ads/hint_ad_service.dart` | `HintAdService` (판단 로직) + `AdMobDriver` (실제 SDK 연결) |
| `lib/main.dart` | 시작 시 `HintAdService.instance.init()` (비차단) |
| `lib/Scene/GameScene{Hexagon,Triangle,Trihex}.dart`, `lib/widgets/GameUI.dart` | 힌트 호출 직전에 `showRewardedForHint()` 확인 |
| `android/app/src/main/AndroidManifest.xml` | `com.google.android.gms.ads.APPLICATION_ID` |
| `ios/Runner/Info.plist` | `GADApplicationIdentifier`, `SKAdNetworkItems` |
| `test/hint_ad_service_test.dart` | 판단 로직 단위 테스트 (가짜 드라이버 주입) |

## 동작 규칙

- Android / iOS 에서만 광고를 띄운다. 웹·데스크톱은 광고 없이 즉시 힌트.
- 광고는 미리 로드해 두고, 닫히면 다음 광고를 다시 로드한다.
- 광고를 끝까지 보고 보상을 받으면 힌트를 보여준다.
- 보상 없이 중간에 닫으면 힌트를 **보여주지 않는다**.
- 광고가 아직 로드되지 않았거나, 로드/표시에 실패하면 **막지 않고** 힌트를 보여준다 (fail-open) 그리고 다음을 위해 재로드한다.
- 광고가 표시되는 동안 힌트 버튼을 다시 눌러도 무시된다 (재진입 방지).

## 요구 사양

- `google_mobile_ads ^9.2.0`: Android minSdk 24 (Flutter 기본값과 동일), iOS 13.0 이상.
- 이에 맞춰 `ios/Runner.xcodeproj/project.pbxproj` 의 `IPHONEOS_DEPLOYMENT_TARGET` 을 11.0 에서 13.0 으로 올렸다.

## 실제 광고로 전환하기

1. [AdMob 콘솔](https://admob.google.com) 에서 앱을 Android / iOS 각각 등록한다 (Firebase 프로젝트와 연결하려면 앱 설정의 "Firebase 연결" 사용).
2. 각 앱에 **보상형(Rewarded)** 광고 단위를 만든다.
3. `lib/ads/ad_config.dart` 의 `rewardedHintAdUnitIdAndroid` / `rewardedHintAdUnitIdIos` 를 실제 광고 단위 ID 로 교체한다.
4. 앱 ID 를 교체한다.
   - Android: `AndroidManifest.xml` 의 `APPLICATION_ID` 값
   - iOS: `Info.plist` 의 `GADApplicationIdentifier` 값
5. (iOS) AdMob 이 안내하는 전체 `SKAdNetworkItems` 목록을 `Info.plist` 에 추가한다 (현재는 Google 의 `cstr6suwn9.skadnetwork` 만 포함).
6. 개발 중에는 반드시 테스트 ID 나 테스트 기기 등록을 사용한다. 실제 ID 로 직접 광고를 눌러보면 정책 위반(계정 정지) 위험이 있다.
7. 스토어 출시 시 개인정보/광고 ID 사용 고지(Play Data safety, App Store 개인정보 항목)를 갱신하고, 필요하면 UMP(동의 양식)를 추가한다.
