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
import 'package:universal_experience/services/loupe_window_controller.dart';
import 'package:universal_experience/services/settings_service.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/ui/screens/home_screen.dart';

import 'support/home_screen_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installHomeScreenFixtures);
  tearDown(resetHomeScreenFixtures);

  Future<void> pump(
    WidgetTester tester,
    LoupeWindowController loupe, {
    Size size = const Size(800, 600),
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
        child: const MaterialApp(
          locale: Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HomeScreen(),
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

  testWidgets('使える環境: キーボードのフォーカスから Enter で押せる', (tester) async {
    if (Platform.isAndroid) return;
    final loupe = LoupeWindowController(loupeModeAvailable: true);
    addTearDown(() async => loupe.setAppMode(AppMode.settings));
    await pump(tester, loupe);

    // ボタン内のアイコンから最寄りの Focus（= ボタン自身）へフォーカスを移して Enter。
    final icon = find.descendant(
        of: loupeButton('ルーペ窓にする'), matching: find.byIcon(Icons.search));
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(loupe.appMode, AppMode.loupe);
  });

  testWidgets('使えない環境: 押せず、理由が tooltip に出る', (tester) async {
    if (Platform.isAndroid) return;
    final loupe = LoupeWindowController(loupeModeAvailable: false);
    await pump(tester, loupe);

    final l10n = AppLocalizations.of(tester.element(find.byType(HomeScreen)))!;
    final reason = '${l10n.windowModeLoupe}: '
        '${l10n.windowModeLoupeUnavailablePlatform}';
    final button = loupeButton(reason);
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).onPressed, isNull);

    await tester.tap(button, warnIfMissed: false);
    await tester.pump();
    expect(loupe.appMode, AppMode.settings);
  });

  testWidgets('狭い窓 (800x600) でも AppBar があふれない', (tester) async {
    if (Platform.isAndroid) return;
    await pump(tester, LoupeWindowController(loupeModeAvailable: true));
    expect(tester.takeException(), isNull);
  });
}
