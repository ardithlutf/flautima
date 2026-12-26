import Cocoa
import FlutterMacOS
import Security

/// Runtime mode detection for the Flutter runner.
///
/// A scheduled job fired by a launchd agent launches the app binary with
/// `--flautima-job=<id>` and/or `FLAUTIMA_JOB_ID=<id>` in the environment.
/// In that mode no window is shown: Dart executes the job headlessly and exits.
enum FlautimaRuntime {
  static var headlessJobId: String? {
    if let env = ProcessInfo.processInfo.environment["FLAUTIMA_JOB_ID"], !env.isEmpty {
      return env
    }
    let args = ProcessInfo.processInfo.arguments
    for (index, arg) in args.enumerated() {
      if arg == "--flautima-job", index + 1 < args.count {
        return args[index + 1]
      }
      if arg.hasPrefix("--flautima-job=") {
        return String(arg.dropFirst("--flautima-job=".count))
      }
    }
    return nil
  }

  static var isHeadless: Bool { headlessJobId != nil }
}

class MainFlutterWindow: NSWindow {
  private var nativeChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    if FlautimaRuntime.isHeadless {
      // Never flash a window or dock icon when running a scheduled job.
      NSApp.setActivationPolicy(.prohibited)
      self.setIsVisible(false)
      self.orderOut(nil)
    } else {
      self.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 820), display: true)
      self.minSize = NSSize(width: 1080, height: 720)
      self.center()
      self.title = "Flautima"
    }

    let channel = FlutterMethodChannel(
      name: "flautima/native",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    nativeChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleNativeCall(call, result: result)
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  // MARK: - Native bridge

  private func handleNativeCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "pickDirectory":
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.allowsMultipleSelection = false
      panel.canCreateDirectories = true
      panel.prompt = "Select"
      panel.message = args["message"] as? String ?? "Choose a Flutter project folder"
      if let initial = args["initialDirectory"] as? String, !initial.isEmpty {
        panel.directoryURL = URL(fileURLWithPath: initial)
      }
      let response = panel.runModal()
      result(response == .OK ? panel.url?.path : nil)
    case "pickFile":
      let panel = NSOpenPanel()
      panel.canChooseDirectories = false
      panel.canChooseFiles = true
      panel.allowsMultipleSelection = false
      panel.prompt = "Select"
      panel.message = args["message"] as? String ?? "Choose a file"
      if let initial = args["initialDirectory"] as? String, !initial.isEmpty {
        panel.directoryURL = URL(fileURLWithPath: initial)
      }
      let response = panel.runModal()
      result(response == .OK ? panel.url?.path : nil)
    case "revealInFinder":
      if let path = args["path"] as? String {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
          NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
      }
      result(nil)
    case "openExternal":
      if let path = args["path"] as? String {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
      }
      result(nil)
    case "getLaunchArguments":
      result(ProcessInfo.processInfo.arguments)
    case "trashPath":
      guard let path = args["path"] as? String, FileManager.default.fileExists(atPath: path) else {
        result(false)
        return
      }
      NSWorkspace.shared.recycle([URL(fileURLWithPath: path)]) { _, error in
        DispatchQueue.main.async { result(error == nil) }
      }
    case "keychainSet":
      guard let service = args["service"] as? String,
            let account = args["account"] as? String,
            let secret = args["secret"] as? String else {
        result(FlutterError(code: "bad_args", message: "service, account and secret are required", details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = MainFlutterWindow.keychainSet(service: service, account: account, secret: secret)
        DispatchQueue.main.async { result(outcome) }
      }
    case "keychainGet":
      guard let service = args["service"] as? String,
            let account = args["account"] as? String else {
        result(FlutterError(code: "bad_args", message: "service and account are required", details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = MainFlutterWindow.keychainGet(service: service, account: account)
        DispatchQueue.main.async { result(outcome) }
      }
    case "keychainDelete":
      guard let service = args["service"] as? String,
            let account = args["account"] as? String else {
        result(FlutterError(code: "bad_args", message: "service and account are required", details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = MainFlutterWindow.keychainDelete(service: service, account: account)
        DispatchQueue.main.async { result(outcome) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Keychain helpers

  private static func keychainQuery(service: String, account: String) -> [String: Any] {
    return [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  private static func keychainSet(service: String, account: String, secret: String) -> Any {
    let data = Data(secret.utf8)
    var query = keychainQuery(service: service, account: account)
    let attributes: [String: Any] = [kSecValueData as String: data]
    let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if updateStatus == errSecSuccess {
      return true
    }
    if updateStatus == errSecItemNotFound {
      query[kSecValueData as String] = data
      let addStatus = SecItemAdd(query as CFDictionary, nil)
      if addStatus == errSecSuccess {
        return true
      }
      return FlutterError(code: "keychain_error", message: "Keychain add failed (OSStatus \(addStatus))", details: nil)
    }
    return FlutterError(code: "keychain_error", message: "Keychain update failed (OSStatus \(updateStatus))", details: nil)
  }

  private static func keychainGet(service: String, account: String) -> Any? {
    var query = keychainQuery(service: service, account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess {
      if let data = item as? Data, let secret = String(data: data, encoding: .utf8) {
        return secret
      }
      return nil
    }
    if status == errSecItemNotFound {
      return nil
    }
    return FlutterError(code: "keychain_error", message: "Keychain read failed (OSStatus \(status))", details: nil)
  }

  private static func keychainDelete(service: String, account: String) -> Any {
    let query = keychainQuery(service: service, account: account)
    let status = SecItemDelete(query as CFDictionary)
    if status == errSecSuccess || status == errSecItemNotFound {
      return true
    }
    return FlutterError(code: "keychain_error", message: "Keychain delete failed (OSStatus \(status))", details: nil)
  }
}
