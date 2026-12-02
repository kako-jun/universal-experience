import CoreVideo
import XCTest

@testable import universal_experience

/// ライブキャプチャの純粋関数（座標変換・切り出し）の単体テスト (#3)。
class ScreenCaptureTests: XCTestCase {
  // 1440x900 ポイントの主ディスプレイを Retina（2880x1800 ピクセル）で撮った想定。
  private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)

  func testRetinaScaleAndFlippedY() {
    // 左下原点で (100,50) から 400x300 の窓 → 左上原点では y = 900-(50+300) = 550。
    let view = CGRect(x: 100, y: 50, width: 400, height: 300)
    let r = WindowRectConverter.pixelRect(
      viewFrame: view, displayFrame: display, frameWidth: 2880, frameHeight: 1800)
    XCTAssertEqual(r, PixelRect(x: 200, y: 1100, width: 800, height: 600))
  }

  func testNonRetinaScaleIsOne() {
    let view = CGRect(x: 10, y: 20, width: 100, height: 80)
    let r = WindowRectConverter.pixelRect(
      viewFrame: view, displayFrame: display, frameWidth: 1440, frameHeight: 900)
    XCTAssertEqual(r, PixelRect(x: 10, y: 800, width: 100, height: 80))
  }

  func testFractionalEdgesRoundOutward() {
    let view = CGRect(x: 0.4, y: 0, width: 10.2, height: 10)
    let r = WindowRectConverter.pixelRect(
      viewFrame: view, displayFrame: display, frameWidth: 1440, frameHeight: 900)
    XCTAssertEqual(r?.x, 0)
    XCTAssertEqual(r?.width, 11)  // floor(0.4)=0 .. ceil(10.6)=11
  }

  func testDegenerateInputsReturnNil() {
    XCTAssertNil(
      WindowRectConverter.pixelRect(
        viewFrame: .zero, displayFrame: .zero, frameWidth: 10, frameHeight: 10))
    XCTAssertNil(
      WindowRectConverter.pixelRect(
        viewFrame: .zero, displayFrame: display, frameWidth: 0, frameHeight: 10))
  }

  private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
    let b = buffer!
    CVPixelBufferLockBaseAddress(b, [])
    let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let rowBytes = CVPixelBufferGetBytesPerRow(b)
    for y in 0..<height {
      for x in 0..<width {
        let p = base + y * rowBytes + x * 4
        p[0] = 30  // B
        p[1] = 20  // G
        p[2] = UInt8(x)  // R = x
        p[3] = 0
      }
    }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
  }

  func testCropSwapsBGRAToRGBAAndSetsOpaqueAlpha() {
    let buffer = makeBuffer(width: 16, height: 8)
    let c = FrameCropper.crop(
      buffer, rect: PixelRect(x: 4, y: 2, width: 4, height: 2), maxPixels: 0)
    XCTAssertEqual(c?.width, 4)
    XCTAssertEqual(c?.height, 2)
    let bytes = [UInt8](c!.rgba)
    XCTAssertEqual(Array(bytes[0..<4]), [4, 20, 30, 255])  // x=4 の画素
    XCTAssertEqual(Array(bytes[4..<8]), [5, 20, 30, 255])
  }

  func testCropClipsToFrameWhenWindowOverhangs() {
    let buffer = makeBuffer(width: 16, height: 8)
    let c = FrameCropper.crop(
      buffer, rect: PixelRect(x: 12, y: -2, width: 10, height: 6), maxPixels: 0)
    XCTAssertEqual(c?.width, 4)  // 12..16
    XCTAssertEqual(c?.height, 4)  // 0..4
  }

  func testCropOutsideFrameReturnsNil() {
    let buffer = makeBuffer(width: 16, height: 8)
    XCTAssertNil(
      FrameCropper.crop(buffer, rect: PixelRect(x: 20, y: 0, width: 4, height: 4), maxPixels: 0))
  }

  func testCropDownsamplesByIntegerStep() {
    let buffer = makeBuffer(width: 16, height: 8)
    let c = FrameCropper.crop(
      buffer, rect: PixelRect(x: 0, y: 0, width: 16, height: 8), maxPixels: 32)
    // 128 画素 > 32 → step = ceil(sqrt(4)) = 2 → 8x4。
    XCTAssertEqual(c?.width, 8)
    XCTAssertEqual(c?.height, 4)
  }
}
