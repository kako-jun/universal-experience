#include "screen_capture_plugin.h"

#include <d3d11.h>
#include <d3d11_4.h>
#include <dxgi.h>
#include <inspectable.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <winrt/Windows.Graphics.DirectX.h>
#include <winrt/Windows.Graphics.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace ue_capture {

namespace {

namespace wgc = winrt::Windows::Graphics::Capture;
namespace wgd = winrt::Windows::Graphics::DirectX;
namespace wgd3d = winrt::Windows::Graphics::DirectX::Direct3D11;

using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::com_ptr;

constexpr const char* kChannel = "universal_experience/live_capture";

// SetWindowDisplayAffinity の WDA_EXCLUDEFROMCAPTURE（Windows 10 2004 = build 19041〜）。
constexpr DWORD kExcludeFromCapture = 0x00000011;
constexpr DWORD kMinBuild = 19041;

struct Rect {
  int x = 0;
  int y = 0;
  int width = 0;
  int height = 0;
};

DWORD OsBuildNumber() {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);
  HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
  if (ntdll == nullptr) return 0;
  auto fn = reinterpret_cast<RtlGetVersionFn>(
      reinterpret_cast<void*>(GetProcAddress(ntdll, "RtlGetVersion")));
  if (fn == nullptr) return 0;
  OSVERSIONINFOW info{};
  info.dwOSVersionInfoSize = sizeof(info);
  if (fn(&info) != 0) return 0;
  return info.dwBuildNumber;
}

// 使えない理由（使えるなら nullptr）。Dart の LiveCaptureUnavailableReason の名前と対。
const char* ProbeReason() {
  if (OsBuildNumber() < kMinBuild) return "unsupportedOsVersion";
  try {
    if (!wgc::GraphicsCaptureSession::IsSupported()) {
      return "unsupportedOsVersion";
    }
  } catch (...) {
    return "unsupportedOsVersion";
  }
  return nullptr;
}

EncodableValue StartResultValue(const char* error, const std::string& message) {
  EncodableMap map;
  map[EncodableValue("error")] = EncodableValue(std::string(error));
  map[EncodableValue("message")] = EncodableValue(message);
  map[EncodableValue("restoreToken")] = EncodableValue(std::string());
  return EncodableValue(map);
}

int64_t IntArg(const flutter::EncodableValue* args, const char* key,
               int64_t fallback) {
  const auto* map = args == nullptr ? nullptr
                                    : std::get_if<EncodableMap>(args);
  if (map == nullptr) return fallback;
  auto it = map->find(EncodableValue(std::string(key)));
  if (it == map->end()) return fallback;
  if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
  if (const auto* v = std::get_if<int64_t>(&it->second)) return *v;
  return fallback;
}


// フレーム到着のコールバック（スレッドプール）とプラットフォームスレッドで共有する状態。
// コールバックはプラグイン本体ではなくこの共有状態だけを（shared_ptr で）捕まえるので、
// プラグインが先に破棄されても、Stop 後に遅れて届いたコールバックでも安全。
struct Shared {
  std::mutex mutex;  // 以下すべてをこの mutex で守る（D3D のコンテキストも）。
  com_ptr<ID3D11Device> device;
  com_ptr<ID3D11DeviceContext> context;
  com_ptr<ID3D11Texture2D> latest;   // GPU 上の最新フレーム。
  com_ptr<ID3D11Texture2D> staging;  // readFrame が切り出す CPU 読み出し用。
  int latest_width = 0;
  int latest_height = 0;
  int staging_width = 0;
  int staging_height = 0;
  int64_t sequence = 0;
  // 撮影の世代。撮影を止める・張り替えるたびに進める。古い世代のコールバックは捨てる。
  uint64_t generation = 0;
  bool alive = true;
  bool item_closed = false;
};

