import Security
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
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AideaStorage")!
    let channel = FlutterMethodChannel(name: "cc.aicode.aidea/v3", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "appVersion":
        result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString"))
      case "legal", "providerKeyHelp", "releases":
        // Never accept an arbitrary URL or a user-configured provider endpoint.
        let key = call.arguments as? String ?? ""
        let address: String?
        switch call.method {
        case "legal":
          address = ["terms-user", "privacy-policy"].contains(key)
            ? "https://ai.aicode.cc/\(key).html" : nil
        case "providerKeyHelp":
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
          address = pages[key]
        default:
          address = "https://github.com/mylxsw/aidea/releases/latest"
        }
        guard let address, let url = URL(string: address) else { return result(false) }
        UIApplication.shared.open(url, options: [:]) { result($0) }
      case "support":
        result(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path)
      case "read", "write", "delete":
        Self.secret(call, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func secret(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let failure = FlutterError(code: "storage", message: "Keychain unavailable", details: nil)
    guard let args = call.arguments as? [String: Any], let key = args["key"] as? String else {
      return result(failure)
    }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "cc.aicode.aidea.v3",
      kSecAttrAccount as String: key,
    ]
    var status: OSStatus
    switch call.method {
    case "write":
      guard let value = args["value"] as? String else { return result(failure) }
      let attrs: [String: Any] = [
        kSecValueData as String: Data(value.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      ]
      status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
      if status == errSecItemNotFound {
        status = SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil)
      }
    case "delete":
      status = SecItemDelete(query as CFDictionary)
      if status == errSecItemNotFound { return result(nil) }
    default:
      var item: CFTypeRef?
      var lookup = query
      lookup[kSecReturnData as String] = true
      status = SecItemCopyMatching(lookup as CFDictionary, &item)
      if status == errSecItemNotFound { return result(nil) }
      guard status == errSecSuccess, let data = item as? Data,
            let value = String(data: data, encoding: .utf8) else { return result(failure) }
      return result(value)
    }
    result(status == errSecSuccess ? nil : failure)
  }
}
