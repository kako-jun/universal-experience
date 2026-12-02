// 状況別プリセット（#208）を選んだときの注意喚起の重なりの整理（#217）。
//
// 12 プリセット（ja/en）それぞれで、調整パネルに出る注意（枠・控えめな行・層側の受診喚起）の数と
// 文言の重複を数える。緊急度は sensus の実表を書き写した入力（support/sensus_urgency_mirror.dart）
// で動かす（フィクスチャの「喚起なし」だと層側の喚起が出ず、重なりを検出できない）。
// 安全側: 救急（119）の案内は必ず出る。層側の受診喚起の仕組み自体は変えない（救急枠があるときの
// 緊急の水準だけ省く）。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_experience/l10n/app_localizations.dart';
import 'package:universal_experience/l10n/l10n_extensions.dart';
import 'package:universal_experience/models/situation_presets.dart';
import 'package:universal_experience/src/rust/api/sensus_bridge.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/ui/widgets/adjust_panel.dart';
import 'package:universal_experience/ui/widgets/consult_notice_block.dart';

import 'support/home_screen_harness.dart';
import 'support/sensus_urgency_mirror.dart';

void main() {
  setUp(() {
    installHomeScreenFixtures();
    installSensusUrgencyMirror();
  });
  tearDown(resetHomeScreenFixtures);

  Future<VisionFilterState> pump(
    WidgetTester tester, {
    String? presetId,
    List<String> toggles = const [],
    String locale = 'ja',
    double textScale = 1.0,
    double width = 380,
  }) async {
    final state = VisionFilterState();
    if (presetId != null) {
      final p = situationPresetById(presetId)!;
      state.selectPresetLayers(p.id, p.layers);
    }
    for (final t in toggles) {
      state.toggle(t);
    }
    tester.view.physicalSize = Size(width, 9000);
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
          home: const Scaffold(
            body: SingleChildScrollView(child: AdjustPanel()),
          ),
        ),
      ),
    );
    await tester.pump();
    return state;
  }

  Finder warning(SituationWarning w) =>
      find.byKey(ValueKey('situation_warning_${w.name}'));

  List<ConsultNoticeBlock> consultBlocks(WidgetTester tester) => tester
      .widgetList<ConsultNoticeBlock>(find.byType(ConsultNoticeBlock))
      .toList();

  bool hasEmergencyContent(ConsultNotice n) =>
      n.urgency == Urgency.emergency ||
      n.escalationGroups.any((g) => g.urgency == Urgency.emergency);

  for (final locale in ['ja', 'en']) {
    for (final preset in kSituationPresets) {
      testWidgets('${preset.id} ($locale): 注意の数と重複', (tester) async {
        await pump(tester, presetId: preset.id, locale: locale);
        final l10n = lookupAppLocalizations(Locale(locale));

        // 常設の注記は 1 枠だけ（2 文以内）。
        expect(find.byKey(const ValueKey('situation_disclaimer')),
            findsOneWidget);
        // 枠で強調する注意は、救急（119）と点滅だけ。酔いは控えめな行（枠ではない）。
        final boxes = [
          for (final w in [SituationWarning.emergency, SituationWarning.flashing])
            if (warning(w).evaluate().isNotEmpty) w,
        ];
        expect(boxes.length, lessThanOrEqualTo(1),
            reason: '${preset.id}: 強調の枠は同時に 2 つ以上出さない');
        expect(warning(SituationWarning.emergency),
            preset.warnings.contains(SituationWarning.emergency)
                ? findsOneWidget
                : findsNothing);
        expect(find.byKey(const ValueKey('situation_respect_note')),
            preset.hasRespectNote ? findsOneWidget : findsNothing);

        // 運転中・歩行中は使わない旨は 1 か所（常設の注記）だけ。
        final drivingText = locale == 'ja' ? '運転中・歩行中' : 'driving or walking';
        expect(find.textContaining(drivingText), findsOneWidget,
            reason: '${preset.id}: 運転中の注記が重なっている');

        // 救急枠があるとき、層側に緊急の水準の受診喚起は出ない。
        if (preset.warnings.contains(SituationWarning.emergency)) {
          for (final b in consultBlocks(tester)) {
            expect(hasEmergencyContent(b.notice), isFalse,
                reason: '${preset.id}: 救急枠と同水準の喚起が二重に出ている');
          }
          expect(find.textContaining('119'), findsOneWidget);
          expect(find.text(l10n.consultEmergency), findsNothing);
        }

        // 受診喚起ブロックの外にある本文は、同じ文言が 2 回出ない。
        final outside = <String>[];
        for (final e in find
            .descendant(
                of: find.byType(AdjustPanel), matching: find.byType(Text))
            .evaluate()) {
          final w = e.widget as Text;
          final inBlock = find
              .ancestor(of: find.byWidget(w), matching: find.byType(ConsultNoticeBlock))
              .evaluate()
              .isNotEmpty;
          final s = w.data ?? '';
          if (!inBlock && s.length > 12) outside.add(s);
        }
        expect(outside.toSet().length, outside.length,
            reason: '${preset.id}: 同じ文言が重複 $outside');
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final locale in ['ja', 'en']) {
    testWidgets('全 12 プリセット ($locale): 受診喚起か救急案内が少なくとも 1 つ出る',
        (tester) async {
      for (final p in kSituationPresets) {
        await pump(tester, presetId: p.id, locale: locale);
        final shown = consultBlocks(tester).length +
            warning(SituationWarning.emergency).evaluate().length;
        expect(shown, greaterThan(0),
            reason: '${p.id}: 常設の注記から「医療機関へ」を外した前提が崩れる');
      }
    });
  }

  testWidgets('stroke_warning: 救急案内は 1 つだけで、層側（diplopia）の緊急の喚起は出ない',
      (tester) async {
    await pump(tester, presetId: 'stroke_warning');
    expect(warning(SituationWarning.emergency), findsOneWidget);
    expect(find.textContaining('119'), findsOneWidget);
    expect(find.text('このような症状が急に現れたときは、すぐに医療機関を受診してください。'),
        findsNothing);
    // 層側の早めの相談（vertigo / nystagmus）は従来どおり出る。
    // 同じ文言（早めの相談）は 1 ブロックにまとまり、免責+URL も 1 回（#219）。
    final blocks = consultBlocks(tester);
    expect(blocks.length, 1);
    expect(blocks.single.notice.urgency, Urgency.earlyConsultation);
    expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
  });

  testWidgets('安全側: プリセット以外（diplopia 単体）の緊急の受診喚起は従来どおり出る',
      (tester) async {
    await pump(tester, toggles: ['diplopia']);
    final blocks = consultBlocks(tester);
    expect(blocks.length, 1);
    expect(blocks.single.notice.urgency, Urgency.emergency);
  });

  testWidgets('安全側: 救急枠を持たないプリセット（migraine_aura）の緊急の喚起は出る',
      (tester) async {
    await pump(tester, presetId: 'migraine_aura');
    expect(
        consultBlocks(tester).any((b) => b.notice.urgency == Urgency.emergency),
        isTrue,
        reason: '光視症の急増（網膜剥離）の喚起は別の層側の内容なので残す');
    expect(warning(SituationWarning.flashing), findsOneWidget);
    expect(warning(SituationWarning.emergency), findsNothing);
  });

  test('ConsultNotice.withoutEmergency: 緊急の水準だけ外し、無ければ null', () {
    final l10n = lookupAppLocalizations(const Locale('ja'));
    ConsultNotice? n(Urgency u, List<UrgencyEscalation> e) =>
        resolveConsultNotice(l10n, u, e);
    expect(n(Urgency.emergency, const [])!.withoutEmergency(), isNull);
    expect(n(Urgency.earlyConsultation, const [])!.withoutEmergency(),
        isNotNull);
    final mixed = n(Urgency.emergency, const [
      UrgencyEscalation(urgency: Urgency.emergency, condition: 'x'),
      UrgencyEscalation(urgency: Urgency.earlyConsultation, condition: 'y'),
    ])!
        .withoutEmergency()!;
    expect(mixed.message, isNull);
    expect(mixed.escalationGroups.map((g) => g.urgency),
        [Urgency.earlyConsultation]);
  });

  for (final scale in [1.0, 2.0, 3.0]) {
    for (final locale in ['ja', 'en']) {
      testWidgets('文字倍率 x$scale・$locale: 12 プリセットの調整パネルがあふれない',
          (tester) async {
        for (final p in kSituationPresets) {
          await pump(tester,
              presetId: p.id, locale: locale, textScale: scale, width: 380);
          expect(tester.takeException(), isNull, reason: p.id);
        }
      });
    }
  }
}
