# Platform-Specific APIs Research

> **追記（#124）**: 本文のサンプルコードの `ColorVisionType` は当時の調査時点の型名で、#124 で削除された（現行は色覚 7 種をカタログ id + 別名 id で表す）。

> **現状（#13 反映）**: 以下は「システム全体（他アプリ含む全画面）への色覚フィルタ
> 適用」を実現するためのネイティブ API 調査の歴史的記録。この system-wide 経路を
> 実装していた `color_vision_filter` プラグインは撤去済みで、現状の ue は sensus-core
> 由来の GPU シェーダ（`lib/rendering/shader_filter.dart`）で画像にフィルタを適用する。
> ライブ画面キャプチャ経路（#1/#3/#4）が入った段階で、本調査の Magnification API /
> AccessibilityService / ガンマテーブル等が改めて参照される想定。
>
> **追記（#180）**: Linux のライブ画面キャプチャは、本書の「Compositor 連携」ではなく
> xdg-desktop-portal ScreenCast + PipeWire で実装した（下の「Linux Implementation」冒頭）。
>
> **追記（#201）**: Windows のライブ画面キャプチャは、下の Magnification API ではなく
> Windows.Graphics.Capture + `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` で実装した
> （「Windows Implementation」冒頭）。
>
> **追記（#3）**: macOS のライブ画面キャプチャは、下のガンマテーブル / Private API 方式ではなく
> ScreenCaptureKit（`SCStream` + `SCContentFilter(excludingApplications:)`）で実装した
> （「macOS Implementation」冒頭）。

各プラットフォームでのシステム全体への色覚フィルタ適用のための技術調査結果。

## Android Implementation

### アプローチ: AccessibilityService + Overlay

#### 主要API

**AccessibilityService**
- `android.accessibilityservice.AccessibilityService`
- システム全体のイベントを監視し、オーバーレイを描画可能

**Window Overlay**
```kotlin
// WindowManager.LayoutParams設定
val params = WindowManager.LayoutParams(
    WindowManager.LayoutParams.MATCH_PARENT,
    WindowManager.LayoutParams.MATCH_PARENT,
    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
    PixelFormat.TRANSLUCENT
)
```

**Color Filter Application**
```kotlin
// ColorMatrixを使用した色変換
val colorMatrix = ColorMatrix()
// LMS変換行列を設定
colorMatrix.set(lmsMatrix)

val paint = Paint()
paint.colorFilter = ColorMatrixColorFilter(colorMatrix)
```

#### 実装戦略

1. **AccessibilityServiceの登録**
   - `AndroidManifest.xml`でサービス宣言
   - `accessibility_service_config.xml`で設定定義
   - 必要な権限: `BIND_ACCESSIBILITY_SERVICE`

2. **オーバーレイビューの作成**
   - `TYPE_ACCESSIBILITY_OVERLAY`を使用（`SYSTEM_ALERT_WINDOW`権限不要）
   - 透明な`SurfaceView`または`View`を全画面に配置
   - ハードウェアアクセラレーションを有効化

3. **リアルタイム描画**
   - `onDraw()`で`ColorMatrix`を適用
   - GPUアクセラレーション活用でパフォーマンス維持
   - 60fps目標

#### 利点
- ユーザー操作を阻害しない（`FLAG_NOT_TOUCHABLE`）
- システムアラート権限不要
- Android 6.0 (API 23)以上で動作

#### 課題
- バッテリー消費の最適化が必要
- 一部アプリ（セキュアコンテンツ）で機能しない可能性
- リアルタイム処理のパフォーマンス調整

---

## Windows Implementation

### 実装済み（#201）: Windows.Graphics.Capture

ルーペ窓のライブ画面キャプチャは Magnification API ではなく Graphics Capture で取る。
判断は `docs/adr/2026-12-02-windows-live-capture-graphics-capture.md`、実装は `windows/screen_capture/`。

