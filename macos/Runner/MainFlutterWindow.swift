import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // ルーペ窓のライブ画面キャプチャ (#3)。窓と同じ寿命で持つ。
  private var screenCapture: ScreenCapturePlugin?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    screenCapture = ScreenCapturePlugin(
      messenger: flutterViewController.engine.binaryMessenger, window: self)

    super.awakeFromNib()
  }
}
