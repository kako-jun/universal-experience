import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/situation_presets.dart';
import '../../models/vision_filter_contract_notes.dart';
import '../../services/layer_consult_notice.dart';
import '../../src/rust/api/sensus_bridge.dart' show Urgency;
import '../../services/settings_service.dart'
    show dismissWelcomeBannerOnUserChange;
import '../../services/vision_filter_state.dart';
import '../../services/vision_layer.dart';
import 'consult_notice_block.dart';
import 'experience_presets.dart';
import 'experimental_badge.dart';
import 'filter_list_tile.dart' show LayerOrderBadge;
import 'filter_param_panel.dart';
import 'filter_provenance.dart';
import 'strength_caution.dart';

/// 右カラム「調整」（#72）: 選んだ見え方の説明・強度・受診喚起・パラメータ。
///
/// 並びは上から **見出し（+ 解除）→ 選んだ症状の名前と説明 → 強度 → 受診喚起 →
/// パラメータ → モデルと出典・表現できないこと（#80、折りたたみ）**。受診喚起は強度のすぐ下に常時展開で出す（動かさない・隠さない、
/// DESIGN §6.2）。
///
/// - 1 層のとき: 従来と同じ 1 つの節（強度スライダーは [FilterParamPanel] の 1 本だけ。色覚の行も
///   advanced の行・体験プリセットも同じ、#120）。プリセットのときは体験としての緊急度
///   （[experienceConsultNotice]）を優先する。
/// - 複数層のとき（#120）: **層ごとの節**を適用順に並べる。調整中（`focusedId`）の層だけが
///   展開され（名前・説明・強度・パラメータ・出典）、ほかの層は 1 行（番号・名前・強さ）に
///   たたまれる。たたんだ行を押すとその層が調整中になる。受診喚起は節ごとには出さず、各層単体の入力を
///   全節の下で水準ごとに 1 つへまとめる（#219。複数層の合成 `mergeConsultInputs` は 1 枚の画像になる PNG 書き出しだけが使う、#121）。
///   強度上限付近の注意（#66）もその層の節に出る。
/// - 何も選んでいないとき: 空のカードを出さず、「何も選択されていません」と
///   次の一手だけを出す。
///
/// 列の面（`Card`）と高さの制約は呼び出し側（`HomeScreen`）が持つ。節どうしは区切り線で
/// 分け、カードは入れ子にしない（DESIGN §6.2）。
class AdjustPanel extends StatelessWidget {
  const AdjustPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Consumer<VisionFilterState>(
      builder: (context, state, _) {
        final hasSelection = state.selectedId != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              // 見出しは左、解除ボタンは右端（main と同じ見た目）。足りないときはボタンが
              // 次の行へ折り返す（見出しは縮めず、単語の途中で折れない。#213）。
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    l10n.adjustHeading,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Tooltip(
                  message: l10n.clearFilter,
                  // ボタンのラベルと同じ文言なので、読み上げは 1 回だけにする（#79 と同じ扱い）。
                  excludeFromSemantics: true,
                  child: TextButton.icon(
                    // 色覚・advanced・プリセットのどの選択でも、選択を丸ごと
                    // 外す唯一の入口（`VisionFilterState.clear`）。
                    onPressed: hasSelection
                        ? () {
                            state.clear();
                            dismissWelcomeBannerOnUserChange(context);
                          }
                        : null,
                    icon: const Icon(Icons.clear, size: 18),
                    label: Text(l10n.clearFilter),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (selectedSituationPreset(state) case final preset?) ...[
              _SituationPresetHeader(preset: preset),
              const SizedBox(height: 12),
            ],
            if (hasSelection)
              _SelectedContent(state: state)
            else
              const _EmptyState(),
          ],
        );
      },
    );
  }
}

/// 状況別の複合プリセット（#208）を選んでいる間、調整パネルの先頭に出す部分。
/// プリセットの名前と説明・体の安全の警告・「診断や検査の代わりではない／運転中・歩行中は
/// 使わない」旨（常設の 1 枠）・（主要な疾患では）当事者への敬意の一行。
/// 注意の重なりを減らす整理（#217）: 枠で強調するのは救急（119）と点滅だけ。酔い・当事者への一行・
/// 常設の注記は枠なしの控えめな行。救急の専用枠が出ているときは、層側の受診喚起のうち緊急の水準の
/// ものを出さない（専用枠が上位互換。[ConsultNotice.withoutEmergency]）。層ごとの節（強度・パラメータ。受診喚起は全節の下に水準ごとにまとめる、#219）は
/// この下に従来どおり並ぶ（受診喚起は各層の escalation から出る。プリセット固有の緊急度は持たない）。
class _SituationPresetHeader extends StatelessWidget {
  const _SituationPresetHeader({required this.preset});

