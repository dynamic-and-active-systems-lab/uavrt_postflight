import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    LogFolderBookmarks.register(
      messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// Keeps the log folder readable between launches in the sandbox: a
/// security-scoped bookmark of the folder the person picked (`bookmark`),
/// resolved at each launch with access started for the app's lifetime
/// (`resolve`). The Dart side is lib/features/logs/log_root.dart.
enum LogFolderBookmarks {
  static var open: [URL] = []

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "edu.nau.uavrt_field_review/picked_folder", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      do {
        switch call.method {
        case "bookmark":
          guard let text = args["uri"] as? String, let url = URL(string: text) else {
            result(FlutterError(code: "bad_args", message: "no uri", details: nil))
            return
          }
          let data = try url.bookmarkData(
            options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
          result(data.base64EncodedString())
        case "resolve":
          guard let b = args["bookmark"] as? String, let data = Data(base64Encoded: b) else {
            result(FlutterError(code: "bad_args", message: "no bookmark", details: nil))
            return
          }
          var stale = false
          let url = try URL(
            resolvingBookmarkData: data, options: .withSecurityScope,
            relativeTo: nil, bookmarkDataIsStale: &stale)
          if !open.contains(url) {
            if url.startAccessingSecurityScopedResource() { open.append(url) }
          }
          result(url.path)
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: "bookmark_failed", message: "\(error)", details: nil))
      }
    }
  }
}
