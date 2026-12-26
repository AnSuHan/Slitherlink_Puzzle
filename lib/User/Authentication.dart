// ignore_for_file: file_names
import 'dart:async' show TimeoutException;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' hide UserInfo;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import 'AccountFlow.dart';
import 'UserInfo.dart';
import 'package:slitherlink_project/dev_log.dart';

/// 10 : 이메일 or 비밀번호 비어 있음
///
/// 11 : 이메일 형식 오류
///
/// 12 : 비밀번호 형식 오류(미사용)
///
/// 13 : 이메일 or 비밀번호가 틀림 - 로그인 시
///
/// 14 : 이메일이 비어 있음 - 비밀번호 찾기 시
///
/// 400 : 서버 오류 - 재시도 요청
///
/// ___
///
/// 1 : 비밀번호 초기화 메일 송신 성공
class Authentication {
  late Size screenSize;

  /// 마지막 오류의 번역 키(lib/l10n/*/strings_*.arb). 화면에서 [errorText] 로 표시한다.
  /// 비어 있으면 표시할 오류가 없다.
  String lastErrorKey = '';

  /// 번역문의 {detail} 자리에 넣을 값 (알 수 없는 Firebase 오류 코드 등).
  String lastErrorDetail = '';
  String lastErrorCode = '';

  /// 앱 언어로 된 마지막 오류 문구. 오류가 없으면 빈 문자열.
  String errorText(AppLocalizations loc) {
    if (lastErrorKey.isEmpty) return '';
    return loc.translate(lastErrorKey).replaceAll('{detail}', lastErrorDetail);
  }

  void _clearError() {
    lastErrorKey = '';
    lastErrorDetail = '';
    lastErrorCode = '';
  }

  void _setError(String key, [String detail = '']) {
    lastErrorKey = key;
    lastErrorDetail = detail;
  }

  /// Firebase Auth 오류 코드 → 번역 키.
  static String authErrorKey(String code) {
    switch (code) {
      case 'email-already-in-use':
        return 'auth_err_email_in_use';
      case 'invalid-email':
        return 'auth_err_invalid_email';
      case 'operation-not-allowed':
        return 'auth_err_not_allowed';
      case 'weak-password':
        return 'auth_err_weak_password';
      case 'network-request-failed':
        return 'auth_err_network';
      case 'too-many-requests':
        return 'auth_err_too_many';
      case 'user-disabled':
        return 'auth_err_disabled';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'auth_err_wrong_credential';
      default:
        return 'auth_err_generic';
    }
  }

  void _mapAuthError(Object e) {
    if (e is FirebaseAuthException) {
      lastErrorCode = e.code;
      _setError(authErrorKey(e.code), e.code);
      return;
    }
    lastErrorCode = 'unknown';
    _setError('auth_err_unknown');
  }

  void setScreenSize(Size size) {
    screenSize = size;
  }

  Future<int> signUpEmail(BuildContext context, String email, String password) async {
    if(email.isEmpty || password.isEmpty) {
      return 10;
    }
    else if(!isEmail(email)) {
      return 11;
    }

    try {
      _clearError();
      // 회원가입 직전 비로그인 상태에서 쌓인 로컬 완료 이력을 캡처해 새 계정으로 이관
      final Map<String, int> migrating = Map<String, int>.from(UserInfo.completed);
      await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      // 여기부터는 계정이 이미 만들어진 상태다. 문서 생성이 실패해도 가입 자체는
      // 성공으로 처리한다 (실패로 돌려보내면 재시도 시 "이미 가입된 이메일" 이 되어
      // 복구할 길이 없다). 로컬 완료 이력은 지우지 않고 남겨 두면 UserInfo.init 이
      // 지금 또는 다음 실행 때 문서를 만들면서 계정으로 옮긴다.
      UserInfo.authState = true;
      try {
        await makeDB(initialCompleted: migrating).timeout(const Duration(seconds: 10));
        // 로컬 저장본은 비워서 다음 비로그인 세션에 잔존하지 않도록 함
        await UserInfo.clearLocalCompleted();
      } catch (e) {
        devLog('signUpEmail makeDB failed (will retry on init): $e');
        if (e is TimeoutException) {
          // 시간 초과여도 쓰기는 Firestore 큐에 남아 뒤늦게 적용되며, 그 문서에는
          // 로컬 이력이 이미 담겨 있다. 로컬 이력을 남기면 다음 init 이 또 더해
          // 두 번 센다. 그래서 이 경우에는 이관된 것으로 보고 비운다.
          try {
            await UserInfo.clearLocalCompleted();
          } catch (_) {}
        }
      }
      await UserInfo.init();
      return 0;
    } catch (e) {
      devLog('signUpEmail error: $e');
      _mapAuthError(e);
      return 400;
    }
  }

  Future<int> signInEmail(BuildContext context, String email, String password) async {
    if(email.isEmpty || password.isEmpty) {
      return 10;
    }
    try {
      _clearError();
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      // 비로그인 상태에서 쌓인 로컬 이력은 초기화
      await UserInfo.clearLocalCompleted();
      UserInfo.completed = {};
      UserInfo.authState = true;
      await UserInfo.init();
      return 0;
    } catch (e) {
      devLog('signInEmail error: $e');
      _mapAuthError(e);
      return 13;
    }
  }