  final SituationPreset preset;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final respect = situationRespectNote(l10n, preset.id);
    // 注意は「命・安全に直結するもの」だけを枠で強調する（#217）: 救急（119）と点滅（光過敏性
    // てんかん）。救急は最初に。揺れ・回転（酔い）は枠にせず控えめな 1 行にする。
    // 運転中・歩行中に使わない旨は、下の常設の注記（1 枠）に含めるので、別の警告として重ねない。
    final emphasized = [
      for (final w in [SituationWarning.emergency, SituationWarning.flashing])
        if (preset.warnings.contains(w)) w,
    ];
    return Column(
      key: const ValueKey('situation_preset_header'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            experienceName(l10n, preset.id),
            style: theme.textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          experienceDescription(l10n, preset.id),
          style: theme.textTheme.bodyMedium,
        ),
        for (final w in emphasized) ...[
          const SizedBox(height: 8),
          _WarningBox(
            key: ValueKey('situation_warning_${w.name}'),
            text: situationWarningText(l10n, w),
            emergency: w == SituationWarning.emergency,
          ),
        ],
        // 注意枠ではない控えめな行（小さいアイコン + 本文色。枠・背景色なし）。
        if (preset.warnings.contains(SituationWarning.motion)) ...[
          const SizedBox(height: 8),
          _QuietNote(
            key: ValueKey('situation_warning_${SituationWarning.motion.name}'),
            icon: Icons.warning_amber,
            text: situationWarningText(l10n, SituationWarning.motion),
            color: theme.colorScheme.onSurface,
          ),
        ],
        if (respect != null) ...[
          const SizedBox(height: 8),
          _QuietNote(
            key: const ValueKey('situation_respect_note'),
            icon: Icons.people_outline,
            text: respect,
            color: theme.colorScheme.onSurface,
          ),
        ],
        const SizedBox(height: 8),
        _QuietNote(
          key: const ValueKey('situation_disclaimer'),
          icon: Icons.info_outline,
          text: l10n.situationPresetDisclaimer,
          // night_driving ではこれが唯一の運転中の警告なので、本文色・通常サイズで読み落とさせない
          // （枠では強調しない）。
          color: theme.colorScheme.onSurface,
          iconSize: 18,
        ),
      ],
    );
  }
}

/// 選んでいる状況別プリセットが救急（119）の専用枠を出しているか（#217）。true の間は、層側の
/// 受診喚起のうち緊急の水準のものを出さない（二重表示を避ける。専用枠が上位互換）。
bool _emergencyBoxShown(VisionFilterState state) =>
    selectedSituationPreset(state)
        ?.warnings
        .contains(SituationWarning.emergency) ??
    false;

/// 控えめな 1 行の注記（#217）。枠も背景色も使わず、小さなアイコンと本文色の文字だけ。
/// 命・安全に直結する警告（[_WarningBox]）と見た目で区別するために使う。
class _QuietNote extends StatelessWidget {
  const _QuietNote({
    super.key,
    required this.icon,
    required this.text,
    required this.color,
    this.iconSize = 16,
  });

