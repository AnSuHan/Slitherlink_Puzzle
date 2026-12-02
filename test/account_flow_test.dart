import 'package:flutter_test/flutter_test.dart';

import 'package:slitherlink_project/User/AccountFlow.dart';

/// Firestore 문서 하나와 Auth 계정 하나를 흉내 내는 가짜 저장소.
class FakeBackend {
  Map<String, dynamic>? doc;
  bool accountExists = true;

  Object? readError;
  Object? deleteDocError;
  Object? deleteAccountError;
  Object? restoreError;

  /// true 면 문서 삭제가 오류를 내면서도 실제로는 적용된다 (시간 초과 후 뒤늦게 반영되는 경우).
  bool deleteDocAppliesDespiteError = false;

  final List<String> calls = [];

  Future<Map<String, dynamic>?> readDoc() async {
    calls.add('read');
    if (readError != null) throw readError!;
    return doc == null ? null : Map<String, dynamic>.from(doc!);
  }

  Future<void> deleteDoc() async {
    calls.add('deleteDoc');
    if (deleteDocError != null) {
      if (deleteDocAppliesDespiteError) doc = null;
      throw deleteDocError!;
    }
    doc = null;
  }

  Future<void> deleteAccount() async {
    calls.add('deleteAccount');
    if (deleteAccountError != null) throw deleteAccountError!;
    accountExists = false;
  }

  Future<void> restoreDoc(Map<String, dynamic> data) async {
    calls.add('restore');
    if (restoreError != null) throw restoreError!;
    doc = Map<String, dynamic>.from(data);
  }

  Future<void> withdraw() => runWithdraw(
        readDoc: readDoc,
        deleteDoc: deleteDoc,
        deleteAccount: deleteAccount,
        restoreDoc: restoreDoc,
      );
}

