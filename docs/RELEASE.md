# 출시 준비 (Google Play)

2026-12-02 기준 점검 결과와 처리 내용. 광고 설정은 [ADS.md](ADS.md).

## 릴리스 서명 (업로드 키)

- 키 파일: `~/.android-keys/slitherlink-upload.jks` (별칭 `upload`, RSA 2048, 유효기간 10000일). **레포 밖**에 둔다.
- 비밀번호: `android/key.properties`(git 제외, `android/.gitignore`)에 있고, 같은 내용을 `~/.android-keys/slitherlink-key.properties` 에 백업했다.
- `android/app/build.gradle` 은 `key.properties` 가 있으면 업로드 키로, 없으면(CI·다른 PC) 디버그 키로 서명한다. 디버그 서명 AAB 는 Play 에 올릴 수 없다.
- 업로드 키 SHA-256: `C6:34:52:75:A6:52:AA:7D:BD:E7:82:3F:F3:8E:21:A2:8C:ED:24:08:04:A2:03:DF:79:5A:43:67:03:F6:52:70`
- Play 앱 서명(Play App Signing)을 쓰면 앱 서명 키는 Google 이 보관하고, 이 키는 업로드용이다. 이 키를 잃어도 Play 콘솔에서 업로드 키 재설정을 요청할 수 있지만 시간이 걸리므로 **키 파일과 비밀번호를 따로 백업**한다.
- 빌드: `flutter build appbundle --release` → `build/app/outputs/bundle/release/app-release.aab`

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
