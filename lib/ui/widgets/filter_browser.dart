import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/situation_presets.dart';
import '../../models/vision_filter_catalog.dart';
import '../../models/vision_filter_stage.dart' show kMaxVisionLayers;
import '../../services/filter_list_selection.dart';
import '../../services/settings_service.dart'
    show dismissWelcomeBannerOnUserChange;
import '../../services/vision_layer.dart';
import '../../services/vision_filter_state.dart';
import 'experience_presets.dart';
import 'filter_list_tile.dart';

/// 統合フィルタ一覧（[FilterBrowser]）の検索語・カテゴリ・検索欄フォーカスを
/// 持つコントローラ（#72）。
///
/// 画面（`HomeScreen`）が保持する。理由は 2 つ: `/` で検索欄へフォーカスを
/// 移す（[focusSearch]）のと、↑↓ で「今見えている行」を順送りする
/// （[visibleEntries]）のを、ウィジェットの外のショートカットから行うため。
/// **選択の正本は `VisionFilterState` のまま**で、ここは絞り込みの状態だけを持つ。
class FilterBrowserController extends ChangeNotifier {
  FilterBrowserController() {
    search.addListener(notifyListeners);
  }

  /// 検索欄の入力。
  final TextEditingController search = TextEditingController();

  /// 検索欄の [FocusNode]（`/` の行き先）。
  final FocusNode searchFocus = FocusNode(debugLabel: 'filterSearch');

  /// 体験プリセットのドロップダウンと検索欄の [GlobalKey]。[FilterBrowser] は高さが
  /// [kFilterBrowserCompactHeight] をまたぐと、この 2 つを「固定の見出し」と「スクロールの中」の
  /// 間で付け替える。キーが同じなら State ごと移るので、リサイズで境界をまたいでも
  /// フォーカス・入力中の文字が落ちない。
  final GlobalKey presetPickerKey =
      GlobalKey(debugLabel: 'experiencePresetPicker');
  final GlobalKey searchFieldKey = GlobalKey(debugLabel: 'filterSearchField');

  VisionFilterCategory? _category;

  /// 選択中のカテゴリ。null は「すべて」。
  VisionFilterCategory? get category => _category;

  /// カテゴリを切り替える。検索語は空に戻す（検索語があるあいだはカテゴリを
  /// 無視して全体から探すため、切り替えた結果が見えなくなるのを避ける）。
  void setCategory(VisionFilterCategory? category) {
    search.clear();
    if (_category == category) return;
    _category = category;
    notifyListeners();
  }

  final Map<String, FocusNode> _rowFocusNodes = {};

  /// 一覧の行 [entry] のフォーカス（↑↓ の行移動の行き先、#120）。行ごとに 1 つ、画面の
  /// 生存期間にわたって持つ。
  FocusNode rowFocusNode(FilterListEntry entry) => _rowFocusNodes.putIfAbsent(
        entry.key,
        () => FocusNode(debugLabel: 'filterRow:${entry.key}'),
      );

  /// いまフォーカスが乗っている行（今見えている行のうち）。行にフォーカスが無ければ null。
  FilterListEntry? get focusedRowEntry {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return null;
    for (final e in visibleEntries) {
      if (identical(_rowFocusNodes[e.key], primary)) return e;
    }
    return null;
  }

  /// 行にフォーカスが乗っているか（↑↓ を行移動として受けるかの判定に使う）。
  bool get isRowFocused => focusedRowEntry != null;

  /// ↑↓: 今見えている行の間でフォーカスを送る（#63, #120）。**選択は変えない**（足し引きは
  /// Space/Enter）。行にフォーカスが無いときは、[from]（調整中の層の行）の次・前の行へ入る。
  /// [from] が無い・見えている行に無いときは、順送りは先頭・逆送りは末尾の行へ入る。
  /// 選べない行（上限で無効）は飛ばす。末尾の次は先頭へ折り返す。
  ///
  /// 先頭の行（フォーカスできる最初の行）で逆送りすると、折り返さず検索欄へ戻る（#141）。
  void moveRowFocus({required bool forward, FilterListEntry? from}) {
    final visible = visibleEntries;
    final onRow = focusedRowEntry;
    if (!forward && onRow != null && identical(onRow, _firstFocusableRow())) {
      searchFocus.requestFocus();
      return;
    }
    var current = onRow ?? from;
    for (var i = 0; i < visible.length; i++) {
      final next = nextFilterListEntry(visible, current, forward: forward);
      if (next == null) return;
      final node = rowFocusNode(next);
      if (node.canRequestFocus && node.context != null) {
        node.requestFocus();
        return;
      }
      current = next;
    }
  }

