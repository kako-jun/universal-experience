import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, KeyRepeatEvent;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/situation_presets.dart';
import '../../models/vision_filter_catalog.dart';
import '../../services/experience_source.dart';
import '../../services/settings_service.dart'
    show dismissWelcomeBannerOnUserChange;
import '../../services/vision_filter_metadata.dart';
import '../../services/vision_filter_state.dart';
import '../../src/rust/api/sensus_bridge.dart';

// 供給源の seam と検証は services 層にある（main.dart が widget を import せず
// 済むように移した）。既存の import 経路を変えないよう再公開する。
export '../../services/experience_source.dart';

/// 体験プリセットのドロップダウン（[ExperiencePresetPicker]）を指す [Key]。
const Key experiencePresetDropdownKey = ValueKey('experience_preset_dropdown');

/// ドロップダウンを開いたメニューの中の、体験プリセット 1 件の項目を一意に指す [Key]。
///
/// テストが表示名の文字列（ロケール依存）ではなく experience id で安定して項目を
/// 見つけられるようにするための公開ヘルパ（#60）。メニューを開いている間だけ存在する
/// （閉じているときのボタンの表示には付けない）。
Key experienceCardKey(String experienceId) =>
    ValueKey('experience_card_$experienceId');

/// [experience] の escalation を [Experience.vision] から取得する（#76）。
/// Experience 自体は urgency_escalation を持たないため、視覚フィルタの
/// escalation をそのまま使う。vision を持たない体験は現状無いが、無い場合は
/// 空リスト（喚起なし）にする。
List<UrgencyEscalation> _escalationFor(Experience experience) =>
    experience.vision == null
        ? const <UrgencyEscalation>[]
        : visionFilterUrgencyEscalationProvider(experience.vision!);

/// 体験プリセット [experience] の受診喚起。`Experience.urgency`（聴覚症状を含む
/// 体験全体の緊急度）と、視覚フィルタから取得した escalation を
/// [resolveConsultNotice] でまとめる（`FilterParamPanel`・export と共有する
/// 唯一の解決経路）。喚起が無ければ null。
///
/// 右カラムの調整パネル（`AdjustPanel`、#72）が、体験プリセットを選んでいる間の
/// 喚起としてこれを使う（視覚フィルタ単体の緊急度ではなく体験としての緊急度）。
ConsultNotice? experienceConsultNotice(
  AppLocalizations l10n,
  Experience experience,
) =>
    resolveConsultNotice(l10n, experience.urgency, _escalationFor(experience));

/// 選択中の体験プリセット（[VisionFilterState.selectedPresetId]）に対応する
/// sensus の [Experience]。プリセット選択中でない・状況別プリセット（#208）なら null。
Experience? selectedExperience(VisionFilterState state) {
  final id = state.selectedPresetId;
  if (id == null) return null;
  for (final exp in availableExperiences()) {
    if (exp.id == id) return exp;
  }
  return null;
}

/// 選択中の状況別プリセット（#208、[VisionFilterState.selectedPresetId]）。選択中でなければ null。
SituationPreset? selectedSituationPreset(VisionFilterState state) {
  final id = state.selectedPresetId;
  return id == null ? null : situationPresetById(id);
}

/// ドロップダウンの 1 行（分類の見出し、または選べる項目）。
class _PresetRow {
  const _PresetRow.header(this.headerKey, this.headerText)
      : id = null,
        experience = null;
  const _PresetRow.situation(String this.id)
      : headerKey = null,
        headerText = null,
        experience = null;
  const _PresetRow.experience(Experience this.experience)
      : headerKey = null,
        headerText = null,
        id = null;

  final String? headerKey;
  final String? headerText;

  /// 状況別プリセットの id。
  final String? id;

  /// sensus の体験。
  final Experience? experience;

  bool get isHeader => headerKey != null;

  /// 項目の id（見出しでは分類ごとの重複しない値）。
  String get value => isHeader ? '__header_$headerKey' : (id ?? experience!.id);
}

