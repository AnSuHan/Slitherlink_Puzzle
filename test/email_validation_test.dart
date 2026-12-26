import 'package:flutter_test/flutter_test.dart';

import 'package:slitherlink_project/User/Authentication.dart';

void main() {
  final auth = Authentication();

  test('일반적인 이메일 주소를 허용한다', () {
    for (final email in [
      'user@gmail.com',
      'user@naver.co.kr', // 도메인에 점이 2개 이상
      'student@school.ac.kr',
      'first.last@example.com',
      'user_name@example.com',
      'user-name@example.com',
      'user+tag@example.com',
      'user123@my-domain.com', // 도메인 하이픈
      'USER@EXAMPLE.COM',
      'a@b.io',
    ]) {
      expect(auth.isEmail(email), isTrue, reason: email);
    }
  });

  test('형식이 잘못된 주소를 거부한다', () {
    for (final email in [
      '',
      'plainaddress',
      '@example.com',
      'user@',
      'user@example',
      'user@.com',
      'user@example.',
      'user@@example.com',
      'user name@example.com',
      'user@exa mple.com',
      '.user@example.com',
      'user.@example.com',
      'user..name@example.com',
      'user@-example.com',
      'user@example-.com',
      'user@example.c',
    ]) {
      expect(auth.isEmail(email), isFalse, reason: email);
    }
  });
}
