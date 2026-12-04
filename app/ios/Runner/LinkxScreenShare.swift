import Flutter
import ReplayKit
import TXLiteAVSDK_Professional
import UIKit

/// Presents Apple's broadcast picker and publishes that capture on a separate
/// screen_ user, the same way the uni-app meeting client does.
final class LinkxScreenShare {
    static let shared = LinkxScreenShare()
    private let group = "group.top.haloim.app"
    private let extensionID = "top.haloim.app.ScreenShare"
    private var picker: RPSystemBroadcastPickerView?
    private var channel: FlutterMethodChannel?
    private let publisher = LinkxScreenPublisher()
    private var webSession = 0
    private var webRequest: String?
    private var webFrames: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    private init() {
        let observer = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let instance = Unmanaged<LinkxScreenShare>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { instance.removePicker() }
            }, "linkx_screen_started" as CFString, nil, .deliverImmediately)
    }

    func attach(messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "linkx/screen-share", binaryMessenger: messenger)
        self.channel = channel
        publisher.channel = channel
        channel.setMethodCallHandler { [weak self] call, result in
            DispatchQueue.main.async {
                guard let self else { return result(FlutterError(code: "closed", message: "投屏会话已关闭", details: nil)) }
                switch call.method {
                case "prepare":
                    guard UIApplication.shared.applicationState == .active else {
                        return result(FlutterError(code: "foreground", message: "请先关闭系统录屏弹窗并返回会议", details: nil))
                    }
                    let provider = (call.arguments as? [String: Any])?["provider"] as? String ?? ""
                    guard provider == "tencent" || provider == "livekit" else {
                        return result(FlutterError(code: "screen_share", message: "当前会议不能共享屏幕", details: nil))
                    }
                    self.removePicker()
                    self.rememberRequest(provider)
                    result(nil)
                case "present":
                    if let error = self.showPicker() { return result(error) }
                    result(nil)
                case "publish":
                    self.publisher.start(call.arguments, host: self, result: result)
                case "cancel":
                    self.publisher.stop()
                    let defaults = UserDefaults(suiteName: self.group)
                    defaults?.removeObject(forKey: "linkx_screen_request")
                    defaults?.removeObject(forKey: "linkx_screen_deadline")
                    defaults?.synchronize()
                    self.removePicker()
                    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("linkx_screen_stop" as CFString), nil, nil, true)
                    result(nil)
                default: result(FlutterMethodNotImplemented)
                }
            }
        }
    }

    func handleWebCapture(_ call: FlutterMethodCall, result: FlutterResult) {
        switch call.method {
        case "shellScreenStart":
            stopWebCapture()
            guard webFrames != nil else {
                result(FlutterError(code: "screen_share", message: "ReplayKit App Group unavailable", details: nil))
                return
            }
            webRequest = rememberRequest("web")
            if let error = showPicker() {
                stopWebCapture()
                result(error)
                return
            }
            webSession += 1
            result(webSession)
        case "shellScreenFrame":
            guard call.arguments as? Int == webSession,
                  let request = webRequest, let directory = webFrames else {
                result(["state": "ended"])
                return
            }
            let ended = directory.appendingPathComponent("\(request).ended")
            if FileManager.default.fileExists(atPath: ended.path) {
                stopWebCapture()
                result(["state": "ended"])
                return
            }
            let frame = directory.appendingPathComponent("\(request).jpg")
            let image = try? Data(contentsOf: frame)
            result(["state": "waiting", "image": image?.base64EncodedString() ?? ""])
        case "shellScreenStop":
            if call.arguments == nil || call.arguments is NSNull ||
               call.arguments as? Int == webSession {
                stopWebCapture()
            }
            result(nil)
        default: result(FlutterMethodNotImplemented)
        }
    }

    private func stopWebCapture() {
        guard let request = webRequest else { return }
        webRequest = nil
        let defaults = UserDefaults(suiteName: group)
        if defaults?.string(forKey: "linkx_screen_request") == request {
            defaults?.removeObject(forKey: "linkx_screen_request")
            defaults?.removeObject(forKey: "linkx_screen_deadline")
            defaults?.synchronize()
        }
        if let directory = webFrames {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(request).jpg"))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(request).ended"))
        }
        removePicker()
    }

    @discardableResult
    fileprivate func rememberRequest(_ provider: String) -> String? {
        guard let defaults = UserDefaults(suiteName: group) else { return nil }
        let request = UUID().uuidString
        defaults.set(request, forKey: "linkx_screen_request")
        defaults.set(provider, forKey: "linkx_screen_provider")
        defaults.set(Date().timeIntervalSince1970 + 45, forKey: "linkx_screen_deadline")
        defaults.synchronize()
        return request
    }

    fileprivate func showPicker() -> FlutterError? {
        guard UIApplication.shared.applicationState == .active,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap({ $0.windows }).first(where: { $0.isKeyWindow }),
              let root = window.rootViewController?.view else {
            return FlutterError(code: "foreground", message: "请返回 App 前台发起屏幕共享", details: nil)
        }
        removePicker()
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: max(0, root.bounds.width - 56), y: max(0, root.bounds.height - 56), width: 44, height: 44))
        picker.preferredExtension = extensionID
        picker.showsMicrophoneButton = false
        picker.alpha = 0.02
        root.addSubview(picker)
        self.picker = picker
        DispatchQueue.main.async {
            guard self.picker === picker,
                  let button = picker.subviews.compactMap({ $0 as? UIButton }).first else { return }
            button.sendActions(for: .touchUpInside)
        }
        return nil
    }

    fileprivate func removePicker() {
        picker?.removeFromSuperview()
        picker = nil
    }
}

