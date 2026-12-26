# 개인정보처리방침·스토어 문구 수정안 (계정에 저장되는 것)

앱이 실제로 서버(Firestore `users/{이메일}`)에 저장하는 것은 **이메일**과 **모양·크기별 퍼즐 완료 횟수**뿐이다
(`AccountFlow.buildUserDoc`, `UserInfo.incrementCompleted`). 진행 중인 판(선, 되돌리기 기록, 단서)과 설정은
기기 안(SharedPreferences)에만 있다. 그래서 "다른 기기에서도 이어서 풀 수 있다"는 문구는 사실과 다르다.

아래 문구는 사이트 저장소(AnSuHan.github.io, `_pages/slitherlink`)의 개인정보처리방침과 스토어 설명에
붙여 넣을 수정안이다. 사이트는 공개 페이지라 이 저장소 작업에서는 바꾸지 않았다.

## 한국어 (/slitherlink/privacy/ko/)

수집 항목 표의 "퍼즐 진행 상황" 행:

| 항목 | 내용 | 목적 |
|---|---|---|
| 퍼즐 완료 기록 | 모양·크기별로 푼 퍼즐 수 (가입한 경우에만) | 같은 계정으로 로그인한 기기에서 완료 기록을 보여 주기 |

본문에서 바꿀 문장:

- 기존: "다른 기기에서도 이어서 풀 수 있도록 저장·복원"
- 수정: "같은 계정으로 로그인하면 다른 기기에서도 완료 기록을 볼 수 있도록 저장"
- 추가: "진행 중인 퍼즐과 설정은 기기 안에만 저장되며, 다른 기기로 옮겨지지 않습니다."
- 기존: "다만 이 경우 진행 상황을 계정에 저장·복원하는 기능은 제공되지 않습니다."
- 수정: "다만 이 경우 완료 기록은 이 기기에만 남습니다."
- 기존 "계정 정보와 진행 상황은 회원 탈퇴 시까지 보관" 의 "진행 상황" → "완료 기록"

## English (/slitherlink/privacy/)

Row "Puzzle progress" in the table:

| Data | What | Why |
|---|---|---|
| Puzzle completion record | How many puzzles you solved for each shape and size (only if you sign up) | Show your completion record on any device where you sign in to the same account |

Sentences to change:

- Old: "Restore your progress on any device you sign in to"
- New: "Show your completion record on any device where you sign in to the same account"
- Add: "Puzzles in progress and your settings are stored on your device only and do not move to other devices."
- Old: "Link your saved progress to your account" → New: "Link your completion record to your account"
- "Account data and progress are kept until you delete your account" → "Account data and completion records are kept until you delete your account"
- "Deleting removes your saved progress and your account permanently." → "Deleting removes your completion record and your account permanently."

## 스토어 설명·README

- "진행 상황 동기화" / "progress sync" 대신 "계정에 완료 기록 저장" / "completion record saved to your account".
- 이 저장소 README 의 "진행 상황 동기화" 는 이번 변경에서 "완료 기록 저장" 으로 고쳤다.
