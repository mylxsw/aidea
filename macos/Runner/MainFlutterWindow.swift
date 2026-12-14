import Cocoa
import Security
import FlutterMacOS

class MainFlutterWindow: NSWindow {

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController.init()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    let available = screen?.visibleFrame.size ?? NSSize(width: 1240, height: 850)
    setContentSize(NSSize(width: min(1240, available.width), height: min(820, available.height - 30)))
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

private func handleStorage(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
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