/// 体験プリセット (#19) の選択欄。左カラム「選ぶ」（`FilterBrowser`）の一番上に置く
/// ドロップダウン（#199）。
///
/// sensus の [experiences]（いまは meniere / bppv / vestibular_neuritis /
/// labyrinthitis の 4 体験）を、選ぶだけで「下のフィルタ・強度・パラメータをまとめて
/// 切り替える」入口にする。**件数は固定しない**: 選択肢は [availableExperiences] を
/// そのまま並べるので、sensus に体験が増えればここにも増える（多いときはメニューが
/// スクロールする。表示名は `experienceName` が ARB から引き、未登録の id は id のまま出す）。
/// 体験が 0 件でも、状況別の複合プリセット（#208）は常に出す。
///
/// **状況別の複合プリセット（#208）**: 定義表 [kSituationPresets]（12 件。片頭痛の前兆・
/// 夜の運転・年を重ねた目 など）を「日常の場面 / 年齢 / 病気の一例 / 急な症状」の見出し
/// つきで並べ、選ぶと複数の層・強度・パラメータをまとめて置き換える
/// （[VisionFilterState.selectPresetLayers]）。sensus の体験（めまい・耳の病気 4 件）は
/// 最後の「めまい・耳の病気」の分類に残す（聴覚症状・体験としての緊急度を持つため）。
///
/// - 視覚: `Experience.vision`（bridge の [VisionFilter]）を [visionFilterCatalogId]
///   でカタログ id（snake_case）へ写し、[VisionFilterState.selectPreset] に渡す
///   （層の集合はそのプリセット単体へ置き換わり、強度・パラメータは推奨値になる。一覧の
///   チェック・プレビュー・調整パネル・トレイは [VisionFilterState] の選択だけを見るので、
///   選んだ結果がそのまま下の設定に反映される）。id をハードコードせずカタログを正本に引く。
/// - 選択表示: meniere と labyrinthitis はどちらもカタログ id `vertigo` に写る
///   ため、選択表示はカタログ id ではなく [VisionFilterState.selectedPresetId]
///   （`Experience.id`）で比較する（#60）。プリセットを選んだあとでフィルタを足し引き
///   すると選択は外れ（[VisionFilterState] の仕様）、表示は「プリセットなし」へ戻る。
/// - 説明・受診喚起・聴覚症状の注記は、選んだあと右カラム（`AdjustPanel`）に出す（#72）。
/// - 聴覚: hearing を含む体験（meniere / labyrinthitis）は右カラムの注記に留める。
///   **音声再生は非スコープ**（聴覚モード設計に委ねる）。音は鳴らさない。
///
/// 文言は持たず、id / 分類から i18n で解決する（規律2）。
class ExperiencePresetPicker extends StatefulWidget {
  const ExperiencePresetPicker({super.key, this.onActivated});

  /// **ポインタで**選んだ直後に呼ばれる（一覧の行と同じ扱い。画面がショートカットの
  /// 受け口へフォーカスを戻し、続く ←→ で強度を動かせるようにする）。キーボード
  /// （Enter/Space）で選んだときは呼ばれず、フォーカスはドロップダウンに残る
  /// （次の Tab が先頭からやり直しにならないようにする）。
  ///
  /// どちらで選んだかは、**メニューの項目を確定した入力**で決まる（開いたときの入力ではない）:
  /// マウスで開いて ↑↓ Enter で選べばキーボード、Enter で開いてクリックで選べばポインタ。
  /// 入力イベントを伴わない確定（スクリーンリーダーの操作など）では呼ばない（安全側）。
  final VoidCallback? onActivated;

  @override
  State<ExperiencePresetPicker> createState() => _ExperiencePresetPickerState();
}

class _ExperiencePresetPickerState extends State<ExperiencePresetPicker> {
  /// いまのフレームで受けた入力がポインタ（押下・離し）なら true、キーなら false、
  /// 入力が無ければ null。
  ///
  /// 開いたメニューは別のルート（オーバーレイ）に出るので、このウィジェットの子孫の
  /// `Listener` / `Focus` ではメニューの中のクリック・キー操作を拾えない。アプリ全体の入力
  /// （[HardwareKeyboard] のハンドラと、ポインタのグローバルルート）を見て、項目を確定した
  /// 入力の種類を知る。イベントは消費しない（見るだけ）。
  ///
  /// 記録は**そのフレームの終わりで null に戻す**。項目の確定（`onChanged`）は確定した入力と
  /// 同じフレームの中で起きるので、それより前のフレームの古い入力は使わない。スクリーン
  /// リーダーの操作（セマンティクスのタップ）のように入力イベントを伴わない確定では null になり、
  /// 安全側としてキーボードと同じ扱い（[ExperiencePresetPicker.onActivated] を呼ばず、
  /// フォーカスをドロップダウンに残す）にする。マウスで開いたあとの古い記録で、読み上げ中の
  /// フォーカスを受け口へ飛ばさないため。
  bool? _inputWasPointer;
  bool _clearScheduled = false;