private final class LinkxScreenPublisher: NSObject, TRTCCloudDelegate {
    weak var channel: FlutterMethodChannel?
    private var sub: TRTCCloud?
    private var pending: FlutterResult?
    private var entered = false
    private var closing = false

    func start(_ arguments: Any?, host: LinkxScreenShare, result: @escaping FlutterResult) {
        stop()
        closing = false
        entered = false
        let args = arguments as? [String: Any] ?? [:]
        let sdk = intValue(args["sdkAppID"])
        let room = intValue(args["roomID"])
        let user = args["userID"] as? String ?? ""
        let sig = args["userSig"] as? String ?? ""
        guard sdk > 0, room > 0, user.hasPrefix("screen_"), !sig.isEmpty else {
            result(FlutterError(code: "screen_share", message: "屏幕共享凭证未配置", details: nil))
            return
        }
        guard UIApplication.shared.applicationState == .active else {
            result(FlutterError(code: "foreground", message: "请先关闭系统录屏弹窗并返回会议", details: nil))
            return
        }
        let created = TRTCCloud.sharedInstance().createSub()
        sub = created
        pending = result
        host.rememberRequest("tencent")
        created.addDelegate(self)
        created.setDefaultStreamRecvMode(false, video: false)
        created.muteLocalAudio(true)
        let params = TRTCParams()
        params.sdkAppId = UInt32(sdk)
        params.userId = user
        params.userSig = sig
        params.roomId = UInt32(room)
        params.role = .anchor
        created.enterRoom(params, appScene: .videoCall)
    }

    func stop() {
        closing = true
        finish(FlutterError(code: "cancelled", message: "屏幕共享已取消", details: nil))
        teardown()
    }

    func onEnterRoom(_ result: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closing else { return }
            guard result >= 0, let sub = self.sub else {
                self.fail("屏幕共享账号进入房间失败")
                return
            }
            self.entered = true
            let enc = TRTCVideoEncParam()
            enc.videoResolution = ._1280_720
            enc.resMode = .portrait
            enc.videoFps = 10
            enc.videoBitrate = 1600
            sub.startScreenCapture(byReplaykit: .sub, encParam: enc, appGroup: "group.top.haloim.app")
            if let error = LinkxScreenShare.shared.showPicker() {
                self.fail(error.message ?? "请返回 App 前台发起屏幕共享")
            }
        }
    }

    func onScreenCaptureStarted() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closing else { return }
            self.finish(nil)
        }
    }

    func onScreenCaptureStoped(_ reason: Int32) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closing else { return }
            self.closing = true
            self.finish(FlutterError(code: "cancelled", message: "屏幕共享已取消", details: nil))
            self.channel?.invokeMethod("stopped", arguments: Int(reason))
            self.teardown()
        }
    }

    private func fail(_ message: String) {
        closing = true
        finish(FlutterError(code: "screen_share", message: message, details: nil))
        teardown()
    }

    private func finish(_ value: Any?) {
        let callback = pending
        pending = nil
        callback?(value)
    }

    private func teardown() {
        let cloud = sub
        sub = nil
        cloud?.removeDelegate(self)
        cloud?.stopScreenCapture()
        if entered { cloud?.exitRoom() }
        if let cloud {
            TRTCCloud.sharedInstance().destroySubCloud(cloud)
        }
        entered = false
        LinkxScreenShare.shared.removePicker()
    }

    private func intValue(_ value: Any?) -> Int {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        return 0
    }
}
