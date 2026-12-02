// 複数層の受診喚起を調整パネルの末尾に水準ごと 1 つへまとめる（#219）。
//
// 同じ水準・同じ文言の受診喚起が層ごとに並び、各ブロックに免責文と URL が繰り返されていた。
// 緊急度・escalation は sensus の実表の写し（support/sensus_urgency_mirror.dart）で動かす。
// 安全側: 緊急の案内は消さない・救急枠があるときの抑制（#217）は維持・層固有の条件文は失わない。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_experience/l10n/app_localizations.dart';
import 'package:universal_experience/l10n/l10n_extensions.dart';
import 'package:universal_experience/models/situation_presets.dart';
import 'package:universal_experience/services/layer_consult_notice.dart';
import 'package:universal_experience/services/vision_filter_state.dart';
import 'package:universal_experience/src/rust/api/sensus_bridge.dart';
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
  }) async {
    final state = VisionFilterState();
    if (presetId != null) {
      final p = situationPresetById(presetId)!;
      state.selectPresetLayers(p.id, p.layers);
    }
    for (final t in toggles) {
      state.toggle(t);
    }
    tester.view.physicalSize = const Size(380, 9000);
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

  List<ConsultNotice> blocks(WidgetTester tester) => tester
      .widgetList<ConsultNoticeBlock>(find.byType(ConsultNoticeBlock))
      .map((b) => b.notice)
      .toList();

  for (final locale in ['ja', 'en']) {
    final l10n = lookupAppLocalizations(Locale(locale));

    testWidgets('同じ水準・同文の喚起は 1 つ、免責+URL は 1 回 ($locale)', (tester) async {
      await pump(tester,
          toggles: ['glaucoma', 'tunnel_vision', 'cataract'], locale: locale);
      final b = blocks(tester);
      expect(b.length, 1);
      expect(b.single.urgency, Urgency.earlyConsultation);
      expect(find.text(l10n.consultEarly), findsOneWidget);
      expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
      expect(find.text(l10n.consultDisclaimer), findsOneWidget);
      expect(find.textContaining('github.com/kako-jun/sensus'), findsOneWidget);
      // どの層が理由かを併記する（3 層とも）。
      final targets = b.single.targets!;
      for (final id in ['glaucoma', 'tunnel_vision', 'cataract']) {
        expect(targets, contains(visionFilterName(l10n, id)),
            reason: '$id が対象に載る');
      }
    });

    testWidgets('緊急の案内は消えず先頭に出る・早めの相談も残る ($locale)', (tester) async {
      await pump(tester,
          toggles: ['diplopia', 'vertigo', 'glaucoma'], locale: locale);
      final b = blocks(tester);
      expect(b.map((n) => n.urgency).toList(),
          [Urgency.emergency, Urgency.earlyConsultation]);
      expect(find.text(l10n.consultEmergency), findsOneWidget);
      expect(find.text(l10n.consultEarly), findsOneWidget);
      expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
      expect(b.first.targets, contains(visionFilterName(l10n, 'diplopia')));
      expect(b.first.targets, isNot(contains(visionFilterName(l10n, 'vertigo'))));
    });

    testWidgets('層固有の条件文（escalation）は失われず、対象の層が付く ($locale)',
        (tester) async {
      await pump(tester,
          toggles: ['photophobia', 'dry_eye', 'glaucoma'], locale: locale);
      final b = blocks(tester);
      expect(b.length, 1);
      final lines = b.single.escalationGroups.expand((g) => g.lines).toList();
      expect(lines.length, 2);
      expect(
          lines.any((s) =>
              s.contains(l10n.escalationConditionPhotophobiaSevere) &&
              s.contains(visionFilterName(l10n, 'photophobia'))),
          isTrue);
      expect(
          lines.any((s) =>
              s.contains(l10n.escalationConditionDryEyePersistent) &&
              s.contains(visionFilterName(l10n, 'dry_eye'))),
          isTrue);
      expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
    });

    testWidgets('救急枠のあるプリセット: 緊急の喚起は出さず、早めの相談は 1 つ ($locale)',
        (tester) async {
      await pump(tester, presetId: 'stroke_warning', locale: locale);
      final b = blocks(tester);
      expect(b.length, 1);
      expect(b.single.urgency, Urgency.earlyConsultation);
      expect(find.text(l10n.consultEmergency), findsNothing);
      expect(find.textContaining('119'), findsOneWidget);
    });

    testWidgets('1 層のときは従来どおり（まとめも対象の併記も出ない） ($locale)', (tester) async {
      await pump(tester, toggles: ['glaucoma'], locale: locale);
      final b = blocks(tester);
      expect(b.length, 1);
      expect(b.single.targets, isNull);
      expect(find.byKey(const ValueKey('layer_consult_summary')), findsNothing);
      expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
    });

    testWidgets('全 12 プリセット: 免責+URL は 1 回以下・ブロックは 2 つ以下 ($locale)',
        (tester) async {
      for (final p in kSituationPresets) {
        await pump(tester, presetId: p.id, locale: locale);
        expect(find.byType(ConsultDisclaimerFooter).evaluate().length,
            lessThanOrEqualTo(1),
            reason: p.id);
        expect(blocks(tester).length, lessThanOrEqualTo(2), reason: p.id);
        // 同じ喚起文が 2 回出ない。
        final msgs = [for (final n in blocks(tester)) n.message];
        expect(msgs.toSet().length, msgs.length, reason: p.id);
      }
    });
  }

  for (final scale in [1.0, 2.0, 3.0]) {
    for (final locale in ['ja', 'en']) {
      testWidgets('文字倍率 x$scale・$locale: 複数層のまとめがあふれない', (tester) async {
        for (final t in [
          ['diplopia', 'vertigo', 'glaucoma', 'photophobia', 'dry_eye'],
          ['glaucoma', 'tunnel_vision', 'cataract'],
        ]) {
          await pump(tester,
              toggles: t, locale: locale, textScale: scale);
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  for (final scale in [1.0, 3.0]) {
    for (final toggles in [
      ['vertigo', 'diplopia', 'glaucoma'],
      ['vertigo', 'cataract', 'floaters', 'diplopia', 'glaucoma'],
    ]) {
      testWidgets('緊急の喚起は層の節より上に出る（${toggles.length} 層・x$scale）',
          (tester) async {
        await pump(tester, toggles: toggles, textScale: scale);
        final emergencyTop = tester
            .getTopLeft(find.byKey(const ValueKey('layer_consult_summary_emergency')))
            .dy;
        final sliderTop = tester.getTopLeft(find.byType(Slider)).dy;
        expect(emergencyTop, lessThan(sliderTop));
        for (final id in toggles.where((t) => t != 'glaucoma')) {
          expect(emergencyTop,
              lessThan(tester.getTopLeft(find.byKey(ValueKey('layer_section_$id'))).dy),
              reason: id);
        }
        // 早めの相談は全節の下。免責+URL は 1 回。
        final earlyTop =
            tester.getTopLeft(find.byKey(const ValueKey('layer_consult_summary'))).dy;
        expect(earlyTop, greaterThan(sliderTop));
        expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('緊急の喚起だけのとき、免責+URL は緊急のブロックの下に 1 回', (tester) async {
    await pump(tester, toggles: ['diplopia', 'myopia']);
    expect(find.byKey(const ValueKey('layer_consult_summary_emergency')),
        findsOneWidget);
    expect(find.byType(ConsultDisclaimerFooter), findsOneWidget);
  });

  test('喚起文なし・緊急の条件行だけの喚起は urgency none（灰色）のまま', () {
    final l10n = lookupAppLocalizations(const Locale('ja'));
    final n = resolveConsultNotice(l10n, Urgency.none, const [
      UrgencyEscalation(urgency: Urgency.emergency, condition: 'x'),
    ])!;
    final out = summarizeLayerConsultNotices(l10n, [(name: 'A', notice: n)]);
    expect(out.length, 1);
    expect(out.single.urgency, Urgency.none);
    expect(out.single.message, isNull);
    expect(out.single.escalationGroups.single.urgency, Urgency.emergency);
  });

  test('summarizeLayerConsultNotices: 空なら何も返さない', () {
    final l10n = lookupAppLocalizations(const Locale('ja'));
    expect(summarizeLayerConsultNotices(l10n, const []), isEmpty);
  });
}
