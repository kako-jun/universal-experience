import CoreVideo
import Foundation

/// 切り出した RGBA（A=255）。
struct CroppedFrame {
  var width: Int
  var height: Int
  var rgba: Data
}

/// BGRA の撮影フレームから窓の矩形を切り出して RGBA にする。
///
/// 窓が画面の端からはみ出すときは、画面と交差する部分だけを返す（Dart が窓全体へ
/// 伸ばす。Linux・Windows と同じ）。大きい窓は整数 step で間引く（Windows の `Crop`・
/// Linux の `Backdrop::CropRgba` と同じ割り付け）。
enum FrameCropper {
  static func crop(
    _ buffer: CVPixelBuffer, rect: PixelRect, maxPixels: Int
  ) -> CroppedFrame? {
    let frameW = CVPixelBufferGetWidth(buffer)
    let frameH = CVPixelBufferGetHeight(buffer)
    let x0 = max(rect.x, 0)
    let y0 = max(rect.y, 0)
    let x1 = min(rect.x + rect.width, frameW)
    let y1 = min(rect.y + rect.height, frameH)
    let cw = x1 - x0
    let ch = y1 - y0
    guard cw > 0, ch > 0 else { return nil }

    var step = 1
    let pixels = cw * ch
    if maxPixels > 0 && pixels > maxPixels {
      step = Int((Double(pixels) / Double(maxPixels)).squareRoot().rounded(.up))
      let shortSide = min(cw, ch)
      let longSide = max(cw, ch)
      if shortSide < step {
        let need = longSide / (maxPixels + 1) + 1
        if need > step { step = need }
      }
    }
    let ow = max(1, cw / step)
    let oh = max(1, ch / step)

    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess,
      let base = CVPixelBufferGetBaseAddress(buffer)
    else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    let src = base.assumingMemoryBound(to: UInt8.self)

    var out = Data(count: ow * oh * 4)
    out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
      guard let dst = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
      var d = 0
      for oy in 0..<oh {
        let y = y0 + (2 * oy + 1) * ch / (2 * oh)
        let row = src + y * rowBytes
        for ox in 0..<ow {
          let x = x0 + (2 * ox + 1) * cw / (2 * ow)
          let p = row + x * 4
          dst[d] = p[2]  // BGRA → RGBA
          dst[d + 1] = p[1]
          dst[d + 2] = p[0]
          dst[d + 3] = 255
          d += 4
        }
      }
    }
    return CroppedFrame(width: ow, height: oh, rgba: out)
  }
}
