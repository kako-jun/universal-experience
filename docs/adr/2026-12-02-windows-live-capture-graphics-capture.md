# ADR: Windows のライブキャプチャは Windows.Graphics.Capture で撮り、自分の窓は撮影から除外する

- **決定日**: 2026-12-02（Issue #201）
- **記録日**: 2026-12-02
- **ステータス**: Accepted

## 文脈（問題）

ルーペ窓のライブ描画（#180）は Linux 専用だった（`docs/adr/2026-11-14-linux-live-capture-portal-pipewire.md`）。
描画側（`live_filter_renderer` / `shader_filter` / `LiveLoupeSession`）は OS 非依存で、足りないのは
Windows のネイティブ撮影と Dart の分岐だけ。Windows には Linux の制約（Wayland で自分の窓を除いて撮れない・
窓の絶対位置が分からない・共有の許可ダイアログ）が無い。

## 決定

1. **撮影は Windows.Graphics.Capture（C++/WinRT）**（`windows/screen_capture/`）。窓のいるモニタの
   `HMONITOR` から `IGraphicsCaptureItemInterop::CreateForMonitor` で `GraphicsCaptureItem` を作り、
   `Direct3D11CaptureFramePool`（フリースレッド）で受ける。GDI / BitBlt / DXGI Desktop Duplication は採らない。
   Dart とは Linux と同じ MethodChannel `universal_experience/live_capture`（`probe` / `start` / `stop` /
   `setHidden` / `frameSequence` / `readFrame`、引数・応答・フレーム形式・間引きも同じ）。
2. **フレームは GPU 上の複製だけ持ち、`readFrame` で窓の描画域だけを CPU へ読む**。フレーム到着ごとに
   最新テクスチャへ `CopyResource`、`readFrame` が必要な矩形だけステージングへ `CopySubresourceRegion` →
   `Map`。BGRA → RGBA（A=255）。2560x1440 を超える窓は Linux の `Backdrop::CropRgba` と同じ整数 step で
   間引く（出力は切り出した全幅・全高へ均等に割り付ける）。Linux のような全画面の控え（backdrop）は持たない。
3. **自分の窓は `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` で撮影から除外する**。除外された窓の
   位置には窓の下の画面が写るので、**窓を隠す priming は要らない**（フィードバックも起きない）。開始で設定し、
   停止・破棄で `WDA_NONE` に戻す。Dart 側は `LiveCaptureBackend.needsBackdropPriming`（Windows は false）で
   priming と HUD の「窓の下を撮り直す」を省く。
4. **非対応 OS は unavailable**。`WDA_EXCLUDEFROMCAPTURE` は Windows 10 2004（build 19041）以降。それ未満・
   `GraphicsCaptureSession.IsSupported()` が false のときは `probe` が `unsupportedOsVersion` を返し、
   `LiveCaptureUnavailableReason.unsupportedOsVersion` として設定窓に理由を出す。**窓を隠す priming
   方式へのフォールバックは作らない**（Windows 10 2004 は 2021 年にサポートが終わっており、二つの経路を
   保守する価値が無い）。
5. **座標**: 窓の絶対位置が取れるので、Flutter ビュー（子窓）の `GetClientRect` + `ClientToScreen` を
   `MonitorFromWindow` のモニタ矩形で相対化し、フレームの大きさへ写す（高 DPI でもランナーが Per-Monitor
   DPI aware なので物理ピクセルで揃う）。窓が別のモニタへ移る、または同じモニタの解像度・配置が変わったら、`readFrame` のたびに検出して
   撮影対象を張り替える（張り替え時は generation を進めて GPU 側の最新フレーム `latest` を破棄する。`sequence` は 0 に戻さず単調増加のままで、
   0 に戻すのは `Stop()` だけ。`latest` が無い間 `readFrame` は null を返し、新しいフレームが届くまで何も返さない）。
   張り替えに失敗したら Linux と同じく `stopped` を Dart へ送り、設定窓へ戻す。
   窓が画面の端からはみ出すときは、画面と交差する部分だけを返し、Dart が `BoxFit.fill` で窓全体へ伸ばす
   （Linux と同じ挙動）。位置がずれて見えないかは実機確認項目に残す。
   `StartCapture` が途中で失敗すると `item_` はセット済み・`pool_` 未作成の中途半端な状態になるが、呼び出し側の
   `Start()` と `RetargetIfNeeded` は必ず `Stop()` か `NotifyStopped` で後始末する前提で、この状態を残さない。
   フレーム到着・撮影対象の閉鎖のコールバックは世代 ID と共有状態（`shared_ptr`）だけを捕まえ、停止後に遅れて
   届いても、プラグインの破棄後でも安全にする。D3D11 デバイスは `ID3D11Multithread` で保護する。
