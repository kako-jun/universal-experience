# Universal Experience

[![CI](https://github.com/kako-jun/universal-experience/actions/workflows/ci.yml/badge.svg)](https://github.com/kako-jun/universal-experience/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/kako-jun/universal-experience)](https://github.com/kako-jun/universal-experience/releases/latest) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<p>
  <a href="https://nostalgic.llll-ll.com"><img src="https://api.nostalgic.llll-ll.com/visit?action=increment&id=github-b09591d4&format=image&theme=github" alt="Visitors" align="middle"></a>
  <a href="https://nostalgic.llll-ll.com/yokoso"><img src="https://api.nostalgic.llll-ll.com/yokoso?action=get&id=github-b09591d4&format=image" alt="Welcome" align="middle"></a>
</p>

<p>
  <a href="https://idle-agent-hub.llll-ll.com/"><img src="https://idle-agent-hub.llll-ll.com/badge/orange.webp" width="160" alt="Help me out! (idle-agent-hub)"></a>
</p>

視覚（色覚・屈折・視野欠損など計 30 種）の見え方を、静止画の before / after で体験できるアクセシビリティ体験アプリ。聴覚のシミュレーションは未実装です（計画中）。

**「すべての感覚を、すべての人に。」**

## アプリの入手

[GitHub Releases](https://github.com/kako-jun/universal-experience/releases) から
OS に対応する配布物を選んでください。`vX.Y.Z` タグは、各 OS の release bundle を
検証してから同じ Release に公開します。

- **Windows x64**: `universal-experience-windows-x64.zip` を展開し、
  `universal_experience.exe` を起動します。DLL と `data/` は同じフォルダに保ちます。
- **macOS**: `universal-experience-macos.dmg` を開き、アプリを
  Applications へドラッグします。未署名です。
- **Linux x64**: `universal-experience-linux-x64.tar.gz` を展開し、
  `universal_experience` を起動します。`lib/` と `data/` は同じフォルダに保ちます。
- **Android 10+**: `universal-experience-android.apk`（arm64-v8a / armeabi-v7a / x86_64 を含む universal APK）を端末へダウンロードして
  インストールします。APK は Release workflow が release keystore で署名します。

## 現状できること／まだできないこと

- **できること**: サンプル画像または自分の画像に視覚フィルタ（30 種、最大 5 層の重ね掛け）を
  適用した **静止画の before / after** の確認、強度・パラメータ調整、PNG 書き出し。
  **Linux（X11 / XWayland）・Windows（10 バージョン 2004 以降）・macOS（13 以降）では、ルーペ窓で窓の下の画面に
  フィルタを掛けてライブで見られます**（Linux は画面の共有を xdg-desktop-portal で許可、Windows は
  許可ダイアログ無し、macOS はシステム設定の「画面収録」で許可。GPU シェーダのある 20 種。#180、#201、#3）。
- **まだできないこと**:
  - 聴覚障害のシミュレーション（音の加工・再生）は未実装です（#20）。
  - Android のライブ適用（ルーペ窓）は未実装で、ルーペ窓は選べません（#156）。
  - ルーペ窓では、GPU シェーダの無い 10 種（緑内障・白内障・飛蚊症・めまい など）は描かず、
    HUD に「静止画プレビューのみ」と出します。窓の真下で動く動画は、窓を動かすか
    「窓の下を撮り直す」まで止まって見えます。ルーペ窓を全画面にすると、映る絵全体が
    「撮り直す」まで静止画になります（Linux だけ。Wayland では自分の窓を除いて撮れないため。
    `docs/adr/2026-11-14-linux-live-capture-portal-pipewire.md`）。Windows は自分の窓を撮影から
    除外するので、窓の下の動画もライブで動きます（黄色い枠が出ることがあります。
    `docs/adr/2026-12-02-windows-live-capture-graphics-capture.md`）。macOS も自分のアプリを撮影から
    除外するので同じです（主ディスプレイだけ。`docs/adr/2026-12-02-macos-live-capture-screencapturekit.md`）。

### 初回起動の手順

- **macOS**: ダウンロードした dmg を開いてアプリを Applications へ移し、起動すると
  Apple の公証を受けていないため macOS の警告が出て開けません（文言は macOS のバージョンで異なります）。
  「システム設定 › プライバシーとセキュリティ」を開き、ブロックされたアプリの項目にある
  「このまま開く」を選び、もう一度起動してパスワードで確認してください（以降は通常どおり起動できます）。
- **Windows**: zip を展開して `universal_experience.exe` を起動すると SmartScreen の警告
  （「Windows によって PC が保護されました」）が出ることがあります。「詳細情報」を押し、
  「実行」を選んでください。
- **Linux**: タスクトレイとグローバルホットキーのために、実行時の共有ライブラリが必要です。
  Ubuntu 24.04 では `sudo apt-get install libgtk-3-0t64 libayatana-appindicator3-1 libkeybinder-3.0-0 libpipewire-0.3-0t64`
  （トレイ = ayatana appindicator、ホットキー = keybinder、ルーペ窓の画面キャプチャ = PipeWire。
  ビルド用の `-dev` パッケージは不要です）。
  無い環境ではトレイやホットキーが使えないか、起動しない可能性があります。
  Wayland セッションでは、ネイティブ Wayland だと描画されず操作できない環境（COSMIC など）があるため、
  自動で XWayland（X11 バックエンド）を優先して起動します（`GDK_BACKEND` の指定は不要）。ネイティブ
  Wayland で起動したいときは `UE_ALLOW_WAYLAND=1` を付けてください。
  配布物のビルド環境は GitHub Actions の `ubuntu-latest`（現在は Ubuntu 24.04）です。
  24.04 より前（22.04 以前など）の古い glibc の環境で動くかは未検証です。
- **Android**: APK を開いてインストールします。初回はフォトを選ぶ → フィルタを選ぶ →
  PNGを書き出す、の順で確認してください。書き出した PNG は
  `Pictures/Universal Experience` に保存されます。広域ストレージ権限は要求せず、
  ドラッグ&ドロップ・トレイ・グローバルホットキーは提供しません。

## 機能

### 色覚障害シミュレーション

- Protanopia（1型色覚・赤色盲）
- Deuteranopia（2型色覚・緑色盲）
- Tritanopia（3型色覚・青黄色盲）
- Achromatopsia（全色盲）
- Protanomaly / Deuteranomaly / Tritanomaly（各異常3色覚。錐体機能の部分低下）

色覚変換アルゴリズムの正本は別 crate
[`sensus-core`](https://crates.io/crates/sensus-core)（Rust）に一元化しており、
ue はそれを flutter_rust_bridge 経由で消費する薄いブリッジです（ue 側で LMS 等の
変換ロジックを再実装する方針は取りません）。フィルタの見え方は sensus の CPU
`apply()`（`lib/rendering/cpu_vision_renderer.dart`）で計算し、強度調整も可能です。
強度は**フィルタごとに個別記憶**します（色覚は -omaly と -opia を別々に。`VisionFilterState`、#57・#117）。まだ選んだ
ことのないタイプを選ぶと推奨強度（-opia / achromatopsia は 1.0、-omaly は
0.6）が初期値になり、フィルタを切り替えても切替前のタイプの強度は保持されます。

> 色覚 3 型（protanopia/deuteranopia/tritanopia）の中間 strength は、sensus 0.6 の
> Machado 2009 11 段 severity テーブルをグリッド間で区分線形補間した正本値と一致
> します。現行のプレビュー描画経路（sensus の CPU `apply()`、#85）は sensus-core の
> 公開関数をそのまま呼ぶため、この一致は自動的に保証されます。GPU 経路
> （`ShaderFilter`。ライブ画面キャプチャ向けに残置、現状 production 未使用）は
> sensus と別に Dart 側で行列を再現する必要があり、`rust/src/color_matrix_gen.rs`
> が sensus-core の公開関数から 11 グリッド点を汲み出して `tools/color_matrices.g.json`
> に書き出し、`tools/generate_color_matrices.dart` が `lib/rendering/
> color_matrices.g.dart`（Dart 定数）へ変換、`ShaderFilter.resolveSeverityMatrix()`
> が sensus と同じ補間式でグリッド間を解決します（#59）。手書きの行列値は持ちません。

> 旧バージョンは OS 全体へ system-wide フィルタを適用する独自プラグイン
> （`plugins/color_vision_filter`）と ue 内 LMS 実装を持っていましたが、
> sensus 一元化に伴い撤去しました。ライブ画面（他アプリ含む全画面）への
> 適用は、画面キャプチャ経路の実装後に対応予定です。

> before / after の比較プレビューは、sensus が公開する全 30 種すべてで実際に
> 描画できます（色覚のクイック選択・advanced カタログ・体験プリセットは、この
> 同じ 30 種への 3 つの選び方に過ぎません — 重複カウントではありません）。描画は sensus
> の CPU `apply()` 経由（#85）で、固定の正準サイズ（1024px）で描画してから
> 表示側で拡大縮小します。GPU シェーダは将来のライブ画面キャプチャ機能向けに
> 残してありますが、現状はどこからも呼ばれていません。プレビューの描画対象は
> `VisionFilterState` の現在の選択（色覚のクイック選択・advanced カタログ・
> 体験プリセットのいずれで選んでも一本化される）を唯一の正本にします（#60）。
> vertigo / bppv_rotation のような時間依存フィルタは、プレビューでは動きのない
> 静止フレームになります（その旨は注記します）。
>
> 選択状態は `VisionFilterState` の 1 系統です（#124）。色覚 7 種（-opia 4 + -omaly 3）も
> カタログ id（protanopia 等）と別名 id（protanomaly 等。対応する -opia と同じカタログ id に
> 写り、既定の強度 0.6 だけが違います。別名表は `lib/models/vision_filter_catalog.dart`）で
> 選ぶだけで、強度は他のフィルタと同じくキー（別名 id またはカタログ id）ごとの記憶（#57/#117）を
> 使います。-omaly（protanomaly 等）を選んだときは、見出し・export の caption・ファイル名にも
> -omaly の名前を正しく出します。

### 視覚 advanced フィルタ（sensus カタログ）

sensus が提供する**計 30 種**（上記の色覚型を含む。屈折／視野欠損／
光・透明度／前庭・めまい／眼精疲労 等）の視覚フィルタをカタログから
カテゴリ別に選択し、パラメータ・強度を調整できます。フィルタ定義の正本は
sensus-core であり、ue はカタログ（`lib/models/vision_filter_catalog.dart`）
から引きます。選択・パラメータ調整は `VisionFilterState` に反映され、
プレビューにもそのまま反映されます（#60）。

強度・パラメータは**フィルタごとに記憶**します（#77）。まだ選んだことのない
フィルタを選ぶと sensus の推奨強度（`recommended_strength()`。例:
tunnel_vision は 0.5）が初期値になり、フィルタを切り替えても切替前のフィルタの
値は保持されます。「推奨値に戻す」ボタンで強度・パラメータを推奨値・既定値へ
戻せます。

**複数のフィルタを重ねて適用できます**（最大 5 層。色覚は同時に 1 つ、適用順は症状の段で固定。#119・#120）。
一覧の行をチェックで足し引きすると、チェックした行に適用順の番号が付きます（クリックした順ではありません）。
プレビューの上に重ねているフィルタのチップが並び、チップを押すとそのフィルタが「調整中」になって、右の
調整パネルの強度・注意書きはその層のものを見せます（✕ で 1 層だけ、「フィルタをすべて解除」で全部を外せます）。
5 つに達すると未選択の行は選べなくなります（理由を行に表示。色覚の置き換えと体験プリセットは可能）。
「2×2 で比較」は色覚を含めて重ねていても使えます（下の「色覚 4 型の一覧比較（2×2）」）。PNG 書き出しも複数層で使えます（下の「画像エクスポート」）。
1 つだけ選ぶ場合の見た目と操作はこれまでどおりです。

**選んだフィルタ・強度・パラメータは再起動後も残ります**（#65）。前回終了時の
選択（色覚・advanced・体験プリセット）とフィルタごとの記憶が起動時に復元され、
保存値が壊れていたり、sensus 側でフィルタやパラメータが変わって範囲外・未知に
なっていても、その部分だけを既定値へ戻して起動します（起動は止まりません）。
タスクトレイの「高度なフィルタ」サブメニューからも、カテゴリ別にすべての
フィルタ（色覚 7 型 + advanced 30 種）を足し引きでき、重ねているものすべてに
チェックが付きます（チェック式。色覚の 4 つのクイック項目は排他で、別の型を選ぶと置き換わります）。
5 つに達すると未選択の項目は灰色になります（色覚の置き換えは可能）。
ウィンドウ内の選択とトレイは同じ状態を見ているので、どちらで選んでももう一方に反映されます。
「フィルタをすべて解除」と非常口ホットキー（全フィルタ停止を含む）は、重ねている全部を外します。フィルタの切替はクリックスルーなどのウィンドウ設定に
影響しません。

強度の上限付近に注意が要るフィルタでは、スライダに印と注記を出します（#66）。
例えば tunnel_vision は強さ 100% で視野のほぼすべてを失った、最も進行した段階を
表すため、80% の位置に印を付け、そこから先は「ほぼ真っ暗になるのは最も進行した
段階を再現しているためで、故障ではない」旨の警告に切り替わります。対象と閾値は
`lib/models/vision_filter_contract_notes.dart`、文言は ARB です。

受診喚起（早期受診が望ましい・即受診が必要 等）は sensus-core の
`Filter::urgency()` を唯一の正本にします（#76）。ue 独自の段階分類は持たず、
UI にも「緊急度：高」のような段階名は出しません。喚起がある場合は喚起文だけを
専用の注記ブロック（`ConsultNoticeBlock`）で表示し、条件付きで喚起が強まる
ケース（`urgency_escalation()`。例: 「反復・重症の発作なら受診を」）も
emergency/earlyConsultation の見出しに分けて併記します。喚起文からは診療科名
を出しません（めまい系フィルタは眼科の話ではないため）。末尾には「医学的な
診断ではない・医療監修を受けたものではない」旨と、根拠として
シミュレーションライブラリ sensus の公開資料（[Medical notes 節](https://github.com/kako-jun/sensus/blob/main/docs/overview.md#medical-notes-when-to-see-a-doctor)）
への参照を必ず添えます。この喚起の解決（`resolveConsultNotice`）と表示
ウィジェット（`ConsultNoticeBlock`）は、advanced フィルタのパネル・体験
プリセットのカード・PNG エクスポートの 3 か所で共有する唯一の経路です。

### 体験プリセット（複合症状）

複数の感覚にまたがる複合症状を、まとめて適用できるプリセットを用意しています。
左ペインの一番上の「体験プリセット」のドロップダウンから選ぶと、その下のフィルタ・強度・
パラメータがまとめて切り替わります（選んだ結果は、一覧のチェック・プレビュー・右ペインの
調整にそのまま出ます）。選択肢は sensus-core の `experiences()` をそのまま並べるので、
件数は固定ではありません（体験が増えればドロップダウンに増えます）。いまは次の 4 つです:

- メニエール病（meniere）
- 良性発作性頭位めまい症（BPPV）
- 前庭神経炎（vestibular neuritis）
- 迷路炎（labyrinthitis）

各プリセットは視覚フィルタを選択状態にし、強度・パラメータは常に sensus の
推奨値・既定値にして before/after プレビューに反映します（#60。強度は #77 で
「常に 1.0」から「常に推奨値」に変更）。受診喚起の注記も、advanced フィルタと
全く同じ解決経路・表示ウィジェット（`resolveConsultNotice` /
`ConsultNoticeBlock`）で表示します（#76）。escalation は体験の視覚フィルタ
（`Experience.vision`）から取得します。体験の説明・喚起文・escalation・免責文・
根拠 URL は、プリセットを選んだあと右ペイン（調整）に表示します。聴覚症状を含む体験
（メニエール病・迷路炎）には「聴覚症状も含む」注記を出しますが、
**音声再生は未実装**です。プリセットの選択は体験 id（`meniere` 等）で保持する
ため、メニエール病と迷路炎（どちらも内部的には同じ vertigo フィルタ）を同時に
選択中と誤表示することはありません。プリセットを選んだあとでフィルタを足し引きしたり強度を
変えたりすると、プリセットそのものではなくなるので、ドロップダウンの表示は「プリセットなし」に戻ります
（「プリセットなし」は表示だけで、選択肢にはありません。プリセットを外すには、フィルタ側を操作します）。
プリセットの名前で検索したときは、一覧に「上の体験プリセットから選べます」と案内が出ます。
プリセットの組み合わせ（どの視覚・聴覚フィルタが組になるか）の正本は
sensus-core の `experiences()` です。

### 画像エクスポート（PNG）

フィルタ適用後（after）の画像を、**症状名・強度・日付（ISO・`YYYY-MM-DD`）**
を焼き込んだ PNG として書き出せます。プレビューが描画できるフィルタ（sensus
全 30 種 + 原画表示）はすべてエクスポート可能です。複数のフィルタを重ねているときも
書き出せます（重ねた結果の 1 枚）。そのときは、画像に効いている層（強度が 0 より大きい層。
表示が「0%」になる強度も数えません）ごとに「症状名 + 強度」の行を適用順に並べ、受診喚起は層をまたいだ最大の緊急度と
併合した escalation を 1 つだけ焼き込みます。1 つだけ選ぶ場合の画像・ファイル名は従来と同じです。
強度 0 の層は画素に何も足さないので、症状の行・受診喚起・実験的の注記・ファイル名には数えません
（画像だけが共有されたとき、実際の見え方と食い違わないため）。ただし、表示強度（整数パーセント）が 0 の層しかない
とき（全層が強度 0、0.004 の層だけ、など。画像はほぼ原画のまま）は、従来どおり、フォーカス中の層の名前・強度・喚起でキャプションを作ります。

- **保存先**: ダウンロードフォルダ（実際の `~/Downloads`）。取得できない環境では
  ドキュメントフォルダ。macOS のサンドボックスでは `getDownloadsDirectory()` が
  コンテナ内 `Data/Downloads`（実 `~/Downloads` へのシンボリックリンク）を返すため、
  `macos/Runner/*.entitlements` の `com.apple.security.files.downloads.read-write`
  が無いとリンク先への書き込みが拒否される想定です（修正前の実機挙動は未検証）。
  表示・クリップボード・「フォルダで表示」に使うパスは、シンボリックリンクを
  解決した実パスです。
- **ファイル名**: `ue-<症状 id>-<強度>pct-<日付>_<時刻>.png`
  （例 `ue-protanopia-100pct-2026-06-23_140509.png`）。複数層のときは症状 id を適用順に
  `-` でつなぎ、強度は層ごとに違うので入れません（例 `ue-vertigo-myopia-protanopia-2026-10-01_140509.png`）。
  長くなるときは収まる分だけ残して `-plusN`（落とした層の数）で示します（症状 id 部分は 48 文字まで）。
  同名のファイルが既にあれば上書きせず `-2`, `-3` … と連番にします。
- 保存後は SnackBar に保存先のフルパスを出し、**「フォルダで表示」**でファイル
  マネージャを開けます（macOS は Finder で選択、Windows は Explorer で選択、
  Linux は含むフォルダを `xdg-open`）。クリップボードへのコピーは自動では行わず、
  **「パスをコピー」**を押したときだけフルパスをコピーします（#162）。
- **失敗時の通知**（#162）: 「保存先のフォルダが見つからない」「保存先に書き込めない」
  「ディスクの空き容量が足りない」「PNG 画像を作成できない」「その他」を別の文言で知らせます
  （日本語・英語）。保存先の問題（フォルダなし・書き込み不可・空き容量不足）のときは SnackBar の
  **「保存場所を選ぶ」** から保存ダイアログ（`file_selector` の `getSaveLocation`。macOS / Windows /
  Linux 対応）で場所を選び直して書き出せます。選んだ名前が `.png` で終わらなければ `.png` を足し、
  足した結果が既存ファイルと重なるときは上書きせず連番にします。
  常にダイアログを出す方式にはせず、既定の保存先へのワンクリック書き出しは維持します。
  macOS のサンドボックスでは保存ダイアログのため `user-selected.read-write` entitlement を付けています。

画像そのもののクリップボード書き込み・動画エクスポートは非対応です。

### 色覚 4 型の一覧比較（2×2）

色覚のフィルタ（1型2色覚・2型2色覚・3型2色覚・1色覚と、-omaly の各型、四色覚）を重ねている間だけ、
プレビューの見出しに **「2×2 で比較」** の切替が出ます。ON にすると、Before / After の代わりに、
**同じ画像・同じ強さ** で色覚 4 型（protanopia・deuteranopia・tritanopia・achromatopsia）を 2×2 に
並べます。見出しは「色覚 4 型の比較」に切り替わります。各セルに型名（日本語 / English）が付き、
強さは色覚層の強度（スライダー）を 4 セル共通で使います（描き直している間は、表示中の画像の強さのままです）。
実験的な四色覚は 4 型に含めません。色覚の層が無くなると（色覚以外のフィルタだけになると）切替は消えて
Before / After に戻ります。切替の状態は保持するので、色覚の層を外しても、付け直すとすぐ 2×2 に戻ります。

**ほかの症状を重ねているとき（#122）**: 色覚より前の層（近視・めまいなど、強度 0 の層を除く）を適用順に
1 回だけ重ねた画像を土台にして、その上に色覚 4 型を 1 枚ずつ適用します。4 セルは「その土台の画像 + 各型」と
画素が一致します。重ねた層の名前は 4 セルの上の注記に適用順で出ます。4 型に共通の強さは色覚の層の強度です。
色覚の強度を動かしたときは土台を描き直さず、層・強度・パラメータを変えたときだけ土台を描き直します。
色覚の強度が 0% のときも、切替は出たままで、単独で選んだときと同じく 4 セルとも色覚が効かない画像（土台のまま。土台が無ければ原画）を「0%」の表記で並べます。

- 原画との比較は、切替を OFF にして Before / After に戻るか、原画へ戻すホットキー（bypass）で行います。
- **書き出し**: 2×2 のまま 1 枚の PNG として書き出せます（保存先・ファイル名の規則は上と同じで、
  `ue-color-vision-compare-<強度>pct-<日付>_<時刻>.png`）。各セルに型名・強度・日付と
  「シミュレーション（近似）」の 1 文を焼き込みます。ほかの層を重ねているときは、各セルのキャプションに
  重ねた症状名（適用順）の行が加わり、ファイル名は `ue-color-vision-compare-<層の id を適用順に連結>-<日付>_<時刻>.png`
  （強度の % は入れない。長いときは 48 文字で切って `-plusN`。複数層の書き出しと同じ規則）になります。
- 描画は 1 枚ずつ選んだときと同じ経路（sensus の CPU `apply()`）を 4 回呼びます。判断の経緯は
  `docs/adr/2026-09-30-color-vision-2x2-compare.md`。

> すべての PNG に「シミュレーション（近似）」/ "Simulation (approximation)" の 1 文を
> 焼き込みます（受診喚起の有無にかかわらず常に。単体で共有されても実際の見え方と
> 誤解されないため、#80）。狭い画像でも省略せず、折り返して全文を描きます。
> 実験的なフィルタ（現状は四色覚）には、加えて「実験的な可視化」/
> "Experimental visualization" も焼き込みます。
>
> 受診喚起がある場合は、PNG にもプレビューと同じ喚起文・escalation の行
> （emergency/earlyConsultation の見出し付き）・免責文を焼き込みます（#76）。
> 焼き込む喚起は、実際に export した時点で描画されていたフィルタの
> urgency/escalation から決まります（色覚特性は urgency=none かつ escalation
> も無いため通常は焼き込まれません）。免責文は帯を圧迫しないよう、診断では
> ない旨と根拠の両方を 1 行に収めた短い形（例: "Not a diagnosis; not
> medically reviewed. Source: sensus Medical notes"）にしています（UI の
> 専用ブロックは、医療監修を受けていない旨を含む長い文言 + 参照 URL を
> 表示します）。

### プレビュー原画（サンプル画像集 / ユーザー画像）

before/after プレビューの原画は、内蔵のサンプル画像集（8 種）から選ぶか、
自分の画像を読み込んで試せます（#78）。

- **サンプル画像集**: 路線図（色で区別する複数路線）・凡例付きグラフ
  （赤・緑・青・橙の系列）・信号標識・文字の多い案内板（大小の文字）・
  食べ物や果物（熟した赤・未熟な緑など）・夜景（点光源。広いベタ白は
  置いていません）・奥行きのある風景（手前・中間・遠景）に、日本語の案内板
  （出口・駅・営業中の看板とのりば案内の表）を加えた 8 種類です。
  すべて `tools/generate_samples.dart`（手続き的生成。外部の画像素材は使いません）
  で作った PNG で、図形は自作・手続き生成、人物の顔は入れていません。文字は SIL OFL 1.1 の
  Noto Sans / Noto Sans JP から作ったビットマップフォント（`tools/fonts/`）で
  描いています。出典・ライセンス・生成方法は `assets/samples/README.md` と
  `tools/fonts/README.md` に記載します。奥行きのある風景だけは深度マップ
  （`depth_landscape_depth.png`）も同梱していますが、これは将来の
  depth_aware_blur 体験向けの素材で、現状のプレビューでは使いません
  （配線は Issue #98、`docs/ARCHITECTURE.md`「今後の拡張」参照）。
- **フィルタごとの既定サンプル**: フィルタを選ぶと、そのフィルタに相性の良い
  サンプルへ自動で切り替わります（例: 色覚 → 果物・グラフ・路線図、夜盲/
  starbursts → 夜景、屈折異常/視野欠損 → 案内板・奥行きのある風景）。対応表は
  `lib/models/sample_catalog.dart` の `kRecommendedSampleByFilterId`。
- 手動でサンプルを選ぶと、この自動切り替えは止まります。「おすすめに戻す」で
  自動追従を再開できます。**ユーザー画像を選んでいる間は、フィルタを切り替えても
  自動切り替えは働きません**（自分の画像を見ている最中に勝手に差し替わらない
  ようにするため）。
- **ユーザー画像**: ファイル選択（`file_selector`）・ドラッグ＆ドロップ
  （`desktop_drop`）・クリップボードからの貼り付け（`pasteboard`、下記）に対応します。縦横比を保ったまま正準サイズ（1024px 四方、
  #85）へレターボックス（余白を足して全体を収める。中央クロップはしません
  — 症状の効果はどこに写っているか分からないため、画像の一部を切り捨てない
  方針です）します。**画像は端末の外に送らず、ディスクにも保存しません**
  （デコードしてメモリ上の画像に変換するだけ）。
- **クリップボードからの貼り付け**（#97）: 画像をコピーしてから「貼り付け」
  ボタン、または **Cmd+V（macOS）/ Ctrl+V（Windows・Linux）** で、その画像をプレビューの
  原画にできます（ファイル選択と同じ経路で、上限 50MB・長辺 2048px に縮小して
  デコード）。ファイラで画像ファイル（PNG・JPEG・GIF・BMP・WebP）をコピーして
  貼り付けることもできます。クリップボードに画像が無い・大きすぎる・読めない形式
  （画像でないファイルやフォルダだけをコピーした場合を含む）のときは
  メッセージを出し、いま表示している画像は変えません。検索欄などテキスト入力に
  フォーカスがある間は Cmd/Ctrl+V を奪わず、入力欄自身の貼り付けを優先します。
- **初回起動の空状態**: 2 型 3 色覚（deuteranomaly）を推奨強度で選んだ状態
  から始まり、「ほかの見え方を選ぶ」「自分の画像で試す」の 2 つの行動を
  案内するバナーを 1 回だけ表示します（閉じると二度と出ません）。フィルタを選ぶ・外す
  （プリセット含む）か、原画を変える（サンプル切替・自分の画像）と、バナーは自動で閉じます
  （起動時の復元や初期選択では閉じません）。
- **検索中のカテゴリチップ**: 検索語があるあいだは一覧がカテゴリを無視して全体から探す
  ため、カテゴリのチップはどれも非選択（チェック・選択色なし。通常の非選択チップと同じ見た目）で表示します。検索語を消すと
  元のカテゴリ選択に戻り、チップを押すと検索語が消えてそのカテゴリを選びます。

### 描画が長引くとき・診断ログ

明るい画像に一部のフィルタ（特に starbursts）を掛けると、プレビューの描画に数十秒かかることが
あります（#185）。その間は止まって見えないよう、次のようにします。

- 1 回の描画が 0.5 秒を越えたら、適用後の画像の上に「描画中…」を出します。
- 重い組み合わせは、先に低解像度（512px）で描いて「描画中…（低解像度の仮表示）」として見せ、
  フル解像度（1024px）が描けたら差し替えます。仮表示の間は書き出しボタンを出しません。
- 描いた結果を最大 6 件（約 24 MiB）メモリに覚えておき、フィルタを付ける → 外す → 付けるのように
  同じ組み合わせへ戻ったときは描き直さずにすぐ見せます（ディスクには書きません。読み込んだ画像の分は、
  別の画像に替えたときに捨てます）。
- サンプルを切り替えたとき、元の画像は適用後の描画を待たずにすぐ替わります。

**診断ログ**: プレビューが固まったときに原因を辿れるよう、描画の失敗と、1 回の描画が 10 秒を越えて
終わらなかったこと（とその後の完了）を、端末の次のファイルに 1 行ずつ残します（リリース版でも有効）。

| OS | 置き場所 |
|---|---|
| Linux | `~/.local/share/com.example.universal_experience/logs/preview-diagnostics.log` |
| macOS | `~/Library/Containers/com.example.universalExperience/Data/Library/Application Support/com.example.universalExperience/logs/preview-diagnostics.log` |
| Windows | `%APPDATA%\com.example\universal_experience\logs\preview-diagnostics.log` |

- 中身は、時刻・出来事（`preview_failed` / `preview_stalled` / `preview_recovered` / `preview_error` /
  `app_start` / 原画比較の開始・解除 `bypass_on` / `bypass_off` / ホットキー「押している間だけ原画」の
  切り替えと keyUp `hotkey_hold_original`。押しっぱなしのキーリピートは書きません）・描画の段・フィルタの id・重ねている層の数・強度・サンプルの id
  （読み込んだ画像は `user`）・画像の寸法・かかった時間・例外の種類（型名）だけです。
  **ファイル名・パス・画像・例外のメッセージは書きません**。端末の外へ送ることもありません。
  例: `2026-11-14T10:51:53Z preview_stalled view=before_after stage=render elapsed_ms=10006 filter=myopia+starbursts steps=2 strength=0.40 sample=info_board size=1024`
- 256 KiB を越えたら `.1` に退避して新しく始めます（最大 2 ファイル）。
- 書かないようにするには、環境変数 `UE_PREVIEW_DIAGNOSTICS=0` を付けて起動します。
- ルーペ窓の段別の所要時間（`live_timing`。撮影の待ち・画像化・シェーダ段の件数・平均・最大 ms、1 秒ごとに 1 行）は、
  環境変数 `UE_LIVE_TIMING=1` を付けて起動したときだけ書きます（既定では書きません。#203）。
- 判断の記録: [`docs/adr/2026-11-14-preview-diagnostics-log.md`](docs/adr/2026-11-14-preview-diagnostics-log.md)

### 多言語（i18n）

UI は **日本語 / 英語** に対応しています（`flutter_localizations` + ARB）。
既定ではシステムのロケールに追従し、非対応ロケールでは英語へフォールバック
します。画面右上の地球儀ボタンから「自動 / 日本語 / English」を
選べ、選択は永続化されます。変更はフィルタ名・説明を含む画面全体とタスクトレイの
メニューにすぐ反映されます（「自動」のときは OS の言語変更にも追従）。
言語の追加手順と医学用語の訳の確認方針は
[`docs/ADDING_A_LANGUAGE.md`](docs/ADDING_A_LANGUAGE.md) を参照してください。

### アクセシビリティ

ue 自身の UI も、スクリーンリーダー・キーボード・低視力・高齢の人が使えることを目指しています。
スライダー・ドロップダウン・画像に読み上げの名前を付け、タップ領域 48dp・文字のコントラスト
（ライト/ダーク/ハイコントラスト）・Tab 順を機械検証し、OS の「視差効果を減らす」に従います。
項目ごとの現状・既知の制約・実機で確かめる項目は
[`docs/accessibility.md`](docs/accessibility.md) にまとめています。

### 起動モード・ホットキー

- **起動モード**: 設定窓（通常ウィンドウ・不透明、**起動既定**）とルーペ窓
  （透明・画面にかざして見るための窓）があります。画面右上の「起動モード」ボタン
  （ダイアログ）に最前面固定・クリックスルー・ホットキー一覧もあります。
  **ルーペ窓が使えるのは Linux（X11 / XWayland、xdg-desktop-portal の ScreenCast がある環境）と
  Windows 10 バージョン 2004（ビルド 19041）以降と macOS（13 以降）だけです**（#180、#201、#3）。Windows は許可の確認が
  出ず、窓も隠れません（自分の窓を撮影から除外するため）。macOS はシステム設定の「プライバシーとセキュリティ >
  画面収録」でこのアプリを許可する必要があり、未許可だとルーペ窓にしても設定窓に戻って理由を出します。許可したら
  アプリを開き直してください（主ディスプレイだけ撮ります）。以下の「画面の共有の確認」「窓が一瞬消える」は
  Linux の話です。
  Linux ではルーペ窓に切り替えると画面の共有の確認が出るので、映す画面を選びます（次回以降は省けることが
  あります）。窓が一瞬消えて窓の真下を撮り、そのあと窓の枠の向こうの画面がフィルタされて映ります。
  窓を動かすと追従します。共有を拒否した・共有が止まったときは設定窓に戻り、理由を出します。
  ほかの OS・ポータルの無い環境では選べず（ダイアログでは理由つきの無効表示、トレイも同様）、
  保存済みの設定でルーペ窓が指定されていても通常の設定窓で起動します（起動モードの保存値は消さず、
  クリックスルーの保存値は OFF に正規化されます、#156）。
  クリックスルーが ON の間は、復帰方法（フォーカス復帰・Esc・トレイ・ホットキー）が
  画面最上部に常に表示されます。
- **最前面固定・クリックスルー**: それぞれ独立したトグルです。クリックスルー
  を ON にすると下のアプリを直接操作できます。ルーペ窓モードでだけ ON にできるため、
  ルーペ窓が選べない間はクリックスルーも ON にできません（見えない下のアプリを操作する
  状態に入らないようにするため、#156）。ルーペ窓が使えるようになったあとは、
  トレイ・ホットキーが使えない環境でも、窓へフォーカスを戻して最初のキー入力（または Esc）で
  解除できます。設定窓モードでは ON にできません（UI 操作ができなくなるため）。
  Linux でクリックスルー中に下のアプリへ入力が通るかは、実機での確認が残っています。
- **グローバルホットキー**（ウィンドウが非アクティブでも効く。既定はすべて
  Ctrl+Alt+Shift + キー）:
  - **Ctrl+Alt+Shift+C**: クリックスルーの切替
  - **Ctrl+Alt+Shift+O**: 押している間だけ原画を表示（選択中のフィルタは
    変更しません）
  - **Ctrl+Alt+Shift+Esc**: 非常口 — 全フィルタ停止・クリックスルー解除・
    最前面解除・ウィンドウを表示/前面化を一括実行
  - **Ctrl+Alt+Shift+L**: ウィンドウの表示/非表示
- **アプリ内キー操作**（ウィンドウにフォーカスがある間だけ有効）:
  - **`/`**: 左カラムの検索欄（見え方を検索）にフォーカスを移す
    （#141。ボタンやチップをクリックした直後でも効く。奪わないのはテキスト入力のときだけ）
  - **`↑` / `↓`**: 一覧（色覚 7 型 + advanced 30 フィルタ。検索・カテゴリで絞っているときは
    見えている行だけ）の行フォーカスを移す。選択は変えない（複数重ねられるので、移動のたびに増減しない）。
    検索欄にフォーカスがあるときの `↓` は、今見えている先頭の行へフォーカスを移す（検索欄が空でも。
    フィルタの行が 0 件なら奪わず入力欄のまま。IME の変換中も奪わない）。先頭の行で `↑` を押すと検索欄へ戻る（#141）
  - **`Space` / `Enter`**（一覧の行にフォーカスがあるとき）: その行のフィルタを足す・外す
  - **`←` / `→`**: 調整中のフィルタ（プレビュー上のチップで切り替え）の強度を 5% 刻みで増減
  - **`Esc`**: クリックスルーを解除
  - **`Cmd+V`（macOS）/ `Ctrl+V`（Windows・Linux）**: クリップボードの画像をプレビューの原画として貼り付け
    （#97。他のキーと違い、ボタンやスライダーにフォーカスがあっても効く。奪わないのはテキスト入力のときだけ）

  テキスト入力・ボタン・スライダー・一覧の行などにフォーカスがある間は、`↑↓` `←→` は奪わず、その部品自身の操作を優先します。
  `/` はテキスト入力中だけ奪わず、ボタンなどにフォーカスがあっても効きます。検索欄の `↓` だけは例外で、先頭の行へ移ります（`←→` などその他のキーは入力欄のまま）。一覧の行にフォーカスがある間
  （キーボードで行を足し引きしたあとなど）は `↑↓` が隣の行への移動になります。その間の `←→` 1 回目は
  強度を変えず（広幅・狭幅とも）、フォーカスが行の外（画面のショートカット受け口。色覚を選んで「2×2 で比較」の切替が出て
  いても同じ）へ出て、次の `←→` から強度が動きます。切替・サンプル・スライダーなど他のカラムへは
  Tab で移れます。行をマウスで選んだ場合（体験プリセットをマウスで選んだ場合も）は最初から `←→` が効きます。
- **ルーペ窓 HUD**（#79。ルーペ窓モードのときだけ、窓の縁に出る小さな
  ツールバー）: 症状名・強度、ライブで描けない層の「静止画プレビューのみ」の注記（#180）、
  受診喚起アイコン（喚起があるときだけ表示。押すと
  免責文を含む全文をダイアログ表示）、原画比較ボタン（押している間だけ原画と
  比較。#63 の bypass を共有）、窓の下を撮り直すボタン（#180）、設定を開くボタン。全画面では自動的に隠れ、
  窓の縁にマウスを近づけると再表示する。詳細は `docs/ARCHITECTURE.md`
  「ルーペ窓 HUD」参照。

### 計画中

- **聴覚障害シミュレーションの音声再生** — 聴覚フィルタの型（14 種）は
  sensus から FRB で公開済みだが、実際に音を加工・再生する経路は未実装
- **ライブ画面キャプチャの他 OS 展開** — Linux（#180）・Windows（#201）・macOS（#3）は実装済み
  （macOS の実機確認は残る）。Android（#4）は未実装（Issue #1）。対象アプリを
  指定して自動追従させるモードの設計判断は
  `docs/adr/2026-09-26-loupe-as-single-render-unit.md` 参照。HUD（#79）は窓ごと
  キャプチャの控えから除外されるので、Linux では撮り込まない（Windows・macOS は窓ごと撮影から除外）
- **depth_aware_blur の配線**（Issue #98） — `depth_landscape` サンプルの深度マップは
  素材として同梱済みだが、sensus 側の depth_aware_blur 自体が未公開のため
  プレビューでは使っていない

## やらないこと（非目標）

- ue は診断・スクリーニング・色覚検査を行いません（受診喚起（体験プリセット・
  advanced フィルタのどちらも）は一般的な案内であり、診断ではありません。
  UI にもその旨を明記します、#76）。
- 色の補正（Daltonization）は、現時点ではしません（シミュレーション専用です）。
- 画像や画面を端末の外に送りません。テレメトリも持ちません。ユーザー画像
  （#78）もディスクに保存せず、メモリ上のデコード結果だけを扱います。
- 動画のエクスポートはしません。
- 運動障害と認知障害は、sensus に正本ができるまで扱いません。

## 対応プラットフォーム

現行で対応（ランナーが存在し、ビルド・実行できる）:

- macOS 13+（deployment target 13.0。Flutter の native assets が macOS 13 を要求する）
- Linux x64（GTK 3 ベース。配布物は GitHub Actions の `ubuntu-latest` = 現在 Ubuntu 24.04 でビルド。それより古い glibc での動作は未検証）
- Windows 10/11 x64（GitHub Releases で配布。実機の操作確認は未完了）
- Android 10+（GitHub Releases の署名済みuniversal APK: arm64-v8a / armeabi-v7a / x86_64。画像入力は端末の
  フォト/ドキュメントピッカー、PNG書き出しは Pictures/Universal Experience）

※ iOS は技術的制約により非対応（`docs/adr/2025-11-17-no-ios-support.md`）

※ Linux ではタスクトレイ・グローバルホットキーに追加の system パッケージが要ります
（`docs/GETTING_STARTED.md` の Linux 開発要件を参照）。

Windows の実機確認には GitHub Releases の `universal-experience-windows-x64.zip` を
展開し、フォルダ全体を保ったまま `universal_experience.exe` を起動します。
画面表示・フィルタ選択・サンプル切替・トレイ・ホットキー・クリップボード・PNG書き出しは
実機での確認が残っています。アプリは未署名で、インストーラ形式ではありません。

Android は Release の `universal-experience-android.apk` をダウンロードしてインストールします。
初回はフォトを選ぶ → フィルタを選ぶ → PNGを書き出す、の順で確認してください。
書き出したPNGは端末の `Pictures/Universal Experience` に現れます。アプリは広域ストレージ
権限を要求せず、ドラッグ&ドロップ・トレイ・グローバルホットキーはAndroidでは提供しません。
ハードウェアキーボードからの貼り付けは利用できます。

## セットアップ

```bash
git clone https://github.com/kako-jun/universal-experience.git
cd universal-experience
# pubspec.yaml の environment.flutter と同じ Flutter SDK を使う
flutter pub get
flutter run
```

Rust は `rust/` の `cargo test` / clippy、flutter_rust_bridge の codegen に加え、
`flutter run` / `flutter build macos` / `flutter build linux` でのビルドにも
必要です（`rust_builder/` の cargokit 統合が同梱まで自動で行う、#55。詳細は
`docs/GETTING_STARTED.md`）。

`flutter pub get` は `pubspec.lock` に固定したバージョン（`file_selector`/
`desktop_drop`/`pasteboard` 等のネイティブ実装込み）を前提にしています。`pubspec.lock`
を消して解決し直すと、意図しないメジャーバージョンの差分（プラットフォーム
実装の挙動差など）を踏む可能性があります。

## 技術スタック

- Flutter 3.41.4（`pubspec.yaml` の `environment.flutter` がローカル開発と CI の
  唯一の定義元。更新手順は `docs/GETTING_STARTED.md`）
- Provider (状態管理)
- Material Design 3（色は `colorScheme` のロールのみ。OS のハイコントラスト設定に追従するテーマあり。
  UI 設計原則は [`DESIGN.md`](DESIGN.md)）
- 多言語化は `flutter_localizations` + ARB（`lib/l10n/app_en.arb` / `app_ja.arb`、ja/en）
- 色覚・複合症状のアルゴリズム正本は [`sensus-core`](https://crates.io/crates/sensus-core)（Rust crate）。
  ue は flutter_rust_bridge 経由で消費（フィルタ・`experiences()` 等。詳細は `docs/sensus-integration.md`）

## 社会の支え

このアプリを必要とする人の背景には、社会の支えがあります。関心があれば、次を見てください。

- [交通遺児育英会](https://www.kotsuiji.com/donation)：交通事故で親を亡くした子どもたちの修学を支える公益財団法人です。
- [交通遺児等育成基金](https://kotsuiji.or.jp/donation.html)：交通遺児と、交通事故で重い障害を負った人の子どもを支える公益財団法人です。
- [日本骨髄バンク](https://www.jmdp.or.jp/reg/)：骨髄を提供するドナー登録の案内です（[寄付](https://www.jmdp.or.jp/help_us/)も受け付けています）。登録の条件は公式ページで確認してください。
- [日本赤十字社の献血案内](https://www.jrc.or.jp/donation/)：日本赤十字社のウェブサイトへのリンクです。
- [このツールの作者への寄付](https://github.com/sponsors/kako-jun)（GitHub Sponsors）

## ドキュメント

- [はじめに](docs/GETTING_STARTED.md)
- [アーキテクチャ](docs/ARCHITECTURE.md)
- [色覚アルゴリズム](docs/COLOR_ALGORITHM.md)
- [プラットフォーム API](docs/PLATFORM_APIS.md)
- [アクセシビリティ](docs/accessibility.md)
- [言語の追加](docs/ADDING_A_LANGUAGE.md)
- [ADR](docs/adr/README.md)
- [変更履歴](CHANGELOG.md)

## コントリビューション

Issue とプルリクエストを歓迎します。コントリビューションは MIT License の下で提供されます。

## 作者

kako-jun

- https://llll-ll.com
- https://github.com/kako-jun

## ライセンス

[MIT](LICENSE)

第三者の素材（コード・フォント・画像・データ）には、それぞれのライセンスが適用されます。

> サンプル画像（`assets/samples/`）の文字は、SIL Open Font License 1.1 のフォント
> （Noto Sans / Noto Sans JP）で描いています。出典・著作権表示・ライセンス全文は
> [`tools/fonts/README.md`](tools/fonts/README.md) を参照してください。

> `rust_builder/LICENSE` は podspec が参照するための複製です（CocoaPods はパッケージ外の
> ファイルを解決できないため）。ライセンス本文を変えるときは両方を揃えてください（`test/license_files_test.dart` が
> 一致を検査します）。