| 項目 | 使うもの |
|---|---|
| 撮影対象 | `IGraphicsCaptureItemInterop::CreateForMonitor`（`MonitorFromWindow` の HMONITOR。ダイアログ無し） |
| フレーム | `Direct3D11CaptureFramePool::CreateFreeThreaded`（B8G8R8A8、D3D11 デバイス）→ GPU 内で複製し、必要な矩形だけ `CopySubresourceRegion` + `Map` |
| 自分の窓の除外 | `SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE = 0x11)`（Windows 10 2004 = build 19041 以降） |
| 黄色い枠 | `GraphicsCaptureSession.IsBorderRequired = false`（Win11・要 capability。できなければ許容） |
| 対応判定 | `RtlGetVersion` の build ≥ 19041 かつ `GraphicsCaptureSession.IsSupported()` |

### アプローチ: Magnification API

#### 主要API

**Magnification API**
- `MagInitialize()`: API初期化
- `MagSetFullscreenColorEffect()`: システム全体に色変換適用
- `MagGetColorEffect()`: 現在の色変換取得
- `MagUninitialize()`: API終了

**Color Effect Structure**
```cpp
typedef struct tagMAGCOLOREFFECT {
    float transform[5][5];
} MAGCOLOREFFECT;
```

5×5の色変換行列：
```
[ R' ]   [ m11 m12 m13 m14 m15 ]   [ R ]
[ G' ]   [ m21 m22 m23 m24 m25 ]   [ G ]
[ B' ] = [ m31 m32 m33 m34 m35 ] × [ B ]
[ A' ]   [ m41 m42 m43 m44 m45 ]   [ A ]
[ 1  ]   [ m51 m52 m53 m54 m55 ]   [ 1 ]
```

#### 実装戦略

1. **初期化**
```cpp
BOOL success = MagInitialize();
if (!success) {
    // エラーハンドリング
}
```

2. **色変換行列の適用**
```cpp
MAGCOLOREFFECT colorEffect;
// LMS変換行列を設定
// ... 行列計算 ...

BOOL result = MagSetFullscreenColorEffect(&colorEffect);
```

3. **解除**
```cpp
// 単位行列を適用してリセット
MAGCOLOREFFECT identityMatrix = {
    1.0f, 0.0f, 0.0f, 0.0f, 0.0f,
    0.0f, 1.0f, 0.0f, 0.0f, 0.0f,
    0.0f, 0.0f, 1.0f, 0.0f, 0.0f,
    0.0f, 0.0f, 0.0f, 1.0f, 0.0f,
    0.0f, 0.0f, 0.0f, 0.0f, 1.0f
};
MagSetFullscreenColorEffect(&identityMatrix);
MagUninitialize();
```

#### システム要件
- Windows Vista以降
- WDDM (Windows Display Driver Model)対応ビデオカード
- 管理者権限不要

#### 利点
- システムレベルの統合
- 高パフォーマンス（ハードウェアアクセラレーション）
- フルスクリーン全体に適用
- バッテリー消費が少ない

#### 課題
- 古いグラフィックドライバでは非対応の可能性
- 一部のゲームやフルスクリーンアプリで無効

---

## macOS Implementation

### 実装済み（#3）: ScreenCaptureKit

ルーペ窓のライブ画面キャプチャはガンマテーブル方式ではなく ScreenCaptureKit で取る。
判断は `docs/adr/2026-12-02-macos-live-capture-screencapturekit.md`、実装は `macos/Runner/ScreenCapture/`。

| 項目 | 使うもの |
|---|---|
| 撮影対象 | 主ディスプレイ（`SCShareableContent` の `displayID == CGMainDisplayID()`）。BGRA・最大 60fps・カーソル非表示 |
| 自分のアプリの除外 | `SCContentFilter(display:excludingApplications:exceptingWindows:)`（自分の pid のアプリ） |
| 権限 | `CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess`（システム設定「画面収録」。許可後はアプリの再起動が要ることが多い）。Info.plist に `NSScreenCaptureUsageDescription` |
| 座標 | `NSWindow.convertToScreen` → 主ディスプレイで相対化・縦を反転・拡大率はフレーム幅 ÷ ディスプレイのポイント幅 |
| 対応版 | macOS 12.3 以降（アプリの配備ターゲットは 13.0 なので常に満たす） |

以下は、ガンマテーブル / Private API 方式の調査記録（歴史的記録）。

### アプローチ: CoreGraphics Private APIs / Display Filters

