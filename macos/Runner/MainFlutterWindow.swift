import Cocoa
import Security
import FlutterMacOS

class MainFlutterWindow: NSWindow {

  override func update() {
    super.update()
    guard !styleMask.contains(.fullScreen),
          let close = standardWindowButton(.closeButton),
          let minimize = standardWindowButton(.miniaturizeButton),
          let zoom = standardWindowButton(.zoomButton),
          let title = close.superview, minimize.superview === title, zoom.superview === title,
          let bar = title.superview, let parent = bar.superview else { return }

    // Measure in window coordinates after AppKit lays out the title bar.
    let rect = close.convert(close.bounds, to: nil)
    let dy = frame.height - 16 - rect.maxY
    if abs(dy) > 0.1 {
      // Keep the buttons inside their hit-tested title bar, including on flipped hosts.
      bar.setFrameOrigin(NSPoint(x: bar.frame.minX, y: bar.frame.minY + (parent.isFlipped ? -dy : dy)))
    }
    let dx = 16 - rect.minX
    if abs(dx) > 0.1 {
      // Preserve native spacing and the full width of the window drag region.
      for button in [close, minimize, zoom] {
        button.setFrameOrigin(NSPoint(x: button.frame.minX + dx, y: button.frame.minY))
      }
    }
  }

  private func dragWindow(from start: [Double]?) {
    guard !styleMask.contains(.fullScreen), isMovable,
          let event = NSApp.currentEvent, event.window === self,
          event.type == .leftMouseDown || event.type == .leftMouseDragged else { return }
    // The first drag event can arrive before Flutter finishes hit testing.
    // Account for that displacement before handing the rest to AppKit.
    if event.type == .leftMouseDragged, let start, start.count == 2 {
      let point = event.locationInWindow
      setFrameOrigin(NSPoint(x: frame.minX + point.x - start[0],
                             y: frame.minY + point.y - (frame.height - start[1])))
    }
    // A short drag may already have ended while the channel call was in flight.
    if NSEvent.pressedMouseButtons & 1 != 0 { performDrag(with: event) }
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
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "dragWindow" {
        self?.dragWindow(from: call.arguments as? [Double])
        result(nil)
        return
      }
      handleStorage(call, result: result)
    }

    super.awakeFromNib()
  }
}

// Keep the original service and login keychain for already saved credentials.
// Never fall back to UserDefaults when the keychain is locked or unavailable.
private let storageQueue = DispatchQueue(label: "cc.aicode.aidea.storage")

// The existing login keychain is file-based. Its interaction switch is
// process-wide. Scope it to a single synchronous call on storageQueue.
private func keychainStatus(interactive: Bool, _ perform: () -> OSStatus) -> OSStatus {
  if interactive { return perform() }
  var wasAllowed = DarwinBoolean(false)
  let status = SecKeychainGetUserInteractionAllowed(&wasAllowed)
  guard status == errSecSuccess else { return status }
  if !wasAllowed.boolValue { return perform() }
  let disable = SecKeychainSetUserInteractionAllowed(false)
  guard disable == errSecSuccess else { return disable }
  defer { SecKeychainSetUserInteractionAllowed(true) }
  return perform()
}

// Paths alone do not restore sandbox access after a relaunch.
private let directoryKey = "v3.directoryBookmarks"
private let acpDirectoryKey = "v3.acpDirectory"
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
  if call.method == "scheduleTimeZone" {
    result(TimeZone.current.identifier)
    return
  }
  if call.method == "acpDirectory" {
    result(UserDefaults.standard.string(forKey: acpDirectoryKey))
    return
  }
  if call.method == "rememberAcpDirectory", let path = call.arguments as? String {
    let root = canonical(path)
    guard activeDirectories[root] != nil else { result(false); return }
    UserDefaults.standard.set(root, forKey: acpDirectoryKey)
    result(true)
    return
  }
  if call.method == "revokeDirectory", let path = call.arguments as? String {
    let root = canonical(path)
    activeDirectories.removeValue(forKey: root)?.stopAccessingSecurityScopedResource()
    let defaults = UserDefaults.standard
    let bookmarks = defaults.dictionary(forKey: directoryKey) as? [String: Data] ?? [:]
    defaults.set(bookmarks.filter { canonical($0.key) != root }, forKey: directoryKey)
    if defaults.string(forKey: acpDirectoryKey) == root { defaults.removeObject(forKey: acpDirectoryKey) }
    result(true)
    return
  }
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
  if call.method == "workspaceAccess", let path = call.arguments as? String {
    let root = canonical(path)
    let manager = FileManager.default
    result(activeDirectories[root] != nil && manager.isReadableFile(atPath: root)
           && manager.isWritableFile(atPath: root) && manager.isExecutableFile(atPath: root))
    return
  }
  if call.method == "openDirectory", let path = call.arguments as? String {
    guard let url = activeDirectories[canonical(path)], url.hasDirectoryPath else {
      result(false)
      return
    }
    result(NSWorkspace.shared.open(url))
    return
  }
  if call.method == "reveal", let path = call.arguments as? String {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    result(nil)
    return
  }
  if call.method == "providerKeyHelp", let vendor = call.arguments as? String {
    // Only accept a preset identifier. User-entered endpoints and keys never leave the form here.
    let pages = [
      "openai": "https://platform.openai.com/api-keys",
      "anthropic": "https://platform.claude.com/docs/en/get-api-key",
      "gemini": "https://aistudio.google.com/apikey",
      "openrouter": "https://openrouter.ai/settings/keys",
      "deepseek": "https://api-docs.deepseek.com/zh-cn/",
      "qwen": "https://help.aliyun.com/zh/model-studio/get-api-key",
      "kimi": "https://platform.moonshot.cn/console/api-keys",
      "glm": "https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys",
      "doubao": "https://console.volcengine.com/ark/region:cn-beijing/docs/api-key",
      "minimax": "https://platform.minimaxi.com/user-center/basic-information/interface-key",
    ]
    guard let page = pages[vendor], let url = URL(string: page) else {
      result(false)
      return
    }
    result(NSWorkspace.shared.open(url))
    return
  }
  if call.method == "releases", let url = URL(string: "https://github.com/mylxsw/aidea/releases/latest") {
    result(NSWorkspace.shared.open(url))
    return
  }
  if call.method == "openMcpLogin", let address = call.arguments as? String,
     let url = URL(string: address), url.scheme == "https", url.path == "/authorize",
     url.user == nil, url.password == nil, url.host != nil {
    result(NSWorkspace.shared.open(url))
    return
  }
  if call.method == "legal", let page = call.arguments as? String,
     ["terms-user", "privacy-policy"].contains(page),
     let url = URL(string: "https://ai.aicode.cc/\(page).html") {
    result(NSWorkspace.shared.open(url))
    return
  }
  if call.method == "appVersion" {
    result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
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
  let interactive = args["interactive"] as? Bool == true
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
      status = keychainStatus(interactive: interactive) {
        SecItemCopyMatching(query as CFDictionary, &item)
      }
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
      status = keychainStatus(interactive: interactive) {
        SecItemDelete(query as CFDictionary)
      }
      if status == errSecItemNotFound { status = errSecSuccess }
    }
    let reply: Any? = status == errSecSuccess ? value : FlutterError(
      code: "keychain", message: "Keychain unavailable", details: Int(status))
    DispatchQueue.main.async { result(reply) }
  }
}