  /// 今見えている行のうち、フォーカスできる最初の行（無ければ null）。
  FilterListEntry? _firstFocusableRow() {
    for (final e in visibleEntries) {
      final node = rowFocusNode(e);
      if (node.canRequestFocus && node.context != null) return e;
    }
    return null;
  }

  /// 検索欄にフォーカスがあるか（検索欄の ↓ を奪うかの判定に使う、#141）。
  bool get isSearchFocused => searchFocus.hasPrimaryFocus;

  /// 検索欄の ↓（#141）: 今見えている先頭の行へフォーカスを移す。選択は変えない。
  /// フォーカスできる行が 0 件なら何もしない（その場合は [isSearchDownEnabled] が false で
  /// 呼ばれず、↓ は入力欄に返る）。IME 変換中（未確定文字がある間）も同じく呼ばれない。
  void focusFirstRow() {
    final first = _firstFocusableRow();
    if (first != null) rowFocusNode(first).requestFocus();
  }

  /// 検索欄の ↓ を「先頭の行へ移す」に割り当てるか: 検索欄にフォーカスがあり、IME の
  /// 未確定文字（変換中）が無く、フォーカスできる行が 1 件以上あるとき。行が 0 件
  /// なら奪わず、入力欄に返す。
  bool get isSearchDownEnabled {
    if (!isSearchFocused) return false;
    if (_firstFocusableRow() == null) return false;
    final composing = search.value.composing;
    return !composing.isValid || composing.isCollapsed;
  }

  /// 検索語が空か。
  bool get isSearching => !isBlankFilterQuery(search.text);

  /// 今見えている（検索語とカテゴリで絞った）フィルタの行。
  List<FilterListEntry> get visibleEntries =>
      visibleFilterListEntries(query: search.text, category: _category);

  /// 検索欄へフォーカスを移し、入力済みの文字を全選択する（`/` から）。
  void focusSearch() {
    searchFocus.requestFocus();
    search.selection =
        TextSelection(baseOffset: 0, extentOffset: search.text.length);
  }

  @override
  void dispose() {
    search.removeListener(notifyListeners);
    search.dispose();
    searchFocus.dispose();
    for (final node in _rowFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }
}

/// [FilterBrowser] の高さがこれ（dp）未満のときは、体験プリセット・見出し・検索欄を固定せず、
/// 一覧と一緒に 1 つのスクロールにする（#199。固定の部分は約 200dp あり、低い画面で一覧が
/// 潰れるのを避ける）。これ以上では体験プリセット・見出し・検索欄が固定で、一覧だけがスクロールする。
const double kFilterBrowserCompactHeight = 380;

/// 文字倍率を踏まえた compact の境界の高さ（#209/#213）。固定の部分は文字が大きいほど背が高くなる
/// （x3 の英語では見出しとクリアが 2 行になり、体験プリセット・検索欄も伸びる）ので、倍率が上がるほど
/// 境目を引き上げる（x1.67 まで従来どおり 380、x2 で 570、x3 で 1140）。
/// 式は「en×x2/x3・全幅（800x600〜1600x900）で固定部があふれない最小」として、#209 の
/// 380×max(1,(倍率−1)×1.5) を採用した（#213 の当初案 380+2×(scale(200)−200) は x2 で 780 と過大）。
@visibleForTesting
double filterBrowserCompactHeightFor(BuildContext context) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  return kFilterBrowserCompactHeight * math.max(1.0, (scale - 1.0) * 1.5);
}

/// 検索語が体験プリセットの名前に当たったときに一覧へ出す案内（上のドロップダウンから選べる旨）
/// を指す [Key]（#199）。
const Key filterListPresetHintKey = ValueKey('filter_list_preset_hint');