#### 主要API（警告: 一部はPrivate API）

**公開API**
- `CGSetDisplayTransferByTable()`: ガンマテーブル操作

**非公開API（使用注意）**
- `CGDisplayUsesForceToGray()`
- `CGDisplayForceToGray()`
- `CGDisplayUsesInvertedPolarity()`
- `CGDisplaySetInvertedPolarity()`

#### 実装戦略（推奨）

macOSでは、Private APIの使用はApp Store配布で却下される可能性があるため、公開APIを使用します：

**1. ガンマテーブル方式**
```swift
func applyColorFilter(type: ColorVisionType) {
    let tableSize: UInt32 = 256
    var redTable = [CGGammaValue](repeating: 0, count: Int(tableSize))
    var greenTable = [CGGammaValue](repeating: 0, count: Int(tableSize))
    var blueTable = [CGGammaValue](repeating: 0, count: Int(tableSize))

    // LMS変換に基づいてガンマテーブルを計算
    for i in 0..<Int(tableSize) {
        let normalized = CGGammaValue(i) / CGGammaValue(tableSize - 1)
        // ... LMS変換計算 ...
        redTable[i] = transformedRed
        greenTable[i] = transformedGreen
        blueTable[i] = transformedBlue
    }

    CGSetDisplayTransferByTable(
        CGMainDisplayID(),
        tableSize,
        &redTable,
        &greenTable,
        &blueTable
    )
}
```

**2. 設定ファイル方式（代替）**
- `~/Library/Preferences/com.apple.CoreGraphics.plist`
- `~/Library/Preferences/com.apple.universalaccess.plist`
- ただし、これらの直接操作は非推奨

#### システム要件
- macOS 10.14 (Mojave)以降（この API 自体の要件。ue アプリ本体の現行最低対応バージョンは
  macOS 13+、deployment target 13.0。Flutter の native assets が macOS 13 を要求する）
- アクセシビリティ権限が必要な場合がある

#### 利点
- 公開APIのみで実装可能
- システム全体に適用

#### 課題
- Private APIは将来的に動作保証なし（特にApple Siliconで問題報告あり）
- ガンマテーブル方式は精度に限界がある
- サンドボックスアプリでの制限

#### 代替アプローチ
1. ユーザーに「システム設定」でカラーフィルタを有効にするよう案内
2. アプリ内プレビュー機能のみ提供
3. Helper Toolとしてインストール（権限昇格）

---

## Linux Implementation

### 実装済み（#180）: xdg-desktop-portal ScreenCast + PipeWire

ルーペ窓のライブ画面キャプチャは、合成器の拡張ではなく標準のポータルで取る。
判断は `docs/adr/2026-11-14-linux-live-capture-portal-pipewire.md`、実装は `linux/screen_capture/`。

| 項目 | 使うもの |
|---|---|
| 共有の許可・ストリームの取得 | D-Bus `org.freedesktop.portal.ScreenCast`（v4 以上で `persist_mode`・`restore_token`）: `CreateSession` → `SelectSources`（`types=1` モニタ、`cursor_mode=1` 非表示、`persist_mode=2`）→ `Start`（親窓 `x11:<XID>`）→ `OpenPipeWireRemote`（fd） |
| フレーム | `libpipewire-0.3`（`pw_context_connect_fd` → `pw_stream_connect`。`video/raw` の BGRx/RGBx/BGRA/RGBA、共有メモリ `MemFd`/`MemPtr`） |
| 自分の窓の位置 | GDK（X11 / XWayland のルート座標。`gdk_window_get_origin`・`gdk_window_get_frame_extents`） |
| 権限 | 利用者がポータルのダイアログで画面を選ぶ（初回）。拒否は `Response` の 1 |

- 自分の窓を除外して撮る標準手段は無い。窓の下は「控え」で映す（ADR 参照）。
- ネイティブ Wayland のクライアントは自分の窓の絶対位置を取れないため、X11（XWayland）
  バックエンドで動くときだけ使う（#178 で Wayland セッションでも XWayland を優先している）。
- COSMIC（xdg-desktop-portal-cosmic）で ScreenCast v5 を確認（2026-11-14）。

