# Firestore 보안 규칙 관리

## 원본은 한 곳: 저장소의 `firestore.rules`

Firestore 접근 규칙은 두 군데에 따로 존재한다.

| 위치 | 역할 |
|---|---|
| 저장소 `firestore.rules` | **유일한 원본.** 규칙은 여기서만 수정한다. |
| Firebase 서버 (콘솔 → Firestore Database → 규칙 탭) | 실제로 앱의 읽기/쓰기를 허용·차단하는 쪽. 저장소 파일을 올린 결과물일 뿐이다. |

저장소 파일을 고쳐도 서버에는 자동 반영되지 않는다. **콘솔에서 직접 고치지 않는다** — 고치면 저장소와 다시 어긋난다.

## 규칙 변경 절차

1. `firestore.rules` 수정
2. 서버에 올리기
   ```bash
   firebase deploy --only firestore:rules --project flutterslitherlink
   ```
   (`firebase.json` 이 이미 `firestore.rules` 를 가리킨다)
3. 앱에서 로그인 → 퍼즐 완료 → 완료 횟수 유지 확인. 회원가입·탈퇴도 같은 규칙을 탄다.
4. 커밋

## 현재 규칙

```
match /users/{email} {
  allow read, delete: if isOwner(email);
  allow create, update: if isOwner(email) && validUserDoc(request.resource.data);
}
match /{document=**} {
  allow read, write: if false;
}
```

- 앱이 쓰는 경로는 `users/{이메일}` 문서 하나뿐이다 (`Authentication.makeDB` / `deleteDB`, `UserInfo.init` / `saveCompleted` / `incrementCompleted`). 서버의 최상위 컬렉션도 `users` 하나다.
- 문서 ID 가 이메일이므로 "로그인한 본인의 토큰 이메일 = 문서 ID" 일 때만 허용한다 (`isOwner`). `email_verified` 는 요구하지 않는다.
- 생성/수정은 **쓰기 후 문서(merge·`FieldValue.increment` 결과 포함)** 가 `validUserDoc` 를 통과해야 한다.
  - 최상위 키는 `account`, `progress`, `completed` 만 허용 (그 외 키가 있으면 거부).
  - 각 값은 맵이어야 하고 항목 수 제한이 있다 (`account` 5, `progress` 20, `completed` 100).
  - `progress.square_small` / `triangle_small`, `completed.square_small` / `triangle_small` 은 있으면 0 이상의 숫자.
  - **한계:** 규칙 언어에는 맵 전체를 도는 반복이 없어, `completed` 의 임의 키(`square_10x10` 등)의 값이 음수가 아닌지는 검사하지 못한다.
- 읽기·삭제(회원 탈퇴)는 본인 문서에 대해 그대로 허용한다.
- **주의:** 서버에 이미 위 세 키 이외의 필드가 들어 있는 문서가 있으면, 그 문서에 대한 이후 쓰기가 거부된다. 배포 전 콘솔에서 기존 문서의 필드를 확인한다.
- 새 컬렉션이나 새 필드를 쓰는 기능을 추가하면 **규칙도 함께 수정**해야 한다. 그렇지 않으면 거부된다.
- Storage·Realtime Database 는 사용하지 않아 규칙이 없다.
- 이 변경은 저장소 파일만 수정한 상태이며 서버에는 아직 배포하지 않았다.

## 이력

| 날짜 | 내용 |
|---|---|
| 2024-07-12 | 서버에 `allow read, write: if true` (전체 허용) 가 올라가 있었음. 로그인 없이 누구나 `users` 전체를 읽고 수정·삭제할 수 있는 상태. 저장소 파일은 반대로 전체 차단이어서 둘이 어긋나 있었음. |
| 2026-11-14 | 저장소 파일을 "본인 문서만 허용" 으로 고치고(커밋 7a0058c) 서버에 배포해 둘을 일치시킴. 배포 후 비로그인 읽기가 403 PERMISSION_DENIED 로 거부되는 것 확인. 로그인 사용자의 읽기/쓰기는 실기기 확인 필요. |

## 서버 규칙 조회 (읽기 전용)

콘솔 규칙 탭에서 보거나, Firebase Rules REST API 로 조회한다.

```
GET https://firebaserules.googleapis.com/v1/projects/flutterslitherlink/releases
GET https://firebaserules.googleapis.com/v1/<rulesetName>
```

`Authorization: Bearer <Firebase CLI 액세스 토큰>` 이 필요하다. 토큰 값은 출력·커밋하지 않는다.
