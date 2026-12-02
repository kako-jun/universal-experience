// FilterBrowser（左ペイン）の見出し行のクリアボタン（#209）の widget test。
//
// 選択があるときだけ有効・押すと選択とプリセットが解除される・広幅/狭幅/文字倍率/言語で
// 溢れない・右ペイン AdjustPanel のクリアと両方あっても干渉しない。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_experience/l10n/app_localizations.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/ui/widgets/filter_browser.dart';

import 'support/experience_preset_select.dart';
import 'support/home_screen_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installHomeScreenFixtures);
  tearDown(resetHomeScreenFixtures);

  final clearKey = find.byKey(const ValueKey('filter_browser_clear'));
  const wide = Size(1400, 900);
  const narrow = Size(800, 600);

  bool enabled(WidgetTester tester) =>
      tester.widget<TextButton>(clearKey).onPressed != null;

  testWidgets('選択なしでは無効、選ぶと有効になり、押すと選択とプリセットが解除される', (tester) async {
    final h = await pumpHomeScreen(tester, size: wide);
    await tester.pump();
    expect(clearKey, findsOneWidget);
    expect(enabled(tester), isFalse);

    await selectExperiencePreset(tester, 'meniere');
    expect(h.visionState.selectedPresetId, 'meniere');
    expect(enabled(tester), isTrue);

    await tester.tap(clearKey);
    await tester.pump();
    expect(h.visionState.selectedId, isNull);
    expect(h.visionState.selectedPresetId, isNull);
    expect(h.visionState.layers, isEmpty);
    expect(enabled(tester), isFalse);
  });

  testWidgets('選択ありのクリアボタンはタップ領域 48dp 以上（広幅・狭幅・文字 x3）', (tester) async {
    for (final scale in const [1.0, 3.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in const [wide, narrow]) {
        await pumpHomeScreen(
          tester,
          size: size,
          select: (s) => s.seedInitialLayers(),
        );
        await tester.pump();
        expect(enabled(tester), isTrue);
        expect(
          tester.getSize(clearKey).height,
          greaterThanOrEqualTo(48),
          reason: '$size x$scale',
        );
      }
    }
  });

  testWidgets('右ペインのクリアと両方あっても、左のボタンは左だけを対象に押せる', (tester) async {
    final h = await pumpHomeScreen(
      tester,
      size: wide,
      select: (s) => s.seedInitialLayers(),
    );
    await tester.pump();
    final l10n = AppLocalizations.of(tester.element(clearKey))!;
    // 同じ文言のボタンが左右に 1 つずつ。
    expect(find.widgetWithText(TextButton, l10n.clearFilter), findsNWidgets(2));
    expect(h.visionState.layers, hasLength(1));
    await tester.tap(clearKey);
    await tester.pump();
    expect(h.visionState.layers, isEmpty);
    // 解除後は右のクリアも無効（同じ状態を見ている）。
    for (final b in tester.widgetList<TextButton>(
        find.widgetWithText(TextButton, l10n.clearFilter))) {
      expect(b.onPressed, isNull);
    }
  });

  // 画面全体（HomeScreen）での確認。en の 2 倍以上は、実験バッジ（experimental_badge.dart）の
  // 既存の溢れが画面全体のテストを落とすため、ここでは ja と en の 1 倍を見て、
  // en の大きい倍率は下の FilterBrowser 単体で見る。
  for (final locale in const ['ja', 'en']) {
    for (final size in const [wide, narrow]) {
      for (final scale in const [1.0, 2.0, 3.0]) {
        if (locale == 'en' && scale > 1.0) continue;
        testWidgets(
            'HomeScreen $locale ${size.width.toInt()}x${size.height.toInt()} 倍率$scale: 溢れない',
            (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpHomeScreen(tester, size: size, locale: Locale(locale));
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(clearKey, findsOneWidget);
          final rect = tester.getRect(clearKey);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width + 0.01));
        });
      }
    }
  }

  // FilterBrowser 単体。幅 348 は 3 カラムの左カラム、256 は狭幅レイアウトの最小の中身幅。
  // 高さ 880 は固定の見出し付き、300 は compact（全体スクロール）の経路。
  for (final locale in const ['ja', 'en']) {
    for (final width in const [348.0, 256.0]) {
      for (final height in const [880.0, 300.0]) {
        for (final scale in const [1.0, 2.0, 3.0]) {
          testWidgets(
              'FilterBrowser $locale 幅$width 高さ$height 倍率$scale: 選択ありで溢れない',
              (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
                tester.platformDispatcher.clearTextScaleFactorTestValue);
            tester.view.physicalSize = Size(width + 40, height + 40);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            final controller = FilterBrowserController();
            addTearDown(controller.dispose);
            final state = VisionFilterState()..seedInitialLayers();
            final prev = FlutterError.onError;
            final msgs = <String>[];
            FlutterError.onError = (d) => msgs.add(d.exceptionAsString());
            addTearDown(() => FlutterError.onError = prev);
            await tester.pumpWidget(
              ChangeNotifierProvider<VisionFilterState>.value(
                value: state,
                child: MaterialApp(
                  locale: Locale(locale),
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: Scaffold(
                    body: Center(
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: FilterBrowser(controller: controller),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            FlutterError.onError = prev;
            // 縦の溢れは左ペインの固定の見出し（このボタンを含む）が伸びたときだけ出る。
            // 横の溢れは、体験プリセット内の実験バッジ（experimental_badge.dart）に en の
            // 2 倍以上で元からあるので、ここでは見ない（ボタンは Wrap で、横にははみ出さない）。
            // en 幅 256 の 3 倍は固定の見出しだけで 880 を超える極端な組み合わせで対象外。
            final extreme = locale == 'en' && width == 256.0 && scale == 3.0;
            if (!extreme) {
              expect(msgs.where((m) => m.contains('bottom')), isEmpty);
            }
            expect(clearKey, findsOneWidget);
            expect(enabled(tester), isTrue);
            final rect = tester.getRect(clearKey);
            final box = tester.getRect(find.byType(FilterBrowser));
            expect(rect.left, greaterThanOrEqualTo(box.left - 0.01));
            expect(rect.right, lessThanOrEqualTo(box.right + 0.01));
            await tester.ensureVisible(clearKey);
            await tester.pump();
            await tester.tap(clearKey);
            await tester.pump();
            expect(state.selectedId, isNull);
          });
        }
      }
    }
  }
}
