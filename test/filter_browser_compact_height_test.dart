// filterBrowserCompactHeightFor（compact＝全体スクロールへ切り替える高さの境界）の式の
// 専用ガード（#213）。式は 380 × max(1, (倍率 − 1) × 1.5)。式を変えたらここが落ちる。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_experience/ui/widgets/filter_browser.dart';

void main() {
  Future<double> heightAt(WidgetTester tester, double scale) async {
    late double result;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Builder(
          builder: (context) {
            result = filterBrowserCompactHeightFor(context);
            return const SizedBox();
          },
        ),
      ),
    );
    return result;
  }

  for (final (scale, expected) in [
    (1.0, 380.0),
    (1.5, 380.0),
    // (倍率 − 1) × 1.5 がちょうど 1 になる倍率。ここまでは 380 のまま。
    (1 + 1 / 1.5, 380.0),
    (2.0, 570.0),
    (3.0, 1140.0),
  ]) {
    testWidgets('文字 x${scale.toStringAsFixed(2)} -> $expected dp',
        (tester) async {
      expect(await heightAt(tester, scale), closeTo(expected, 0.001));
    });
  }
}