  Future<int> resetPasswordEmail(BuildContext context, String email) async {
    if(email.isEmpty) {
      return 14;
    }
    else if(!isEmail(email)) {
      return 11;
    }
    try {
      _clearError();
      await FirebaseAuth.instance.setLanguageCode(Intl.getCurrentLocale());
      // Firebase 가 이메일로 비밀번호 재설정 링크 (oobCode) 를 발송한다.
      // 사용자는 메일의 링크를 눌러 Firebase 호스팅 페이지에서 새 비밀번호를 입력 → 검증 후 적용.
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      return 1;
    } on FirebaseAuthException catch (e) {
      devLog('resetPasswordEmail FirebaseAuthException: ${e.code} ${e.message}');
      if (e.code == 'user-not-found') {
        lastErrorCode = e.code;
        _setError('auth_err_no_account');
      } else {
        _mapAuthError(e);
      }
      return 13;
    } catch (e) {
      devLog('resetPasswordEmail error: $e');
      _setError('auth_err_reset_failed');
      return 13;
    }
  }

  Future<int> signOutEmail(BuildContext context) async {
    try {
      await FirebaseAuth.instance.signOut();
      UserInfo.authState = false;
      // 로그아웃 시 완료 이력은 화면에 노출되지 않도록 메모리/로컬 모두 정리
      UserInfo.completed = {};
      await UserInfo.clearLocalCompleted();
      return 0;
    } catch (e) {
      return 400;
    }
  }

  Future<int> withdrawEmail(BuildContext context) async {
    try {
      _clearError();
      User? user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        _setError('auth_err_not_signed_in');
        return 400;
      }
      // 문서 백업 → 문서 삭제 → 계정 삭제. 계정 삭제가 실패하면 문서를 되살린다.
      // (규칙상 문서는 로그인한 본인만 지울 수 있어 계정보다 먼저 지워야 한다)
      final docRef = FirebaseFirestore.instance.collection("users").doc(user.email);
      await runWithdraw(
        // 서버에서 직접 읽는다: 오프라인이면 여기서 바로 실패해 아무것도 지우지 않는다
        readDoc: () async {
          final snapshot = await docRef
              .get(const GetOptions(source: Source.server))
              .timeout(const Duration(seconds: 10));
          return snapshot.exists ? snapshot.data() : null;
        },
        deleteDoc: () => docRef.delete().timeout(const Duration(seconds: 10)),
        deleteAccount: () => user.delete(),
        restoreDoc: (data) => docRef.set(data).timeout(const Duration(seconds: 10)),
      );
      // 로컬 상태 정리
      UserInfo.authState = false;
      UserInfo.completed = {};
      UserInfo.continuePuzzle.clear();
      UserInfo.continuePuzzleDate.clear();
      // 탈퇴한 계정의 진행 중 퍼즐은 저장본에서도 지우고 메인 화면에 알린다.
      try {
        await UserInfo.saveContinuePuzzle();
      } catch (_) {}
      UserInfo.continueChanged.value++;
      try {
        await FirebaseAuth.instance.signOut();
      } catch (_) {}
      return 0;
    } on WithdrawDataException catch (e) {
      devLog('withdrawEmail data step failed: $e');
      _setError('withdraw_err_data');
      return 400;
    } on FirebaseAuthException catch (e) {
      devLog('withdrawEmail FirebaseAuthException: ${e.code} ${e.message}');
      if (e.code == 'requires-recent-login') {
        lastErrorCode = e.code;
        _setError('withdraw_err_recent_login');
      } else {
        _mapAuthError(e);
      }
      return 400;
    } catch (e) {
      devLog('withdrawEmail error: $e');
      _setError('withdraw_err_generic');
      return 400;
    }
  }

  void popup(BuildContext context, String msg) {
    // 사용자가 직접 닫는 완료 다이얼로그. 닫으면 호출 화면(메인)으로 돌아간다.
    // 자동 닫힘 + 잘못된 context.pop 으로 메인으로 못 돌아가던 문제 수정.
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext dialogContext) {
        final isDark = MediaQuery.of(dialogContext).platformBrightness == Brightness.dark;
        return Dialog(
          backgroundColor: isDark ? const Color(0xFF1E1E3A) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  size: 56,
                  color: isDark ? const Color(0xFF80E0B0) : const Color(0xFF2E7D32),
                ),
                const SizedBox(height: 16),
                Text(
                  msg,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isDark ? const Color(0xFF3949AB) : const Color(0xFF5C6BC0),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                    ),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('OK', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool isEmail(String input) {
    // 간단한 이메일 형식 검증. 아이디에는 영문/숫자와 . _ - + 등을, 도메인에는
    // 하이픈과 여러 단계(예: naver.co.kr, school.ac.kr)를 허용한다.
    final emailRegExp = RegExp(
        r"^[A-Za-z0-9_!#$%&'*+/=?^`{|}~-]+(?:\.[A-Za-z0-9_!#$%&'*+/=?^`{|}~-]+)*"
        r"@(?:[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$");

    return emailRegExp.hasMatch(input);
  }

  Future<void> makeDB({Map<String, int>? initialCompleted}) async {
    FirebaseFirestore db = FirebaseFirestore.instance;
    User user = FirebaseAuth.instance.currentUser!;

    final userData = buildUserDoc(user.email, initialCompleted ?? <String, int>{});

    await db.collection("users").doc(user.email).set(userData).then((_) =>
        devLog('user document created'));
  }
}
