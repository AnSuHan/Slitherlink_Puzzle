// 출시 점검에서 고친 것들의 회귀 테스트.
//  - 로그인·재설정·탈퇴 문구가 번역 키로 나오고, 두 언어에 모두 있는지
//  - 첫 실행 언어가 기기 언어를 따르는지
//  - 같은 조건 새 게임이 진행 중인 판을 덮어쓰기 전에 묻는지
//  - 자동 풀이가 출시 빌드 메뉴에 없는지

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slitherlink_project/User/Authentication.dart';
import 'package:slitherlink_project/User/UserInfo.dart';
import 'package:slitherlink_project/l10n/app_localizations.dart';
import 'package:slitherlink_project/widgets/PuzzleAppBar.dart';
import 'package:slitherlink_project/widgets/existing_game_dialog.dart';

Map<String, dynamic> _arb(String lang) => jsonDecode(
    File('lib/l10n/$lang/strings_$lang.arb').readAsStringSync()) as Map<String, dynamic>;

Future<AppLocalizations> _loc(WidgetTester tester, String lang) async {
  final loc = await tester.runAsync(() => AppLocalizations.load(Locale(lang)));
  return loc!;
}

void main() {
  group('번역 키', () {
    final en = _arb('en');
    final ko = _arb('ko');

    test('영어와 한국어 파일의 키가 같다', () {
      expect(en.keys.toSet().difference(ko.keys.toSet()), isEmpty);
      expect(ko.keys.toSet().difference(en.keys.toSet()), isEmpty);
    });

    test('인증 오류 코드마다 두 언어 문구가 있다', () {
      const codes = [
        'email-already-in-use', 'invalid-email', 'operation-not-allowed',
        'weak-password', 'network-request-failed', 'too-many-requests',
        'user-disabled', 'user-not-found', 'wrong-password',
        'invalid-credential', 'some-new-code',
      ];
      for (final c in codes) {
        final key = Authentication.authErrorKey(c);
        expect(en.containsKey(key), isTrue, reason: '$c → $key (en)');
        expect(ko.containsKey(key), isTrue, reason: '$c → $key (ko)');
      }
    });

    test('코드에서 쓰는 번역 키가 모두 있다', () {
      final files = [
        'lib/User/Authentication.dart',
        'lib/widgets/MainUI.dart',
        'lib/widgets/existing_game_dialog.dart',
        'lib/widgets/PuzzleAppBar.dart',
      ];
      final used = <String>{};
      final pattern = RegExp(r"""(?:translate|_setError)\('([A-Za-z0-9_]+)'""");
      for (final f in files) {
        for (final m in pattern.allMatches(File(f).readAsStringSync())) {
          used.add(m.group(1)!);
        }
      }
      expect(used, isNotEmpty);
      for (final k in used) {
        expect(en.containsKey(k), isTrue, reason: '$k (en)');
        expect(ko.containsKey(k), isTrue, reason: '$k (ko)');
      }
    });

    test('바뀐 화면 파일에 한국어 고정 문구가 남아 있지 않다', () {
      final hangulInString = RegExp(r"""'[^'\n]*[가-힣][^'\n]*'""");
      for (final f in ['lib/User/Authentication.dart', 'lib/widgets/existing_game_dialog.dart']) {
        final code = File(f)
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        expect(hangulInString.hasMatch(code), isFalse, reason: f);
      }
    });
  });

  group('첫 실행 언어', () {
    test('한국어 기기는 한국어, 그 밖에는 영어', () {
      expect(UserInfo.defaultLanguageFor('ko'), 'korean');
      expect(UserInfo.defaultLanguageFor('KO'), 'korean');
      expect(UserInfo.defaultLanguageFor('en'), 'english');
      expect(UserInfo.defaultLanguageFor('ja'), 'english');
      expect(UserInfo.defaultLanguageFor('und'), 'english');
    });
  });

  group('진행 중인 게임 덮어쓰기 확인', () {
    Future<ExistingGameChoice?> pick(WidgetTester tester, String buttonKey) async {
      final loc = await _loc(tester, 'ko');
      ExistingGameChoice? result;
      var done = false;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await askExistingGame(context, loc, isDark: false);
              done = true;
            },
            child: const Text('start'),
          ),
        ),
      ));
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.text('진행 중인 게임'), findsOneWidget);
      await tester.tap(find.byKey(Key(buttonKey)));
      await tester.pumpAndSettle();
      expect(done, isTrue);
      return result;
    }

    testWidgets('이어서 하기', (tester) async {
      expect(await pick(tester, 'existing_game_resume'), ExistingGameChoice.resume);
    });

    testWidgets('새로 시작', (tester) async {
      expect(await pick(tester, 'existing_game_new'), ExistingGameChoice.startNew);
    });

    testWidgets('취소하면 아무것도 하지 않는다', (tester) async {
      expect(await pick(tester, 'existing_game_cancel'), isNull);
    });
  });

  group('자동 풀이 메뉴', () {
    tearDown(() => PuzzleAppBar.autoSolveEnabled = true);

    Future<void> openMenu(WidgetTester tester, {required bool enabled}) async {
      PuzzleAppBar.autoSolveEnabled = enabled;
      final loc = await _loc(tester, 'en');
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            appBar: PuzzleAppBar.build(
              context: context,
              appbarColor: Colors.white,
              iconColor: Colors.black,
              appLocalizations: loc,
              labelState: const ['save', 'save', 'save'],
              onExit: () {},
              onRestart: () {},
              onNewGame: () {},
              onHint: () {},
              onSaveBookmark: (_) async {},
              onLoadBookmark: (_) async {},
              onClearBookmark: (_) async {},
              onAutoSolve: () {},
            ),
          ),
        ),
      ));
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
    }

    testWidgets('출시 빌드(꺼짐)에서는 메뉴에 없다', (tester) async {
      await openMenu(tester, enabled: false);
      expect(find.text('hint'), findsOneWidget);
      expect(find.text('Auto Solve'), findsNothing);
    });

    testWidgets('개발 빌드(켜짐)에서는 메뉴에 있다', (tester) async {
      await openMenu(tester, enabled: true);
      expect(find.text('Auto Solve'), findsOneWidget);
    });

    test('테스트(디버그) 빌드의 기본값은 켜짐', () {
      // 릴리스 빌드에서는 kDebugMode 가 false 라 기본값이 꺼짐이 된다.
      expect(PuzzleAppBar.autoSolveEnabled, isTrue);
    });
  });
}