6. **許可ダイアログ・restore token は無い**（`GraphicsCapturePicker` を使わず HMONITOR から直接作る）。
   `start` の応答の `restoreToken` は常に空。
7. **黄色い枠**: Win11 では `IsBorderRequired=false` を試すが、要 capability（`graphicsCaptureWithoutBorder`）なので
   許可が無ければ例外 / 無視になる。**できなければそのまま許容する**（枠が出る）。カーソルは写さない。

## 代替案

- **DXGI Desktop Duplication / GDI BitBlt**: 方針として採らない（窓の除外・高 DPI・合成の扱いが Graphics Capture より弱い）。
- **窓を隠す priming のフォールバックを残す**: 経路が二つになる。上記 4 の理由で作らない。
- **Rust 側で撮る**: Linux ADR と同じ理由（`rust/` の責務はアルゴリズムの橋）で採らない。

## 結果・トレードオフ

- 窓の下の動画もライブで動く（Linux の「撮り直すまで止まる」制約が無い）。ルーペ窓を全画面にしても映る。
- 黄色い枠が出る環境がある（Win10 / 要 capability が無い Win11）。
- 第 1 弾はモニタ 1 台前提（窓のいるモニタだけを撮る。複数モニタをまたぐ窓は、いるモニタの範囲だけ）。
- 張り替え中は `readFrame` が null を返すので、Dart は直前のフレームを出し続ける。新しいモニタの最初のフレームが届くまで、
  旧モニタの絵が一瞬残る（許容する）。
- 画面共有を禁じる環境（DRM 保護の画面など）は黒く写る。
- ビルドは Windows SDK 同梱の C++/WinRT（`cppwinrt`）と `windowsapp.lib` だけで、追加の依存は無い。
  `screen_capture` は C++/WinRT が例外を使うため、ランナーの標準設定（`/WX`・`_HAS_EXCEPTIONS=0`）を
  掛けない別の静的ライブラリにしてある。
  例外ありの `screen_capture`（`_HAS_EXCEPTIONS` 既定）と、`_HAS_EXCEPTIONS=0` の `flutter_wrapper_app`・ランナーが
  1 つの exe にリンクされても、`flutter build windows --debug` はビルド・リンクとも通り、起動して動作することを確認した
  （境界は `flutter::BinaryMessenger*` と `EncodableValue` の値渡しだけで、STL の型を ABI で共有しない）。
  `windowsapp.lib` は C++/WinRT のヘッダが `#pragma comment` で自動リンクするため、`RuntimeObject.lib` へ置き換えても
  結果は変わらない。明示は残す。
  新しい MSVC（VS 18 / 14.52）は C++/WinRT が使う `<experimental/coroutine>` を static assert で拒否するため、
  `screen_capture` に `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS` を定義した。手元の VS2022 では再現しないので、
  CI（VS 18 / MSVC 14.52）で通ることを push 後に確認する。

## 関連 Issue・PR・docs

- Issue #201（本決定）、#180、#1
- `docs/adr/2026-11-14-linux-live-capture-portal-pipewire.md`、`docs/adr/2026-09-26-loupe-as-single-render-unit.md`
- `windows/screen_capture/`、`windows/runner/flutter_window.cpp`、`lib/services/live_capture_service.dart`、
  `lib/services/live_loupe_session.dart`
