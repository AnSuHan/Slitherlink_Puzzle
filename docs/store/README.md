# Play 스토어 등록 자료

| 파일 | 규격 | 용도 |
|---|---|---|
| `graphics/app_icon_512.png` | 512×512 PNG | 앱 아이콘 (`assets/images/app_icon.png` 와 같음) |
| `graphics/feature_graphic_ko.png` | 1024×500 PNG(알파 없음) | 그래픽 이미지, 한국어 등록정보 |
| `graphics/feature_graphic_en.png` | 1024×500 PNG(알파 없음) | 그래픽 이미지, 영어 등록정보 |
| `screenshots/ko/*.png` | 1080×1920 (9:16) | 휴대전화 스크린샷, 한국어 |
| `screenshots/en/*.png` | 1080×1920 (9:16) | 휴대전화 스크린샷, 영어 |
| `app-ads.txt` | | 사이트 루트에 게시됨 (https://ansuhan.github.io/app-ads.txt) |
| `privacy_wording.md` | | 방침 문구 수정안 (2026-12-26 사이트에 반영됨) |

스크린샷 순서: 1 메인(새 게임) → 2 사각형 10×10 보통 → 3 육각형 7×7 쉬움 → 4 삼각형 7×7 보통 → 5 트리헥스 7×7 어려움.
각 게임 화면은 정답 선의 위쪽 절반 정도를 그어 둔 진행 중 모습이다.

## 만든 방법 (2026-12-27)

- 실제 앱 화면(EnterScene, GameScene 4종)을 flutter_test 에서 띄워 1080×1920(기기 배율 2.625)으로 찍었다.
  글꼴은 Noto Sans KR, 디버그 표시(퍼즐 해시 줄, 디버그 띠)는 끈 상태. 광고·로그인 화면은 없다.
- 그래픽 이미지는 앱 아이콘, 제목, 사각형 스크린샷의 판을 합성했다.
- 실기기 캡처가 아니므로 상태 표시줄이 없다. Play 는 상태 표시줄 없는 화면도 받는다.