void main() {
  Map<String, dynamic> sampleDoc() => {
        'account': {'email': 'user@example.com'},
        'progress': {'square_small': 3, 'triangle_small': 0},
        'completed': {'square_small': 12, 'square_10x10': 4},
      };

  group('runWithdraw (회원 탈퇴)', () {
    test('정상: 문서와 계정이 모두 삭제된다', () async {
      final b = FakeBackend()..doc = sampleDoc();
      await b.withdraw();
      expect(b.doc, isNull);
      expect(b.accountExists, isFalse);
      expect(b.calls, ['read', 'deleteDoc', 'deleteAccount']);
    });

    test('계정 삭제 실패(재로그인 필요 등): 문서가 복원되고 원래 예외가 전달된다', () async {
      final error = StateError('requires-recent-login');
      final b = FakeBackend()
        ..doc = sampleDoc()
        ..deleteAccountError = error;
      await expectLater(b.withdraw(), throwsA(same(error)));
      expect(b.accountExists, isTrue);
      expect(b.doc, sampleDoc(), reason: '기록이 사라지면 안 된다');
      expect(b.calls, ['read', 'deleteDoc', 'deleteAccount', 'restore']);
    });

    test('문서 읽기 실패(오프라인): 아무것도 지우지 않는다', () async {
      final b = FakeBackend()
        ..doc = sampleDoc()
        ..readError = StateError('unavailable');
      await expectLater(b.withdraw(), throwsA(isA<WithdrawDataException>()));
      expect(b.accountExists, isTrue);
      expect(b.doc, sampleDoc());
      expect(b.calls, ['read']);
    });

    test('문서 삭제 실패: 계정은 건드리지 않고 문서는 그대로다', () async {
      final b = FakeBackend()
        ..doc = sampleDoc()
        ..deleteDocError = StateError('permission-denied');
      await expectLater(b.withdraw(), throwsA(isA<WithdrawDataException>()));
      expect(b.accountExists, isTrue);
      expect(b.doc, sampleDoc());
      expect(b.calls, isNot(contains('deleteAccount')));
    });

    test('문서 삭제가 시간 초과 후 뒤늦게 적용돼도 복원으로 되살아난다', () async {
      final b = FakeBackend()
        ..doc = sampleDoc()
        ..deleteDocError = StateError('timeout')
        ..deleteDocAppliesDespiteError = true;
      await expectLater(b.withdraw(), throwsA(isA<WithdrawDataException>()));
      expect(b.accountExists, isTrue);
      expect(b.doc, sampleDoc());
    });

    test('문서가 원래 없던 계정도 탈퇴할 수 있다', () async {
      final b = FakeBackend()..doc = null;
      await b.withdraw();
      expect(b.accountExists, isFalse);
      expect(b.calls, ['read', 'deleteDoc', 'deleteAccount']);
    });

    test('문서가 없던 계정에서 계정 삭제 실패: 복원을 시도하지 않는다', () async {
      final error = StateError('requires-recent-login');
      final b = FakeBackend()
        ..doc = null
        ..deleteAccountError = error;
      await expectLater(b.withdraw(), throwsA(same(error)));
      expect(b.calls, isNot(contains('restore')));
      expect(b.doc, isNull);
    });

    test('복원까지 실패해도 원래(계정 삭제) 예외가 전달된다', () async {
      final error = StateError('requires-recent-login');
      final b = FakeBackend()
        ..doc = sampleDoc()
        ..deleteAccountError = error
        ..restoreError = StateError('unavailable');
      await expectLater(b.withdraw(), throwsA(same(error)));
      expect(b.accountExists, isTrue);
    });
  });

  group('planUserDocSync (가입 중 문서 생성 실패 복구)', () {
    test('문서 없음 + 로컬 이력 있음: 로컬 이력을 담아 새로 만든다', () {
      final plan = planUserDocSync(
        exists: false,
        remoteCompleted: {},
        pendingLocal: {'square_small': 2, 'square_10x10': 1},
      );
      expect(plan.createDoc, isTrue);
      expect(plan.needsWrite, isTrue);
      expect(plan.increments, isEmpty);
      expect(plan.completed, {'square_small': 2, 'square_10x10': 1});
    });

    test('문서 없음 + 로컬 이력 없음: 빈 문서를 만든다', () {
      final plan = planUserDocSync(
          exists: false, remoteCompleted: {}, pendingLocal: null);
      expect(plan.createDoc, isTrue);
      expect(plan.completed, isEmpty);
    });

    test('문서 있음 + 로컬 이력 없음: 쓰지 않고 원격 값을 그대로 쓴다', () {
      final plan = planUserDocSync(
        exists: true,
        remoteCompleted: {'square_small': 12},
        pendingLocal: null,
      );
      expect(plan.createDoc, isFalse);
      expect(plan.needsWrite, isFalse);
      expect(plan.completed, {'square_small': 12});
    });

    test('문서 있음 + 로컬 이력 있음: 원격 횟수에 더한다', () {
      final plan = planUserDocSync(
        exists: true,
        remoteCompleted: {'square_small': 12, 'hexagon_5x5': 1},
        pendingLocal: {'square_small': 2, 'square_10x10': 1},
      );
      expect(plan.createDoc, isFalse);
      expect(plan.needsWrite, isTrue);
      expect(plan.increments, {'square_small': 2, 'square_10x10': 1});
      expect(plan.completed,
          {'square_small': 14, 'hexagon_5x5': 1, 'square_10x10': 1});
    });

    test('0 이하 값은 반영하지 않는다', () {
      final plan = planUserDocSync(
        exists: true,
        remoteCompleted: {'square_small': 12},
        pendingLocal: {'square_small': 0, 'square_10x10': -3},
      );
      expect(plan.needsWrite, isFalse);
      expect(plan.completed, {'square_small': 12});
    });

    test('입력 맵을 변경하지 않는다', () {
      final remote = {'square_small': 12};
      final local = {'square_small': 2};
      planUserDocSync(exists: true, remoteCompleted: remote, pendingLocal: local);
      expect(remote, {'square_small': 12});
      expect(local, {'square_small': 2});
    });
  });

  group('planUserDocSync fromCache (가입 시간 초과 후 이중 집계 방지)', () {
    test('캐시의 "문서 있음": 로컬 이력을 다시 더하지 않는다', () {
      final plan = planUserDocSync(
        exists: true,
        remoteCompleted: {'square_small': 2},
        pendingLocal: {'square_small': 2},
        fromCache: true,
      );
      expect(plan.needsWrite, isFalse);
      expect(plan.completed, {'square_small': 2});
    });

    test('서버에서 읽은 "문서 있음": 기존처럼 한 번 더한다', () {
      final plan = planUserDocSync(
        exists: true,
        remoteCompleted: {'square_small': 2},
        pendingLocal: {'square_small': 1},
      );
      expect(plan.increments, {'square_small': 1});
      expect(plan.completed, {'square_small': 3});
    });

    test('캐시의 "문서 없음": 로컬 이력으로 생성 계획을 세운다', () {
      final plan = planUserDocSync(
        exists: false,
        remoteCompleted: {},
        pendingLocal: {'square_small': 1},
        fromCache: true,
      );
      expect(plan.createDoc, isTrue);
      expect(plan.completed, {'square_small': 1});
    });
  });

  test('buildUserDoc: 새 문서의 형태', () {
    final doc = buildUserDoc('user@example.com', {'square_small': 2});
    expect(doc['account'], {'email': 'user@example.com'});
    expect(doc['progress'], {'square_small': 0, 'triangle_small': 0});
    expect(doc['completed'], {'square_small': 2});
  });
}
