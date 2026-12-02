// 状況別の複合プリセット（#208）の定義表と、VisionFilterState への適用・解除・
// 永続化往復・不正値の破棄の検証。UI は situation_preset_picker_test.dart。

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_experience/models/situation_presets.dart';
import 'package:universal_experience/models/vision_filter_catalog.dart';
import 'package:universal_experience/models/vision_filter_stage.dart';
import 'package:universal_experience/services/vision_filter_snapshot.dart';
import 'package:universal_experience/services/vision_filter_state.dart';

import 'support/vision_filter_metadata_fixture.dart';

void main() {
  setUp(installVisionFilterMetadataFixture);
  tearDown(resetVisionFilterMetadataProviders);

  const expectedIds = [
    'migraine_aura',
    'night_driving',
    'aging_eyes',
    'screen_fatigue',
    'high_myopia_unaided',
    'vertigo_attack',
    'stroke_warning',
    'glaucoma_advanced',
    'amd',
    'retinitis_pigmentosa',
    'diabetic_retinopathy',
    'after_refractive_surgery',
  ];

  group('定義表', () {
    test('12 件が決定版の id で揃い、id の重複がない', () {
      final ids = kSituationPresets.map((p) => p.id).toList();
      expect(ids.toSet(), expectedIds.toSet());
      expect(ids.length, ids.toSet().length);
    });

    test('分類: 日常 4 / 年齢 1 / 病気 4 / 急な症状 3', () {
      int n(SituationPresetGroup g) =>
          kSituationPresets.where((p) => p.group == g).length;
      expect(n(SituationPresetGroup.daily), 4);
      expect(n(SituationPresetGroup.age), 1);
      expect(n(SituationPresetGroup.disease), 4);
      expect(n(SituationPresetGroup.sudden), 3);
    });

    for (final preset in kSituationPresets) {
      test('${preset.id}: 層はカタログに実在し、排他・上限・値の範囲に収まる', () {
        expect(preset.layers, isNotEmpty);
        expect(preset.layers.length, lessThanOrEqualTo(kMaxVisionLayers));
        final ids = preset.layers.map((l) => l.catalogId).toList();
        expect(ids.toSet().length, ids.length, reason: '層の id 重複');
        expect(
          ids.where(isVisionColorGroupId).length,
          lessThanOrEqualTo(1),
          reason: '色覚は排他',
        );
        for (final spec in preset.layers) {
          final entry = kVisionFilterCatalogById[spec.catalogId];
          expect(entry, isNotNull, reason: spec.catalogId);
          final s = spec.strength;
          if (s != null) expect(s, inInclusiveRange(0.0, 1.0));
          for (final e in spec.params.entries) {
            final p = entry!.parameters.where((p) => p.name == e.key);
            expect(p, hasLength(1), reason: '${spec.catalogId}.${e.key}');
            final def = p.single;
            if (e.value is num) {
              final v = (e.value as num).toDouble();
              if (def.min != null) expect(v, greaterThanOrEqualTo(def.min!));
              if (def.max != null) expect(v, lessThanOrEqualTo(def.max!));
            }
          }
        }
        // normalize を通しても 1 層も落ちない（色覚排他・上限・段順の対象に入る）。
        final state = VisionFilterState()
          ..selectPresetLayers(preset.id, preset.layers);
        expect(state.layers.length, preset.layers.length);
      });
    }

    test('警告: 点滅=片頭痛 / 回転=めまい発作・脳卒中 / 救急=脳卒中（運転は常設の注記で言うので持たない）', () {
      Set<SituationWarning> w(String id) => situationPresetById(id)!.warnings;
      expect(w('migraine_aura'), contains(SituationWarning.flashing));
      expect(w('vertigo_attack'), contains(SituationWarning.motion));
      expect(w('stroke_warning'), contains(SituationWarning.motion));
      expect(w('stroke_warning'), contains(SituationWarning.emergency));
      expect(w('night_driving'), isEmpty);
      expect(SituationWarning.values.map((e) => e.name),
          unorderedEquals(['flashing', 'motion', 'emergency']));
    });

    test('当事者への敬意の一行: 緑内障・AMD・網膜色素変性症を含む', () {
      for (final id in ['glaucoma_advanced', 'amd', 'retinitis_pigmentosa']) {
        expect(situationPresetById(id)!.hasRespectNote, isTrue, reason: id);
      }
    });

    test('未知の id は null', () {
      expect(situationPresetById('meniere'), isNull);
    });
  });

  group('selectPresetLayers: 12 件が期待どおりの層・強度・パラメータになる', () {
    for (final preset in kSituationPresets) {
      test(preset.id, () {
        final state = VisionFilterState()
          ..selectPresetLayers(preset.id, preset.layers);
        expect(state.selectedPresetId, preset.id);
        expect(state.layers.map((l) => l.id).toSet(),
            preset.layers.map((l) => l.catalogId).toSet());
        expect(state.focusedId, preset.layers.first.catalogId);
        for (final spec in preset.layers) {
          final layer = state.layers.firstWhere((l) => l.id == spec.catalogId);
          // 強度: 指定があればその値、無ければ推奨強度（フィクスチャは 1.0）。
          expect(state.strengthOf(layer), spec.strength ?? 1.0,
              reason: spec.catalogId);
          for (final e in spec.params.entries) {
            expect(layer.params[e.key], e.value,
                reason: '${spec.catalogId}.${e.key}');
          }
        }
      });
    }

    test('個別の値: stroke_warning / vertigo_attack / diabetic_retinopathy', () {
      final state = VisionFilterState();
      state.selectPresetLayers(
          'stroke_warning', situationPresetById('stroke_warning')!.layers);
      final diplopia = state.layers.firstWhere((l) => l.id == 'diplopia');
      expect(diplopia.params['offsetX'], 0.05);
      expect(diplopia.params['ghostStrength'], 0.5);
      expect(state.strengthForKey('vertigo'), 0.4);
      expect(state.strengthForKey('nystagmus'), 0.2);

      state.selectPresetLayers(
          'vertigo_attack', situationPresetById('vertigo_attack')!.layers);
      final nys = state.layers.firstWhere((l) => l.id == 'nystagmus');
      expect(nys.params['amplitude'], 0.3);
      expect(nys.params['directionDeg'], 0.0);
      // 推奨値の層は記憶を消して導出に戻る（stroke_warning の 0.4 を引きずらない）。
      expect(state.strengthForKey('vertigo'), isNull);

      state.selectPresetLayers('diabetic_retinopathy',
          situationPresetById('diabetic_retinopathy')!.layers);
      expect(state.layers.firstWhere((l) => l.id == 'floaters').params['density'],
          0.4);
      expect(
          state.layers.firstWhere((l) => l.id == 'detail_loss').params['cellSize'],
          6);
    });

    test('カスタマイズ済みの記憶があっても、定義どおりに戻る', () {
      final state = VisionFilterState()..toggle('night_blindness');
      state.setStrength(0.9);
      final p = situationPresetById('night_driving')!;
      state.selectPresetLayers(p.id, p.layers);
      expect(state.strengthForKey('night_blindness'), 0.3);
    });

    test('層の定義が上限・排他に違反するなら ArgumentError で状態を変えない', () {
      final state = VisionFilterState()..toggle('myopia');
      expect(
        () => state.selectPresetLayers('bad', const [
          PresetLayerSpec('protanopia'),
          PresetLayerSpec('tritanopia'),
        ]),
        throwsArgumentError,
      );
      expect(state.selectedPresetId, isNull);
      expect(state.layers.map((l) => l.id), ['myopia']);
      expect(
        () => state.selectPresetLayers('bad', const [PresetLayerSpec('nope')]),
        throwsArgumentError,
      );
    });
  });

  group('選択の解除（層集合・強度・パラメータ）', () {
    VisionFilterState selected() {
      final p = situationPresetById('night_driving')!;
      return VisionFilterState()..selectPresetLayers(p.id, p.layers);
    }

    test('層を足すと null', () {
      final s = selected()..toggle('floaters');
      expect(s.selectedPresetId, isNull);
    });
    test('層を外すと null（戻しても復活しない）', () {
      final s = selected()..toggle('astigmatism');
      expect(s.selectedPresetId, isNull);
      s.toggle('astigmatism');
      expect(s.selectedPresetId, isNull);
    });
    test('強度変更で null', () {
      final s = selected()..setLayerStrength('starbursts', 0.5);
      expect(s.selectedPresetId, isNull);
    });
    test('パラメータ変更で null', () {
      final s = selected()..setLayerParams('starbursts', {'numRays': 8});
      expect(s.selectedPresetId, isNull);
    });
    test('層の変更を伴わない操作（フォーカス移動）では残る', () {
      final s = selected()..focusLayer('astigmatism');
      expect(s.selectedPresetId, 'night_driving');
    });
    test('別のプリセットを選ぶと置き換わる', () {
      final s = selected();
      final p = situationPresetById('amd')!;
      s.selectPresetLayers(p.id, p.layers);
      expect(s.selectedPresetId, 'amd');
      expect(s.layers.map((l) => l.id).toSet(),
          {'macular_degeneration', 'metamorphopsia', 'contrast_sensitivity'});
    });
    test('selectPreset（sensus の 1 層版）は従来どおり: 1 層のとき選択は残り、足すと外れる', () {
      final s = VisionFilterState()..selectPreset('meniere', 'vertigo');
      expect(s.selectedPresetId, 'meniere');
      s.toggle('floaters');
      expect(s.selectedPresetId, isNull);
    });
  });

  group('永続化の往復', () {
    VisionFilterSnapshot roundTrip(VisionFilterState s) =>
        VisionFilterSnapshot.fromJson(jsonDecode(jsonEncode(s.snapshot().toJson())))!;

    for (final preset in kSituationPresets) {
      test('${preset.id}: 往復してもプリセット選択のまま', () {
        final a = VisionFilterState()
          ..selectPresetLayers(preset.id, preset.layers);
        final b = VisionFilterState()..restore(roundTrip(a));
        expect(b.selectedPresetId, preset.id);
        expect(b.layers.map((l) => l.id).toList(),
            a.layers.map((l) => l.id).toList());
        for (final l in a.layers) {
          expect(b.strengthOf(b.layers.firstWhere((x) => x.id == l.id)),
              a.strengthOf(l));
        }
      });
    }

    test('保存後に強度を変えていたら、プリセット表示なしで層だけ復元する', () {
      final a = VisionFilterState();
      final p = situationPresetById('amd')!;
      a.selectPresetLayers(p.id, p.layers);
      final snap = a.snapshot();
      final json = jsonDecode(jsonEncode(snap.toJson())) as Map<String, dynamic>;
      (json['strengthByKey'] as Map<String, dynamic>)['metamorphopsia'] = 0.9;
      final b = VisionFilterState()
        ..restore(VisionFilterSnapshot.fromJson(json)!);
      expect(b.selectedPresetId, isNull);
      expect(b.layers.length, 3);
    });

    test('層が欠けた・余分な保存値、未知の presetId は選択として戻さない', () {
      final a = VisionFilterState();
      final p = situationPresetById('amd')!;
      a.selectPresetLayers(p.id, p.layers);
      final json = jsonDecode(jsonEncode(a.snapshot().toJson()))
          as Map<String, dynamic>;

      final missing = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      (missing['layers'] as List).removeLast();
      expect(
        (VisionFilterState()
              ..restore(VisionFilterSnapshot.fromJson(missing)!))
            .selectedPresetId,
        isNull,
      );

      final extra = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      (extra['layers'] as List).add({'id': 'floaters', 'params': <String, Object>{}});
      expect(
        (VisionFilterState()..restore(VisionFilterSnapshot.fromJson(extra)!))
            .selectedPresetId,
        isNull,
      );

      final unknown = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      unknown['presetId'] = 'no_such_preset';
      expect(
        (VisionFilterState()
              ..restore(VisionFilterSnapshot.fromJson(unknown)!))
            .selectedPresetId,
        isNull,
      );

      // 別プリセットの id を貼り付けても、層が合わなければ戻さない。
      final swapped = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      swapped['presetId'] = 'night_driving';
      expect(
        (VisionFilterState()
              ..restore(VisionFilterSnapshot.fromJson(swapped)!))
            .selectedPresetId,
        isNull,
      );
    });

    test('パラメータが定義と違う保存値は選択として戻さない', () {
      final a = VisionFilterState();
      final p = situationPresetById('stroke_warning')!;
      a.selectPresetLayers(p.id, p.layers);
      final json = jsonDecode(jsonEncode(a.snapshot().toJson()))
          as Map<String, dynamic>;
      final diplopia = (json['layers'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((l) => l['id'] == 'diplopia');
      (diplopia['params'] as Map<String, dynamic>)['offsetX'] = 0.3;
      final b = VisionFilterState()
        ..restore(VisionFilterSnapshot.fromJson(json)!);
      expect(b.selectedPresetId, isNull);
    });
  });
}
