# Architecture Decision Records (ADR)

Universal Experience（ue）の主要な設計判断を記録する正本ディレクトリ。

これまで設計判断は Issue / commit / 各 docs に散在していた。本ディレクトリは
それらを ADR として一元化し、「なぜそう決めたか・何を捨てたか」を後から辿れる
ようにする（Issue #33）。

## 命名規約

- ファイル名: `YYYY-MM-DD-<topic>.md`
  - 日付は **その決定が成された時期**（Issue / commit / docs から特定できる場合）。
    特定できない場合は ADR 正式化日 `2026-06-21` を使う。
    （現行 ADR は全件で決定日を commit/Issue から特定できたため、このフォールバックは未使用。）
  - `<topic>` は短い英小文字スラッグ（ハイフン区切り）。
- 各 ADR は冒頭に「**決定日**（判断が成された時期）」と「**記録日**（ADR 化した日）」を
  両方明記する。日付特定の根拠が薄い場合はその旨を本文に書く。

## ADR の構成

各 ADR は次の節を持つ:

1. **タイトル**
2. **ステータス**（Accepted / Superseded / Deprecated 等）
3. **文脈（問題）** — 何を解決しようとしたか
4. **決定** — 何を選んだか
5. **代替案** — 検討して採らなかった選択肢
6. **根拠** — なぜその決定にしたか
7. **結果・トレードオフ** — 決定がもたらした影響・残課題
8. **関連 Issue・PR・docs** — 出典

> 注: 本リポジトリのドクトリン guideline はリポジトリ外で管理しているため、ue には
> `docs/guidelines/` を置かない。ADR はそれとは別物として `docs/adr/` に置く。

## 一覧

