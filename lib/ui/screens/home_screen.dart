import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/sample_catalog.dart';
import '../../services/app_shortcuts.dart';
import '../../services/color_vision_compare.dart';
import '../../services/export_layers.dart';
import '../../services/filter_list_selection.dart';
import '../../services/image_source_state.dart';
import '../../services/loupe_window_controller.dart';
import '../../services/preview_selection.dart';
import '../../services/settings_service.dart';
import '../../services/vision_filter_state.dart';
import '../widgets/adjust_panel.dart';
import '../widgets/before_after_view.dart';
import '../widgets/color_vision_compare_view.dart';
import '../widgets/filter_browser.dart';
import '../widgets/filter_list_tile.dart';
import '../widgets/image_source_picker.dart';
import '../widgets/language_dialog.dart';
import '../widgets/layer_chip_strip.dart';
import '../widgets/welcome_banner.dart';
import '../widgets/window_mode_panel.dart';

/// これ以上の幅（dp）で 3 カラム（選ぶ / 見る / 調整）、未満で同じ順に縦に並べる（#72/#198）。
const double kWideLayoutBreakpoint = 1000;

/// 狭幅レイアウトの内容の最大幅。
const double _kNarrowContentMaxWidth = 800;

/// 狭幅でのプレビューカードの最大幅。プレビュー（正方形の 2 枚が横並び）の
/// 高さを抑え、800x700 でも最初の画面に収める。
const double _kNarrowPreviewMaxWidth = 560;

/// プレビュー画像（Before / After 各 1 枚の正方形）の一辺の下限（#130）。高さが足りなくても
/// これより小さくはしない（使い物にならない小ささになるより、縦にスクロールさせる）。
const double kMinPreviewPaneSide = 160;

/// プレビューカードのうち、画像以外が縦に使う高さ（dp、#130）。カード上端の余白 16、チップ帯
/// （#183。チップ 48 + スクロールバーの段 6 = 54。「2×2 で比較」も帯の右端に入る。「原画表示中」は画像の枠の中に重ねるので高さを足さない）、
/// 画像の見出し行 48（書き出しボタン）と余白、画像の下端から選択欄の下端まで（`ImageSourcePicker`。
/// サンプルのチップが 3 行ほど折り返す）、選択欄の下の余白 16 の合計。
/// 実フォントでの実測は日本語で約 318、英語（チップが長く折り返しが 1 行増える）で約 342
/// （帯の前の旧実測 324/348 から、廃止した見出し行 48 と余白 12 を引き、帯 54 を足した値）。
/// この値は実測に余裕（英語で約 12）を足した値で、実測の最大より大きくしてある。
/// 画像の一辺は「本体領域の高さ - この値」までに抑えて、狭くて低いウィンドウ（800x600）でも選択欄の
/// 下端が最初のビューポートに収まるようにする（UE_SCREENSHOTS の small-window の
/// expectPickerFits で確かめる）。
/// 実測を超えてチップが折り返す（文字サイズ拡大など）ときは、選択欄が下にはみ出し、スクロールで届く。
const double _kPreviewChromeHeight = 354;

/// ウィンドウ（本体領域）の高さ [viewportHeight] に収まる、プレビュー画像の一辺の上限（#130）。
/// 下限は [kMinPreviewPaneSide]。余裕のある高さでは画像の自然な大きさより大きい値になり、
/// 実際には効かない。
double previewPaneSideFor(double viewportHeight) =>
    (viewportHeight - _kPreviewChromeHeight)
        .floorToDouble()
        .clamp(kMinPreviewPaneSide, double.infinity);

/// 狭幅で一覧が使う高さ（一覧は内側でスクロールする）。
const double _kNarrowBrowserHeight = 560;

