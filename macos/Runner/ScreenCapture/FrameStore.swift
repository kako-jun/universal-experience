import CoreVideo
import Foundation

/// 最新の撮影フレームと、その番号の保持。撮影のキュー（書き込み）とメインスレッド
/// （読み出し）で共有するので、すべて 1 つのロックで守る。
final class FrameStore {
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  private var sequenceValue: Int64 = 0

  var sequence: Int64 {
    lock.lock()
    defer { lock.unlock() }
    return sequenceValue
  }

  func update(_ buffer: CVPixelBuffer) {
    lock.lock()
    latest = buffer
    sequenceValue += 1
    lock.unlock()
  }

  /// 最新のフレームと番号。まだ 1 枚も届いていなければ nil。
  func snapshot() -> (buffer: CVPixelBuffer, sequence: Int64)? {
    lock.lock()
    defer { lock.unlock() }
    guard let latest else { return nil }
    return (latest, sequenceValue)
  }

  func reset() {
    lock.lock()
    latest = nil
    sequenceValue = 0
    lock.unlock()
  }
}