void OnFrameArrived(const std::shared_ptr<Shared>& shared, uint64_t generation,
                    wgc::Direct3D11CaptureFramePool const& sender) {
  try {
    auto frame = sender.TryGetNextFrame();
    if (!frame) return;
    {
      auto access = frame.Surface().as<
          ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
      com_ptr<ID3D11Texture2D> tex;
      if (SUCCEEDED(access->GetInterface(winrt::guid_of<ID3D11Texture2D>(),
                                         tex.put_void()))) {
        D3D11_TEXTURE2D_DESC desc{};
        tex->GetDesc(&desc);
        std::lock_guard<std::mutex> lock(shared->mutex);
        if (shared->alive && generation == shared->generation &&
            shared->context) {
          if (!shared->latest ||
              shared->latest_width != static_cast<int>(desc.Width) ||
              shared->latest_height != static_cast<int>(desc.Height)) {
            D3D11_TEXTURE2D_DESC d = desc;
            d.Usage = D3D11_USAGE_DEFAULT;
            d.BindFlags = 0;
            d.CPUAccessFlags = 0;
            d.MiscFlags = 0;
            d.SampleDesc.Count = 1;
            d.SampleDesc.Quality = 0;
            d.MipLevels = 1;
            d.ArraySize = 1;
            shared->latest = nullptr;
            if (SUCCEEDED(shared->device->CreateTexture2D(
                    &d, nullptr, shared->latest.put()))) {
              shared->latest_width = static_cast<int>(desc.Width);
              shared->latest_height = static_cast<int>(desc.Height);
            }
          }
          if (shared->latest) {
            // GPU 内の複製だけ。CPU へ読むのは readFrame が切り出した範囲だけ。
            shared->context->CopyResource(shared->latest.get(), tex.get());
            ++shared->sequence;
          }
        }
      }
    }
    frame.Close();  // フレームプールへ早く返す。
  } catch (...) {
  }
}

}  // namespace

