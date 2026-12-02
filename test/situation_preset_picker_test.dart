// 状況別の複合プリセット（#208）の UI: ドロップダウンの分類・項目・ja/en、選んだあとの
// 調整パネル（説明・安全の警告・診断ではない旨・当事者への一行）、文字倍率でのあふれ。
// 定義表・状態・永続化は situation_presets_test.dart。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_experience/l10n/app_localizations.dart';
import 'package:universal_experience/l10n/l10n_extensions.dart';
import 'package:universal_experience/models/situation_presets.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/ui/widgets/adjust_panel.dart';
import 'package:universal_experience/ui/widgets/experience_presets.dart';
import 'package:universal_experience/ui/widgets/filter_browser.dart';

import 'support/experience_preset_select.dart';
import 'support/home_screen_harness.dart';

void main() {
  late VisionFilterState state;
  late FilterBrowserController browser;

  setUp(() {
    installHomeScreenFixtures();
    browser = FilterBrowserController();
    state = VisionFilterState();
  });
  tearDown(() {
    browser.dispose();
    resetHomeScreenFixtures();
  });

  Future<void> pump(
    WidgetTester tester, {
    String locale = 'ja',
    double textScale = 1.0,
    double width = 1200,
    bool pickerOnly = false,
  }) async {
    tester.view.physicalSize = Size(width, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<VisionFilterState>.value(
        value: state,
        child: MaterialApp(
          locale: Locale(locale),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 380,
                  // 文字倍率の検査では、一覧（本件と無関係な既存部品）を除いて選択欄だけにする。
                  child: pickerOnly
                      ? const Padding(
                          padding: EdgeInsets.all(8),
                          child: ExperiencePresetPicker(),
                        )
                      : FilterBrowser(controller: browser),
                ),
                const Expanded(
                  child: SingleChildScrollView(child: AdjustPanel()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('メニューは分類の見出しつきで、12 件の状況別プリセットと sensus の体験が並ぶ（ja）',
      (tester) async {
    await pump(tester);
    await openExperiencePresetMenu(tester);
    for (final h in ['日常の場面', '年齢', '病気の一例', '急な症状', 'めまい・耳の病気']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    for (final p in kSituationPresets) {
      expect(find.byKey(experienceCardKey(p.id)), findsOneWidget, reason: p.id);
    }
    // 4 つの sensus の体験は残る。
    expect(find.byKey(experienceCardKey('meniere')), findsOneWidget);
    expect(find.text('緑内障（進行期の一例）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('en の名前・分類', (tester) async {
    await pump(tester, locale: 'en');
    await openExperiencePresetMenu(tester);
    expect(find.text('Everyday situations'), findsOneWidget);
    expect(find.text('Examples of conditions'), findsOneWidget);
    expect(find.text('Migraine Aura'), findsOneWidget);
    expect(find.text('Advanced Glaucoma (one example)'), findsOneWidget);
  });

  testWidgets('分類ごとの所属: 日常 4 / 年齢 1 / 病気 4 / 急な症状 3 の順に並ぶ', (tester) async {
    await pump(tester);
    await openExperiencePresetMenu(tester);
    double y(String id) =>
        tester.getTopLeft(find.byKey(experienceCardKey(id))).dy;
    double h(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(h('日常の場面'), lessThan(y('night_driving')));
    expect(y('after_refractive_surgery'), lessThan(h('年齢')));
    expect(h('年齢'), lessThan(y('aging_eyes')));
    expect(y('aging_eyes'), lessThan(h('病気の一例')));
    expect(y('diabetic_retinopathy'), lessThan(h('急な症状')));
    expect(y('stroke_warning'), lessThan(h('めまい・耳の病気')));
  });

  testWidgets('見出しは選べない（タップしても選択は変わらない）', (tester) async {
    await pump(tester);
    await openExperiencePresetMenu(tester);
    await tester.tap(find.text('日常の場面'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(state.selectedPresetId, isNull);
  });

  for (final preset in kSituationPresets) {
    testWidgets('${preset.id} を選ぶと層が定義どおりになり、閉じた欄に名前が出る', (tester) async {
      await pump(tester);
      await selectExperiencePreset(tester, preset.id);
      expect(state.selectedPresetId, preset.id);
      expect(state.layers.map((l) => l.id).toSet(),
          preset.layers.map((l) => l.catalogId).toSet());
      final ja = lookupAppLocalizations(const Locale('ja'));
      expect(experiencePresetDropdownText(experienceName(ja, preset.id)),
          findsOneWidget);
      expect(find.byKey(const ValueKey('situation_preset_header')),
          findsOneWidget);
      // 診断ではない旨は常に出る。
      expect(find.byKey(const ValueKey('situation_disclaimer')), findsOneWidget);
      // 警告は定義どおり出る（運転中・歩行中は常設の注記で言うので別の警告にしない）。
      for (final w in SituationWarning.values) {
        expect(find.byKey(ValueKey('situation_warning_${w.name}')),
            preset.warnings.contains(w) ? findsOneWidget : findsNothing,
            reason: '${preset.id} ${w.name}');
      }
      expect(find.byKey(const ValueKey('situation_respect_note')),
          preset.hasRespectNote ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('stroke_warning: 救急（119）の案内と酔いの警告', (tester) async {
    await pump(tester);
    await selectExperiencePreset(tester, 'stroke_warning');
    expect(find.textContaining('119'), findsOneWidget);
    expect(find.textContaining('乗り物酔い'), findsOneWidget);
  });

  testWidgets('en: 警告・診断ではない旨・運転中の注記の本文', (tester) async {
    await pump(tester, locale: 'en');
    await selectExperiencePreset(tester, 'stroke_warning');
    expect(find.textContaining('119'), findsOneWidget);
    expect(find.textContaining('same advice'), findsNothing,
        reason: '層側の緊急の受診喚起は出さないので、主従の説明は要らない');
    expect(find.textContaining('shaking or spinning'), findsOneWidget);
    final text = tester.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('situation_disclaimer')),
        matching: find.byType(Text)));
    expect(text.data, contains('not a diagnosis or a test'));
    expect(text.data, contains('driving or walking'));
    await selectExperiencePreset(tester, 'migraine_aura');
    expect(find.textContaining('flashing'), findsOneWidget);
    await selectExperiencePreset(tester, 'night_driving');
    expect(find.textContaining('Do not use it while driving or walking.'),
        findsOneWidget, reason: '運転中の注記は常設の 1 枠だけ');
  });

  testWidgets('ja: 共通の注記にも運転中・歩行中は使わない旨が入る', (tester) async {
    await pump(tester);
    await selectExperiencePreset(tester, 'amd');
    final text = tester.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('situation_disclaimer')),
        matching: find.byType(Text)));
    expect(text.data, contains('診断や検査の代わりではありません'));
    expect(text.data, contains('運転中・歩行中は使わないでください'));
    expect('。'.allMatches(text.data!).length, lessThanOrEqualTo(2),
        reason: '常設の注記は 2 文以内');
  });

  testWidgets('migraine_aura: 光過敏性の警告 / night_driving: 運転中・歩行中に使わない',
      (tester) async {
    await pump(tester);
    await selectExperiencePreset(tester, 'migraine_aura');
    expect(find.textContaining('点滅'), findsWidgets);
    await selectExperiencePreset(tester, 'night_driving');
    expect(find.textContaining('運転中・歩行中は使わないでください。'), findsOneWidget,
        reason: '運転中の注記は常設の 1 枠だけ（専用の警告枠を重ねない）');
  });

  testWidgets('層を足すと選択が外れ、調整パネルのプリセット見出しも消える', (tester) async {
    await pump(tester);
    await selectExperiencePreset(tester, 'amd');
    expect(find.byKey(const ValueKey('situation_preset_header')),
        findsOneWidget);
    state.toggle('floaters');
    await tester.pump();
    expect(state.selectedPresetId, isNull);
    expect(find.byKey(const ValueKey('situation_preset_header')), findsNothing);
    expect(experiencePresetDropdownText('プリセットなし'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0, 3.0]) {
    for (final locale in ['ja', 'en']) {
      testWidgets('文字倍率 x$scale・$locale: メニューと調整パネルがあふれない', (tester) async {
        await pump(tester,
            locale: locale, textScale: scale, width: 900, pickerOnly: true);
        expect(tester.takeException(), isNull, reason: '開く前');
        await openExperiencePresetMenu(tester);
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(899, 2399));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await selectExperiencePreset(tester, 'stroke_warning');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
