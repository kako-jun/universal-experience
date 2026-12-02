import CoreGraphics

/// 撮影フレームのピクセル座標での矩形（原点は左上）。
struct PixelRect: Equatable {
  var x: Int
  var y: Int
  var width: Int
  var height: Int
}

/// 窓の描画域（Cocoa のスクリーン座標、単位はポイント、原点は主画面の左下）を、
/// 撮影フレームのピクセル座標（原点は左上）へ変える純粋関数。
///
/// - 縦方向は原点が反転する（Cocoa は左下、撮影フレームは左上）。
/// - Retina はポイントとピクセルの比が 2 になる。比は backingScaleFactor を信じず、
///   実際に届いたフレームの大きさ ÷ ディスプレイのポイント幅で求める（Windows 版の
///   `ViewRect` と同じ。拡大率の設定・縮小撮影でも狂わない）。
enum WindowRectConverter {
  static func pixelRect(
    viewFrame: CGRect,
    displayFrame: CGRect,
    frameWidth: Int,
    frameHeight: Int
  ) -> PixelRect? {
    guard displayFrame.width > 0, displayFrame.height > 0,
      frameWidth > 0, frameHeight > 0
    else { return nil }
    let sx = Double(frameWidth) / Double(displayFrame.width)
    let sy = Double(frameHeight) / Double(displayFrame.height)
    // 左上原点のポイント座標（ディスプレイの左上が 0,0）。
    let left = Double(viewFrame.minX - displayFrame.minX)
    let right = Double(viewFrame.maxX - displayFrame.minX)
    let top = Double(displayFrame.maxY - viewFrame.maxY)
    let bottom = Double(displayFrame.maxY - viewFrame.minY)
    let x0 = Int((left * sx).rounded(.down))
    let y0 = Int((top * sy).rounded(.down))
    let x1 = Int((right * sx).rounded(.up))
    let y1 = Int((bottom * sy).rounded(.up))
    return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
  }
}