  final double iconSize;

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: ExcludeSemantics(child: Icon(icon, size: iconSize, color: color)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// 安全の警告 1 件の枠。[emergency] は色を変えて太字にする（色だけに頼らずアイコンと文言でも示す）。
class _WarningBox extends StatelessWidget {
  const _WarningBox({super.key, required this.text, required this.emergency});

  final String text;
  final bool emergency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background =
        emergency ? scheme.errorContainer : scheme.surfaceContainerHighest;
    final foreground =
        emergency ? scheme.onErrorContainer : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              emergency ? Icons.emergency : Icons.warning_amber,
              size: 20,
              color: foreground,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: foreground,
                fontWeight: emergency ? FontWeight.bold : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 何も選ばれていないときの案内（空のカードを残さない、DESIGN §6.2）。
class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          ExcludeSemantics(
            child: Icon(
              Icons.touch_app_outlined,
              size: 32,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(
              l10n.selectionEmptyTitle,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.selectionEmptyBody,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// 選択がある間の中身。1 層なら 1 つの節だけ（従来どおり）、複数層なら層ごとの節を並べる。
class _SelectedContent extends StatelessWidget {
  const _SelectedContent({required this.state});

  final VisionFilterState state;

  @override
  Widget build(BuildContext context) {
    final layers = state.layers;
    if (layers.length <= 1) {
      return _FocusedSection(state: state);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 緊急の受診喚起は層の節より上（最下部に埋もれさせない）。
        _LayerConsultSummary(state: state, emergency: true),
        for (var i = 0; i < layers.length; i++) ...[
          if (i > 0) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 12),
          ],
          if (layers[i].id == state.focusedId)
            _FocusedSection(state: state, order: i + 1)
          else
            _CollapsedSection(state: state, layer: layers[i], order: i + 1),
        ],
        _LayerConsultSummary(state: state, emergency: false),
      ],
    );
  }
}

/// 複数層のときの受診喚起のまとめ（#219）。全節の下に 1 か所だけ出す。
///
/// 層ごとに同じ水準・同じ文言の喚起（例: 早めの相談）が並び、各ブロックに免責文と URL が繰り返されて
/// くどかったので、水準ごとに 1 ブロックへ畳み（`summarizeLayerConsultNotices`）、免責文・URL は最後に
/// 1 回だけ出す。救急枠が出ているときに層側の緊急の喚起を出さない整理（#217）は、集約の前に各層へ
/// 掛ける。書き出しは `mergeConsultInputs` で既に 1 つなので変えない。
class _LayerConsultSummary extends StatelessWidget {
  const _LayerConsultSummary({required this.state, required this.emergency});

  final VisionFilterState state;

  /// true なら緊急の水準のブロックだけ（層の節より上に出す）、false なら早めの相談のブロックだけ
  /// （全節の下）。免責文・URL は表示順で最後のブロックの下に 1 回だけ出す。
  final bool emergency;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final experience = selectedExperience(state);
    final suppress = _emergencyBoxShown(state);
    final items = <({String name, ConsultNotice notice})>[];
    for (final layer in state.layers) {
      final focusedExperience =
          experience != null && layer.id == state.focusedId;
      final resolved = focusedExperience
          ? experienceConsultNotice(l10n, experience)
          : layerConsultNotice(l10n, state, layer);
      final notice = suppress ? resolved?.withoutEmergency() : resolved;
      if (notice == null) continue;
      items.add((
        name: focusedExperience
            ? experienceName(l10n, experience.id)
            : visionLayerDisplayName(l10n, layer),
        notice: notice,
      ));
    }
    final all = summarizeLayerConsultNotices(l10n, items);
    if (all.isEmpty) return const SizedBox.shrink();
    bool isEmergency(ConsultNotice n) =>
        n.urgency == Urgency.emergency ||
        n.escalationGroups.any((g) => g.urgency == Urgency.emergency);
    final blocks = [for (final b in all) if (isEmergency(b) == emergency) b];
    if (blocks.isEmpty) return const SizedBox.shrink();
    // 免責文・URL は表示順の最後のブロックの下に 1 回: 早めの相談があればそちら、無ければ緊急の側。
    final footerHere = emergency ? all.length == blocks.length : true;
    return Column(
      key: ValueKey(
          emergency ? 'layer_consult_summary_emergency' : 'layer_consult_summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!emergency) ...[
          const SizedBox(height: 12),
          const Divider(height: 1),
        ],
        const SizedBox(height: 12),
        for (final b in blocks) ...[
          ConsultNoticeBlock(notice: b, l10n: l10n, showDisclaimer: false),
          const SizedBox(height: 8),
        ],
        if (footerHere)
          ConsultDisclaimerFooter(
            disclaimer: blocks.first.disclaimer,
            citationUrl: blocks.first.citationUrl,
          ),
        if (emergency) ...[
          const SizedBox(height: 4),
          const Divider(height: 1),
        ],
      ],
    );
  }
}

/// たたまれた層の節（#120）: 1 行（番号・名前・強さ）。受診喚起は全節の下の _LayerConsultSummary にまとめる（#219）。押すとその層が調整中になる。
class _CollapsedSection extends StatelessWidget {
  const _CollapsedSection({
    required this.state,
    required this.layer,
    required this.order,
  });

