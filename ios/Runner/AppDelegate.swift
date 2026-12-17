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