/// 一覧の行 [entry] を一意に指す [Key]（テストと ↑↓ 追従の確認用）。
Key filterListTileKey(FilterListEntry entry) =>
    ValueKey('filter_tile_${entry.key}');

/// 左カラム「選ぶ」（#72）: インクリメンタル検索・カテゴリ切替・統合フィルタ一覧。
///
/// 色覚 7 型と advanced 30 フィルタを 1 つの一覧にまとめる（内部の状態は
/// `VisionFilterState` が唯一の正本のまま）。行は**チェック式**（#120）: 選ぶと層を足し、
/// もう一度選ぶと外す（[toggleFilterListEntry]）。色覚カテゴリの行は同時に 1 つのラジオ式
/// （見出しに「いずれか 1 つ」）で、選んでいる間は適用順の番号が出る。層が上限に達すると、未選択の
/// 行は理由つきで選べなくなる（色覚の行は色覚層があれば置き換えなので選べる）。体験プリセットは
/// 一覧ではなくカラムの一番上のドロップダウン（`ExperiencePresetPicker`、#199）で、選ぶと層を
/// 全部そのフィルタ 1 つに置き換える（結果は下の一覧のチェックに出る）。プリセットの名前で検索したときは、
/// 一覧に「上の体験プリセットから選べます」の案内を出す（行が 0 件でも「見つかりません」だけにしない）。
///
/// - 検索は日本語名・英語名のどちらでも当たる。検索語があるあいだは
///   カテゴリを無視して全体から探す。
/// - カテゴリは「すべて」+ 7 カテゴリの `ChoiceChip` を行ごとに幅を伸ばして端を揃えて並べる（選択中は色とチェックで示す）。
///   一覧のスクロール領域の先頭に置く（体験プリセット・見出し・検索欄だけが固定。高さが
///   [kFilterBrowserCompactHeight] 未満の低い画面では、それらも固定せず全体を 1 つのスクロールにする）。
/// - 呼び出し側は**高さの制約が有限**の場所に置く（一覧は内側でスクロールする）。
class FilterBrowser extends StatelessWidget {
  const FilterBrowser({
    super.key,
    required this.controller,
    this.onActivated,
  });

  final FilterBrowserController controller;

