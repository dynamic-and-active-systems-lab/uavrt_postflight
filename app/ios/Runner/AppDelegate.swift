import CryptoKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PickedFolder") {
      PickedFolder.register(messenger: registrar.messenger())
    }
  }
}

/// Reads a folder picked in Files. iOS hands the app a security-scoped URL:
/// its contents can be read only between startAccessingSecurityScopedResource
/// and stopAccessingSecurityScopedResource. One call, `copyLogs`, copies the
/// log files (.csv, .json, .tlog) of the picked folder, and of each folder
/// directly inside it, into the app's temporary folder, keeping that one level
/// of folders, and returns where: the same as Android's MainActivity.kt. The
/// Dart side (lib/features/logs/log_sources.dart) takes it from there.
enum PickedFolder {
  static let channelName = "edu.nau.uavrt_field_review/picked_folder"

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "bookmark" || call.method == "resolve" {
        bookmarks(call, result)
        return
      }
      guard call.method == "copyLogs",
            let args = call.arguments as? [String: Any],
            let text = args["uri"] as? String,
            let url = URL(string: text) else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          let path = try copyLogs(url)
          DispatchQueue.main.async { result(path) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "read_failed", message: "\(error)", details: nil))
          }
        }
      }
    }
  }

  static var open: [URL] = []

  /// The log folder, kept between launches (lib/features/logs/log_root.dart):
  /// `bookmark` makes a bookmark of the picked folder; `resolve` opens it
  /// again and keeps access for the app's lifetime.
  static func bookmarks(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    do {
      if call.method == "bookmark" {
        guard let text = args["uri"] as? String, let url = URL(string: text) else {
          result(FlutterError(code: "bad_args", message: "no uri", details: nil))
          return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        result(data.base64EncodedString())
      } else {
        guard let b = args["bookmark"] as? String, let data = Data(base64Encoded: b) else {
          result(FlutterError(code: "bad_args", message: "no bookmark", details: nil))
          return
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil,
                          bookmarkDataIsStale: &stale)
        if !open.contains(url) {
          if url.startAccessingSecurityScopedResource() { open.append(url) }
        }
        result(url.path)
      }
    } catch {
      result(FlutterError(code: "bookmark_failed", message: "\(error)", details: nil))
    }
  }

  static func isLog(_ name: String) -> Bool {
    let n = name.lowercased()
    return n.hasSuffix(".csv") || n.hasSuffix(".json") || n.hasSuffix(".tlog")
  }

  static func copyFiles(from folder: URL, to dest: URL) throws -> [URL] {
    let fm = FileManager.default
    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
    let items = try fm.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
    var folders: [URL] = []
    for item in items {
      let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
      if isDir {
        folders.append(item)
      } else if isLog(item.lastPathComponent) {
        try fm.copyItem(at: item, to: dest.appendingPathComponent(item.lastPathComponent))
      }
    }
    return folders
  }

  static func copyLogs(_ url: URL) throws -> String {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }

    // One folder per picked folder, so two with the same name never mix.
    let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
      .prefix(8).map { String(format: "%02x", $0) }.joined()
    let base = FileManager.default.temporaryDirectory
      .appendingPathComponent("picked").appendingPathComponent(digest)
    try? FileManager.default.removeItem(at: base)
    let dest = base.appendingPathComponent(url.lastPathComponent)

    let inner = try copyFiles(from: url, to: dest)
    for folder in inner {
      _ = try copyFiles(from: folder, to: dest.appendingPathComponent(folder.lastPathComponent))
    }
    return dest.path
  }
}
