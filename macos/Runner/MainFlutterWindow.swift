import Cocoa
import Security
import FlutterMacOS

class MainFlutterWindow: NSWindow {

  // Full-size content keeps AppKit's traffic lights on a shorter title bar.
  // Move the container, not the controls, to preserve hit testing and spacing.
  override func update() {
    super.update()
    guard !styleMask.contains(.fullScreen),
          let close = standardWindowButton(.closeButton),
          let bar = close.superview?.superview, let parent = bar.superview else { return }
    let center = close.convert(close.bounds, to: parent).midY
    let target = parent.isFlipped ? parent.bounds.minY + 28 : parent.bounds.maxY - 28
    if abs(center - target) > 0.1 {
      bar.setFrameOrigin(NSPoint(x: bar.frame.minX, y: bar.frame.minY + target - center))
    }
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController.init()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    let available = screen?.visibleFrame.size ?? NSSize(width: 1240, height: 850)
    setContentSize(NSSize(width: min(1240, available.width), height: min(820, available.height - 30)))
    minSize = NSSize(width: 800, height: 560)
    center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(name: "cc.aicode.aidea/v3",
                                      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler(handleStorage)

    super.awakeFromNib()
  }
}

// The login keychain works with ad-hoc signatures without an access group.
// Never fall back to UserDefaults when the keychain is locked or unavailable.
private let storageQueue = DispatchQueue(label: "cc.aicode.aidea.storage")

// Paths alone do not restore sandbox access after a relaunch.
private let directoryKey = "v3.directoryBookmarks"
private var activeDirectories: [String: URL] = [:]
private var picking = false

private func canonical(_ path: String) -> String {
  URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
}

private func syncDirectories(_ paths: Set<String>) -> [String] {
  let requested = Set(paths.map(canonical))
  for path in Set(activeDirectories.keys).subtracting(requested) {
    activeDirectories.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
  }
  let bookmarks = UserDefaults.standard.dictionary(forKey: directoryKey) as? [String: Data] ?? [:]
  var failed = Set<String>()
  for path in requested where activeDirectories[path] == nil {
    var stale = false
    guard let data = bookmarks[path] ?? bookmarks.first(where: { canonical($0.key) == path })?.value,
          let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale),
          url.startAccessingSecurityScopedResource() else {
      failed.insert(path)
      continue
    }
    guard canonical(url.path) == path else {
      url.stopAccessingSecurityScopedResource()
      failed.insert(path)
      continue
    }
    do {
      if stale { try rememberDirectory(url) }
      activeDirectories[path] = url
    } catch {
      url.stopAccessingSecurityScopedResource()
      failed.insert(path)
    }
  }
  return failed.sorted()
}

private func rememberDirectory(_ url: URL) throws {
  let data = try url.bookmarkData(options: .withSecurityScope,
                                  includingResourceValuesForKeys: nil, relativeTo: nil)
  var bookmarks = UserDefaults.standard.dictionary(forKey: directoryKey) as? [String: Data] ?? [:]
  bookmarks[canonical(url.path)] = data
  UserDefaults.standard.set(bookmarks, forKey: directoryKey)
}

private func handleStorage(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
  if call.method == "directories", let paths = call.arguments as? [String] {
    result(syncDirectories(Set(paths)))
    return
  }
  if call.method == "directory" || call.method == "file" {
    guard !picking else { result(nil); return }
    picking = true
    let picker = NSOpenPanel()
    picker.canChooseDirectories = call.method == "directory"
    picker.canChooseFiles = !picker.canChooseDirectories
    picker.begin { response in
      defer { picking = false }
      guard response == .OK, let url = picker.url else { result(nil); return }
      if picker.canChooseDirectories {
        do { try rememberDirectory(url) }
        catch {
          result(FlutterError(code: "bookmark", message: "目录授权失败，请重新授权", details: nil))
          return
        }
      }
      result(picker.canChooseDirectories ? canonical(url.path) : url.path)
    }
    return
  }
  if call.method == "dictate" {
    result(NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil))
    return
  }
  if call.method == "exportMarkdown", let args = call.arguments as? [String: String],
     let name = args["name"], let body = args["body"] {
    guard !picking else { result(false); return }
    picking = true
    let panel = NSSavePanel()
    panel.nameFieldStringValue = (name as NSString).lastPathComponent
    panel.begin { response in
      defer { picking = false }
      guard response == .OK, let url = panel.url else { result(false); return }
      do {
        try body.write(to: url, atomically: true, encoding: .utf8)
        result(true)
      } catch {
        result(FlutterError(code: "export", message: "导出失败", details: nil))
      }
    }
    return
  }
  if call.method == "reveal", let path = call.arguments as? String {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    result(nil)
    return
  }
  if call.method == "legal", let page = call.arguments as? String,
     ["terms-user", "privacy-policy"].contains(page),
     let url = URL(string: "https://ai.aicode.cc/\(page).html") {
    result(NSWorkspace.shared.open(url))
    return
  }
  if call.method == "support" {
    result(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path)
    return
  }
  guard let args = call.arguments as? [String: Any], let key = args["key"] as? String,
        ["read", "write", "delete"].contains(call.method) else {
    result(FlutterMethodNotImplemented)
    return
  }
  storageQueue.async {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "cc.aicode.aidea") + ".v3",
      kSecAttrAccount as String: key,
      kSecUseDataProtectionKeychain as String: false
    ]
    var value: String?
    var status: OSStatus = errSecParam
    switch call.method {
    case "read":
      query[kSecReturnData as String] = true
      var item: CFTypeRef?
      status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecSuccess {
        value = (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
        if value == nil { status = errSecDecode }
      } else if status == errSecItemNotFound { status = errSecSuccess }
    case "write":
      if let text = args["value"] as? String {
        let data = Data(text.utf8)
        status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
          query[kSecValueData as String] = data
          status = SecItemAdd(query as CFDictionary, nil)
        }
      }
    default:
      status = SecItemDelete(query as CFDictionary)
      if status == errSecItemNotFound { status = errSecSuccess }
    }
    let reply: Any? = status == errSecSuccess ? value : FlutterError(
      code: "keychain", message: "Keychain unavailable", details: Int(status))
    DispatchQueue.main.async { result(reply) }
  }
}
