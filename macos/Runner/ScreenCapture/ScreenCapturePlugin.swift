import Cocoa
import FlutterMacOS

/// `universal_experience/live_capture` チャネルの macOS 実装（`windows/screen_capture/
/// screen_capture_plugin.cpp` と同じ契約）。権限・撮影・フレーム保持・座標変換は
/// それぞれ別ファイルに分け、ここはチャネルの受け口と状態の管理だけを持つ。
final class ScreenCapturePlugin {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var streamer: ScreenCaptureStreamer?
  /// start / stop のたびに進める。start の await 中に stop / 再 start が来たら古い方を捨てる。
  private var generation: UInt64 = 0
  private var lastSentSequence: Int64 = -1
  private var lastSentRect: PixelRect?
  private static let diag = ProcessInfo.processInfo.environment["UE_CAPTURE_DIAG"] == "1"

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(
      name: "universal_experience/live_capture", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    stopCapture()
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "probe":
      // ScreenCaptureKit は macOS 12.3 以降。配備ターゲットは 13.0 なので常に使える。
      // 権限は start で確かめる（ここで聞くと起動のたびにダイアログが出かねない）。
      result(["available": true, "reason": NSNull()])
    case "start":
      start(result)
    case "stop":
      stopCapture()
      result(nil)
    case "setHidden", "frameSequence":
      // 窓は撮影から除外済みなので隠す必要が無い（setHidden）。番号だけ返す。
      result(NSNumber(value: streamer?.store.sequence ?? 0))
    case "readFrame":
      let args = call.arguments as? [String: Any]
      let maxPixels = (args?["maxPixels"] as? NSNumber)?.intValue ?? 0
      result(readFrame(maxPixels: maxPixels))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startResult(_ error: String, _ message: String) -> [String: Any] {
    ["error": error, "message": message, "restoreToken": ""]
  }

  private func start(_ result: @escaping FlutterResult) {
    stopCapture()
    guard ScreenCapturePermission.isGranted else {
      // 初回はここでシステムのダイアログが出る。許可しても、撮れるのはアプリの
      // 再起動後のことが多いので、Dart 側は設定窓へ戻して「画面収録」へ案内する。
      ScreenCapturePermission.request()
      result(startResult("permissionRequired", "screenRecordingPermission"))
      return
    }
    generation &+= 1
    let mine = generation
    let streamer = ScreenCaptureStreamer { [weak self] reason in
      // 古い撮影の stopped が、いまの撮影を止めないよう世代を確かめる。
      guard let self, self.generation == mine else { return }
      self.notifyStopped(reason)
    }
    self.streamer = streamer
    Task { @MainActor [weak self] in
      do {
        try await streamer.start()
        guard let self, self.generation == mine else {
          streamer.stop()
          result(["error": "failed", "message": "superseded", "restoreToken": ""])
          return
        }
        result(self.startResult("none", ""))
      } catch {
        streamer.stop()
        guard let self, self.generation == mine else {
          result(["error": "failed", "message": "superseded", "restoreToken": ""])
          return
        }
        self.streamer = nil
        // 許可が取り消された等で撮れないときも権限の案内に寄せる。
        let denied = !ScreenCapturePermission.isGranted
        result(
          self.startResult(
            denied ? "permissionRequired" : "failed", "\(error)"))
      }
    }
  }

  private func stopCapture() {
    generation &+= 1
    streamer?.stop()
    streamer = nil
    lastSentSequence = -1
    lastSentRect = nil
  }

  /// 撮影を続けられなくなった。Dart へ stopped を送り、設定窓へ戻してもらう。
  private func notifyStopped(_ reason: String) {
    channel.invokeMethod("stopped", arguments: ["reason": reason])
    stopCapture()
  }

  private func readFrame(maxPixels: Int) -> Any? {
    guard let streamer, let view = window?.contentView, let win = view.window,
      let snap = streamer.store.snapshot()
    else { return nil }
    let viewFrame = win.convertToScreen(view.convert(view.bounds, to: nil))
    guard
      let rect = WindowRectConverter.pixelRect(
        viewFrame: viewFrame, displayFrame: streamer.displayFrame,
        frameWidth: CVPixelBufferGetWidth(snap.buffer),
        frameHeight: CVPixelBufferGetHeight(snap.buffer))
    else { return nil }
    // 番号も矩形も前回送ったものと同じなら送らない。Windows 版（ReadFrame）と同じ条件で、
    // 送った値は切り出しに成功したときだけ更新し、撮影を止めたとき（stopCapture）に戻す。
    if snap.sequence == lastSentSequence && rect == lastSentRect { return nil }
    let t0 = Self.diag ? DispatchTime.now().uptimeNanoseconds : 0
    guard let cropped = FrameCropper.crop(snap.buffer, rect: rect, maxPixels: maxPixels)
    else { return nil }
    if Self.diag {
      // 切り出し（IOSurface のロック・BGRA→RGBA・間引き）の所要時間。環境変数
      // UE_CAPTURE_DIAG=1 で起動したときだけ出す。
      let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
      NSLog("[ue-capture] crop %dx%d seq=%lld %.2fms", cropped.width, cropped.height, snap.sequence, ms)
    }
    lastSentSequence = snap.sequence
    lastSentRect = rect
    return [
      "sequence": NSNumber(value: snap.sequence),
      "width": cropped.width,
      "height": cropped.height,
      // 窓は撮影から除外済み。窓の下は常に実画面。
      "unprimed": false,
      "pixels": FlutterStandardTypedData(bytes: cropped.rgba),
    ]
  }
}
