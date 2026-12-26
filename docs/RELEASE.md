# 출시 준비 (Google Play)

2026-12-02 기준 점검 결과와 처리 내용. 광고 설정은 [ADS.md](ADS.md).

## 릴리스 서명 (업로드 키)

- 키 파일: `~/.android-keys/slitherlink-upload.jks` (별칭 `upload`, RSA 2048, 유효기간 10000일). **레포 밖**에 둔다.
- 비밀번호: `android/key.properties`(git 제외, `android/.gitignore`)에 있고, 같은 내용을 `~/.android-keys/slitherlink-key.properties` 에 백업했다.
- `android/app/build.gradle` 은 `key.properties` 가 있으면 업로드 키로, 없으면(CI·다른 PC) 디버그 키로 서명한다. 디버그 서명 AAB 는 Play 에 올릴 수 없다.
- 업로드 키 SHA-256: `C6:34:52:75:A6:52:AA:7D:BD:E7:82:3F:F3:8E:21:A2:8C:ED:24:08:04:A2:03:DF:79:5A:43:67:03:F6:52:70`
- Play 앱 서명(Play App Signing)을 쓰면 앱 서명 키는 Google 이 보관하고, 이 키는 업로드용이다. 이 키를 잃어도 Play 콘솔에서 업로드 키 재설정을 요청할 수 있지만 시간이 걸리므로 **키 파일과 비밀번호를 따로 백업**한다.
- 빌드: `tools\build_release_aab.bat` (Windows, 아래) 또는 `flutter build appbundle --release` → `build/app/outputs/bundle/release/app-release.aab`

### 업로드 키 만들기 (이 PC 에 키가 없을 때, Windows)

위 키 파일이 이 PC 의 `%USERPROFILE%\.android-keys\slitherlink-upload.jks` 에 있으면 그대로 쓴다. 없고 **Play 에 아직 한 번도 AAB 를 올린 적이 없으면** 새로 만들어도 된다(처음 올린 키가 업로드 키로 등록된다). 이미 올린 적이 있으면 그때 키를 찾거나, Play Console 에서 업로드 키 재설정을 요청한다.

