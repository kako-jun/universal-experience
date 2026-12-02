#ifndef RUNNER_SCREEN_CAPTURE_PLUGIN_H_
#define RUNNER_SCREEN_CAPTURE_PLUGIN_H_

#include <windows.h>

#include <flutter/binary_messenger.h>

#include <memory>

namespace ue_capture {

// Opaque handle. Destroying it stops the capture and restores the window.
class ScreenCapturePlugin {
 public:
  virtual ~ScreenCapturePlugin() = default;
};

// ルーペ窓のライブ画面キャプチャ（#201、Windows.Graphics.Capture）を
// MethodChannel `universal_experience/live_capture` に繋ぐ。
// Linux 版（linux/screen_capture/）とチャネル名・引数・応答の形を揃えてある。
// 決定は docs/adr/2026-12-02-windows-live-capture-graphics-capture.md。
//
// `top_level` は Flutter ランナーの最上位窓、`view` は Flutter の描画域（子窓）。
// 返したオブジェクトは窓より先に破棄する（撮影を止めて窓の除外を戻す）。
std::unique_ptr<ScreenCapturePlugin> RegisterScreenCapture(
    flutter::BinaryMessenger* messenger, HWND top_level, HWND view);

}  // namespace ue_capture

#endif  // RUNNER_SCREEN_CAPTURE_PLUGIN_H_