  /// 行を**ポインタで**選んだ直後に呼ばれる。行にフォーカスが残るとその上の
  /// キー操作（`←→` など）が効かなくなるため、画面がショートカットの受け口へ
  /// フォーカスを戻すのに使う。Enter/Space での選択では呼ばれない（フォーカスを
  /// 行に残し、次の Tab が先頭からやり直しにならないようにする。行の上では
  /// ↑↓ は標準のフォーカス移動になる）。
  final VoidCallback? onActivated;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    // 体験プリセットは左カラムの一番上（#199）。下の一覧のフィルタ・強度をまとめて
    // 切り替える入口なので、検索・カテゴリの絞り込みとは独立に常に出す。
    // 上の余白は、枠の上に浮くラベルが切れないためのもの。
    final header = <Widget>[
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        child: ExperiencePresetPicker(
          key: controller.presetPickerKey,
          onActivated: onActivated,
        ),
      ),
      // 見出しの右端に、選択を丸ごと外す「クリア」（AdjustPanel・LayerChipStrip と同じ
      // `VisionFilterState.clear`。左ペインだけで完結させる、#209）。1 行に収まらないとき
      // （大きい文字・狭い幅）だけボタンが次の行へ回る（Row の Expanded だと見出しが幅を
      // 取り切って、ボタンが 1 文字ずつ縦に折れる）。
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.filterListHeading,
              style: theme.textTheme.titleMedium,
            ),
          ),
          Consumer<VisionFilterState>(
            builder: (context, state, _) => Tooltip(
              message: l10n.clearFilter,
              // ボタンのラベルと同じ文言なので、読み上げは 1 回だけにする（AdjustPanel と同じ）。
              excludeFromSemantics: true,
              child: TextButton.icon(
                key: const ValueKey('filter_browser_clear'),
                onPressed: state.selectedId != null
                    ? () {
                        state.clear();
                        dismissWelcomeBannerOnUserChange(context);
                      }
                    : null,
                icon: const Icon(Icons.clear, size: 18),
                label: Text(
                  l10n.clearFilter,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _SearchField(key: controller.searchFieldKey, controller: controller),
      const SizedBox(height: 8),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        // 低い画面（低い広幅のウィンドウ・クリックスルーの案内が出ている間など）では、
        // 固定の部分（体験プリセット・見出し・検索欄）が高さを食い潰して一覧が潰れるので、
        // 固定をやめて全体を 1 つのスクロールにする（並び順は同じ。一番上は体験プリセット）。
        // ドロップダウンと検索欄は GlobalKey で State ごと付け替わるので、リサイズで境界を
        // またいでもフォーカスは落ちない。
        if (constraints.maxHeight < filterBrowserCompactHeightFor(context)) {
          return ListenableBuilder(
            listenable: controller,
            builder: (context, _) => _FilterList(
              controller: controller,
              onActivated: onActivated,
              header: header,
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...header,
            // カテゴリのチップは一覧のスクロール領域の先頭に入れる（固定にすると、
            // 低い画面でチップ帯（折り返して数行）が高さを食い潰して一覧が潰れる）。
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => _FilterList(
                  controller: controller,
                  onActivated: onActivated,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({super.key, required this.controller});

  final FilterBrowserController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: controller.search,
      builder: (context, _) => TextField(
        controller: controller.search,
        focusNode: controller.searchFocus,
        decoration: InputDecoration(
          labelText: l10n.filterSearchLabel,
          hintText: l10n.filterSearchHint,
          hintMaxLines: 1,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: controller.search.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear),
                  tooltip: l10n.filterSearchClearTooltip,
                  onPressed: controller.search.clear,
                ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}

/// `ChoiceChip`（Material 3 の既定）の、ラベル以外の幅: 左右のパディングとラベル余白。
/// 実物との一致は test/filter_browser_category_chip_rows_test.dart で確かめる
/// （Flutter 側の既定が変わったらそのテストが落ちる）。
const double kCategoryChipBaseChrome = 34;

/// 選択時に出るチェックの幅の下限。実際の幅はラベルの行の高さと同じで、文字が大きいほど
/// 広がる（描画側は `max(この値, ラベルの高さ)` で見込む）。選択の有無で改行位置が動かない
/// よう、常に見込んで測る。ラベル左右の余白は倍率が上がると縮むので、34 は安全側。
const double kCategoryChipCheckReserve = 20;

/// 選択時のチェックの幅。ラベルの行の高さ [textHeight] と同じで、文字が大きいほど広がる
/// （下限は [kCategoryChipCheckReserve]）。レイアウトの見積もりとテストが同じ式を使う。
@visibleForTesting
double categoryChipCheckWidth(double textHeight) =>
    math.max(kCategoryChipCheckReserve, textHeight);

/// カテゴリチップ帯の 1 行ぶん: 何番目のチップが、何 dp の幅で並ぶか。
@visibleForTesting
class CategoryChipRow {
  const CategoryChipRow(this.indices, this.widths);
  final List<int> indices;
  final List<double> widths;
}

/// ラベル幅 [labelWidths] のチップを、[availableWidth] に**行ごとに端を揃えて**並べる。
///
/// 改行位置は「全チップを選択中（チェックぶんの幅を含む）とみなした `Wrap`」と同じ（各チップの
/// 自然幅 = ラベル幅 + 余白 を左から積んで、入らなくなったら次の行）。[availableWidth] が
/// 有限でないときは折り返さず 1 行（自然幅のまま）にする。各行は余った幅を自然幅に比例して配り、左右の端をぴったり揃える。
/// 省略は原則しない。1 つのチップの自然幅が [availableWidth] を超える極端な狭幅のときだけ、
/// そのチップを幅いっぱいにして（描画側でラベルを省略する）。
@visibleForTesting
List<CategoryChipRow> layoutCategoryChips({
  required List<double> labelWidths,
  required double availableWidth,
  double spacing = 8,
  double chrome = kCategoryChipBaseChrome + kCategoryChipCheckReserve,
}) {
  final natural = [for (final w in labelWidths) w + chrome];
  final lines = <List<int>>[];
  var current = <int>[];
  var used = 0.0;
  for (var i = 0; i < natural.length; i++) {
    final needed = current.isEmpty ? natural[i] : used + spacing + natural[i];
    if (current.isNotEmpty && needed > availableWidth) {
      lines.add(current);
      current = <int>[];
      used = 0;
    }
    used = current.isEmpty ? natural[i] : used + spacing + natural[i];
    current.add(i);
  }
  if (current.isNotEmpty) lines.add(current);

  return [
    for (final line in lines)
      () {
        final sum = line.fold<double>(0, (a, i) => a + natural[i]);
        final room = availableWidth - spacing * (line.length - 1);
        // 余りを自然幅に比例して配る。自然幅の合計が room を超える（= 1 チップだけで
        // 幅を超える）ときは room に収める。
        final scale = availableWidth.isFinite ? room / sum : 1.0;
        return CategoryChipRow(
          line,
          [for (final i in line) natural[i] * scale],
        );
      }(),
  ];
}

/// 左ペイン上部のカテゴリ切替。「すべて」+ 7 カテゴリを、**行ごとに幅を伸ばして左右の端を
/// 揃えて**並べる（[layoutCategoryChips]）。自由折り返しの `Wrap` だと行末が不揃いで空きが
/// 出た。全ラベルを省略せず読める。1 チップが幅を超える極端な狭幅だけ省略（…）し、
/// ツールチップに全文を出す。
class _CategoryChips extends StatelessWidget {
  const _CategoryChips({required this.controller});

  final FilterBrowserController controller;

  static const double _spacing = 8;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final labelStyle = theme.chipTheme.labelStyle ??
        theme.textTheme.labelLarge ??
        const TextStyle();
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final labels = <String>[
      l10n.filterCategoryAll,
      for (final c in VisionFilterCategory.values) visionCategoryName(l10n, c),
    ];
    var textHeight = 0.0;
    double measure(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      textHeight = painter.height;
      painter.dispose();
      return width;
    }

    final textWidths = [for (final l in labels) measure(l)];
    // チェックの幅はラベルの行の高さと同じ（文字が大きいほど広がる）。
    final checkWidth = categoryChipCheckWidth(textHeight);
    return Semantics(
      container: true,
      label: l10n.filterCategoryLabel,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final current = controller.category;
          final dimmed = controller.isSearching;
          // 検索語があるあいだは一覧がカテゴリを無視して全体から探すので、チップは
          // どれも非選択表示（チェック・選択色なし。通常の非選択チップと同じ見た目）にする（#143）。内部のカテゴリは保つ。
          return LayoutBuilder(
            builder: (context, constraints) {
              final rows = layoutCategoryChips(
                labelWidths: textWidths,
                availableWidth: constraints.maxWidth,
                spacing: _spacing,
                chrome: kCategoryChipBaseChrome + checkWidth,
              );
              Widget chip(int i, double width) {
                final isAll = i == 0;
                final category =
                    isAll ? null : VisionFilterCategory.values[i - 1];
                // ラベルが入らない（= 極端な狭幅）ときだけ省略する。選択中はチェックぶん
                // 狭くなるので、選択中になりうるチップは未選択のうちからツールチップを付ける。
                final truncated =
                    textWidths[i] + kCategoryChipBaseChrome + checkWidth >
                        width;
                final built = ChoiceChip(
                  // チップはラベルの幅で縮むので、無限幅のラベルでセル幅まで伸ばし、
                  // 文字は中央に置く。
                  label: SizedBox(
                    width: double.infinity,
                    child: Text(
                      labels[i],
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  selected: !dimmed && current == category,
                  showCheckmark: true,
                  onSelected: (_) => controller.setCategory(category),
                );
                // ツールチップはラベルと同じ文言なので、読み上げでは二重にしない。
                return truncated
                    ? Tooltip(
                        message: labels[i],
                        excludeFromSemantics: true,
                        child: built,
                      )
                    : built;
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final row in rows)
                    Row(
                      children: [
                        for (var k = 0; k < row.indices.length; k++) ...[
                          if (k > 0) const SizedBox(width: _spacing),
                          // 幅の比で配る（行の合計がぴったり幅に収まる）。
                          if (constraints.hasBoundedWidth)
                            Expanded(
                              flex: math.max(1, (row.widths[k] * 1000).round()),
                              child: chip(row.indices[k], row.widths[k]),
                            )
                          else
                            SizedBox(
                              width: row.widths[k],
                              child: chip(row.indices[k], row.widths[k]),
                            ),
                        ],
                      ],
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _FilterList extends StatelessWidget {
  const _FilterList({
    required this.controller,
    required this.onActivated,
    this.header = const <Widget>[],
  });

  final FilterBrowserController controller;
  final VoidCallback? onActivated;

  /// スクロール領域の先頭（カテゴリのチップより上）に入れる部品。低い画面で、固定の部分
  /// （体験プリセット・見出し・検索欄）を一覧と一緒にスクロールさせるときに渡す。
  final List<Widget> header;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final entries = controller.visibleEntries;
    // 検索語に当たった体験プリセットの表示名（検索していない間は空）。
    final matchedPresets = controller.isSearching
        ? [
            for (final id in [
              for (final p in kSituationPresets) p.id,
              for (final exp in availableExperiences()) exp.id,
            ])
              if (experienceMatchesQuery(id, controller.search.text))
                experienceName(l10n, id),
          ]
        : const <String>[];
    // 検索語もカテゴリ指定も無いときだけ、カテゴリごとの小見出しを挟む。
    final showGroupHeaders =
        !controller.isSearching && controller.category == null;

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        );

    final children = <Widget>[
      ...header,
      _CategoryChips(controller: controller),
      const SizedBox(height: 8),
      // 検索語が体験プリセットの名前に当たったら、上のドロップダウンへ案内する（#199。
      // プリセットは一覧の行ではないので、案内が無いと「見つからない」で終わってしまう）。
      if (matchedPresets.isNotEmpty)
        Padding(
          key: filterListPresetHintKey,
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.arrow_upward,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.filterListPresetHint(
                    matchedPresets.join(l10n.filterListPresetHintSeparator),
                    l10n.experienceSectionTitle,
                  ),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      // プリセットに当たっているときは「見つかりません」とは言わない（上の案内だけ出す）。
      if (entries.isEmpty && matchedPresets.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            l10n.filterListNoResults,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      Consumer<VisionFilterState>(
        builder: (context, visionState, _) {
          final rows = <Widget>[];
          VisionFilterCategory? previous;
          for (final entry in entries) {
            if (entry.category != previous) {
              // カテゴリごとの小見出し。色覚は排他なので、カテゴリを 1 つに絞っているときも
              // 「いずれか 1 つ」を出す。
              final exclusive =
                  entry.category == VisionFilterCategory.colorVision;
              if (showGroupHeaders || (exclusive && !controller.isSearching)) {
                final name = visionCategoryName(l10n, entry.category);
                rows.add(heading(
                  exclusive ? l10n.filterListExclusiveHeading(name) : name,
                ));
              }
            }
            previous = entry.category;
            final order = filterListEntryOrder(visionState, entry);
            final blocked = filterListEntryBlockReason(visionState, entry);
            rows.add(
              FilterListTile(
                key: filterListTileKey(entry),
                title: filterListEntryName(l10n, entry),
                selected: order != null,
                kind: isExclusiveFilterListEntry(entry)
                    ? FilterListTileKind.radio
                    : FilterListTileKind.check,
                orderNumber: order,
                disabledReason: blocked == VisionLayerBlockReason.layerLimit
                    ? l10n.filterListLimitReached(kMaxVisionLayers)
                    : null,
                focusNode: controller.rowFocusNode(entry),
                onTap: () {
                  toggleFilterListEntry(visionState, entry);
                  dismissWelcomeBannerOnUserChange(context);
                },
                onPointerActivated: onActivated,
                isExperimental:
                    kVisionFilterCatalogById[entry.catalogId]?.isExperimental ??
                        false,
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          );
        },
      ),
    ];

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}