class ScreenCapturePluginImpl : public ScreenCapturePlugin {
 public:
  ScreenCapturePluginImpl(flutter::BinaryMessenger* messenger, HWND top_level,
                          HWND view)
      : top_level_(top_level),
        view_(view),
        shared_(std::make_shared<Shared>()) {
    channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
        messenger, kChannel, &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
          Handle(call, std::move(result));
        });
  }

  ~ScreenCapturePluginImpl() override {
    channel_->SetMethodCallHandler(nullptr);
    Stop();
    std::lock_guard<std::mutex> lock(shared_->mutex);
    shared_->alive = false;
  }

 private:
  void Handle(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    try {
      const std::string& method = call.method_name();
      if (method == "probe") {
        const char* reason = ProbeReason();
        EncodableMap map;
        map[EncodableValue("available")] = EncodableValue(reason == nullptr);
        map[EncodableValue("reason")] =
            reason != nullptr ? EncodableValue(std::string(reason))
                              : EncodableValue();
        result->Success(EncodableValue(map));
      } else if (method == "start") {
        result->Success(Start());
      } else if (method == "stop") {
        Stop();
        result->Success();
      } else if (method == "setHidden") {
        // 窓は撮影から除外済み（WDA_EXCLUDEFROMCAPTURE）なので隠す必要が無い。
        // Dart 側も Windows では呼ばないが、形を Linux と揃えるため番号だけ返す。
        result->Success(EncodableValue(Sequence()));
      } else if (method == "frameSequence") {
        result->Success(EncodableValue(Sequence()));
      } else if (method == "readFrame") {
        result->Success(ReadFrame(IntArg(call.arguments(), "maxPixels", 0)));
      } else {
        result->NotImplemented();
      }
    } catch (const std::exception& e) {
      // bad_alloc 等を MethodChannel の外へ漏らさない。
      result->Error("native_exception", e.what());
    } catch (...) {
      result->Error("native_exception", "unknown");
    }
  }

  int64_t Sequence() {
    std::lock_guard<std::mutex> lock(shared_->mutex);
    return shared_->sequence;
  }

  EncodableValue Start() {
    Stop();
    if (ProbeReason() != nullptr) {
      return StartResultValue("unavailable", "unsupportedOsVersion");
    }
    // 自分の窓を撮影から除外する（撮られる絵に窓が写らない = フィードバックしない）。
    if (!SetWindowDisplayAffinity(top_level_, kExcludeFromCapture)) {
      return StartResultValue("failed", "SetWindowDisplayAffinity");
    }
    excluded_ = true;
    try {
      HMONITOR monitor = MonitorFromWindow(top_level_, MONITOR_DEFAULTTONEAREST);
      if (!StartCapture(monitor)) {
        Stop();
        return StartResultValue("failed", "StartCapture");
      }
    } catch (const winrt::hresult_error& e) {
      Stop();
      return StartResultValue("failed", winrt::to_string(e.message()));
    } catch (...) {
      Stop();
      return StartResultValue("failed", "exception");
    }
    return StartResultValue("none", "");
  }

  bool EnsureDevice() {
    std::lock_guard<std::mutex> lock(shared_->mutex);
    if (shared_->device) return true;
    const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1,
                                        D3D_FEATURE_LEVEL_11_0};
    HRESULT hr = D3D11CreateDevice(
        nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels, ARRAYSIZE(levels),
        D3D11_SDK_VERSION, shared_->device.put(), nullptr,
        shared_->context.put());
    if (FAILED(hr)) {
      hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr,
                             D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels,
                             ARRAYSIZE(levels), D3D11_SDK_VERSION,
                             shared_->device.put(), nullptr,
                             shared_->context.put());
    }
    if (FAILED(hr)) return false;
    // フレーム到着（スレッドプール）とプラットフォームスレッドの両方から使うので、
    // デバイスのマルチスレッド保護を明示する（自前の mutex と二重に守る）。
    if (auto mt = shared_->context.try_as<ID3D11Multithread>()) {
      mt->SetMultithreadProtected(TRUE);
    }
    return true;
  }

  // 指定モニタの撮影を始める（モニタ・解像度が変わったときの張り替えにも使う）。
  bool StartCapture(HMONITOR monitor) {
    StopCapture();
    if (monitor == nullptr) return false;
    if (!EnsureDevice()) return false;

    com_ptr<IDXGIDevice> dxgi;
    {
      std::lock_guard<std::mutex> lock(shared_->mutex);
      dxgi = shared_->device.as<IDXGIDevice>();
    }
    com_ptr<::IInspectable> inspectable;
    if (FAILED(CreateDirect3D11DeviceFromDXGIDevice(dxgi.get(),
                                                    inspectable.put()))) {
      return false;
    }
    winrt_device_ = inspectable.as<wgd3d::IDirect3DDevice>();

    auto interop = winrt::get_activation_factory<wgc::GraphicsCaptureItem,
                                                 IGraphicsCaptureItemInterop>();
    wgc::GraphicsCaptureItem item{nullptr};
    if (FAILED(interop->CreateForMonitor(
            monitor, winrt::guid_of<wgc::GraphicsCaptureItem>(),
            winrt::put_abi(item)))) {
      return false;
    }
    item_ = item;
    monitor_ = monitor;

    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!GetMonitorInfoW(monitor, &info)) return false;
    monitor_rect_ = info.rcMonitor;

    uint64_t generation = 0;
    {
      std::lock_guard<std::mutex> lock(shared_->mutex);
      generation = shared_->generation;  // StopCapture が進め済み。
      shared_->item_closed = false;
    }
    std::shared_ptr<Shared> shared = shared_;

    auto size = item_.Size();
    pool_ = wgc::Direct3D11CaptureFramePool::CreateFreeThreaded(
        winrt_device_, wgd::DirectXPixelFormat::B8G8R8A8UIntNormalized, 2,
        size);
    frame_token_ = pool_.FrameArrived(
        [shared, generation](wgc::Direct3D11CaptureFramePool const& sender,
                             winrt::Windows::Foundation::IInspectable const&) {
          OnFrameArrived(shared, generation, sender);
        });
    closed_token_ = item_.Closed(
        [shared, generation](wgc::GraphicsCaptureItem const&,
                             winrt::Windows::Foundation::IInspectable const&) {
          // モニタの取り外し等。次の readFrame で張り替える（失敗なら Dart へ stopped）。
          std::lock_guard<std::mutex> lock(shared->mutex);
          if (shared->generation == generation) shared->item_closed = true;
        });
    session_ = pool_.CreateCaptureSession(item_);
    // 黄色い枠は Win11 で要 capability（無ければ例外 / 無視）。できなければ許容する。
    try {
      if (winrt::Windows::Foundation::Metadata::ApiInformation::
              IsPropertyPresent(L"Windows.Graphics.Capture.GraphicsCaptureSession",
                                L"IsBorderRequired")) {
        session_.IsBorderRequired(false);
      }
    } catch (...) {
    }
    try {
      session_.IsCursorCaptureEnabled(false);
    } catch (...) {
    }
    session_.StartCapture();
    return true;
  }

  // 撮影を止め、古い世代のフレームを捨てる。後始末は 1 つずつ別の try に入れる
  // （どれかが例外でも残りを必ず通す）。
  void StopCapture() {
    {
      std::lock_guard<std::mutex> lock(shared_->mutex);
      ++shared_->generation;
      shared_->latest = nullptr;
      shared_->latest_width = 0;
      shared_->latest_height = 0;
      shared_->item_closed = false;
    }
    try {
      if (item_) item_.Closed(closed_token_);
    } catch (...) {
    }
    try {
      if (pool_) pool_.FrameArrived(frame_token_);
    } catch (...) {
    }
    try {
      if (session_) session_.Close();
    } catch (...) {
    }
    try {
      if (pool_) pool_.Close();
    } catch (...) {
    }
    session_ = nullptr;
    pool_ = nullptr;
    item_ = nullptr;
    monitor_ = nullptr;
    last_sent_sequence_ = -1;
    last_sent_rect_ = Rect();
  }

  void Stop() {
    StopCapture();
    if (excluded_) {
      SetWindowDisplayAffinity(top_level_, 0);  // WDA_NONE
      excluded_ = false;
    }
    std::lock_guard<std::mutex> lock(shared_->mutex);
    shared_->staging = nullptr;
    shared_->staging_width = 0;
    shared_->staging_height = 0;
    shared_->sequence = 0;
  }

  // 撮影を続けられなくなった（張り替えの失敗等）。Dart へ stopped を送り、
  // 設定窓へ戻してもらう（Linux の stopped と同じ）。
  void NotifyStopped(const char* reason) {
    EncodableMap map;
    map[EncodableValue("reason")] = EncodableValue(std::string(reason));
    channel_->InvokeMethod("stopped",
                           std::make_unique<EncodableValue>(map));
    Stop();
  }

  // 窓の描画域（Flutter のビュー）を、撮影フレームのピクセルで求める。
  bool ViewRect(int frame_w, int frame_h, Rect* out) {
    RECT client{};
    if (!GetClientRect(view_, &client)) return false;
    POINT origin{0, 0};
    if (!ClientToScreen(view_, &origin)) return false;
    const int mw = monitor_rect_.right - monitor_rect_.left;
    const int mh = monitor_rect_.bottom - monitor_rect_.top;
    if (mw <= 0 || mh <= 0 || frame_w <= 0 || frame_h <= 0) return false;
    const double sx = static_cast<double>(frame_w) / mw;
    const double sy = static_cast<double>(frame_h) / mh;
    const double x0 = (origin.x - monitor_rect_.left) * sx;
    const double y0 = (origin.y - monitor_rect_.top) * sy;
    const double x1 = (origin.x + client.right - monitor_rect_.left) * sx;
    const double y1 = (origin.y + client.bottom - monitor_rect_.top) * sy;
    out->x = static_cast<int>(std::floor(x0));
    out->y = static_cast<int>(std::floor(y0));
    out->width = static_cast<int>(std::ceil(x1)) - out->x;
    out->height = static_cast<int>(std::ceil(y1)) - out->y;
    return true;
  }

  // 撮影対象のモニタ・解像度が今の窓と合っているか確かめ、ずれていれば張り替える。
  // 張り替えに失敗したら stopped を送って false。true なら今回は何も返さない
  // （新しい世代のフレームが届くまで古い絵を出さない）。
  bool RetargetIfNeeded(bool* retargeted) {
    *retargeted = false;
    HMONITOR now = MonitorFromWindow(top_level_, MONITOR_DEFAULTTONEAREST);
    bool closed = false;
    {
      std::lock_guard<std::mutex> lock(shared_->mutex);
      closed = shared_->item_closed;
    }
    bool changed = closed || (now != nullptr && now != monitor_);
    if (!changed && monitor_ != nullptr) {
      // 同じモニタでも解像度・配置が変わったら張り替える（拡大率が古くならないように）。
      MONITORINFO info{};
      info.cbSize = sizeof(info);
      if (!GetMonitorInfoW(monitor_, &info)) {
        changed = true;
      } else if (!EqualRect(&info.rcMonitor, &monitor_rect_)) {
        changed = true;
      }
    }
    if (!changed) return true;
    bool ok = false;
    try {
      ok = StartCapture(now != nullptr ? now : monitor_);
    } catch (...) {
      ok = false;
    }
    if (!ok) {
      NotifyStopped("retargetFailed");
      return false;
    }
    *retargeted = true;
    return true;
  }

  EncodableValue ReadFrame(int64_t max_pixels) {
    if (!pool_) return EncodableValue();
    bool retargeted = false;
    if (!RetargetIfNeeded(&retargeted) || retargeted) return EncodableValue();

    std::vector<uint8_t> rgba;
    int out_w = 0;
    int out_h = 0;
    int64_t sequence = 0;
    {
      std::lock_guard<std::mutex> lock(shared_->mutex);
      if (shared_->sequence == 0 || !shared_->latest) return EncodableValue();
      Rect view_rect;
      if (!ViewRect(shared_->latest_width, shared_->latest_height,
                    &view_rect)) {
        return EncodableValue();
      }
      sequence = shared_->sequence;
      if (sequence == last_sent_sequence_ && view_rect.x == last_sent_rect_.x &&
          view_rect.y == last_sent_rect_.y &&
          view_rect.width == last_sent_rect_.width &&
          view_rect.height == last_sent_rect_.height) {
        return EncodableValue();
      }
      if (!Crop(view_rect, max_pixels, &rgba, &out_w, &out_h)) {
        return EncodableValue();
      }
      last_sent_rect_ = view_rect;
      last_sent_sequence_ = sequence;
    }

    EncodableMap map;
    map[EncodableValue("sequence")] = EncodableValue(sequence);
    map[EncodableValue("width")] = EncodableValue(out_w);
    map[EncodableValue("height")] = EncodableValue(out_h);
    // フィルタ前の窓の下は常に実画面（窓は撮影から除外済み）。
    map[EncodableValue("unprimed")] = EncodableValue(false);
    map[EncodableValue("pixels")] = EncodableValue(std::move(rgba));
    return EncodableValue(map);
  }

  // 最新フレームから rect を切り出して RGBA（A=255）にする。mutex を取った状態で呼ぶ。
  // 窓が画面の端からはみ出すときは、画面と交差する部分だけを返す（Dart が窓全体へ
  // 伸ばす。Linux と同じ）。大きい窓は整数 step で間引く（Linux の
  // Backdrop::CropRgba と同じ割り付け）。
  bool Crop(const Rect& rect, int64_t max_pixels, std::vector<uint8_t>* out,
            int* out_width, int* out_height) {
    Shared& s = *shared_;
    const int x0 = std::max(rect.x, 0);
    const int y0 = std::max(rect.y, 0);
    const int x1 = std::min(rect.x + rect.width, s.latest_width);
    const int y1 = std::min(rect.y + rect.height, s.latest_height);
    const int cw = x1 - x0;
    const int ch = y1 - y0;
    if (cw <= 0 || ch <= 0) return false;

    // 切り出した範囲だけをステージングへ（GPU → CPU）。
    if (!s.staging || s.staging_width < cw || s.staging_height < ch) {
      D3D11_TEXTURE2D_DESC d{};
      d.Width = static_cast<UINT>(cw);
      d.Height = static_cast<UINT>(ch);
      d.MipLevels = 1;
      d.ArraySize = 1;
      d.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
      d.SampleDesc.Count = 1;
      d.Usage = D3D11_USAGE_STAGING;
      d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      s.staging = nullptr;
      if (FAILED(s.device->CreateTexture2D(&d, nullptr, s.staging.put()))) {
        return false;
      }
      s.staging_width = cw;
      s.staging_height = ch;
    }
    D3D11_BOX box{static_cast<UINT>(x0), static_cast<UINT>(y0), 0,
                  static_cast<UINT>(x1), static_cast<UINT>(y1), 1};
    s.context->CopySubresourceRegion(s.staging.get(), 0, 0, 0, 0,
                                     s.latest.get(), 0, &box);
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(s.context->Map(s.staging.get(), 0, D3D11_MAP_READ, 0, &mapped))) {
      return false;
    }

    int step = 1;
    const int64_t pixels = static_cast<int64_t>(cw) * ch;
    if (max_pixels > 0 && pixels > max_pixels) {
      step = static_cast<int>(
          std::ceil(std::sqrt(static_cast<double>(pixels) / max_pixels)));
      const int short_side = std::min(cw, ch);
      const int long_side = std::max(cw, ch);
      if (short_side < step) {
        const int64_t need = long_side / (max_pixels + 1) + 1;
        if (need > step) step = static_cast<int>(need);
      }
    }
    const int ow = std::max(1, cw / step);
    const int oh = std::max(1, ch / step);
    std::vector<int> cols(static_cast<size_t>(ow));
    for (int x = 0; x < ow; ++x) {
      cols[x] = static_cast<int>((static_cast<int64_t>(2 * x + 1) * cw) /
                                 (2 * static_cast<int64_t>(ow)));
    }
    out->resize(static_cast<size_t>(ow) * oh * 4);
    uint8_t* dst = out->data();
    const auto* base = static_cast<const uint8_t*>(mapped.pData);
    for (int oy = 0; oy < oh; ++oy) {
      const int y = static_cast<int>((static_cast<int64_t>(2 * oy + 1) * ch) /
                                     (2 * static_cast<int64_t>(oh)));
      const uint8_t* src_row = base + static_cast<size_t>(y) * mapped.RowPitch;
      for (int ox = 0; ox < ow; ++ox) {
        const uint8_t* src = src_row + static_cast<size_t>(cols[ox]) * 4;
        dst[0] = src[2];  // BGRA → RGBA
        dst[1] = src[1];
        dst[2] = src[0];
        dst[3] = 255;
        dst += 4;
      }
    }
    s.context->Unmap(s.staging.get(), 0);
    *out_width = ow;
    *out_height = oh;
    return true;
  }

  HWND top_level_;
  HWND view_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  bool excluded_ = false;
  std::shared_ptr<Shared> shared_;

  // プラットフォームスレッドだけで使う。
  wgd3d::IDirect3DDevice winrt_device_{nullptr};
  wgc::GraphicsCaptureItem item_{nullptr};
  wgc::Direct3D11CaptureFramePool pool_{nullptr};
  wgc::GraphicsCaptureSession session_{nullptr};
  winrt::event_token frame_token_{};
  winrt::event_token closed_token_{};
  HMONITOR monitor_ = nullptr;
  RECT monitor_rect_{};
  int64_t last_sent_sequence_ = -1;
  Rect last_sent_rect_;
};

std::unique_ptr<ScreenCapturePlugin> RegisterScreenCapture(
    flutter::BinaryMessenger* messenger, HWND top_level, HWND view) {
  return std::make_unique<ScreenCapturePluginImpl>(messenger, top_level, view);
}

}  // namespace ue_capture
