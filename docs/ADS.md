# 광고 (AdMob 보상형 광고 + 힌트)

힌트를 보기 전에 **보상형 광고**를 시청하도록 한다. 패키지는 `google_mobile_ads` (Firebase 계열 AdMob).

## 구성 파일

| 파일 | 역할 |
|---|---|
| `lib/ads/ad_config.dart` | 앱 ID / 광고 단위 ID 를 모아 둔 **유일한 설정 파일** (Android 실제 ID, iOS 테스트 ID) |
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
- **광고 동의(UMP)**: 앱 시작 시 `ConsentInformation` 으로 동의 정보를 갱신하고, EEA·영국 등 동의 지역이면 Google 동의 양식을 띄운다. `canRequestAds()` 가 true 일 때만 SDK 를 초기화하고 광고를 로드한다. 동의하지 않으면 광고 없이 힌트를 준다.
  - 설정 › 개인정보 › "광고 개인정보 설정"(동의 지역에서만 보임)에서 동의를 바꿀 수 있다.
  - AdMob 콘솔 › 개인정보 보호 및 메시지 › GDPR 메시지를 만들어 게시해야 양식이 뜬다.

## 요구 사양

- `google_mobile_ads ^9.2.0`: Android minSdk 24 (Flutter 기본값과 동일), iOS 13.0 이상.
- 이에 맞춰 `ios/Runner.xcodeproj/project.pbxproj` 의 `IPHONEOS_DEPLOYMENT_TARGET` 을 11.0 에서 13.0 으로 올렸다.

## 현재 설정 (2026-12-02)

| 항목 | Android | iOS |
|---|---|---|
| AdMob 계정 | glorygem195 (게시자 `pub-7187962267823593`, 기존 애드센스 정보로 가입) | 같음 |
| AdMob 앱 | "Slitherlink Puzzle" `ca-app-pub-7187962267823593~4078700906` (미출시 앱으로 등록, 스토어 연결 전이라 "검토 필요") | 보류 (테스트 앱 ID) |
| 보상형 광고 단위 | "hint_rewarded" `ca-app-pub-7187962267823593/5432145178` (리워드 1 Hint) | 보류 (테스트 단위) |

- **릴리스 빌드에서만** 실제 광고 단위를 쓰고, 디버그·프로파일 빌드는 Google 테스트 광고 단위를 쓴다(`AdConfig.rewardedHintAdUnitId` 의 `kReleaseMode` 분기). 개발 중 실제 광고를 누르면 무효 트래픽으로 계정이 제재될 수 있다.
- 실제 광고가 나오려면: Play 스토어에 앱을 출시한 뒤 AdMob 앱 설정에서 스토어를 연결하고 앱 검토를 통과해야 한다. 그 전에는 실제 단위로 요청해도 광고가 거의 오지 않을 수 있다(그때는 fail-open 규칙대로 힌트가 바로 나온다).
- AdMob 계정 승인(보통 24시간)과 지급 정보 입력은 AdMob 콘솔 > 지급에서 따로 한다.

## iOS 를 출시할 때

1. [AdMob 콘솔](https://admob.google.com) 에서 iOS 앱을 등록한다 (Firebase 프로젝트와 연결하려면 앱 설정의 "Firebase 연결" 사용).
2. **보상형(Rewarded)** 광고 단위를 만든다.
3. `lib/ads/ad_config.dart` 의 `iosAppId`, `rewardedHintAdUnitIdIos` 를 실제 값으로 교체한다.
4. `Info.plist` 의 `GADApplicationIdentifier` 값을 iOS 앱 ID 로 교체한다.
5. (iOS) AdMob 이 안내하는 전체 `SKAdNetworkItems` 목록을 `Info.plist` 에 추가한다 (현재는 Google 의 `cstr6suwn9.skadnetwork` 만 포함).
6. 개발 중에는 반드시 테스트 ID 나 테스트 기기 등록을 사용한다. 실제 ID 로 직접 광고를 눌러보면 정책 위반(계정 정지) 위험이 있다.
7. 스토어 출시 시 개인정보/광고 ID 사용 고지(Play Data safety, App Store 개인정보 항목)를 갱신한다. UMP 동의 양식은 이미 들어 있다(위 동작 규칙).
