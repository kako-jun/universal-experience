/// 状況別の複合プリセット（#208）の定義表。
///
/// 「めまいのチェックを 1 つ付けるだけ」ではなく、ある状況・年齢・病気の見え方を
/// **複数のフィルタ（層）の組み合わせ**で表すショートカット。選ぶと層の集合が
/// この定義へ置き換わり、強度・パラメータもこの表の値になる
/// （`VisionFilterState.selectPresetLayers`）。
///
/// 正本は `docs/situation-presets.md`（12 件の定義・医学的な確度・注意点・予備候補。
/// 起案: Opus、要医学確認）。差し替え・追加はこの表だけ直せばよい（UI は
/// [kSituationPresets] を並べるだけ。名前・説明は ARB に id で持つ）。
///
/// 不変条件（`test/situation_presets_test.dart` が保証）: id の重複なし・各層のカタログ id が
/// 実在・色覚グループは高々 1 つ・層数は `kMaxVisionLayers` 以下・パラメータ名/値が
/// カタログの定義の範囲内。
library;

/// ドロップダウンの分類。表示順は宣言順。
enum SituationPresetGroup {
  /// 日常の場面。
  daily,

  /// 年齢による見え方。
  age,

  /// 病気の一例。
  disease,

  /// 急な症状。
  sudden,
}

/// プリセットを使うときの体の安全に関する警告の種類。
///
/// 「運転中・歩行中に使わない」は種類に持たない（#217）: 全プリセット共通の常設の注記
/// （`situationPresetDisclaimer`）の 1 枠で言うので、別の警告として重ねない。
enum SituationWarning {
  /// 点滅を含む（光過敏性の警告）。
  flashing,

  /// 画面の揺れ・回転を含む（乗り物酔いの警告）。
  motion,

  /// 突然起きたら迷わず救急（119）へ。
  emergency,
}

/// プリセットの 1 層。[strength] が null なら推奨強度（sensus の `recommended_strength()`）。
/// [params] は既定値への**上書き**（書かなかったパラメータは既定値）。
class PresetLayerSpec {
  const PresetLayerSpec(
    this.catalogId, {
    this.strength,
    this.params = const {},
  });

  /// カタログ id（snake_case）。
  final String catalogId;

  /// 強度 0.0..1.0。null なら推奨強度。
  final double? strength;

  /// パラメータの上書き（名前 → 値）。
  final Map<String, Object> params;
}

/// 状況別の複合プリセット 1 件。
class SituationPreset {
  const SituationPreset({
    required this.id,
    required this.group,
    required this.layers,
    this.warnings = const {},
    this.isDisease = false,
    this.hasRespectNote = false,
  });

  /// 安定した識別子（`Experience.id` と名前空間を共有するので、sensus の体験 id と
  /// 重ならないこと）。i18n キーにも使う。
  final String id;

  /// ドロップダウンでの分類。
  final SituationPresetGroup group;

  /// 層（適用順は `VisionFilterState` が段順で決める）。先頭がフォーカス中の層になる。
  final List<PresetLayerSpec> layers;

  /// 体の安全の警告。
  final Set<SituationWarning> warnings;

  /// 病気の一例か（診断・検査の代わりではない旨を出す）。
  final bool isDisease;

  /// 当事者への敬意の一行（何が困るか・周りに何ができるか）を説明に添えるか。
  final bool hasRespectNote;
}

