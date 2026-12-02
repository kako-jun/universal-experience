#include "screen_capture_plugin.h"

#include <d3d11.h>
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

}  // namespace

class ScreenCapturePluginImpl : public ScreenCapturePlugin {
 public:
  ScreenCapturePluginImpl(flutter::BinaryMessenger* messenger, HWND top_level,
                          HWND view)
      : top_level_(top_level), view_(view) {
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
  }

 private:
  void Handle(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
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
  }

  int64_t Sequence() {
    std::lock_guard<std::mutex> lock(mutex_);
    return sequence_;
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

  // 指定モニタの撮影を始める（モニタが変わったときの張り替えにも使う）。
  bool StartCapture(HMONITOR monitor) {
    StopCapture();
    if (monitor == nullptr) return false;

    if (device_ == nullptr) {
      const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1,
                                          D3D_FEATURE_LEVEL_11_0};
      HRESULT hr = D3D11CreateDevice(
          nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
          D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels, ARRAYSIZE(levels),
          D3D11_SDK_VERSION, device_.put(), nullptr, context_.put());
      if (FAILED(hr)) {
        hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr,
                               D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels,
                               ARRAYSIZE(levels), D3D11_SDK_VERSION,
                               device_.put(), nullptr, context_.put());
      }
      if (FAILED(hr)) return false;
    }
    auto dxgi = device_.as<IDXGIDevice>();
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
    if (GetMonitorInfoW(monitor, &info)) {
      monitor_rect_ = info.rcMonitor;
    }

