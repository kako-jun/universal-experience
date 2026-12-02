// 言語 × 文字倍率 × ウィンドウ寸法で HomeScreen 全体にレイアウトのあふれが出ないこと（#213）。
//
// 一覧の固定ヘッダ（filter_browser.dart）と調整パネルの「クリア」（adjust_panel.dart）が、
// en・文字 x3・広幅などで溢れていた。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/home_screen_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installHomeScreenFixtures);
  tearDown(resetHomeScreenFixtures);

  for (final locale in [const Locale('ja'), const Locale('en')]) {
    for (final scale in [1.0, 2.0, 3.0]) {
      for (final size in [
        const Size(800, 600),
        const Size(1280, 800),
        const Size(1600, 900),
      ]) {
        testWidgets(
            '${locale.languageCode}・文字 x$scale・${size.width.toInt()}x${size.height.toInt()}: あふれない',
            (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final errors = <String>[];
          final previous = FlutterError.onError;
          FlutterError.onError = (d) => errors.add(d.exceptionAsString());
          try {
            await pumpHomeScreen(tester, size: size, locale: locale);
            await tester.pump();
          } finally {
            FlutterError.onError = previous;
          }
          expect(errors.where((e) => e.contains("overflowed")), isEmpty);
        });
      }
    }
  }
}
