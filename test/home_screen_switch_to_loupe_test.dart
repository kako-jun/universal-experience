// 設定画面の AppBar の「ルーペ窓にする」ボタン（#205）の widget test。
//
// HUD の設定ボタンと対になる 1 クリックの入口。ルーペ窓が使えない環境では押せず、
// 理由が tooltip（スクリーンリーダーの名前）に出ることを確認する。

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_experience/l10n/app_localizations.dart';
import 'package:universal_experience/main.dart' show WindowModeUiContext;
import 'package:universal_experience/services/hotkey_service.dart';
import 'package:universal_experience/services/image_source_state.dart';
import 'package:universal_experience/services/live_capture_service.dart'
    show LiveCaptureUnavailableReason;
import 'package:universal_experience/services/loupe_window_controller.dart';
import 'package:universal_experience/services/settings_service.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/ui/screens/home_screen.dart';
import 'package:universal_experience/ui/widgets/loupe_hud.dart';

import 'support/home_screen_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installHomeScreenFixtures);
  tearDown(resetHomeScreenFixtures);

  Future<void> pump(
    WidgetTester tester,
    LoupeWindowController loupe, {
    Size size = const Size(800, 600),
    Locale locale = const Locale('ja'),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = SettingsService();
    await settings.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsService>.value(value: settings),
          ChangeNotifierProvider<VisionFilterState>.value(
              value: VisionFilterState()),
          ChangeNotifierProvider<ImageSourceState>.value(
              value: ImageSourceState()),
          ChangeNotifierProvider<LoupeWindowController>.value(value: loupe),
          Provider<WindowModeUiContext>.value(
            value: const WindowModeUiContext(
              trayAvailable: false,
              hotkeyStatus: HotkeyStatus(),
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  Finder loupeButton(String tooltip) => find.byWidgetPredicate(
      (w) => w is IconButton && w.tooltip == tooltip && w.icon is Icon);

  testWidgets('使える環境: 押すとルーペ窓モードへ、押せる', (tester) async {
    if (Platform.isAndroid) return;
    final loupe = LoupeWindowController(loupeModeAvailable: true);
    addTearDown(() async => loupe.setAppMode(AppMode.settings));
    await pump(tester, loupe);

    final button = loupeButton('ルーペ窓にする');
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);
    // 48dp 以上のタップ領域。
    expect(tester.getSize(button).width, greaterThanOrEqualTo(48));

    await tester.tap(button);
    await tester.pump();
    expect(loupe.appMode, AppMode.loupe);
  });

  /// Tab で [target] のボタンへ到達する（上限 40 回）。到達できなければ false。
  Future<bool> tabTo(WidgetTester tester, Finder target) async {
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus?.context;
      if (focus == null) continue;
      var inside = false;
      focus.visitAncestorElements((e) {
        if (target.evaluate().contains(e)) {
          inside = true;
          return false;
        }
        return true;
      });
      if (inside) return true;
    }
    return false;
  }

  for (final (keyLabel, key) in [
    ('Enter', LogicalKeyboardKey.enter),
    ('Space', LogicalKeyboardKey.space),
  ]) {
    testWidgets('使える環境: Tab で到達して $keyLabel で押せる', (tester) async {
      if (Platform.isAndroid) return;
      final loupe = LoupeWindowController(loupeModeAvailable: true);
      addTearDown(() async => loupe.setAppMode(AppMode.settings));
      await pump(tester, loupe);

      expect(await tabTo(tester, loupeButton('ルーペ窓にする')), isTrue,
          reason: 'Tab でボタンへ届く');
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(loupe.appMode, AppMode.loupe);
    });
  }

  for (final reason in LiveCaptureUnavailableReason.values) {
    testWidgets('使えない環境（$reason）: 押せず、理由別の文言が tooltip に出る', (tester) async {
      if (Platform.isAndroid) return;
      final loupe = LoupeWindowController(
        loupeModeAvailable: false,
        loupeUnavailableReason: reason,
      );
      await pump(tester, loupe);

      final l10n =
          AppLocalizations.of(tester.element(find.byType(HomeScreen)))!;
      final reasonText = switch (reason) {
        LiveCaptureUnavailableReason.unsupportedPlatform =>
          l10n.windowModeLoupeUnavailablePlatform,
        LiveCaptureUnavailableReason.unsupportedBackend =>
          l10n.windowModeLoupeUnavailableBackend,
        LiveCaptureUnavailableReason.portalUnavailable =>
          l10n.windowModeLoupeUnavailablePortal,
        LiveCaptureUnavailableReason.unsupportedOsVersion =>
          l10n.windowModeLoupeUnavailableOsVersion,
      };
      final button = loupeButton('${l10n.windowModeLoupe}: $reasonText');
      expect(button, findsOneWidget);
      expect(tester.widget<IconButton>(button).onPressed, isNull);

      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      expect(loupe.appMode, AppMode.settings);
    });
  }

  testWidgets('往復: 設定画面のボタンでルーペ窓へ、HUD の設定ボタンで設定窓へ戻る', (tester) async {
    if (Platform.isAndroid) return;
    final loupe = LoupeWindowController(loupeModeAvailable: true);
    addTearDown(() async => loupe.setAppMode(AppMode.settings));
    await pump(tester, loupe);

    await tester.runAsync(() => tester.tap(loupeButton('ルーペ窓にする')));
    await tester.pump();
    expect(loupe.appMode, AppMode.loupe);

    // 実アプリでは appMode で画面が HUD に切り替わる。同じコントローラで HUD を組む。
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<VisionFilterState>.value(
              value: VisionFilterState()),
          ChangeNotifierProvider<LoupeWindowController>.value(value: loupe),
        ],
        child: const MaterialApp(
          locale: Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: LoupeHud()),
        ),
      ),
    );
    await tester.pump();
    await tester
        .runAsync(() => tester.tap(find.byIcon(Icons.settings_outlined)));
    await tester.pump();
    expect(loupe.appMode, AppMode.settings);
  });

  for (final locale in const [Locale('ja'), Locale('en')]) {
    for (final scale in const [1.0, 2.0, 3.0]) {
      for (final (label, size) in const [
        ('800x600', Size(800, 600)),
        ('広幅 1600x900', Size(1600, 900)),
      ]) {
        testWidgets('AppBar があふれない（${locale.languageCode} x$scale $label）',
            (tester) async {
          if (Platform.isAndroid) return;
          // 下の一覧の ExperimentalBadge は大きい文字・広幅でこのボタンと無関係にあふれる
          // （既存の別件）。それ以外のあふれ・例外は全部失敗にする。
          // Issue #210（ExperimentalBadge のあふれ）を直したら、この除外ごと削除する。
          final errors = <String>[];
          final previous = FlutterError.onError;
          FlutterError.onError = (details) {
            if (details.toString().contains('experimental_badge.dart')) return;
            errors.add(details.exceptionAsString());
          };
          addTearDown(() => FlutterError.onError = previous);
          await pump(
            tester,
            LoupeWindowController(loupeModeAvailable: true),
            size: size,
            locale: locale,
            textScale: scale,
          );
          FlutterError.onError = previous;
          expect(errors, isEmpty);
          // ボタンが画面内に収まり、48dp 以上。
          final button = find.byWidgetPredicate((w) =>
              w is IconButton &&
              w.icon is Icon &&
              (w.icon as Icon).icon == Icons.search);
          expect(button, findsOneWidget);
          final rect = tester.getRect(button);
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
        });
      }
    }
  }
}