/// 「このアプリについて」に出す版の供給源。test は差し替える（#158）。
Future<String> Function() appVersionLoader =
    () async => (await PackageInfo.fromPlatform()).version;

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  VisionFilterState? _visionFilterStateForImageSource;

  /// 統合フィルタ一覧の検索語・カテゴリ・検索欄フォーカス（#72）。`/` で検索欄へ
  /// 移し、↑↓ で今見えている行を送るために、画面が保持する。ウェルカム
  /// バナーの「ほかの見え方を選ぶ」もここへフォーカスを移す。
  final FilterBrowserController _browser = FilterBrowserController();

  /// アプリ内ショートカット（`/` ↑↓ ←→ Esc、#63）の受け口となる FocusNode。
  /// 一覧の行をタップしたあとにフォーカスをここへ戻し、行（`InkResponse`）に
  /// フォーカスが残って ↑↓ ←→ が効かなくなるのを防ぐ。
  final FocusNode _shortcutFocus = FocusNode(debugLabel: 'homeShortcuts');

  /// 「2×2 で比較」（色覚 4 型の一覧比較、#84）を選んでいるか。切替は色覚カテゴリを
  /// 選んでいる間だけ出る。色覚以外を選んでいる間は Before / After を出すが、
  /// この値は保持する（色覚に戻ると、直前に選んだ表示に戻る）。
  bool _compareColorVision = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // （選択状態の保存は VisionFilterStore の責務で、この画面は関与しない。#60/#124）

    // #78: switch the preview's sample to the newly-selected filter's
    // recommendation whenever the selection changes (`ImageSourceState`
    // itself no-ops unless auto-follow is active and no user image is
    // loaded — see that class's doc). Subscribe once.
    final visionState = context.read<VisionFilterState>();
    if (!identical(visionState, _visionFilterStateForImageSource)) {
      _visionFilterStateForImageSource
          ?.removeListener(_followRecommendedSample);
      _visionFilterStateForImageSource = visionState;
      visionState.addListener(_followRecommendedSample);
    }
  }

  void _followRecommendedSample() {
    final visionState = _visionFilterStateForImageSource;
    if (visionState == null) return;
    context.read<ImageSourceState>().followRecommendedSample(
          recommendedSampleIdForFilter(visionState.focusedId),
        );
  }

  @override
  void dispose() {
    _visionFilterStateForImageSource?.removeListener(_followRecommendedSample);
    _browser.dispose();
    _shortcutFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        // キー配列非依存にするため物理キーではなく文字で判定する (#63)。
        const CharacterActivator('/'): const FocusFilterSearchIntent(),
        const SingleActivator(LogicalKeyboardKey.arrowUp):
            const CycleFilterIntent(forward: false),
        const SingleActivator(LogicalKeyboardKey.arrowDown):
            const CycleFilterIntent(forward: true),
        const SingleActivator(LogicalKeyboardKey.arrowLeft):
            const AdjustStrengthIntent(delta: -kKeyboardStrengthStep),
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            const AdjustStrengthIntent(delta: kKeyboardStrengthStep),
        const SingleActivator(LogicalKeyboardKey.escape):
            const ReleaseClickThroughIntent(),
        // Cmd+V（macOS）/ Ctrl+V: クリップボードの画像を貼り付ける (#97)。
        // 割り当てがプラットフォームで変わるので const マップには入れない。
        pasteShortcutActivator(): const PasteImageIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          // テキスト入力中だけ奪わない（`/` 自体が入力文字になる）。ボタン・チップ等の
          // クリック後（フォーカスが残る）でも検索欄へ移れるよう、↑↓・←→ より狭いガード
          // （isFocusOnTextInput 参照、#141）。
          FocusFilterSearchIntent:
              TextInputAwareCallbackAction<FocusFilterSearchIntent>(
            onInvoke: (_) {
              _browser.focusSearch();
              return null;
            },
          ),
          // ↑↓: 一覧の行の間でフォーカスだけを動かす（選択は変えない。足し引きは行の
          // Space/Enter、#120）。行にフォーカスがある間も受ける（ListTile の標準の移動だと、
          // 上限で無効の行や絞り込みの外へ出てしまうため）。ボタン・入力欄など行以外の
          // 操作部品の上では奪わない。
          //
          // 例外として、検索欄にフォーカスがある間の ↓ だけは奪い、今見えている先頭の行へ
          // フォーカスを移す（行の先頭での ↑ は検索欄へ戻る。#141）。
          CycleFilterIntent: _RowAwareCycleAction(
            isRowFocused: () => _browser.isRowFocused,
            isSearchDown: () => _browser.isSearchDownEnabled,
            onInvoke: (intent) {
              if (_browser.isSearchFocused) {
                _browser.focusFirstRow();
                return null;
              }
              // 行にフォーカスが無いときは、調整中の層の行から送る（先頭からではなく）。
              final focused = context.read<VisionFilterState>().focusedLayer;
              _browser.moveRowFocus(
                forward: intent.forward,
                from: focused == null ? null : filterListEntryForLayer(focused),
              );
              return null;
            },
          ),
          AdjustStrengthIntent:
              InteractiveFocusAwareCallbackAction<AdjustStrengthIntent>(
            onInvoke: (intent) {
              adjustPreviewStrength(
                context.read<VisionFilterState>(),
                intent.delta,
              );
              return null;
            },
          ),
          // テキスト入力にフォーカスがある間は奪わない（入力欄自身の貼り付けが
          // 優先。ボタン等では奪う。isFocusOnTextInput 参照、#97）。
          PasteImageIntent: TextInputAwareCallbackAction<PasteImageIntent>(
            onInvoke: (_) {
              unawaited(pasteUserImageFromClipboard(context));
              return null;
            },
          ),
          ReleaseClickThroughIntent: CallbackAction<ReleaseClickThroughIntent>(
            onInvoke: (_) {
              final loupeWindow = context.read<LoupeWindowController>();
              if (loupeWindow.clickThrough) {
                loupeWindow.setClickThrough(false);
              }
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          focusNode: _shortcutFocus,
          child: Scaffold(
            appBar: AppBar(
              title: Text(l10n.appTitle),
              actions: [
                if (!Platform.isAndroid) ...[
                  const _SwitchToLoupeButton(),
                  IconButton(
                    icon: const Icon(Icons.window_outlined),
                    onPressed: () => showWindowModeDialog(context),
                    tooltip: l10n.windowModeSectionTitle,
                  ),
                ],
                IconButton(
                  icon: const Icon(Icons.language),
                  onPressed: () => showLanguageDialog(context),
                  tooltip: l10n.languageSectionTitle,
                ),
                const _ThemeModeButton(),
                IconButton(
                  icon: const Icon(Icons.info_outline),
                  onPressed: () => _showAboutDialog(context),
                  tooltip: l10n.aboutTooltip,
                ),
              ],
            ),
            body: Column(
              children: [
                // クリックスルー ON の間だけ出る復帰方法の案内（#63, #72）。
                const ClickThroughRecoveryBanner(),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >= kWideLayoutBreakpoint
                            ? _buildWide(constraints.maxWidth,
                                previewPaneSideFor(constraints.maxHeight))
                            : _buildNarrow(
                                previewPaneSideFor(constraints.maxHeight)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 3 カラム（選ぶ / 見る / 調整）。Tab 順は左 → 中央 → 右（#45）。
  Widget _buildWide(double width, double maxPaneSide) {
    final leftWidth = (width * 0.24).clamp(280.0, 340.0);
    final rightWidth = (width * 0.27).clamp(300.0, 380.0);
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: leftWidth,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: _browserCard(),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: FocusTraversalGroup(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _previewCard(maxPaneSide),
                        WelcomeBanner(onChooseOtherView: _browser.focusSearch),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: rightWidth,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(3),
                child: FocusTraversalGroup(
                  child: const Card(
                    margin: EdgeInsets.zero,
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(16),
                      child: AdjustPanel(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 縦並び: 上から 選択 → プレビュー → 調整（#198）。3 カラムの左・中央・右と同じ順に
  /// 並べる（Tab 順・読み上げ順も同じ）。一覧は固定の高さで内側がスクロールし、その下の
  /// プレビューと調整へは画面のスクロールで届く。
  Widget _buildNarrow(double maxPaneSide) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _kNarrowContentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: _kNarrowBrowserHeight, child: _browserCard()),
              const SizedBox(height: 16),
              Center(
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: _kNarrowPreviewMaxWidth),
                  child: _previewCard(maxPaneSide),
                ),
              ),
              WelcomeBanner(onChooseOtherView: _browser.focusSearch),
              const SizedBox(height: 16),
              const Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: AdjustPanel(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 広幅の左カラム・狭幅の先頭で共通。一覧の行
  /// （`FilterListTile`）からの ←→ を受け口へ固定する走査方針を付ける（#84）。
  Widget _browserCard() => FocusTraversalGroup(
        policy: _ListExitToShortcutsPolicy(_shortcutFocus),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: FilterBrowser(
              controller: _browser,
              onActivated: _shortcutFocus.requestFocus,
            ),
          ),
        ),
      );

  /// 中央「見る」: Before / After とサンプル切替（#72）。描画対象は常に
  /// [VisionFilterState] の現在の選択（#60）。strength は [previewStrength] に
  /// 集約した判定に従う。[VisionFilterState.focusedVariantId] も渡し、色覚
  /// クイック選択のときは見出し・export の caption・ファイル名に -omaly の
  /// 名前を正しく出す。
  ///
  /// 層の集合に色覚層がある間は「2×2 で比較」の切替を出し、ON の間は
  /// Before / After の代わりに色覚 4 型の 2×2（[ColorVisionCompareView]、#84）を
  /// 出す。強さは色覚層の強度を 4 セル共通で使い、他の層（色覚より前の段）は先に 1 回だけ
  /// 適用した土台にする（#122、[colorVisionCompareInputOf]）。原画に戻すホットキー
  /// （bypass）は 2×2 にもそのまま効く（強度 0・土台なし）。
  Widget _previewCard(double maxPaneSide) {
    return Consumer2<VisionFilterState, ImageSourceState>(
      builder: (context, visionState, imageSourceState, _) {
        final l10n = AppLocalizations.of(context)!;
        // 「2×2 で比較」は、層の集合に色覚層があるときだけ出す（#122）。他の層を重ねていても
        // 出せて、そのとき 4 枚は「色覚以外の層を先に適用した画像」の上に色覚 4 型を 1 つずつ
        // 適用したもの。色覚層が無ければ切替も 2×2 も出ない（compareInput が null）。
        final compareInput = colorVisionCompareInputOf(visionState);
        final canCompare = compareInput != null;
        final comparing = canCompare && _compareColorVision;
        final strength = previewStrength(visionState);
        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 見出し行は廃止した（#183）: 下の画像の見出し（「元の画像」/ フィルタ名）と内容が重複し、
                // 48dp を食うため。「2×2 で比較」は帯の右端の固定枠へ移した（「原画表示中」は画像側に重ねる）。
                // 見出しの読み上げは、見えない 1dp の Semantics(header) で残す（高さは足さない）。
                // container: true で見出しを独立ノードにする（#194）: 付けないと Card の
                // 中身（画像の見出し・サンプル選択・ドロップ案内など）と 1 ノードにまとめられ、
                // 全体が見出しとして読まれてしまう。
                Stack(
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      width: 1,
                      height: 1,
                      child: Semantics(
                        header: true,
                        container: true,
                        // 2×2 の間は Before / After ではないので、見出しも実態に合わせる。
                        label: comparing
                            ? l10n.compareSectionTitle
                            : l10n.previewSectionTitle,
                      ),
                    ),
                    LayerChipStrip(
                      trailingLabel:
                          canCompare ? l10n.compareToggleLabel : null,
                      trailingBuilder: canCompare
                          ? (context, compact) => FilterChip(
                                // 文字が大きい・幅が狭いときは、アイコンだけ + tooltip にして
                                // 帯のチップの領域を潰さない（#183）。
                                label: compact
                                    ? Icon(
                                        Icons.compare,
                                        size: 20,
                                        semanticLabel: l10n.compareToggleLabel,
                                      )
                                    : Text(l10n.compareToggleLabel),
                                tooltip: l10n.compareToggleTooltip,
                                selected: _compareColorVision,
                                onSelected: (value) =>
                                    setState(() => _compareColorVision = value),
                              )
                          : null,
                    ),
                  ],
                ),
                ImageSourcePicker(
                  // 原画表示中のバッジは、表示側（After 画像・2×2 の右下のセル）が自分の画像の
                  // 枠の中に重ねる（#183）。
                  child: comparing
                      ? ColorVisionCompareView(
                          strength: compareInput.strength,
                          baseSteps: compareInput.baseSteps,
                          baseLayers: compareInput.baseLayers,
                          imageSource: imageSourceState.current,
                          bypassed: visionState.bypassed,
                        )
                      : BeforeAfterView(
                          bypassed: visionState.bypassed,
                          filter: visionState.build(),
                          filterId: visionState.selectedId,
                          strength: strength,
                          variantId: visionState.focusedVariantId,
                          // 層が複数のときだけ合成経路（#119）。1 層以下は従来の
                          // 単一フィルタ経路のまま。
                          steps: visionState.layers.length > 1
                              ? previewPipelineSteps(visionState)
                              : null,
                          // 複数層の見出し・HUD は名前の要約にする（#120）。
                          layerNames: visionState.layers.length > 1
                              ? [
                                  for (final layer in visionState.layers)
                                    visionLayerDisplayName(l10n, layer),
                                ]
                              : null,
                          layerIds: visionState.layers.length > 1
                              ? [
                                  for (final layer in visionState.layers)
                                    layer.id,
                                ]
                              : null,
                          // 書き出しは全層の値から作る（#121）。
                          exportLayers: visionState.layers.length > 1
                              ? exportLayersOf(visionState)
                              : null,
                          imageSource: imageSourceState.current,
                          maxPaneSide: maxPaneSide,
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showAboutDialog(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    // 版は pubspec.yaml の version を実行時に読む（ハードコードしない、#158）。
    // +build 番号は表示に含めない。
    // 取得に失敗しても About 自体は開く（版は空のまま）。
    String version = '';
    try {
      version = await appVersionLoader();
    } catch (_) {}
    if (!context.mounted) return;
    showAboutDialog(
      context: context,
      applicationName: l10n.appTitle,
      applicationVersion: version,
      applicationIcon: const Icon(Icons.accessibility_new, size: 48),
      children: [
        Text(l10n.aboutBody),
        const SizedBox(height: 16),
        Text(l10n.aboutPhases),
        const SizedBox(height: 16),
        Text(l10n.aboutLiveCaptureNote),
        const SizedBox(height: 16),
        Text(l10n.situationPresetAboutNote),
      ],
    );
  }
}

/// AppBar action that cycles the persisted theme mode (system → light → dark →
/// system) and shows the current mode's icon. Writes through to
/// [SettingsService] so the choice survives restarts (#17).
class _ThemeModeButton extends StatelessWidget {
  const _ThemeModeButton();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Consumer<SettingsService>(
      builder: (context, settings, _) {
        final (IconData icon, String label) = switch (settings.themeMode) {
          ThemeMode.system => (Icons.brightness_auto, l10n.themeTooltipSystem),
          ThemeMode.light => (Icons.light_mode, l10n.themeTooltipLight),
          ThemeMode.dark => (Icons.dark_mode, l10n.themeTooltipDark),
        };
        return IconButton(
          icon: Icon(icon),
          tooltip: l10n.themeTooltipHint(label),
          onPressed: () => settings.setThemeMode(_next(settings.themeMode)),
        );
      },
    );
  }

  ThemeMode _next(ThemeMode mode) => switch (mode) {
        ThemeMode.system => ThemeMode.light,
        ThemeMode.light => ThemeMode.dark,
        ThemeMode.dark => ThemeMode.system,
      };
}

/// ↑↓ の行移動（[CycleFilterIntent]）。[isFocusOnInteractiveControl] が true の間は
/// 無効（[InteractiveFocusAwareCallbackAction] と同じ）だが、フォーカスが一覧の行
/// （[FilterBrowserController.isRowFocused]）にあるときは例外として有効にする。
/// もう 1 つの例外が検索欄の ↓（#141）: 検索欄にフォーカスがあり、IME 変換中でなく、
/// フォーカスできる行があるときだけ有効にして先頭の行へ送る（[isSearchDown]）。
class _RowAwareCycleAction extends CallbackAction<CycleFilterIntent> {
  _RowAwareCycleAction({
    required this.isRowFocused,
    required this.isSearchDown,
    required super.onInvoke,
  });

  final bool Function() isRowFocused;

  /// 検索欄の ↓ を先頭行への移動として受けてよいか（#141）。
  final bool Function() isSearchDown;

  @override
  bool isEnabled(CycleFilterIntent intent) =>
      isRowFocused() ||
      (intent.forward && isSearchDown()) ||
      !isFocusOnInteractiveControl();
}

/// 「選ぶ」カード（広幅は左カラム、狭幅は先頭）用のフォーカス走査。標準（読み順）と同じだが、**一覧の行にフォーカスが
/// ある間の ←→ は、常に画面のショートカット受け口へ出る**（#84）。
///
/// 標準の方向フォーカス移動のままだと、行から → で出た先が「隣のカラムの、たまたま縦位置が
/// 重なるコントロール」になり、ウィンドウの高さや中央カラムの内容（色覚を選ぶと出る
/// 「2×2 で比較」の切替で見出しが少し高くなる、など）で変わる。そうなると、行を Enter で
/// 選んだあとの → → ←→ で強度に届くかどうかが偶然で決まる。ここで出先を固定すれば、
/// 1 回目の ←→ は強度を動かさず（行から出るだけ）、次の ←→ から必ず強度が動く。
/// 他カラムのコントロールへは Tab で入る。検索欄・カテゴリのチップなど行以外は標準のまま。
class _ListExitToShortcutsPolicy extends ReadingOrderTraversalPolicy {
  _ListExitToShortcutsPolicy(this._shortcutFocus);

  final FocusNode _shortcutFocus;

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final horizontal = direction == TraversalDirection.left ||
        direction == TraversalDirection.right;
    final onRow =
        currentNode.context?.findAncestorWidgetOfExactType<FilterListTile>() !=
            null;
    if (horizontal && onRow) {
      _shortcutFocus.requestFocus();
      return true;
    }
    return super.inDirection(currentNode, direction);
  }
}

/// AppBar action that switches to the loupe window mode (#205). The counterpart
/// of the loupe HUD's settings button (`hudOpenSettingsTooltip`), so the round
/// trip settings <-> loupe is one click each way. Disabled with the reason in
/// the tooltip when the live loupe is unavailable (#156/#180).
class _SwitchToLoupeButton extends StatelessWidget {
  const _SwitchToLoupeButton();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final loupeWindow = context.watch<LoupeWindowController>();
    final available = loupeWindow.loupeModeAvailable;
    return IconButton(
      // WindowModePanel の「ルーペ窓」セグメントと同じ Icons.search。FilterBrowser の
      // 検索欄と同じ虫眼鏡だが、AppBar 右端のボタンで tooltip が名前になるので紛れない。
      // HUD 側（設定へ戻るボタン）は Icons.settings_outlined で、入口と出口で絵柄が違う。
      icon: const Icon(Icons.search),
      onPressed: available ? () => loupeWindow.setAppMode(AppMode.loupe) : null,
      tooltip: available
          ? l10n.windowModeSwitchToLoupeTooltip
          : loupeUnavailableTooltip(l10n, loupeWindow.loupeUnavailableReason),
    );
  }
}