/// 12 件の状況別プリセット（表示順）。
const List<SituationPreset> kSituationPresets = [
  // ── 急な症状 ──
  SituationPreset(
    id: 'migraine_aura',
    group: SituationPresetGroup.sudden,
    layers: [
      PresetLayerSpec('teichopsia', strength: 0.7),
      PresetLayerSpec('flickering_stars', strength: 0.5),
      PresetLayerSpec('photophobia', strength: 0.3),
    ],
    warnings: {SituationWarning.flashing},
  ),
  SituationPreset(
    id: 'vertigo_attack',
    group: SituationPresetGroup.sudden,
    layers: [
      PresetLayerSpec('vertigo'),
      PresetLayerSpec(
        'nystagmus',
        params: {'amplitude': 0.3, 'directionDeg': 0.0},
      ),
    ],
    warnings: {SituationWarning.motion},
  ),
  SituationPreset(
    id: 'stroke_warning',
    group: SituationPresetGroup.sudden,
    layers: [
      PresetLayerSpec(
        'diplopia',
        params: {'offsetX': 0.05, 'ghostStrength': 0.5},
      ),
      PresetLayerSpec('vertigo', strength: 0.4),
      PresetLayerSpec('nystagmus', strength: 0.2),
    ],
    warnings: {SituationWarning.motion, SituationWarning.emergency},
  ),

  // ── 日常の場面 ──
  SituationPreset(
    id: 'night_driving',
    group: SituationPresetGroup.daily,
    layers: [
      PresetLayerSpec('starbursts', strength: 0.6),
      PresetLayerSpec('contrast_sensitivity', strength: 0.4),
      PresetLayerSpec('astigmatism', strength: 0.3),
      PresetLayerSpec('night_blindness', strength: 0.3),
    ],
  ),
  SituationPreset(
    id: 'screen_fatigue',
    group: SituationPresetGroup.daily,
    layers: [
      PresetLayerSpec('eye_strain', strength: 0.6),
      PresetLayerSpec('dry_eye', strength: 0.5),
      PresetLayerSpec('myopia', strength: 0.2),
      PresetLayerSpec('photophobia', strength: 0.2),
    ],
  ),
  SituationPreset(
    id: 'high_myopia_unaided',
    group: SituationPresetGroup.daily,
    layers: [
      PresetLayerSpec('myopia', strength: 0.8),
      PresetLayerSpec('astigmatism', strength: 0.3),
      PresetLayerSpec('floaters', strength: 0.3),
    ],
  ),
  SituationPreset(
    id: 'after_refractive_surgery',
    group: SituationPresetGroup.daily,
    layers: [
      PresetLayerSpec('starbursts', strength: 0.6),
      PresetLayerSpec('dry_eye', strength: 0.5),
      PresetLayerSpec('photophobia', strength: 0.3),
    ],
  ),

  // ── 年齢 ──
  SituationPreset(
    id: 'aging_eyes',
    group: SituationPresetGroup.age,
    layers: [
      PresetLayerSpec('presbyopia', strength: 0.6),
      PresetLayerSpec('cataract', strength: 0.3),
      PresetLayerSpec('contrast_sensitivity', strength: 0.4),
      PresetLayerSpec('tritanopia', strength: 0.2),
      PresetLayerSpec('floaters', strength: 0.2),
    ],
  ),

  // ── 病気の一例 ──
  SituationPreset(
    id: 'glaucoma_advanced',
    group: SituationPresetGroup.disease,
    layers: [
      PresetLayerSpec('glaucoma', strength: 0.7),
      PresetLayerSpec('contrast_sensitivity', strength: 0.4),
      PresetLayerSpec('night_blindness', strength: 0.3),
    ],
    isDisease: true,
    hasRespectNote: true,
  ),
  SituationPreset(
    id: 'amd',
    group: SituationPresetGroup.disease,
    layers: [
      PresetLayerSpec('macular_degeneration', strength: 0.6),
      PresetLayerSpec('metamorphopsia', strength: 0.5),
      PresetLayerSpec('contrast_sensitivity', strength: 0.4),
    ],
    isDisease: true,
    hasRespectNote: true,
  ),
  SituationPreset(
    id: 'retinitis_pigmentosa',
    group: SituationPresetGroup.disease,
    layers: [
      PresetLayerSpec('tunnel_vision', strength: 0.7),
      PresetLayerSpec('night_blindness', strength: 0.7),
      PresetLayerSpec('photophobia', strength: 0.4),
      PresetLayerSpec('contrast_sensitivity', strength: 0.3),
    ],
    isDisease: true,
    hasRespectNote: true,
  ),
  SituationPreset(
    id: 'diabetic_retinopathy',
    group: SituationPresetGroup.disease,
    layers: [
      PresetLayerSpec('floaters', params: {'density': 0.4}),
      PresetLayerSpec('metamorphopsia', strength: 0.3),
      PresetLayerSpec('detail_loss', params: {'cellSize': 6}),
      PresetLayerSpec('contrast_sensitivity', strength: 0.3),
    ],
    isDisease: true,
    hasRespectNote: true,
  ),
];

/// [id] の状況別プリセット。無ければ null（sensus の体験 id などは null）。
SituationPreset? situationPresetById(String id) {
  for (final p in kSituationPresets) {
    if (p.id == id) return p;
  }
  return null;
}
