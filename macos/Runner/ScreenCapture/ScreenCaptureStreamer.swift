import Cocoa
import CoreMedia
import ScreenCaptureKit

/// ScreenCaptureKit の SCStream を 1 本持ち、届いたフレームを [FrameStore] へ入れる。
///
/// 自分のアプリを丸ごと撮影から除外する（`excludingApplications`）ので、ルーペ窓は
/// 撮られる絵に写らない = フィードバックしない（Windows の WDA_EXCLUDEFROMCAPTURE と同じ）。
final class ScreenCaptureStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
  enum StartError: Error {
    case noDisplay
  }

  private let store: FrameStore
  private let onStopped: (String) -> Void
  private let queue = DispatchQueue(label: "universal_experience.screen_capture")
  private var stream: SCStream?
  private let stateLock = NSLock()
  private var active = false

  /// 撮影しているディスプレイ（主ディスプレイ）の Cocoa 座標の枠。
  private(set) var displayFrame: CGRect = .zero

  init(store: FrameStore, onStopped: @escaping (String) -> Void) {
    self.store = store
    self.onStopped = onStopped
  }

  func start() async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let mainId = CGMainDisplayID()
    guard let display = content.displays.first(where: { $0.displayID == mainId })
    else { throw StartError.noDisplay }
    let pid = ProcessInfo.processInfo.processIdentifier
    let myApps = content.applications.filter { $0.processID == pid }
    let filter = SCContentFilter(
      display: display, excludingApplications: myApps, exceptingWindows: [])

    let scale = NSScreen.screens.first?.backingScaleFactor ?? 1
    let config = SCStreamConfiguration()
    config.width = Int(Double(display.width) * Double(scale))
    config.height = Int(Double(display.height) * Double(scale))
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = false
    config.queueDepth = 4
    config.minimumFrameInterval = CMTime(value: 1, timescale: 60)

    let stream = SCStream(filter: filter, configuration: config, delegate: self)
    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    displayFrame = NSScreen.screens.first?.frame ?? .zero
    setActive(true)
    do {
      try await stream.startCapture()
    } catch {
      setActive(false)
      throw error
    }
    self.stream = stream
  }

  func stop() {
    setActive(false)
    let s = stream
    stream = nil
    store.reset()
    if let s { Task { try? await s.stopCapture() } }
  }

  private func setActive(_ value: Bool) {
    stateLock.lock()
    active = value
    stateLock.unlock()
  }

  private var isActive: Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    return active
  }

  // MARK: SCStreamOutput

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .screen, isActive, sampleBuffer.isValid else { return }
    // 画面に変化が無いときは画像の無い idle / blank フレームが来る。complete だけ使う。
    guard
      let attachments = CMSampleBufferGetSampleAttachmentsArray(
        sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let raw = attachments.first?[.status] as? Int,
      SCFrameStatus(rawValue: raw) == .complete,
      let buffer = sampleBuffer.imageBuffer
    else { return }
    store.update(buffer)
  }

  // MARK: SCStreamDelegate

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    guard isActive else { return }
    setActive(false)
    DispatchQueue.main.async { [onStopped] in onStopped("streamStopped") }
  }
}
