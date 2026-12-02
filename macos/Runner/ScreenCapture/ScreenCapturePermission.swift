import CoreGraphics

/// 「画面収録」の権限（TCC）。
enum ScreenCapturePermission {
  /// 許可済みか。ダイアログは出さない。
  static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

  /// 許可を求める。未決定ならシステムのダイアログが出る。戻り値は呼んだ時点の許可で、
  /// 許可しても、そのプロセスで撮れるようになるのは多くの場合アプリの再起動後。
  @discardableResult
  static func request() -> Bool { CGRequestScreenCaptureAccess() }
}