  final VisionFilterState state;
  final VisionLayer layer;
  final int order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurfaceVariant;
    final name = visionLayerDisplayName(l10n, layer);
    final strength = state.strengthOf(layer);
    final percent = strengthPercent(strength);
    final caution = kStrengthCautionByFilterId[layer.id];
    final nearLimit = caution != null &&
        StrengthCautionNote(caution: caution, strength: strength).isNearLimit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: l10n.layerSectionSummary(order, name, percent),
          hint: l10n.layerChipFocusHint,
          excludeSemantics: true,
          onTap: () => state.focusLayer(layer.id),
          child: InkWell(
            key: ValueKey('layer_section_${layer.id}'),
            onTap: () => state.focusLayer(layer.id),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  LayerOrderBadge(order: order),
                  const SizedBox(width: 12),
                  Expanded(child: Text(name, style: theme.textTheme.bodyLarge)),
                  const SizedBox(width: 8),
                  Text(
                    '$percent%',
                    style:
                        theme.textTheme.bodyMedium?.copyWith(color: secondary),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more, size: 24, color: secondary),
                ],
              ),
            ),
          ),
        ),
        if (nearLimit) ...[
          const SizedBox(height: 8),
          StrengthCautionNote(caution: caution, strength: strength),
        ],
      ],
    );
  }
}

/// 調整中の層の節（展開）。[order] が null のときは 1 層だけの従来の見た目（番号の丸なし）。
class _FocusedSection extends StatelessWidget {
  const _FocusedSection({required this.state, this.order});

  final VisionFilterState state;
  final int? order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurfaceVariant;
    final experience = selectedExperience(state);
    final focusKey = state.focusedLayer?.strengthKey;
    final entry = state.selectedEntry;
    final provenanceFilter = state.build();

    final String name;
    final String? categoryLabel;
    if (experience != null) {
      name = experienceName(l10n, experience.id);
      categoryLabel = l10n.experienceSectionTitle;
    } else {
      name = visionFilterDisplayName(
        l10n,
        state.focusedVariantId,
        state.selectedId,
      );
      categoryLabel =
          entry == null ? null : visionCategoryName(l10n, entry.category);
    }

    // 説明文: 色覚と体験プリセットだけが持つ（advanced の各フィルタには
    // 説明文の文字列が無いので、名前とカテゴリだけを出す）。
    final String? description;
    final String? prevalence;
    if (experience != null) {
      description = experienceDescription(l10n, experience.id);
      prevalence = null;
    } else if (focusKey != null &&
        visionFilterDescription(l10n, focusKey) != null) {
      description = visionFilterDescription(l10n, focusKey);
      prevalence = l10n.prevalenceLabel(
        visionFilterPrevalence(l10n, focusKey)!,
      );
    } else {
      description = null;
      prevalence = null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (order != null) LayerOrderBadge(order: order!),
              Text(name, style: theme.textTheme.titleLarge),
              if (experience == null && (entry?.isExperimental ?? false))
                const ExperimentalBadge(),
            ],
          ),
        ),
        if (categoryLabel != null) ...[
          const SizedBox(height: 4),
          Text(
            categoryLabel,
            style: theme.textTheme.bodySmall?.copyWith(color: secondary),
          ),
        ],
        if (description != null) ...[
          const SizedBox(height: 8),
          Text(description, style: theme.textTheme.bodyMedium),
        ],
        if (prevalence != null) ...[
          const SizedBox(height: 4),
          Text(
            prevalence,
            style: theme.textTheme.bodySmall?.copyWith(color: secondary),
          ),
        ],
        if (experience?.hearing != null) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.hearing, size: 18, color: secondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.experienceIncludesHearingNote,
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        // 強度（1 本）・受診喚起・パラメータ。強度は層ごとのキーの記憶
        // （VisionFilterState.strengthByKey）を動かす。
        FilterParamPanel(
          suppressEmergencyNotice: _emergencyBoxShown(state),
          // 複数層のときは、全層の受診喚起を末尾に 1 つにまとめる（_LayerConsultSummary、#219）。
          showNotice: order == null,
          noticeOverride: experience == null
              ? null
              : experienceConsultNotice(l10n, experience),
        ),
        // モデルと出典・表現できないこと（#80）。受診喚起・パラメータより下に
        // 置き、それらの位置を動かさない。
        if (provenanceFilter != null) ...[
          const SizedBox(height: 16),
          FilterProvenanceSection(
            filter: provenanceFilter,
            // 体験プリセットの見出しは体験名なので、情報がどの視覚フィルタの
            // ものかを添える。
            filterName: experience == null
                ? null
                : visionFilterName(l10n, state.selectedId!),
          ),
        ],
      ],
    );
  }
}
