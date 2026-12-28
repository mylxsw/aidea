import Security
import Flutter
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Darwin

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let documents = AideaDocuments()
  private var launchHandoffObservation: NSKeyValueObservation?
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
      case "waitForLaunchHandoff":
        self.waitForLaunchHandoff(registrar.viewController as? FlutterViewController, result)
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
      case "importFile", "importPhoto", "capturePhoto", "exportMarkdown":
        DispatchQueue.main.async { self.documents.handle(call, result) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func waitForLaunchHandoff(_ controller: FlutterViewController?, _ result: @escaping FlutterResult) {
    guard let controller else { return result(false) }
    guard !controller.isDisplayingFlutterUI else { return result(true) }

    // Flutter sets this only once its native splash has been removed.
    launchHandoffObservation = controller.observe(\.isDisplayingFlutterUI, options: .new) { [weak self] _, change in
      guard change.newValue == true else { return }
      self?.launchHandoffObservation = nil
      result(true)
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

// Only explicit system-picker selections enter the sandbox. This coordinator
// owns a single request until dismissal and completes each Flutter result once.
private final class AideaDocuments: NSObject, UIDocumentPickerDelegate,
  PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate,
  UIAdaptivePresentationControllerDelegate {
  private final class Request {
    let result: FlutterResult
    let root: URL?
    var controller: UIViewController?
    var temporaryDirectory: URL?
    var selected = false
    var finishing = false

    init(_ result: @escaping FlutterResult, root: URL?) {
      self.result = result
      self.root = root
    }
  }

  private var active: Request?

  func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard active == nil else {
      return result(FlutterError(code: "picker_busy", message: "Another picker is active", details: nil))
    }
    guard let args = call.arguments as? [String: Any] else {
      return result(FlutterError(code: "arguments", message: "Invalid document arguments", details: nil))
    }
    // Simulators and some iPads have no camera; let Flutter explain that.
    if call.method == "capturePhoto" && !UIImagePickerController.isSourceTypeAvailable(.camera) {
      return result(FlutterError(code: "camera_unavailable", message: "Camera unavailable", details: nil))
    }
    guard let presenter = presenter() else {
      return result(FlutterError(code: "picker_unavailable", message: "No active screen to present from", details: nil))
    }
    let request: Request
    do {
      if call.method == "exportMarkdown" {
        guard let name = args["name"] as? String, validFilename(name),
              let body = args["body"] as? String else {
          throw failure("Export requires a basename and UTF-8 text")
        }
        request = Request(result, root: nil)
        active = request
        let directory = FileManager.default.temporaryDirectory
          .appendingPathComponent("aidea-export-\(UUID().uuidString)", isDirectory: true)
        request.temporaryDirectory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent(name)
        try Data(body.utf8).write(to: file, options: .atomic)
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.completionWithItemsHandler = { [weak self] _, completed, _, error in
          DispatchQueue.main.async {
            self?.finish(request, error.map { self?.flutterError($0, exporting: true) } ?? completed)
          }
        }
        if let popover = share.popoverPresentationController {
          popover.sourceView = presenter.view
          popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
          popover.permittedArrowDirections = []
        }
        request.controller = share
      } else {
        guard let path = args["root"] as? String, path.hasPrefix("/"), !path.contains("\0") else {
          throw failure("Import requires an absolute workspace root")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let (descriptor, _) = try openRoot(root)
        close(descriptor)
        request = Request(result, root: root)
        active = request
        if call.method == "importPhoto" {
          // PHPicker grants access only to the chosen image; no Photos permission.
          var configuration = PHPickerConfiguration()
          configuration.filter = .images
          configuration.selectionLimit = 1
          let picker = PHPickerViewController(configuration: configuration)
          picker.delegate = self
          request.controller = picker
        } else if call.method == "capturePhoto" {
          let picker = UIImagePickerController()
          picker.sourceType = .camera
          picker.mediaTypes = [UTType.image.identifier]
          picker.delegate = self
          request.controller = picker
        } else {
          let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
          picker.allowsMultipleSelection = false
          picker.delegate = self
          request.controller = picker
        }
      }
      guard let controller = request.controller else { throw failure("Picker unavailable") }
      presenter.present(controller, animated: true) { [weak self] in
        controller.presentationController?.delegate = self
        if controller.presentingViewController == nil {
          self?.finish(request, self?.flutterError(self?.failure("Picker could not be presented") ?? NSError(), exporting: request.root == nil))
        }
      }
      controller.presentationController?.delegate = self
    } catch {
      let error = flutterError(error, exporting: call.method == "exportMarkdown")
      if let request = active { finish(request, error) } else { result(error) }
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard let request = active, request.controller === controller, !request.selected else { return }
    finish(request, nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let request = active, request.controller === controller, !request.selected,
          let root = request.root else { return }
    request.selected = true
    guard urls.count == 1, let source = urls.first else {
      return finish(request, flutterError(failure("Select one file")))
    }
    DispatchQueue.global(qos: .utility).async { [self] in
      let outcome = Result { try importDocument(source, root: root, name: source.lastPathComponent) }
      DispatchQueue.main.async { self.completeImport(request, outcome) }
    }
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    guard let request = active, request.controller === picker, !request.selected,
          let root = request.root else { return }
    if results.isEmpty { return finish(request, nil) }
    request.selected = true
    guard results.count == 1, let provider = results.first?.itemProvider,
          let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
      return finish(request, flutterError(failure("Select one image")))
    }
    provider.loadFileRepresentation(forTypeIdentifier: type) { [self] source, error in
      // The provider's temporary URL is valid only inside this callback.
      let outcome = Result<String, Error> {
        if let error { throw error }
        guard let source else { throw failure("Selected image unavailable") }
        var name = (provider.suggestedName ?? source.lastPathComponent as String) as NSString
        if name.pathExtension.isEmpty,
           let ext = UTType(type)?.preferredFilenameExtension {
          name = "\(name).\(ext)" as NSString
        }
        return try importDocument(source, root: root, name: name.lastPathComponent)
      }
      DispatchQueue.main.async { self.completeImport(request, outcome) }
    }
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    guard let request = active, request.controller === picker, !request.selected else { return }
    finish(request, nil)
  }

  func imagePickerController(
    _ picker: UIImagePickerController,
    didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
  ) {
    guard let request = active, request.controller === picker, !request.selected,
          let root = request.root else { return }
    request.selected = true
    guard let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) else {
      return finish(request, flutterError(failure("Captured photo unavailable")))
    }
    DispatchQueue.global(qos: .utility).async { [self] in
      let outcome = Result<String, Error> {
        // Stage the capture privately, then reuse the same no-follow copy.
        let directory = FileManager.default.temporaryDirectory
          .appendingPathComponent("aidea-capture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "photo-\(formatter.string(from: Date())).jpg"
        let file = directory.appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        return try importDocument(file, root: root, name: name)
      }
      DispatchQueue.main.async { self.completeImport(request, outcome) }
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard let request = active, request.controller === presentationController.presentedViewController,
          !request.selected else { return }
    finish(request, request.root == nil ? false : nil)
  }

  private func completeImport(_ request: Request, _ outcome: Result<String, Error>) {
    switch outcome {
    case .success(let path): finish(request, path)
    case .failure(let error): finish(request, flutterError(error))
    }
  }

  private func finish(_ request: Request, _ value: Any?) {
    guard active === request, !request.finishing else { return }
    request.finishing = true
    let complete = { [self] in
      if let directory = request.temporaryDirectory {
        try? FileManager.default.removeItem(at: directory)
      }
      (request.controller as? UIActivityViewController)?.completionWithItemsHandler = nil
      request.controller = nil
      active = nil
      request.result(value)
    }
    if let controller = request.controller, controller.presentingViewController != nil {
      controller.dismiss(animated: true, completion: complete)
    } else {
      complete()
    }
  }

  private func presenter() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
    let windows = scenes.flatMap { $0.windows }
    guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first(where: { !$0.isHidden }),
          var controller = window.rootViewController else { return nil }
    while let next = controller.presentedViewController { controller = next }
    guard controller.viewIfLoaded?.window != nil, !controller.isBeingDismissed,
          !controller.isBeingPresented else { return nil }
    return controller
  }

  private func failure(_ message: String) -> NSError {
    NSError(domain: "AideaDocuments", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }

  private func flutterError(_ error: Error, exporting: Bool = false) -> FlutterError {
    FlutterError(code: exporting ? "export" : "import", message: error.localizedDescription, details: nil)
  }

  private func validFilename(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." &&
      !name.contains("/") && !name.contains("\\") && !name.contains("\0")
  }

  // Compare path components, not string prefixes (ApplicationSupport-other is
  // not inside ApplicationSupport). Revalidate after the user's selection.
  private func openRoot(_ root: URL) throws -> (Int32, URL) {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
      throw failure("Application Support unavailable")
    }
    let base = support.standardizedFileURL.resolvingSymlinksInPath()
    let resolved = root.standardizedFileURL.resolvingSymlinksInPath()
    let components = resolved.pathComponents
    let prefix = base.pathComponents
    guard components.count >= prefix.count, Array(components.prefix(prefix.count)) == prefix else {
      throw failure("Workspace must be inside Application Support")
    }
    var descriptor = open(base.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw failure("Application Support unavailable") }
    for component in components.dropFirst(prefix.count) {
      let next = openat(descriptor, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      close(descriptor)
      guard next >= 0 else { throw failure("Workspace directory unavailable or unsafe") }
      descriptor = next
    }
    return (descriptor, resolved)
  }

  private func importDocument(_ source: URL, root: URL, name: String) throws -> String {
    guard source.isFileURL, validFilename(name) else { throw failure("Invalid selected filename") }
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    var coordinationError: NSError?
    var outcome: Result<String, Error>?
    NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
      outcome = Result { try copyDocument(readable, root: root, name: name) }
    }
    if let coordinationError { throw coordinationError }
    guard let outcome else { throw failure("Selected document unavailable") }
    return try outcome.get()
  }

  private func copyDocument(_ source: URL, root: URL, name: String) throws -> String {
    let (workspace, resolved) = try openRoot(root)
    defer { close(workspace) }
    // Descriptor-relative operations cannot follow a swapped Attachments
    // symlink or overwrite an existing destination (including dangling links).
    if mkdirat(workspace, "Attachments", 0o700) != 0 && errno != EEXIST {
      throw failure("Could not create Attachments")
    }
    let directory = openat(workspace, "Attachments", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard directory >= 0 else { throw failure("Attachments directory is unsafe") }
    defer { close(directory) }
    let input = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard input >= 0 else { throw failure("Could not read selected file") }
    defer { close(input) }
    var info = stat()
    guard fstat(input, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
      throw failure("Select a regular file")
    }
    let filename = name as NSString
    let ext = filename.pathExtension
    let stem = ext.isEmpty ? name : filename.deletingPathExtension
    var candidate = name
    var suffix = 2
    var output: Int32
    while true {
      output = openat(directory, candidate, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
      if output >= 0 { break }
      guard errno == EEXIST else { throw failure("Could not create imported file") }
      candidate = "\(stem)-\(suffix)\(ext.isEmpty ? "" : ".\(ext)")"
      suffix += 1
    }
    var copied = false
    defer {
      close(output)
      if !copied { unlinkat(directory, candidate, 0) }
    }
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    try buffer.withUnsafeMutableBytes { bytes in
      while true {
        let count = Darwin.read(input, bytes.baseAddress, bytes.count)
        if count == 0 { break }
        if count < 0 {
          if errno == EINTR { continue }
          throw failure("Could not read selected file")
        }
        var offset = 0
        while offset < count {
          let written = Darwin.write(output, bytes.baseAddress!.advanced(by: offset), count - offset)
          if written < 0 && errno == EINTR { continue }
          guard written > 0 else { throw failure("Could not write imported file") }
          offset += written
        }
      }
    }
    let destinationDirectory = resolved.appendingPathComponent("Attachments", isDirectory: true)
    var opened = stat(), current = stat()
    guard fstat(directory, &opened) == 0, lstat(destinationDirectory.path, &current) == 0,
          opened.st_dev == current.st_dev, opened.st_ino == current.st_ino,
          destinationDirectory.resolvingSymlinksInPath().path == destinationDirectory.path else {
      throw failure("Attachments directory changed during import")
    }
    copied = true
    return destinationDirectory.appendingPathComponent(candidate).path
  }
}