  void _record(bool pointer) {
    _inputWasPointer = pointer;
    if (_clearScheduled) return;
    _clearScheduled = true;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      if (!mounted) return;
      _clearScheduled = false;
      _inputWasPointer = null;
    });
    // addPostFrameCallback は自分ではフレームを予約しない。何も再描画しない入力
    // （空いた場所のクリックなど）のあとでもフレームが来て、記録が確実に消えるようにする。
    scheduler.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_handlePointer);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_handlePointer);
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) _record(false);
    return false;
  }

  void _handlePointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerUpEvent) _record(true);
  }

  /// 体験の視覚フィルタが写るカタログ id。視覚フィルタが無い・カタログに無いなら null。
  static String? _catalogIdOf(Experience experience) {
    final vision = experience.vision;
    return vision == null ? null : visionFilterCatalogId(vision);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = context.watch<VisionFilterState>();
    final rows = _rows(l10n, availableExperiences());
    // #60: カタログ id ではなく experience id で比較する。一覧に無い id（古い保存値など）は
    // 未選択として扱う（DropdownButton は items に無い value を受け付けない）。
    final selectedId = state.selectedPresetId;
    final value = rows.any((r) => !r.isHeader && r.value == selectedId)
        ? selectedId
        : null;
    return KeyedSubtree(
      key: experiencePresetDropdownKey,
      child: _dropdown(context, l10n, theme, rows, value),
    );
  }

  /// 分類ごとの見出しつきの行（#208）: 日常の場面 → 年齢 → 病気の一例 → 急な症状 →
  /// （sensus の体験があれば）めまい・耳の病気。項目が 0 件の分類は見出しも出さない。
  static List<_PresetRow> _rows(
    AppLocalizations l10n,
    List<Experience> experiences,
  ) {
    final rows = <_PresetRow>[];
    for (final g in SituationPresetGroup.values) {
      final inGroup = [
        for (final p in kSituationPresets)
          if (p.group == g) p,
      ];
      if (inGroup.isEmpty) continue;
      rows.add(
        _PresetRow.header(g.name, situationPresetGroupName(l10n, g)),
      );
      for (final p in inGroup) {
        rows.add(_PresetRow.situation(p.id));
      }
    }
    if (experiences.isNotEmpty) {
      rows.add(_PresetRow.header('ear', l10n.presetGroupEar));
      for (final e in experiences) {
        rows.add(_PresetRow.experience(e));
      }
    }
    return rows;
  }

  Widget _dropdown(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    List<_PresetRow> rows,
    String? value,
  ) {
    return DropdownButtonFormField<String>(
      // 選択は VisionFilterState が正本。外から変わった値（フィルタの足し引きでプリセットが
      // 外れる等）には、DropdownButtonFormField が initialValue の変化を見て追従する
      // （didUpdateWidget で setValue）。値ごとに key を変えて作り直さないこと: 作り直すと
      // ドロップダウンのフォーカスノードが捨てられ、キーボードで選んだ直後にフォーカスが
      // 外へ飛ぶ（次の Tab が先頭からやり直しになる）。
      initialValue: value,
      isExpanded: true,
      // 長い名前（英語）は、メニューの中では折り返して全文を出す。
      itemHeight: null,
      // 項目が 21 行ほどあるので、上限を設けず画面の高さいっぱいまで使う（超えればスクロール）。
      menuMaxHeight: null,
      decoration: InputDecoration(
        labelText: l10n.experienceSectionTitle,
        helperText: l10n.experiencePresetHelper,
        helperMaxLines: 4,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
      hint: Text(
        l10n.experiencePresetNone,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
      ),
      // 閉じているときの表示は 1 行（入りきらなければ省略）。
      selectedItemBuilder: (context) => [
        for (final row in rows)
          if (row.isHeader)
            const SizedBox.shrink()
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                experienceName(l10n, row.value),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
      ],
      items: [
        for (final row in rows)
          if (row.isHeader)
            // 分類の見出し。選べない行（読み上げでは見出しとして扱う）。
            DropdownMenuItem<String>(
              value: row.value,
              enabled: false,
              child: Semantics(
                header: true,
                child: Text(
                  row.headerText!,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            )
          else
            DropdownMenuItem<String>(
              value: row.value,
              // 視覚フィルタを持つ体験のみ適用可能。状況別プリセットは常に適用できる。
              enabled: row.experience == null ||
                  _catalogIdOf(row.experience!) != null,
              child: Padding(
                key: experienceCardKey(row.value),
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(experienceName(l10n, row.value)),
              ),
            ),
      ],
      onChanged: (id) {
        if (id == null) return;
        final state = context.read<VisionFilterState>();
        final situation = situationPresetById(id);
        if (situation != null) {
          // 状況別の複合プリセット（#208）: 層・強度・パラメータを定義表どおりにまとめて置き換える。
          state.selectPresetLayers(situation.id, situation.layers);
        } else {
          Experience? exp;
          for (final e in availableExperiences()) {
            if (e.id == id) exp = e;
          }
          if (exp == null) return;
          final catalogId = _catalogIdOf(exp);
          if (catalogId == null) return;
          state.selectPreset(exp.id, catalogId);
        }
        dismissWelcomeBannerOnUserChange(context);
        // 入力イベントの無い確定（null）は、キーボードと同じく受け口へ戻さない。
        if (_inputWasPointer == true) widget.onActivated?.call();
      },
    );
  }
}
