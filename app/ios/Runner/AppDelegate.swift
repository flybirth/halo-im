import Flutter
import UIKit
import AVFoundation
import Photos
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Construct before Flutter: PushKit may cold-launch a background process.
    _ = LinkxCallKit.shared
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    LinkxNotifications.shared.registered(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    LinkxNotifications.shared.registrationFailed(error)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    if response.actionIdentifier != UNNotificationDismissActionIdentifier {
      LinkxNotifications.shared.clicked(response.notification.request.content.userInfo, deliveredAt: response.notification.date)
    }
    completionHandler()
  }

  override func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    if !LinkxNotifications.shared.enabled {
      center.removeDeliveredNotifications(withIdentifiers: [notification.request.identifier])
      completionHandler([])
      return
    }
    LinkxNotifications.shared.received(notification.request.content.userInfo)
    // Foreground OpenIM owns messages/calls. Do not duplicate the APNs banner.
    completionHandler([])
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    if LinkxCallKit.shared.keepsFlutterAwake { return }
    super.applicationWillResignActive(application)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    if LinkxCallKit.shared.keepsFlutterAwake { return }
    super.applicationDidEnterBackground(application)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LinkxMedia") else { return }
    LinkxNotifications.shared.attach(registrar.messenger())
    LinkxCallKit.shared.attach(registrar.messenger())
    LinkxScreenShare.shared.attach(messenger: registrar.messenger())
    FlutterMethodChannel(name: "linkx/screen-awake", binaryMessenger: registrar.messenger())
      .setMethodCallHandler { call, result in
        guard call.method == "keepScreenOn" else { result(FlutterMethodNotImplemented); return }
        let on = (call.arguments as? [String: Any])?["on"] as? Bool == true
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = on
          result(nil)
        }
      }
    FlutterMethodChannel(name: "linkx/media", binaryMessenger: registrar.messenger())
      .setMethodCallHandler { call, result in
        switch call.method {
        case "shellScreenStart", "shellScreenFrame", "shellScreenStop":
          LinkxScreenShare.shared.handleWebCapture(call, result: result)
          return
        case "shellSpeaker":
          LinkxCallKit.shared.setLiveSpeakerLocked(call.arguments as? Bool == true)
          result(nil)
          return
        default: break
        }
        if call.method == "liveSpeaker" {
          let locked = (call.arguments as? [String: Any])?["locked"] as? Bool == true
          LinkxCallKit.shared.setLiveSpeakerLocked(locked)
          result(nil)
          return
        }
        if call.method == "saveToDevice" {
          self.saveToDevice(call, result: result)
          return
        }
        guard call.method == "videoThumbnail" else { result(FlutterMethodNotImplemented); return }
        guard let arguments = call.arguments as? [String: Any],
              let path = arguments["path"] as? String,
              let directory = arguments["directory"] as? String else {
          result(FlutterError(code: "invalid_path", message: "未找到本地视频，请重新选择", details: nil)); return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let destination = URL(fileURLWithPath: directory).resolvingSymlinksInPath()
            guard destination.path.hasPrefix(NSHomeDirectory() + "/") else {
              throw NSError(domain: "LinkxMedia", code: 1)
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            let frame = try generator.copyCGImage(at: .zero, actualTime: nil)
            guard let data = UIImage(cgImage: frame).jpegData(compressionQuality: 0.8) else {
              throw NSError(domain: "LinkxMedia", code: 2)
            }
            let output = destination.appendingPathComponent("video-\(UUID().uuidString).jpg")
            try data.write(to: output, options: .atomic)
            DispatchQueue.main.async { result(output.path) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "thumbnail_failed", message: "无法读取视频预览，请重新选择视频", details: nil))
            }
          }
        }
      }
  }

  private func saveToDevice(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
          let path = arguments["path"] as? String, !path.isEmpty else {
      result(FlutterError(code: "save_failed", message: "没有可保存的文件", details: nil))
      return
    }
    let kind = arguments["kind"] as? String ?? "file"
    let rawName = arguments["name"] as? String ?? ""
    let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    guard file.path.hasPrefix(home + "/"),
          FileManager.default.fileExists(atPath: file.path),
          size > 0 else {
      result(FlutterError(code: "save_failed", message: "无法保存到手机", details: nil))
      return
    }
    if kind == "image" || kind == "video" {
      let named = self.exportName(rawName, source: file)
      let suffix = self.mediaSuffix(named, source: file, kind: kind)
      let temporary = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString + suffix)
      do {
        if FileManager.default.fileExists(atPath: temporary.path) {
          try FileManager.default.removeItem(at: temporary)
        }
        try FileManager.default.copyItem(at: file, to: temporary)
      } catch {
        result(FlutterError(code: "save_failed", message: "无法保存到手机", details: nil))
        return
      }
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        let finish: (Bool) -> Void = { saved in
          try? FileManager.default.removeItem(at: temporary)
          if saved { result("gallery") }
          else { result(FlutterError(code: "save_failed", message: "无法保存到相册", details: nil)) }
        }
        guard status == .authorized || status == .limited else {
          DispatchQueue.main.async {
            try? FileManager.default.removeItem(at: temporary)
            result(FlutterError(code: "save_failed", message: "请允许添加到相册后再保存", details: nil))
          }
          return
        }
        if kind == "image" {
          guard let data = try? Data(contentsOf: temporary),
                let image = UIImage(data: data) else {
            DispatchQueue.main.async { finish(false) }
            return
          }
          PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAsset(from: image)
          }) { saved, _ in
            DispatchQueue.main.async { finish(saved) }
          }
          return
        }
        PHPhotoLibrary.shared().performChanges({
          PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: temporary)
        }) { saved, _ in
          DispatchQueue.main.async { finish(saved) }
        }
      }
      return
    }
    DispatchQueue.main.async {
      let name = self.exportName(rawName, source: file)
      let destination = FileManager.default.temporaryDirectory.appendingPathComponent(name)
      do {
        if FileManager.default.fileExists(atPath: destination.path) {
          try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: file, to: destination)
        let picker = UIDocumentPickerViewController(forExporting: [destination], asCopy: true)
        guard let host = self.topController() else {
          result(FlutterError(code: "save_failed", message: "请返回应用后再保存", details: nil))
          return
        }
        host.present(picker, animated: true) { result("picker") }
      } catch {
        result(FlutterError(code: "save_failed", message: "无法保存到手机", details: nil))
      }
    }
  }

  private func mediaSuffix(_ name: String, source: URL, kind: String) -> String {
    func suffix(of value: String) -> String? {
      guard let dot = value.lastIndex(of: "."), dot < value.index(before: value.endIndex) else { return nil }
      let raw = value[value.index(after: dot)...].lowercased()
      guard raw.count <= 8, raw.range(of: "^[a-z0-9]+$", options: .regularExpression) != nil else { return nil }
      return "." + raw
    }
    if let found = suffix(of: name) { return found }
    if let found = suffix(of: source.lastPathComponent) { return found }
    return kind == "video" ? ".mp4" : ".jpg"
  }

  private func exportName(_ raw: String, source: URL) -> String {
    let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|")
    let cleaned = raw.components(separatedBy: forbidden).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    let limited = String(cleaned.prefix(80))
    if !limited.isEmpty && limited.contains(".") { return limited }
    let fallback = source.lastPathComponent
    return limited.isEmpty ? (fallback.isEmpty ? "file" : fallback) : limited
  }

  private func topController() -> UIViewController? {
    let root = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }?
      .rootViewController
    var current = root
    while let presented = current?.presentedViewController { current = presented }
    return current
  }
}
