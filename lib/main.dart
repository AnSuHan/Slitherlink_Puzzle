import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ads/hint_ad_service.dart';
import 'Front/Splash.dart';

void main() {
  // 릴리스 빌드에서는 코드 곳곳의 devLog() 가 기기 로그에 남지 않도록 막는다
  // (디버그/프로파일 빌드에서는 그대로 출력).
  runZoned(() {
    WidgetsFlutterBinding.ensureInitialized();
    unawaited(HintAdService.instance.init()); // 광고 초기화(비차단)
    runApp(const Splash());
  }, zoneSpecification: kReleaseMode
      ? ZoneSpecification(print: (self, parent, zone, line) {})
      : null);
}
