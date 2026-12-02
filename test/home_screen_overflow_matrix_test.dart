// 言語 × 文字倍率 × ウィンドウ寸法で HomeScreen 全体にレイアウトのあふれが出ないこと（#213）。
//
// 一覧の固定ヘッダ（filter_browser.dart）と調整パネルの「クリア」（adjust_panel.dart）が、
// en・文字 x3・広幅などで溢れていた。
//
// 役割分担: このテストは画面全体のあふれ全般（縦・横とも）を見る。home_screen_layout_test.dart の
// #210 group は ExperimentalBadge 由来の横あふれだけを見る回帰。重複して見えるが役割が違うので統合しない。
// filter_browser_clear_button_test.dart（#211）は左ペイン単体のクリアボタンの縦あふれだけを見る。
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
          expect(errors.where((e) => e.contains('overflowed')), isEmpty);
        });
      }
    }
  }
}
