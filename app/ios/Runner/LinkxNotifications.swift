import Flutter
import UIKit
import UserNotifications

/// Direct APNs, matching the shipped App. No Firebase/UniPush account is added.
final class LinkxNotifications {
  static let shared = LinkxNotifications()
  private let defaults = UserDefaults.standard
  private var channel: FlutterMethodChannel?
  private let tokenKey = "LinkxFlutterAPNsToken"
  private let tokenEnvironmentKey = "LinkxFlutterAPNsEnvironment"
  private var environment: String { Bundle.main.object(forInfoDictionaryKey: "LINKXPushEnvironment") as? String ?? "" }
  private let ownerKey = "LinkxFlutterPushOwner"
  private let pendingKey = "LinkxFlutterPendingPush"
  private let enabledKey = "LinkxFlutterPushEnabled"
  private let enabledSinceKey = "LinkxFlutterPushEnabledSince"
  private var registrationError = ""
  private var generation = 0
  var enabled: Bool {
    defaults.bool(forKey: enabledKey) && !(defaults.string(forKey: ownerKey) ?? "").isEmpty
  }

  func callKitChanged() {
    channel?.invokeMethod("callKit.changed", arguments: nil)
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "linkx/push", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "register":
        let arguments = call.arguments as? [String: Any] ?? [:]
        let owner = arguments["user_id"] as? String ?? ""
        guard !owner.isEmpty else {
          result(FlutterError(code: "no_session", message: "请先登录后开启消息通知", details: nil)); return
        }
        if !self.enabled || self.defaults.string(forKey: self.ownerKey) != owner {
          self.generation += 1
          self.defaults.set(Date().timeIntervalSince1970, forKey: self.enabledSinceKey)
          self.clearNotifications()
        }
        self.defaults.set(owner, forKey: self.ownerKey)
        self.defaults.set(true, forKey: self.enabledKey)
        self.registrationError = ""
        UIApplication.shared.registerForRemoteNotifications()
        result(nil)
      case "status":
        UNUserNotificationCenter.current().getNotificationSettings { settings in
          DispatchQueue.main.async {
            let permission = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            result([
              "token": self.enabled && self.defaults.string(forKey: self.tokenEnvironmentKey) == self.environment ? self.defaults.string(forKey: self.tokenKey) ?? "" : "",
              "pending": self.enabled ? self.defaults.string(forKey: self.pendingKey) ?? "" : "",
              "enabled": self.enabled,
              "bundle_id": Bundle.main.bundleIdentifier ?? "",
              "environment": self.environment,
              "notification_permission": permission,
              "foreground": UIApplication.shared.applicationState == .active,
              "state": !self.enabled ? "disabled" : !self.registrationError.isEmpty ? "registration_failed" :
                !permission ? "permission_denied" :
                self.defaults.string(forKey: self.tokenKey) == nil ? "registering" : "apns_registered",
              "error": self.registrationError,
              "voip_token": LinkxCallKit.shared.token,
              "voip_ready": !LinkxCallKit.shared.token.isEmpty
            ])
          }
        }
      case "ackPending":
        if let expected = call.arguments as? String,
           self.defaults.string(forKey: self.pendingKey) == expected {
          self.defaults.removeObject(forKey: self.pendingKey)
        }
        result(nil)
      case "setBadge":
        let count = max(0, (call.arguments as? NSNumber)?.intValue ?? 0)
        UIApplication.shared.applicationIconBadgeNumber = count
        result(nil)
      case "clearCall":
        let generation = self.generation
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
          DispatchQueue.main.async {
            guard self.enabled, generation == self.generation else { return }
            let ids = notifications.filter { self.isCall($0.request.content.userInfo) }.map { $0.request.identifier }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
          }
        }
        result(nil)
      case "settings":
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
          result(FlutterError(code: "settings_unavailable", message: "暂时无法打开系统设置，请在手机设置中找到 Halo", details: nil)); return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
          if opened { result(nil) }
          else { result(FlutterError(code: "settings_unavailable", message: "暂时无法打开系统设置，请在手机设置中找到 Halo", details: nil)) }
        }
      case "stop":
        // Close admission before asynchronous system callbacks can run.
        // Keep the APNs device token. It identifies this install, not the
        // account. Deleting it and unregistering makes the next login wait
        // for a callback Apple often does not send again.
        self.generation += 1
        self.defaults.set(false, forKey: self.enabledKey)
        self.defaults.removeObject(forKey: self.ownerKey)
        self.defaults.removeObject(forKey: self.enabledSinceKey)
        self.registrationError = ""
        LinkxCallKit.shared.stop()
        self.clearNotifications()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  func registered(_ token: Data) {
    // The device token belongs to this install. A callback that arrives
    // before the next login, or while logged out, still has to be kept.
    // Otherwise Apple may not deliver it again and the new account never binds.
    let value = token.map { String(format: "%02x", $0) }.joined()
    let changed = defaults.string(forKey: tokenKey) != value
    defaults.set(value, forKey: tokenKey)
    defaults.set(environment, forKey: tokenEnvironmentKey)
    registrationError = ""
    guard enabled, changed else { return }
    channel?.invokeMethod("token", arguments: nil)
  }

  func voipTokenChanged() {
    if enabled { channel?.invokeMethod("token", arguments: nil) }
  }

  func registrationFailed(_ error: Error) {
    guard enabled else { return }
    registrationError = "APNs registration failed. Check signing and network."
    channel?.invokeMethod("token", arguments: nil)
  }

  func clicked(_ payload: [AnyHashable: Any], deliveredAt: Date) {
    guard enabled,
          let owner = defaults.string(forKey: ownerKey), !owner.isEmpty else { return }
    // UNNotification.date is the device's delivery time, not an untrusted
    // payload timestamp. An already-delivered notification from a previous
    // login must not be relabelled as belonging to the newly logged-in owner.
    let enabledSince = defaults.double(forKey: enabledSinceKey)
    guard enabledSince == 0 || deliveredAt.timeIntervalSince1970 >= enabledSince else { return }
    var normalized = normalize(payload)
    // Persist the local login owner independently of the legacy routing userID
    // (which denotes a sender in some old payloads).
    normalized["_recipient_owner"] = owner
    guard JSONSerialization.isValidJSONObject(normalized),
          let data = try? JSONSerialization.data(withJSONObject: normalized), data.count <= 65536,
          let value = String(data: data, encoding: .utf8) else { return }
    defaults.set(value, forKey: pendingKey)
    channel?.invokeMethod("pending", arguments: nil)
  }

  func received(_ payload: [AnyHashable: Any]) {
    // Receiving a notification must never navigate or auto-accept a call.
    if enabled, isCall(payload) {
      channel?.invokeMethod("call_event", arguments: nil)
    }
  }

  func isCall(_ payload: [AnyHashable: Any]) -> Bool {
    let value = normalize(payload)
    let event = String(describing: value["event"] ?? value["event_type"] ?? "")
    let sound = (value["aps"] as? [String: Any])?["sound"] as? String
    return event.lowercased().contains("call") ||
      String(describing: value["contentType"] ?? value["content_type"] ?? "") == "1403" ||
      sound == "linkx-call.wav"
  }

  private func normalize(_ source: [AnyHashable: Any]) -> [String: Any] {
    var result: [String: Any] = [:]
    for (key, value) in source { if let key = key as? String { result[key] = value } }
    for _ in 0..<4 {
      let raw = result.removeValue(forKey: "payload") ?? result.removeValue(forKey: "Payload") ?? result.removeValue(forKey: "ex")
      let nested: [String: Any]?
      if let text = raw as? String, let data = text.data(using: .utf8), data.count <= 65536 {
        nested = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
      } else { nested = raw as? [String: Any] }
      guard let values = nested else { break }
      result.merge(values) { _, new in new }
    }
    return result
  }

  private func clearNotifications() {
    defaults.removeObject(forKey: pendingKey)
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    UIApplication.shared.applicationIconBadgeNumber = 0
  }
}
