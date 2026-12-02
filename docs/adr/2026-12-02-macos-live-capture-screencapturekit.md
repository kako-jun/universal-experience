# ADR: macOS のライブキャプチャは ScreenCaptureKit で撮り、自分のアプリは撮影から除外する

- **決定日**: 2026-12-02（Issue #3）
- **記録日**: 2026-12-02
- **ステータス**: Accepted

## 文脈（問題）

ルーペ窓のライブ描画（#180）は Linux（`docs/adr/2026-11-14-linux-live-capture-portal-pipewire.md`）と
Windows（`docs/adr/2026-12-02-windows-live-capture-graphics-capture.md`）に実装済み。描画側
（`live_filter_renderer` / `shader_filter` / `LiveLoupeSession`）は OS 非依存なので、macOS に足りないのは
ネイティブの撮影・権限と Dart の分岐だけ。macOS は Windows と同じく、自分の窓の絶対位置が分かり、
撮影から自分を除外できる。違うのは、許可が「画面収録」の権限（TCC）である点。

## 決定

1. **撮影は ScreenCaptureKit（macOS 12.3 以降）**（`macos/Runner/ScreenCapture/`、Swift）。主ディスプレイ
   （`CGMainDisplayID()`）の `SCContentFilter` から `SCStream` を作り、BGRA で受ける（最大 60fps、カーソルは写さない）。
   Dart とは Linux・Windows と同じ MethodChannel `universal_experience/live_capture`（`probe` / `start` /
   `stop` / `setHidden` / `frameSequence` / `readFrame` / `stopped`。引数・応答・フレーム形式・間引きも同じ）。
2. **自分のアプリは `SCContentFilter(display:excludingApplications:exceptingWindows:)` で丸ごと撮影から除外する**。
   窓ごとの除外にしないのは、後から出る窓（ダイアログ等）も自動で除外されるため。除外された窓の位置には窓の下の
   画面が写るので、**窓を隠す priming は要らない**（`needsBackdropPriming` は macOS も false）。
3. **フレームは最新の `CVPixelBuffer` を 1 枚だけ保持し、`readFrame` が窓の描画域だけを CPU で切り出す**
   （BGRA → RGBA・A=255、2560x1440 超は Windows・Linux と同じ整数 step で間引く）。画像の無い idle / blank
   フレームは捨てる（`SCFrameStatus.complete` だけ使う）。
4. **責務は 1 ファイル 1 つに分ける**: `ScreenCapturePlugin`（チャネルの受け口・状態）、`ScreenCaptureStreamer`
   （SCStream）、`FrameStore`（最新フレームと番号、ロック）、`FrameCropper`（切り出し・間引き）、
   `WindowRectConverter`（窓の矩形 → フレームのピクセル。純粋関数）、`ScreenCapturePermission`（権限）。
5. **座標**: Flutter ビューの矩形を `NSWindow.convertToScreen` で Cocoa のスクリーン座標（ポイント・原点は左下）にし、
   主ディスプレイの枠で相対化して**縦を反転**（左上原点）、**拡大率は実際に届いたフレームの大きさ ÷ ディスプレイの
   ポイント幅**で求める（Retina の 2 倍も、拡大率の設定も同じ式。`backingScaleFactor` は撮影の解像度を決めるときだけ使う）。
   窓が画面の端からはみ出すときは画面と交差する部分だけを返し、Dart が窓全体へ伸ばす（Linux・Windows と同じ）。
6. **権限は `CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess`**。`probe` は権限を問わず
   available を返す（起動のたびにダイアログを出さない）。`start` で未許可なら `CGRequestScreenCaptureAccess` を呼び
   （初回はシステムのダイアログが出る）、`error: permissionRequired` を返す。Dart は
   `LiveCaptureError.denied` として（専用の列挙値は足さず、`liveCaptureErrorDenied` の文言が画面収録へ案内する）設定窓へ戻し、「システム設定 > プライバシーとセキュリティ >
   画面収録」で許可してアプリを開き直すよう案内する（許可しても、撮れるのはアプリの再起動後になることが多い）。
   Info.plist に `NSScreenCaptureUsageDescription` を入れる。
7. **サンドボックス**: ScreenCaptureKit は権限（TCC）で制御され、追加の entitlement は要らない前提で、
   `DebugProfile` / `Release` の entitlements は変えない（実機の許可ダイアログ後の動作は未確認。必要と分かれば足す）。
8. **macOS 12.3 未満**: 配備ターゲット（13.0）が 12.3 以上なので、アプリ自体が起動しない。runtime の版チェック・
   専用の「使えない理由」は作らない。
9. **ストリームが途中で止まったとき**（`didStopWithError`、許可の取り消し・ディスプレイの取り外し等）は `stopped` を
   Dart へ送り、設定窓へ戻す。

