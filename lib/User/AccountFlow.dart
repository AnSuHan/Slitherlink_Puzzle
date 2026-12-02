// ignore_for_file: file_names

/// 계정 관련 흐름 중 Firebase 에 의존하지 않는 순수 로직.
/// 실제 Firestore/Auth 호출은 콜백으로 주입받아, 실패 시나리오를 단위 테스트할 수 있게 한다.
library;

/// 탈퇴 중 사용자 데이터(문서) 단계에서 실패했음을 나타낸다.
/// 이 예외가 나면 계정과 기록은 그대로 남아 있다.
class WithdrawDataException implements Exception {
  final Object cause;
  WithdrawDataException(this.cause);

  @override
  String toString() => 'WithdrawDataException: $cause';
}

/// 회원 탈퇴: 문서 백업 → 문서 삭제 → 계정 삭제.
///
/// 보안 규칙상 문서는 로그인한 본인만 지울 수 있으므로 계정보다 먼저 지워야 한다.
/// 대신 계정 삭제가 실패하면(예: requires-recent-login) 백업해 둔 문서를 되살려
/// "기록만 사라지고 계정은 남는" 상태가 되지 않게 한다.
///
/// - [readDoc] 실패 → 아무것도 지우지 않고 [WithdrawDataException]
/// - [deleteDoc] 실패 → 문서 복원을 시도한 뒤 [WithdrawDataException]
/// - [deleteAccount] 실패 → 문서 복원을 시도한 뒤 원래 예외를 그대로 던진다
Future<void> runWithdraw({
  required Future<Map<String, dynamic>?> Function() readDoc,
  required Future<void> Function() deleteDoc,
  required Future<void> Function() deleteAccount,
  required Future<void> Function(Map<String, dynamic> data) restoreDoc,
}) async {
  final Map<String, dynamic>? backup;
  try {
    backup = await readDoc();
  } catch (e) {
    throw WithdrawDataException(e);
  }

  Future<void> restore() async {
    if (backup == null) return;
    try {
      await restoreDoc(backup);
    } catch (_) {
      // 복원까지 실패하면 더 할 수 있는 것이 없다. 원래 오류를 우선 전달한다.
    }
  }

  try {
    await deleteDoc();
  } catch (e) {
    // 시간 초과 등으로 삭제가 뒤늦게 적용될 수 있으므로 복원을 걸어 둔다.
    await restore();
    throw WithdrawDataException(e);
  }

  try {
    await deleteAccount();
  } catch (_) {
    await restore();
    rethrow;
  }
}

/// 새 사용자 문서의 내용.
Map<String, dynamic> buildUserDoc(String? email, Map<String, int> completed) {
  return <String, dynamic>{
    "account": <String, dynamic>{"email": email},
    "progress": <String, dynamic>{"square_small": 0, "triangle_small": 0},
    "completed": Map<String, int>.from(completed),
  };
}

/// 로그인 사용자의 원격 문서를 어떻게 맞출지에 대한 계획.
class UserDocSyncPlan {
  /// 문서가 없어 새로 만들어야 한다 (내용의 completed 는 [completed]).
  final bool createDoc;

  /// 기존 문서의 completed 에 더해야 할 항목별 증가분 (없으면 빈 맵).
  final Map<String, int> increments;

  /// 동기화가 끝났을 때 메모리에 둘 완료 횟수.
  final Map<String, int> completed;

  const UserDocSyncPlan({
    required this.createDoc,
    required this.increments,
    required this.completed,
  });

  /// 원격에 써야 할 것이 있는지.
  bool get needsWrite => createDoc || increments.isNotEmpty;
}

/// 원격 문서 상태와, 계정으로 옮기지 못하고 로컬에 남아 있는 완료 이력([pendingLocal])
/// 으로부터 해야 할 일을 정한다.
///
/// 로그인 상태에서 로컬 완료 이력이 남아 있는 경우는 "가입은 됐는데 문서 생성이
/// 실패한" 경우뿐이다 (로그인 중에는 로컬에 저장하지 않고, 로그인/가입 성공 시 지운다).
///
/// - 문서 없음 → 로컬 이력을 담아 새로 생성
/// - 문서 있음 + 로컬 이력 있음 → 원격 횟수에 로컬 이력을 더함
/// - 문서 있음 + 로컬 이력 없음 → 원격 값 그대로
/// - 문서 있음 + 캐시에서 읽음([fromCache]) → 로컬 이력을 더하지 않는다.
///   가입 직후 문서 생성이 시간 초과돼도 쓰기는 큐에 남아 뒤늦게 적용되며, 이때
///   캐시의 "문서 있음" 에는 이미 그 이력이 들어 있다. 또 더하면 두 번 센다.
UserDocSyncPlan planUserDocSync({
  required bool exists,
  required Map<String, int> remoteCompleted,
  required Map<String, int>? pendingLocal,
  bool fromCache = false,
}) {
  final Map<String, int>? effectiveLocal =
      (exists && fromCache) ? null : pendingLocal;
  final Map<String, int> pending = <String, int>{
    for (final e in (effectiveLocal ?? const <String, int>{}).entries)
      if (e.value > 0) e.key: e.value,
  };

  if (!exists) {
    return UserDocSyncPlan(
      createDoc: true,
      increments: const <String, int>{},
      completed: pending,
    );
  }

  final Map<String, int> merged = Map<String, int>.from(remoteCompleted);
  pending.forEach((k, v) => merged[k] = (merged[k] ?? 0) + v);
  return UserDocSyncPlan(
    createDoc: false,
    increments: pending,
    completed: merged,
  );
}
