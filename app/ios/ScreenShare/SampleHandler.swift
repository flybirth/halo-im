import ReplayKit
import TXLiteAVSDK_ReplayKitExt

/// One legacy extension identity serves the backend-selected provider. No
/// credentials are copied to the extension; all media joins stay in the App.
final class SampleHandler: RPBroadcastSampleHandler, TXReplayKitExtDelegate {
    private let group = "group.top.haloim.app"
    private var request = ""
    private var provider = ""
    private var stopped = false
    private var uploader: ScreenSocketUploader?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let defaults = UserDefaults(suiteName: group)
        let request = defaults?.string(forKey: "linkx_screen_request") ?? ""
        let provider = defaults?.string(forKey: "linkx_screen_provider") ?? "tencent"
        if !request.isEmpty {
            guard (defaults?.double(forKey: "linkx_screen_deadline") ?? 0) >= Date().timeIntervalSince1970,
                  provider == "tencent" || provider == "livekit" else {
                finish("共享申请已取消，请回到会议重新申请")
                return
            }
        }
        self.request = request
        self.provider = provider == "livekit" ? "livekit" : "tencent"
        let observer = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
        for name in ["linkx_screen_stop", "iOS_BroadcastRequestStop"] {
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer,
                { _, observer, _, _, _ in
                    guard let observer else { return }
                    Unmanaged<SampleHandler>.fromOpaque(observer).takeUnretainedValue().finish("屏幕共享已结束")
                }, name as CFString, nil, .deliverImmediately)
        }
        if provider == "tencent" {
            TXReplayKitExt.sharedInstance().setup(withAppGroup: group, delegate: self)
        } else {
            guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
                finish("App Group 配置不正确")
                return
            }
            uploader = ScreenSocketUploader(path: container.appendingPathComponent("rtc_SSFD").path) { [weak self] in
                self?.finish("会议连接已断开")
            }
            post("iOS_BroadcastStarted")
        }
        post("linkx_screen_started")
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard !stopped else { return }
        // Revocation remains effective even if the main process is suspended
        // before it can deliver a Dart callback or a Darwin stop notification.
        if !request.isEmpty && UserDefaults(suiteName: group)?.string(forKey: "linkx_screen_request") != request {
            finish("屏幕共享权限已撤销")
            return
        }
        guard sampleBufferType == .video else { return }
        // Microphone stays owned by the call SDK; never capture it twice.
        if provider == "tencent" {
            TXReplayKitExt.sharedInstance().sendVideoSampleBuffer(sampleBuffer)
        } else {
            uploader?.send(sampleBuffer)
        }
    }

    override func broadcastFinished() { cleanup() }

    func broadcastFinished(_ broadcast: TXReplayKitExt, reason: TXReplayKitExtReason) {
        finish(reason == .versionMismatch ? "录屏组件版本不匹配" : "屏幕共享已结束")
    }

    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    private func cleanup() {
        guard !stopped else { return }
        stopped = true
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
        uploader?.close()
        uploader = nil
        if provider == "livekit" { post("iOS_BroadcastStopped") }
        if provider == "tencent" { TXReplayKitExt.sharedInstance().broadcastFinished() }
    }

    private func finish(_ message: String) {
        guard !stopped else { return }
        cleanup()
        finishBroadcastWithError(NSError(domain: "linkx.screenshare", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
    }
}