1. 키 만들기 (비밀번호를 두 번 묻는다. keytool 이 PATH 에 없으면 `"C:\Program Files\Android\Android Studio\jbr\bin\keytool"` 로 실행)
   ```bat
   mkdir "%USERPROFILE%\.android-keys"
   keytool -genkey -v -keystore "%USERPROFILE%\.android-keys\slitherlink-upload.jks" -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. `android\key.properties` 만들기 (git 에 안 올라간다. 경로는 슬래시 `/` 로)
   ```properties
   storePassword=<키 저장소 비밀번호>
   keyPassword=<키 비밀번호>
   keyAlias=upload
   storeFile=C:/Users/<윈도우 사용자 이름>/.android-keys/slitherlink-upload.jks
   ```
3. 키 파일(.jks)과 비밀번호를 PC 밖(USB, 비밀번호 관리자 등)에 따로 백업한다.

### 릴리스 AAB 빌드: `tools\build_release_aab.bat`

더블클릭하면 key.properties·키 파일 확인 → pub get → analyze → test → `flutter build appbundle --release` → `keytool -printcert` 로 서명 키 확인 순서로 진행하고, `tools\results\release_<시각>.txt` 에 기록한다. 마지막 요약에서
- `[FAIL] ... DEBUG key` 이면 Play 가 거부한다 (key.properties 확인).
- `[NOTE] ... differs` 이면 위에 적힌 SHA-256 과 다른 키로 서명된 것. 첫 업로드라면 괜찮고, 이후에는 처음 쓴 키만 받는다.
- 버전은 `pubspec.yaml` 의 `version: 이름+번호` (예 `1.0.0+1`). 다시 올릴 때마다 `+` 뒤 번호(versionCode)를 올린다.

## 코드에서 처리한 것

| 항목 | 내용 |
|---|---|
| 앱 이름 | Android 라벨·iOS 표시 이름·번들 이름 "Slitherlink", pubspec 설명 |
| 광고 동의(UMP) | EEA·영국 등 동의 지역에서 시작 시 Google 동의 양식. 거부하면 광고 없이 힌트. 설정 › 개인정보 › 광고 개인정보 설정(동의 지역에서만 보임). AdMob 콘솔 › 개인정보 보호 및 메시지에 GDPR 메시지가 있어야 양식이 뜬다 |
| 개인정보처리방침 링크 | 설정 › 개인정보 › 개인정보처리방침 (ansuhan.github.io/slitherlink/privacy/, 한국어 설정이면 /ko/) |
| 이용약관 링크 | 설정 › 개인정보 › 이용약관 (ansuhan.github.io/slitherlink/terms/, 한국어 설정이면 /ko/) |
| 로그 | `print` 65곳을 `devLog`(릴리스에서는 출력 없음)로. 이메일을 남기던 로그 제거 |
| 적응형 아이콘 | `mipmap-anydpi-v26/ic_launcher.xml`(전경 + 배경 #1A1A2E + 테마 아이콘). `generate_icon.py` 로 다시 만든다 |
| 오류 보고 | Firebase Crashlytics (Android·iOS, 디버그 빌드는 수집 안 함). Gradle 에 google-services·crashlytics 플러그인 |
| 정책 문서 | 개인정보처리방침(광고·동의·오류 보고), 이용약관(광고 조항) — AnSuHan.github.io, 둘 다 영어(기본 주소)·한국어(/ko/) |

## Play 콘솔·계정에서 할 것 (API 없음)

1. 개인 개발자 계정이면 프로덕션 전에 **비공개 테스트: 테스터 12명 이상, 14일 이상**.
2. 앱 만들기(첫 등록) → `ash-update release` 가 단계를 안내한다.
3. 데이터 보안: 이메일, 계정 ID, 진행 상황, 앱 사용 기록(Analytics), 광고 ID(AdMob), 오류 보고(Crashlytics).
4. 광고 ID 사용 신고, "광고 포함" 표시.
5. 콘텐츠 등급 설문, 타깃 연령(13세 이상 권장 — 13세 미만 포함 시 가족 정책·AdMob 아동용 설정 필요).
6. 스토어 등록정보: 설명, 아이콘 512px(`assets/images/app_icon.png`), 그래픽 1024×500, 휴대전화 스크린샷 2장 이상.
7. AdMob: 계정 승인, 지급 정보, GDPR 메시지 게시, 출시 후 스토어 연결·앱 검토.

## 2026-12-26 출시 전 코드 정리

| 항목 | 내용 |
|---|---|
| 자동 풀이 | 개발(디버그) 빌드에서만 메뉴에 보인다 (`PuzzleAppBar.autoSolveEnabled = kDebugMode`). 출시 빌드에는 없다 |
| 같은 조건 새 게임 | 같은 모양·크기·난이도로 진행 중인 판이 있으면 "이어서 하기 / 새로 시작 / 취소" 를 먼저 묻는다 (`existing_game_dialog.dart`) |
| 문구 언어 | 로그인·가입 오류, 비밀번호 재설정·탈퇴 확인 창이 앱 언어(영어·한국어)를 따른다 (`Authentication.lastErrorKey` → 번역 키) |
| 첫 실행 언어 | 저장된 설정이 없으면 기기 언어가 한국어일 때 한국어, 그 밖에는 영어 |
| 계정 저장 문구 | 서버에는 완료 횟수만 저장된다. 사이트·스토어 문구 수정안: `docs/store/privacy_wording.md` |
| app-ads.txt | `docs/store/app-ads.txt` 를 사이트 저장소 루트에 올려 `https://ansuhan.github.io/app-ads.txt` 로 보이게 한다. Play 스토어 등록정보의 웹사이트가 `https://ansuhan.github.io` 여야 AdMob 이 찾는다 |
| Firestore 규칙 | 저장소의 `firestore.rules`(문서 모양 검사 포함)는 아직 서버에 배포 전. `firebase deploy --only firestore:rules --project flutterslitherlink` (docs/firestore_rules.md) |
| iOS | 광고 ID 가 아직 테스트 값이라 iOS 출시는 보류 (docs/ADS.md "iOS 를 출시할 때") |
