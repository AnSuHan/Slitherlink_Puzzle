import 'package:flutter/foundation.dart';

/// 개발용 로그. 디버그·프로파일 빌드에서만 출력하고 릴리스 빌드에서는 아무것도 남기지 않는다.
/// (릴리스 로그캣에 이메일 같은 개인정보나 내부 상태가 남지 않게 하기 위해 print 대신 쓴다.)
void devLog(Object? message) {
  if (!kReleaseMode) debugPrint('$message');
}