| ファイル | タイトル | 決定日 | ステータス |
|---|---|---|---|
| [2026-12-02-situation-composite-presets.md](2026-12-02-situation-composite-presets.md) | プリセットを「状況別の複合プリセット」に作り直す（定義表 + 複数層の選択、#208） | 2026-12-02 | Accepted |
| [2026-12-02-macos-live-capture-screencapturekit.md](2026-12-02-macos-live-capture-screencapturekit.md) | macOS のライブキャプチャは ScreenCaptureKit で撮り、自分のアプリは撮影から除外する | 2026-12-02 | Accepted |
| [2026-12-02-windows-live-capture-graphics-capture.md](2026-12-02-windows-live-capture-graphics-capture.md) | Windows のライブキャプチャは Windows.Graphics.Capture で撮り、自分の窓は撮影から除外する | 2026-12-02 | Accepted |
| [2026-12-02-loupe-raw-first-async-filter.md](2026-12-02-loupe-raw-first-async-filter.md) | ルーペ窓のライブ描画は素を先に描き、フィルタは非同期・最新優先で後から差し替える（#203） | 2026-12-02 | Accepted |
| [2026-11-14-linux-live-capture-portal-pipewire.md](2026-11-14-linux-live-capture-portal-pipewire.md) | Linux のライブキャプチャは portal + PipeWire をランナーの C++ で受け、窓の下は「控え」で映す | 2026-11-14 | Accepted |
| [2026-11-14-prefer-xwayland-on-linux-wayland.md](2026-11-14-prefer-xwayland-on-linux-wayland.md) | Linux の Wayland セッションでは XWayland (X11 バックエンド) を優先する | 2026-11-14 | Accepted |
| [2026-11-14-preview-provisional-render-and-cache.md](2026-11-14-preview-provisional-render-and-cache.md) | 重いプレビュー描画は低解像度で先に見せ、描いた結果をメモリに覚える | 2026-11-14 | Accepted |
| [2026-11-14-preview-diagnostics-log.md](2026-11-14-preview-diagnostics-log.md) | プレビュー描画の診断ログを、リリースでも利用者の端末へ書く | 2026-11-14 | Accepted |
| [2026-10-13-windows-support-and-releases-distribution.md](2026-10-13-windows-support-and-releases-distribution.md) | Windows を対応 OS に加え、配布は GitHub Releases の未署名アーカイブにする | 2026-10-13 | Accepted |
| [2026-10-13-release-gate-and-version-source.md](2026-10-13-release-gate-and-version-source.md) | リリースの CI 関門と版の正本（pubspec.yaml） | 2026-10-13 | Accepted |
| [2026-09-30-multi-select-filter-state-model.md](2026-09-30-multi-select-filter-state-model.md) | 状態モデルを「順序つきレイヤー列」の 1 系統に統一し、複数症状の同時適用を sensus の Pipeline で合成する | 2026-09-30 | Accepted（#117〜#124 実装済み・#125 は sensus の標準順序 API 待ち） |
| [2026-09-30-color-vision-2x2-compare.md](2026-09-30-color-vision-2x2-compare.md) | 色覚 4 型の一覧比較（2×2）は Before / After の代わりに中央カラムへ出し、既存の描画・書き出しの経路を再利用する | 2026-09-30 | Accepted |
| [2026-09-30-filter-selection-persistence-and-tray-submenu.md](2026-09-30-filter-selection-persistence-and-tray-submenu.md) | フィルタ選択は版つき JSON で永続化し、トレイは統合一覧をカテゴリ別サブメニューで出す | 2026-09-30 | Accepted |
| [2026-09-30-clipboard-image-paste.md](2026-09-30-clipboard-image-paste.md) | クリップボードの画像貼り付けに `pasteboard` を使う | 2026-09-30 | Accepted |
| [2026-09-30-language-picker-endonyms-and-single-resolution.md](2026-09-30-language-picker-endonyms-and-single-resolution.md) | 言語ピッカーは自称名で並べ、言語の解決を 1 つの関数に一本化する | 2026-09-30 | Accepted |
| [2026-09-30-export-png-to-downloads.md](2026-09-30-export-png-to-downloads.md) | PNG エクスポートは保存ダイアログを使わず Downloads へ直接保存する | 2026-09-30 | Accepted |
| [2026-09-30-home-screen-unified-list-and-three-columns.md](2026-09-30-home-screen-unified-list-and-three-columns.md) | 主画面を「統合一覧 + 3 カラム（広幅）/ 縦積み（狭幅）」にする | 2026-09-30 | Accepted |
| [2026-09-26-loupe-as-single-render-unit.md](2026-09-26-loupe-as-single-render-unit.md) | ルーペ窓を唯一の描画単位にする（対象アプリ指定は自動配置モード） | 2026-09-26 | Accepted |
| [2026-05-31-sensus-core-consolidation.md](2026-05-31-sensus-core-consolidation.md) | sensus-core への色変換一元化（plugin/simulator 撤去） | 2026-05-31 | Accepted |
| [2026-05-31-flutter-rust-split.md](2026-05-31-flutter-rust-split.md) | Flutter + Rust の分割 | 2026-05-31 | Accepted |
| [2026-05-31-buildtime-impellerc-conversion.md](2026-05-31-buildtime-impellerc-conversion.md) | ビルド時 impellerc 変換（FragmentProgram） | 2026-05-31 | Accepted |
| [2025-11-17-state-management-provider.md](2025-11-17-state-management-provider.md) | 状態管理に Provider を採用 | 2025-11-17 | Accepted |
| [2025-11-17-no-ios-support.md](2025-11-17-no-ios-support.md) | iOS 非対応 | 2025-11-17 | Accepted |

## 関連ドキュメント

- `docs/sensus-integration.md` — sensus 連携・シェーダ方言・impellerc 変換の詳細
  （impellerc / sensus 一元化 ADR の主素材）
- `docs/ARCHITECTURE.md` — レイヤー構造（#13 で撤去された system-wide 機構の
  歴史的記述を含む）
- `docs/COLOR_ALGORITHM.md` — 色アルゴリズム（#13 以前の ue 内 LMS 実装の歴史的記録）
- `docs/PLATFORM_APIS.md` — プラットフォーム別 API 調査（system-wide 適用の歴史的記録）
- `CLAUDE.md`「設計判断」節 — Flutter 採用 / Provider 選定 / iOS 非対応の元記述