    auto size = item_.Size();
    pool_ = wgc::Direct3D11CaptureFramePool::CreateFreeThreaded(
        winrt_device_, wgd::DirectXPixelFormat::B8G8R8A8UIntNormalized, 2,
        size);
    frame_token_ = pool_.FrameArrived(
        [this](wgc::Direct3D11CaptureFramePool const& sender,
               winrt::Windows::Foundation::IInspectable const&) {
          OnFrameArrived(sender);
        });
    closed_token_ = item_.Closed(
        [this](wgc::GraphicsCaptureItem const&,
               winrt::Windows::Foundation::IInspectable const&) {
          // モニタの取り外し等。次の readFrame で張り替える（失敗なら Dart が止める）。
          std::lock_guard<std::mutex> lock(mutex_);
          item_closed_ = true;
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
    {
      std::lock_guard<std::mutex> lock(mutex_);
      item_closed_ = false;
    }
    return true;
  }

  void StopCapture() {
    try {
      if (item_) item_.Closed(closed_token_);
      if (pool_) pool_.FrameArrived(frame_token_);
      if (session_) session_.Close();
      if (pool_) pool_.Close();
    } catch (...) {
    }
    session_ = nullptr;
    pool_ = nullptr;
    item_ = nullptr;
    monitor_ = nullptr;
  }

  void Stop() {
    StopCapture();
    if (excluded_) {
      SetWindowDisplayAffinity(top_level_, 0);  // WDA_NONE
      excluded_ = false;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    latest_ = nullptr;
    staging_ = nullptr;
    sequence_ = 0;
    last_sent_sequence_ = -1;
    last_sent_rect_ = Rect();
  }

  void OnFrameArrived(wgc::Direct3D11CaptureFramePool const& sender) {
    try {
      auto frame = sender.TryGetNextFrame();
      if (!frame) return;
      auto access = frame.Surface().as<
          ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
      com_ptr<ID3D11Texture2D> tex;
      if (FAILED(access->GetInterface(winrt::guid_of<ID3D11Texture2D>(),
                                      tex.put_void()))) {
        return;
      }
      D3D11_TEXTURE2D_DESC desc{};
      tex->GetDesc(&desc);
      std::lock_guard<std::mutex> lock(mutex_);
      if (!context_) return;
      if (!latest_ || latest_width_ != static_cast<int>(desc.Width) ||
          latest_height_ != static_cast<int>(desc.Height)) {
        D3D11_TEXTURE2D_DESC d = desc;
        d.Usage = D3D11_USAGE_DEFAULT;
        d.BindFlags = 0;
        d.CPUAccessFlags = 0;
        d.MiscFlags = 0;
        d.SampleDesc.Count = 1;
        d.SampleDesc.Quality = 0;
        d.MipLevels = 1;
        d.ArraySize = 1;
        latest_ = nullptr;
        if (FAILED(device_->CreateTexture2D(&d, nullptr, latest_.put()))) {
          return;
        }
        latest_width_ = static_cast<int>(desc.Width);
        latest_height_ = static_cast<int>(desc.Height);
      }
      // GPU 内の複製だけ。CPU へ読むのは readFrame が切り出した範囲だけ。
      context_->CopyResource(latest_.get(), tex.get());
      ++sequence_;
    } catch (...) {
    }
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

  EncodableValue ReadFrame(int64_t max_pixels) {
    if (!pool_) return EncodableValue();
    // 窓が別のモニタへ移った（または撮影対象が閉じた）ら、撮る先を張り替える。
    HMONITOR now = MonitorFromWindow(top_level_, MONITOR_DEFAULTTONEAREST);
    bool closed = false;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      closed = item_closed_;
    }
    if (now != nullptr && (now != monitor_ || closed)) {
      try {
        if (!StartCapture(now)) return EncodableValue();
      } catch (...) {
        return EncodableValue();
      }
      return EncodableValue();
    }

    std::vector<uint8_t> rgba;
    int out_w = 0;
    int out_h = 0;
    int64_t sequence = 0;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (sequence_ == 0 || !latest_) return EncodableValue();
      Rect view_rect;
      if (!ViewRect(latest_width_, latest_height_, &view_rect)) {
        return EncodableValue();
      }
      sequence = sequence_;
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
  // 大きい窓は整数 step で間引く（Linux の Backdrop::CropRgba と同じ割り付け）。
  bool Crop(const Rect& rect, int64_t max_pixels, std::vector<uint8_t>* out,
            int* out_width, int* out_height) {
    const int x0 = std::max(rect.x, 0);
    const int y0 = std::max(rect.y, 0);
    const int x1 = std::min(rect.x + rect.width, latest_width_);
    const int y1 = std::min(rect.y + rect.height, latest_height_);
    const int cw = x1 - x0;
    const int ch = y1 - y0;
    if (cw <= 0 || ch <= 0) return false;

    // 切り出した範囲だけをステージングへ（GPU → CPU）。
    if (!staging_ || staging_width_ < cw || staging_height_ < ch) {
      D3D11_TEXTURE2D_DESC d{};
      d.Width = static_cast<UINT>(cw);
      d.Height = static_cast<UINT>(ch);
      d.MipLevels = 1;
      d.ArraySize = 1;
      d.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
      d.SampleDesc.Count = 1;
      d.Usage = D3D11_USAGE_STAGING;
      d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      staging_ = nullptr;
      if (FAILED(device_->CreateTexture2D(&d, nullptr, staging_.put()))) {
        return false;
      }
      staging_width_ = cw;
      staging_height_ = ch;
    }
    D3D11_BOX box{static_cast<UINT>(x0), static_cast<UINT>(y0), 0,
                  static_cast<UINT>(x1), static_cast<UINT>(y1), 1};
    context_->CopySubresourceRegion(staging_.get(), 0, 0, 0, 0, latest_.get(),
                                    0, &box);
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(context_->Map(staging_.get(), 0, D3D11_MAP_READ, 0, &mapped))) {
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
    context_->Unmap(staging_.get(), 0);
    *out_width = ow;
    *out_height = oh;
    return true;
  }

  HWND top_level_;
  HWND view_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  bool excluded_ = false;

  // Direct3D のコンテキストは複数スレッドから触れないので、フレーム到着（スレッドプール）と
  // readFrame（プラットフォームスレッド）はこの mutex で直列にする。
  std::mutex mutex_;
  com_ptr<ID3D11Device> device_;
  com_ptr<ID3D11DeviceContext> context_;
  com_ptr<ID3D11Texture2D> latest_;
  com_ptr<ID3D11Texture2D> staging_;
  int latest_width_ = 0;
  int latest_height_ = 0;
  int staging_width_ = 0;
  int staging_height_ = 0;
  int64_t sequence_ = 0;
  bool item_closed_ = false;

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