以下は system-wide フィルタを目指していた当時の調査（歴史的記録）。

### アプローチ: Display Server別対応

Linuxは複数のディスプレイサーバーが存在するため、それぞれに対応が必要：

#### Wayland対応

**Compositor連携**
- Waylandでは、compositorがすべての描画を管理
- compositor pluginまたはprotocol extensionが必要

**実装例（GNOME Shell Extension）**
```javascript
// GNOME Shell Extension
const { Clutter, St } = imports.gi;

function applyColorFilter() {
    let effect = new Clutter.ColorizeEffect();
    // または Clutter.DesaturateEffect, カスタムShaderEffect

    global.stage.add_effect(effect);
}
```

**KWin Effects（KDE Plasma）**
```cpp
// KWin Script
effects.windowAdded.connect(function(window) {
    window.colorize = true;
    // カラーエフェクト適用
});
```

#### X11対応

**XRandR Gamma Correction**
```cpp
#include <X11/extensions/Xrandr.h>

void applyGamma(Display* display) {
    Window root = DefaultRootWindow(display);
    XRRScreenResources* resources = XRRGetScreenResources(display, root);

    for (int i = 0; i < resources->ncrtc; i++) {
        XRRCrtcInfo* crtc_info = XRRGetCrtcInfo(display, resources,
                                                 resources->crtcs[i]);

        int size = XRRGetCrtcGammaSize(display, resources->crtcs[i]);
        XRRCrtcGamma* gamma = XRRAllocGamma(size);

        // ガンマ値を計算
        for (int j = 0; j < size; j++) {
            // LMS変換に基づく計算
            gamma->red[j] = /* ... */;
            gamma->green[j] = /* ... */;
            gamma->blue[j] = /* ... */;
        }

        XRRSetCrtcGamma(display, resources->crtcs[i], gamma);
        XRRFreeGamma(gamma);
    }
}
```

#### Compositor Plugins

**Compton/Picom**
- GLXバックエンドでカスタムシェーダー適用可能
- 設定ファイルでフィルタ指定

#### 利点
- オープンソースで柔軟なカスタマイズ
- 各環境に最適化可能

#### 課題
- ディスプレイサーバー・デスクトップ環境の多様性
- 環境ごとの実装が必要
- 互換性テストの負荷

#### 推奨戦略
1. **第一優先**: Wayland GNOME/KDE対応（主要シェア）
2. **第二優先**: X11 XRandR対応（レガシーサポート）
3. **将来**: その他環境への段階的対応

---

## 権限管理まとめ

| Platform | 必要な権限 | ユーザー操作 |
|----------|-----------|------------|
| Android | `BIND_ACCESSIBILITY_SERVICE` | 初回設定で有効化必要 |
| Windows | なし | 不要 |
| macOS | アクセシビリティ権限（場合による） | 初回許可が必要な場合あり |
| Linux | ディスプレイサーバー依存 | 環境による |

---

## パフォーマンス考慮事項

### Android
- ハードウェアアクセラレーション必須
- バッテリー最適化の除外リスト追加を推奨

### Windows
- WDDM対応ドライバー必須
- ほぼゼロオーバーヘッド

### macOS
- ガンマテーブル更新は軽量
- システム統合によりオーバーヘッド最小

### Linux
- Compositorの性能に依存
- GLXシェーダーは高速
- ポータル + PipeWire（#180）: 4K のフレームを全画面ぶん控えへ行コピーする（1 枚 33MB）。
  Dart へは窓の描画域だけを渡し、2560x1440 を超える窓は間引く

---

## セキュリティ考慮事項

### Android
- AccessibilityServiceは強力な権限
- Google Playでの審査が厳格
- 使用目的の明確な説明が必要

### Windows
- Magnification APIは安全
- マルウェアでの悪用例は少ない

### macOS
- Private API使用はApp Store却下リスク
- 公開API推奨

### Linux
- オープンソースで透明性確保
- Compositorプラグインは信頼が重要

---

## 次のステップ

1. ✅ API調査完了
2. ⬜ プラットフォーム別プロトタイプ実装
3. ⬜ パフォーマンステスト
4. ⬜ 権限フロー設計
5. ⬜ エラーハンドリング戦略