10. **古い撮影の `stopped` / 遅れたフレームを捨てる**: `start` / `stop` のたびに世代を進め、`stopped` の通知は
    撮影を始めたときの世代と一致するときだけ Dart へ送る（古いストリームの `didStopWithError` が、あとから始めた
    撮影を止めない）。`FrameStore` は撮影（`ScreenCaptureStreamer`）ごとに作り、停止後に遅れて届いたフレームが次の
    撮影へ混ざらない。
11. **自分のアプリを除外できないときは失敗**: 共有可能なアプリ一覧に自分が無い（`myApps` が空）まま進むと窓が写り込み
    フィードバックするので `failed` にする。起動直後は窓がまだ画面に出ておらず一時的に空になりうるため、
    `onScreenWindowsOnly: false` で取り、それでも空なら 0.3 秒待って 1 度だけ取り直す。
12. **`readFrame` の送信済み判定**: 番号も矩形も前回送ったものと同じなら null。送った値は切り出しに成功したときだけ
    更新し、撮影を止めたときに戻す（Windows 版 `ReadFrame` と同じ条件。macOS には張り替えが無いので、矩形が変わらず
    番号だけ進む場合は通常どおり送る）。
13. **純粋関数の単体テスト**: `WindowRectConverter` と `FrameCropper` は `macos/RunnerTests/ScreenCaptureTests.swift`
    （XCTest。Retina の拡大・縦反転・端の丸め・はみ出しの切り詰め・間引き・BGRA→RGBA）。

## 代替案

- **Texture 方式**（Flutter の外部テクスチャで映す）: 描画側が OS 非依存の RGBA 受け取りで統一済み。Windows 版と
  同じ「窓の矩形だけ RGBA で Dart へ」に揃える方が差分が小さい。
- **`CGWindowListCreateImage`**: macOS 14 で非推奨、15 で使えなくなる流れ。採らない。
- **窓を隠す priming**: 窓を撮影から除外できるので不要。
- **Rust 側で撮る**: Linux・Windows と同じ理由（`rust/` の責務はアルゴリズムの橋）で採らない。

## 結果・トレードオフ

- 窓の下の動画もライブで動く。ルーペ窓を全画面にしても映る。
- 第 1 弾は**主ディスプレイだけ**。窓が別のディスプレイへ出ると、`readFrame` は主ディスプレイと交差しない間
  null を返し、Dart は直前のフレームを出し続ける（複数ディスプレイへの張り替えは Windows 版にあるが未実装）。
- 解像度・拡大率が撮影の途中で変わっても張り替えない（変化で止まれば `stopped` で設定窓へ戻る）。
- 最新フレームを 1 枚保持するので `queueDepth` を 4 にしている（SCK のバッファプールを枯らさないため）。
- メニューバーの録画インジケータ（紫の点）が出る。macOS が出すもので消せない。
- 画面収録を禁じる保護（DRM 等）の窓は黒く写る。

## 実機での確認状況

確認できたこと（権限の承認なし）:
- サンドボックス ON（entitlements は無変更）のまま `flutter build macos --debug` が通り、アプリが起動して落ちない。
- XCTest（`RunnerTests/ScreenCaptureTests`）で座標変換・切り出しの純粋関数が通る。

未確認（人手待ち）。次の手順で確認する:
1. `UE_CAPTURE_DIAG=1 build/macos/Build/Products/Debug/universal_experience.app/Contents/MacOS/universal_experience` で起動する。
2. 設定窓の「ルーペ窓にする」を押す。初回は画面収録の許可ダイアログが出る → 未許可のまま閉じると設定窓へ戻り、
   画面収録へ案内する文言が出る（`start` が `permissionRequired` を返す）。
3. システム設定 > プライバシーとセキュリティ > 画面収録 でこのアプリを許可し、**アプリを開き直す**。
4. もう一度ルーペ窓にして、窓の下の画面がフィルタ付きでライブに映る・窓をドラッグして追従する・
   画面端へはみ出させても位置がずれない・Retina（拡大率の設定違い）でも合うことを目視する。
   `[ue-capture] crop` のログで切り出しの所要時間を見る。
5. サンドボックス ON のままで `SCShareableContent` / `SCStream` が許可後に動くか（追加の entitlement が要らないか）は
   この手順 4 で初めて分かる。動かなければ entitlements を見直す。

## 関連 Issue・PR・docs

- Issue #3（本決定）、#180、#201、#1
- `docs/adr/2026-11-14-linux-live-capture-portal-pipewire.md`、
  `docs/adr/2026-12-02-windows-live-capture-graphics-capture.md`
- `macos/Runner/ScreenCapture/`、`macos/Runner/MainFlutterWindow.swift`、
  `lib/services/live_capture_service.dart`
