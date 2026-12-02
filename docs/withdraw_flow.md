# 회원 탈퇴 흐름

`lib/User/Authentication.dart` 의 `withdrawEmail(context)` 가 DB 문서와 계정을 제거한다.
순서와 실패 처리는 `lib/User/AccountFlow.dart` 의 `runWithdraw` 가 담당한다 (Firebase 비의존, `test/account_flow_test.dart` 로 검증).

## 단계
1. `currentUser` 확인. 없으면 즉시 오류.
2. 문서 백업 — `users/{email}` 을 **서버에서 직접** 읽어 메모리에 보관. 오프라인이면 여기서 실패하고 아무것도 지우지 않는다.
3. 문서 삭제.
4. `user.delete()` — Firebase Auth 계정 삭제.
5. 로컬 상태 정리:
   - `UserInfo.authState = false`
   - `UserInfo.completed = {}`
   - `UserInfo.continuePuzzle.clear()`
   - `UserInfo.continuePuzzleDate.clear()`
   - `saveContinuePuzzle()` 로 저장본도 비우고 `continueChanged` 를 올려 메인 화면을 갱신한다 (예전에는 메모리만 비워 다음 실행 때 이어하기 목록이 다시 나타났다).
6. `FirebaseAuth.instance.signOut()` (안전망).

문서를 계정보다 먼저 지우는 이유: 보안 규칙상 문서는 로그인한 본인만 지울 수 있어서, 계정을 먼저 지우면 문서를 지울 방법이 없다 (`docs/firestore_rules.md`).

## 실패 처리
| 실패 지점 | 처리 | 결과 |
|---|---|---|
| 2. 문서 읽기 | 중단 (`WithdrawDataException`) | 계정·기록 그대로 |
| 3. 문서 삭제 | 백업으로 복원 시도 후 중단 (`WithdrawDataException`) | 계정·기록 그대로 |
| 4. 계정 삭제 (예: `requires-recent-login`) | **백업으로 문서 복원** 후 원래 예외 전달 | 계정·기록 그대로 |

예전에는 문서 삭제 실패를 무시하고 진행했고, 계정 삭제가 실패하면 기록만 사라진 채 계정이 남았다.

## 사용자 메시지
- `WithdrawDataException` → "탈퇴를 완료하지 못했습니다. 네트워크 연결을 확인한 뒤 다시 시도해주세요. (계정과 기록은 그대로입니다)"
- `requires-recent-login` → "보안을 위해 최근 로그인이 필요합니다. 로그아웃 후 다시 로그인한 뒤 탈퇴를 시도해주세요. (계정과 기록은 그대로입니다)"
- 기타 FirebaseAuthException → `_mapAuthError`
- 일반 예외 → "탈퇴 중 오류가 발생했습니다: $e"

## UI
`MainUI.dart` 의 탈퇴 버튼은 빨간 경고 아이콘 확인 다이얼로그로 사용자 의사를 한 번 더 받은 뒤 호출한다.

# 가입 중 문서 생성 실패 복구

`signUpEmail` 은 계정 생성(`createUserWithEmailAndPassword`) 후 `users/{email}` 문서를 만든다.

- 계정 생성이 실패하면 예전과 같이 오류를 돌려준다.
- 계정은 만들어졌는데 **문서 생성이 실패**하면 가입은 성공으로 처리한다. 실패로 돌려보내면 재시도 시 "이미 가입된 이메일" 이 되어 복구할 길이 없기 때문이다. 이때 비로그인 상태에서 쌓인 로컬 완료 이력은 지우지 않고 남겨 둔다.
- `UserInfo.init()` 이 로그인 상태에서 원격 문서를 읽을 때마다 `planUserDocSync` 로 상태를 맞춘다.
  - 문서 없음 → 로컬 이력을 담아 새로 생성
  - 문서 있음 + 로컬 이력 남아 있음 → 원격 횟수에 더함 (`FieldValue.increment`)
  - 반영에 성공하면 로컬 이력을 지우고, 실패하면 남겨 두었다가 다음 실행 때 다시 시도
- 캐시에서 온 "문서 없음" 으로는 문서를 만들지 않는다 (서버의 실제 문서를 덮어쓸 수 있음).
- 캐시에서 온 "문서 있음" 으로는 로컬 이력을 더하지 않는다 (`planUserDocSync(fromCache: true)`). 서버 확인 전에 더하면 아래 경우처럼 두 번 반영될 수 있다.
- 문서 생성이 **시간 초과**(`TimeoutException`)로 끝나면 로컬 완료 이력을 지운다. Firestore 는 그 쓰기를 대기열에 두었다가 나중에 반영하고, 그 쓰기에 이미 로컬 이력이 들어 있기 때문이다. 예전에는 남겨 두어, 대기 쓰기가 반영된 뒤 `init()` 이 같은 이력을 한 번 더 더했다 (비로그인 5회 → 서버 10회). 대기 쓰기가 끝내 반영되지 않으면 그 이력은 사라질 수 있다.

로그인 상태에서 로컬 완료 이력이 남아 있는 경우는 이 복구 대기 상태뿐이다 (로그인 중에는 로컬에 저장하지 않고, 로그인·가입 성공 시 지운다).
