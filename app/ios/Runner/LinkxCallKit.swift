import Flutter
import UIKit
import PushKit
import CallKit
import AVFoundation
import TXLiteAVSDK_Professional

/// One native provider owns system calls even before the Flutter engine starts.
/// The existing backend remains authoritative; PushKit never accepts a room.
final class LinkxCallKit: NSObject, PKPushRegistryDelegate, CXProviderDelegate, CXCallObserverDelegate, TXLiveAudioSessionDelegate {
  static let shared = LinkxCallKit()
  private let defaults = UserDefaults.standard
  private let prefix = "LinkxFlutterCallKit."
  private let provider: CXProvider
  private let controller = CXCallController()
  private let callObserver: CXCallObserver
  private var registry: PKPushRegistry?
  private var channel: FlutterMethodChannel?
  private var messenger: FlutterBinaryMessenger?
  private var ringback: AVAudioPlayer?
  private var calls: [UUID: [String: Any]] = [:]
  private var answered = Set<UUID>()
  private var endingFromApp = Set<UUID>()
  private var endedByApp = Set<UUID>()
  private var audioTicket = 0
  private var ignoreRouteChange = false
  private var liveSpeakerLocked = false
  private var liveSpeakerTicket = 0
  private var deadlines: [UUID: TimeInterval] = [:]
  private var controls: [String: Any] = [:]
  private var audioActive = false
  private var sessionActivated = false
  private var callKitActivated = false
  private var interrupted = false
  private var mediaProvider = "tencent"
  private var mediaReady = false
  private var generation = 0
  private var configuredFor: UUID?
  private var endFulfilled = Set<UUID>()
  private var audioFallbackTicket = 0
  private var micOpened = false
  private var owner: String { defaults.string(forKey: prefix + "owner") ?? "" }
  private var enabled: Bool { defaults.bool(forKey: prefix + "enabled") }
  private var environment: String { Bundle.main.object(forInfoDictionaryKey: "LINKXPushEnvironment") as? String ?? "" }
  var token: String {
    enabled && !owner.isEmpty && defaults.string(forKey: prefix + "environment") == environment ? defaults.string(forKey: prefix + "token") ?? "" : ""
  }

  private override init() {
    callObserver = controller.callObserver
    provider = CXProvider(configuration: Self.makeConfiguration())
    super.init()
    provider.setDelegate(self, queue: .main)
    callObserver.setDelegate(self, queue: .main)
    // TRTC must not activate AVAudioSession. CallKit owns that, and a second
    // setActive leaves the call connected with no mic and no speaker.
    TXLiveBase.setAudioSessionDelegate(self)
    NotificationCenter.default.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted), name: AVAudioSession.interruptionNotification, object: nil)
    if enabled && !owner.isEmpty {
      register()
      schedulePersistedEnd()
    }
  }

  private static func makeConfiguration() -> CXProviderConfiguration {
    let configuration = CXProviderConfiguration(localizedName: "Halo")
    configuration.maximumCallGroups = 1
    configuration.maximumCallsPerCallGroup = 1
    configuration.supportsVideo = true
    configuration.supportedHandleTypes = [.generic]
    configuration.ringtoneSound = "linkx-call.wav"
    return configuration
  }

  func register() {
    guard enabled, !owner.isEmpty else { return }
    if registry == nil {
      registry = PKPushRegistry(queue: .main)
      registry?.delegate = self
    }
    registry?.desiredPushTypes = [.voIP]
  }

  func configure(owner: String) {
    guard !owner.isEmpty else { return }
    if !self.owner.isEmpty && self.owner != owner { stop() }
    defaults.set(owner, forKey: prefix + "owner")
    defaults.set(true, forKey: prefix + "enabled")
    register()
    // Only the call this app reported. The observer also lists cellular calls.
    schedulePersistedEnd()
  }

  /// The observer is empty for a moment after launch. Retry the saved call
  /// after it appears. A live call is already in `calls` and is left alone.
  private func schedulePersistedEnd() {
    endPersistedCall()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.endPersistedCall() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.endPersistedCall() }
  }

  private func endPersistedCall() {
    guard let raw = defaults.string(forKey: prefix + "liveUUID"),
          let uuid = UUID(uuidString: raw),
          calls[uuid] == nil else { return }
    requestAppEnd(uuid, attempt: 0)
  }

  private func rememberLive(_ uuid: UUID) {
    defaults.set(uuid.uuidString, forKey: prefix + "liveUUID")
  }

  private func forgetLive(_ uuid: UUID) {
    guard defaults.string(forKey: prefix + "liveUUID") == uuid.uuidString else { return }
    defaults.removeObject(forKey: prefix + "liveUUID")
  }

  /// An answered CallKit call must keep Dart scheduled while the screen is off.
  /// Flutter pauses the isolate in the background, so a lock-screen answer
  /// otherwise never reaches the room.
  var keepsFlutterAwake: Bool { !calls.isEmpty && !answered.isEmpty }

  func attach(_ messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    channel = FlutterMethodChannel(name: "linkx/callkit", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any] ?? [:]
      let room = self.text(args["roomName"])
      switch call.method {
      case "configure": self.configure(owner: self.text(args["user_id"])); result(self.status())
      case "status": result(self.status())
      case "ack":
        let id = self.text(args["id"])
        self.saveEvents(self.events().filter { self.text($0["id"]) != id }); result(nil)
      case "incoming":
        guard self.enabled, !room.isEmpty else { result(nil); return }
        if self.existing(room) == nil { self.incoming(args, completion: {}) }
        result(nil)
      case "outgoing": self.outgoing(args); result(nil)
      case "connected":
        if let uuid = self.existing(room), let payload = self.calls[uuid] {
          self.answered.insert(uuid); self.deadlines.removeValue(forKey: uuid)
          if self.text(payload["direction"]) == "outgoing" {
            self.provider.reportOutgoingCall(with: uuid, connectedAt: Date())
          } else if self.controls["answered"] as? Bool != true {
            self.request(CXAnswerCallAction(call: uuid))
          }
          self.signal()
        }
        self.scheduleAudioFallback()
        result(nil)
      case "media":
        self.mediaProvider = self.text(args["provider"])
        self.mediaReady = args["ready"] as? Bool == true
        // The room is up. Open the mic now. didActivate often never arrives
        // on this phone, and waiting for it left every call with playout only.
        self.markSessionUsable()
        self.applyNativeAudio()
        self.scheduleAudioFallback()
        result(nil)
      case "reapply":
        self.markSessionUsable()
        self.applyNativeAudio()
        result(nil)
      case "controls":
        guard let uuid = self.existing(room) else { result(nil); return }
        if let muted = args["muted"] as? Bool, muted != self.controls["muted"] as? Bool {
          self.request(CXSetMutedCallAction(call: uuid, muted: muted))
        }
        if let speaker = args["speaker"] as? Bool, speaker != self.controls["speaker"] as? Bool {
          self.controls["speaker"] = speaker
          let port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType
          if port == nil || port == .builtInSpeaker || port == .builtInReceiver {
            self.applyRoute()
          }
        }
        if let camera = args["camera"] as? Bool, camera != self.controls["camera"] as? Bool {
          self.controls["camera"] = camera
          self.applyCallVideo()
        }
        result(nil)
      case "end":
        self.finishFromApp(room)
        result(nil)
      case "stop": self.stop(); result(nil)
      case "prepareCapture": self.prepareMeetingCapture(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  func stop() {
    generation += 1
    defaults.set(false, forKey: prefix + "enabled")
    defaults.removeObject(forKey: prefix + "owner")
    defaults.removeObject(forKey: prefix + "events")
    defaults.removeObject(forKey: prefix + "token")
    defaults.removeObject(forKey: prefix + "environment")
    registry?.desiredPushTypes = []
    registry?.delegate = nil
    registry = nil
    if mediaReady && mediaProvider == "tencent" { TRTCCloud.sharedInstance().exitRoom() }
    for uuid in Array(calls.keys) { requestAppEnd(uuid, attempt: 0) }
    mediaReady = false
  }

  private func status() -> [String: Any] {
    ["events": events(), "active": calls.values.first ?? [:], "owner": owner,
     "audioActive": audioActive, "interrupted": interrupted, "controls": controls,
     "ownsRingtone": calls.contains { !answered.contains($0.key) && text($0.value["direction"]) != "outgoing" },
     "foreground": UIApplication.shared.applicationState == .active]
  }
  private func text(_ value: Any?) -> String { value.map { String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "" }
  private func room(_ payload: [String: Any]) -> String { text(payload["roomName"] ?? payload["callID"]) }
  private func existing(_ room: String) -> UUID? { calls.first { self.room($0.value) == room }?.key }
  private func events() -> [[String: Any]] { defaults.array(forKey: prefix + "events") as? [[String: Any]] ?? [] }
  private func saveEvents(_ values: [[String: Any]]) { defaults.set(Array(values.suffix(24)), forKey: prefix + "events") }
  private func signal() {
    channel?.invokeMethod("changed", arguments: nil)
    LinkxNotifications.shared.callKitChanged()
  }
  private func event(_ action: String, _ uuid: UUID, _ payload: [String: Any]) {
    guard enabled, !owner.isEmpty, text(payload["_recipient_owner"]) == owner else { return }
    var list = events()
    list.append(["id": UUID().uuidString, "action": action, "callUUID": uuid.uuidString,
      "owner": text(payload["_recipient_owner"]), "payload": payload, "createdAt": Int64(Date().timeIntervalSince1970 * 1000)])
    saveEvents(list); signal()
  }
  private func deadline(_ payload: [String: Any]) -> TimeInterval {
    var value = Double(text(payload["expiresAt"])) ?? 0
    if value > 100000000000 { value /= 1000 }
    return value > 0 ? value : Date().timeIntervalSince1970 + 60
  }
  private func update(_ payload: [String: Any]) -> CXCallUpdate {
    let value = CXCallUpdate()
    let id = text(payload["callerID"] ?? payload["handle"])
    let name = text(payload["callerNickname"] ?? payload["name"])
    value.remoteHandle = CXHandle(type: .generic, value: id.isEmpty ? "Halo" : id)
    value.localizedCallerName = name.isEmpty ? "Halo 来电" : name
    let kind = text(payload["callType"]).lowercased()
    value.hasVideo = ["c100", "100", "video"].contains(kind) || payload["video"] as? Bool == true || text(payload["video"]) == "true"
    value.supportsHolding = true
    value.supportsGrouping = false; value.supportsUngrouping = false; value.supportsDTMF = false
    return value
  }
  private func prepare(_ payload: [String: Any], uuid: UUID) -> [String: Any] {
    var value = payload
    value["callUUID"] = uuid.uuidString; value["roomName"] = room(payload)
    value["_recipient_owner"] = owner
    calls[uuid] = value
    rememberLive(uuid)
    let videoCall = update(payload).hasVideo
    controls = ["muted": false, "held": false, "speaker": true,
                "camera": videoCall, "video": videoCall, "answered": false, "revision": 0]
    audioActive = false; sessionActivated = false; callKitActivated = false; mediaReady = false
    return value
  }
  private func compliance(_ completion: @escaping () -> Void) {
    // Apple requires a CallKit report for every legacy VoIP delivery, including
    // duplicate, expired and terminal payloads. Never reuse the business UUID.
    let uuid = UUID(), value = CXCallUpdate()
    value.remoteHandle = CXHandle(type: .generic, value: "Halo")
    value.localizedCallerName = "Halo"
    // A second configuration while a real call exists detaches that call.
    // The system screen then stays up after hangup, and it keeps the mic.
    if calls.isEmpty && !sessionActivated { prepareAudioSession(for: uuid) }
    provider.reportNewIncomingCall(with: uuid, update: value) { error in
      if error == nil { self.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded) }
      completion()
    }
  }
  private func incoming(_ payload: [String: Any], completion: @escaping () -> Void) {
    guard enabled, !owner.isEmpty, !room(payload).isEmpty, deadline(payload) > Date().timeIntervalSince1970,
          calls.isEmpty else { compliance(completion); return }
    endPersistedCall()
    let uuid = UUID(uuidString: text(payload["callUUID"])) ?? UUID()
    let generation = self.generation
    let value = prepare(payload, uuid: uuid), expires = deadline(payload)
    deadlines[uuid] = expires
    prepareAudioSession(for: uuid)
    provider.reportNewIncomingCall(with: uuid, update: update(value)) { error in
      DispatchQueue.main.async {
        guard self.enabled, generation == self.generation, self.calls[uuid] != nil,
              self.owner == self.text(value["_recipient_owner"]) else {
          if error == nil { self.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded) }
          completion(); return
        }
        if error != nil {
          self.endFulfilled.insert(uuid)
          self.clear(uuid)
        } else { self.event("incoming", uuid, value) }
        completion()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + max(1, expires - Date().timeIntervalSince1970)) {
      guard self.enabled, generation == self.generation,
            self.deadlines[uuid] == expires, !self.answered.contains(uuid) else { return }
      self.event("timeout", uuid, value); self.end(uuid, reason: .unanswered)
    }
  }
  private func outgoing(_ payload: [String: Any]) {
    guard enabled, !room(payload).isEmpty, calls.isEmpty else { return }
    endPersistedCall()
    let uuid = UUID(), info = update(payload)
    var value = payload; value["direction"] = "outgoing"
    _ = prepare(value, uuid: uuid)
    let action = CXStartCallAction(call: uuid, handle: info.remoteHandle!)
    action.isVideo = info.hasVideo
    // Playing a local ringback activates a playback session and CallKit then
    // never opens the call audio. The other phone still rings.
    prepareAudioSession(for: uuid)
    controller.request(CXTransaction(action: action)) { error in
      DispatchQueue.main.async {
        guard self.calls[uuid] != nil else { return }
        if error != nil {
          self.endFulfilled.insert(uuid)
          self.clear(uuid)
        } else { self.provider.reportCall(with: uuid, updated: info) }
        self.signal()
      }
    }
  }
  private func startRingback() {
    guard ringback == nil, !sessionActivated,
          let url = Bundle.main.url(forResource: "linkx-call", withExtension: "wav") else { return }
    // Do not set the audio category here. CallKit has not activated the session,
    // and setCategory before didActivate leaves the call silent.
    ringback = try? AVAudioPlayer(contentsOf: url)
    ringback?.numberOfLoops = -1
    ringback?.volume = 0.35
    ringback?.play()
  }
  private func stopRingback() {
    ringback?.stop()
    ringback = nil
  }
  private func wakeFlutter() {
    guard let messenger else { return }
    FlutterBasicMessageChannel(name: "flutter/lifecycle", binaryMessenger: messenger, codec: FlutterStringCodec.sharedInstance())
      .sendMessage("AppLifecycleState.resumed")
  }
  private func restFlutterIfNeeded() {
    guard !keepsFlutterAwake, UIApplication.shared.applicationState != .active, let messenger else { return }
    FlutterBasicMessageChannel(name: "flutter/lifecycle", binaryMessenger: messenger, codec: FlutterStringCodec.sharedInstance())
      .sendMessage("AppLifecycleState.paused")
  }
  private func request(_ action: CXAction) {
    controller.request(CXTransaction(action: action)) { _ in }
  }
  private func end(_ uuid: UUID, reason: CXCallEndedReason) {
    provider.reportCall(with: uuid, endedAt: Date(), reason: reason)
    endFulfilled.insert(uuid)
    clear(uuid)
    signal()
  }
  /// In-app hangup must dismiss the system screen and the lock-screen banner.
  /// Only this app's call. The observer also lists cellular calls.
  private func finishFromApp(_ room: String) {
    var targets = calls.compactMap { item -> UUID? in
      room.isEmpty || self.room(item.value) == room ? item.key : nil
    }
    if targets.isEmpty { targets = Array(calls.keys) }
    if let raw = defaults.string(forKey: prefix + "liveUUID"),
       let uuid = UUID(uuidString: raw), !targets.contains(uuid) {
      targets.append(uuid)
    }
    for uuid in targets { requestAppEnd(uuid, attempt: 0) }
  }
  private func releaseCallAudio() {
    // A crashed call is ended again 1s and 3s after the next launch. mediaReady
    // is false then. Stopping the shared TRTC instance anyway closes the mic of
    // a meeting that has already entered, and muteLocalAudio(false) does not
    // reopen it. Only a room this coordinator joined may be stopped.
    guard mediaReady, mediaProvider == "tencent" else {
      micOpened = false
      audioActive = false
      return
    }
    let cloud = TRTCCloud.sharedInstance()
    cloud.muteLocalAudio(true)
    cloud.stopLocalAudio()
    cloud.exitRoom()
    mediaReady = false
    micOpened = false
    audioActive = false
    // Do not deactivate the session here. CallKit dismisses the island only
    // after perform CXEndCallAction fulfills, then it deactivates itself.
  }
  /// Meetings have no CallKit call. Open playAndRecord before TRTC captures,
  /// so a session left behind by a crash does not publish silence.
  private func prepareMeetingCapture() {
    guard calls.isEmpty else { return }
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(
      .playAndRecord,
      mode: sessionMode(),
      options: sessionOptions
    )
    try? session.setPreferredSampleRate(16000)
    try? session.setPreferredIOBufferDuration(0.02)
    try? session.setActive(true)
  }
  private func callStillUp(_ uuid: UUID) -> Bool {
    callObserver.calls.contains { $0.uuid == uuid && !$0.hasEnded }
  }
  private func requestAppEnd(_ uuid: UUID, attempt: Int) {
    if endFulfilled.contains(uuid), !callStillUp(uuid) {
      clear(uuid)
      return
    }
    if attempt == 0, endingFromApp.contains(uuid) { return }
    let tracked = calls[uuid] != nil
    let remembered = defaults.string(forKey: prefix + "liveUUID") == uuid.uuidString
    if !tracked && !remembered && !callStillUp(uuid) { return }
    provider.setDelegate(self, queue: .main)
    if attempt == 0 { releaseCallAudio() }
    endingFromApp.insert(uuid)
    if tracked { endedByApp.insert(uuid) }
    let action = CXEndCallAction(call: uuid)
    controller.request(CXTransaction(action: action)) { error in
      DispatchQueue.main.async {
        self.endingFromApp.remove(uuid)
        let still = self.callStillUp(uuid)
        NSLog("linkx-call end attempt=%@ failed=%@ still=%@", "\(attempt)" as NSString, (error == nil ? "0" : "1") as NSString, (still ? "1" : "0") as NSString)
        if self.endFulfilled.contains(uuid) {
          if !still { self.clear(uuid) }
          return
        }
        // A submitted transaction is not the island closing. perform is.
        // Give that callback a moment before asking again. reportCall on top
        // of a live transaction leaves the island up.
        if error == nil {
          if !still, !self.callObserver.calls.contains(where: { $0.uuid == uuid }) {
            self.endFulfilled.insert(uuid)
            self.clear(uuid)
            return
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if self.endFulfilled.contains(uuid) {
              if !self.callStillUp(uuid) { self.clear(uuid) }
              return
            }
            guard attempt < 8 else {
              self.provider.setDelegate(self, queue: .main)
              self.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
              if !self.callStillUp(uuid), !self.callObserver.calls.contains(where: { $0.uuid == uuid }) {
                self.endFulfilled.insert(uuid)
                self.clear(uuid)
              }
              self.signal()
              return
            }
            self.requestAppEnd(uuid, attempt: attempt + 1)
          }
          return
        }
        guard attempt < 8 else {
          self.provider.setDelegate(self, queue: .main)
          self.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
          if !self.callStillUp(uuid), !self.callObserver.calls.contains(where: { $0.uuid == uuid }) {
            self.endFulfilled.insert(uuid)
            self.clear(uuid)
          }
          self.signal()
          return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
          self.requestAppEnd(uuid, attempt: attempt + 1)
        }
      }
    }
  }
  private func clear(_ uuid: UUID) {
    calls.removeValue(forKey: uuid); deadlines.removeValue(forKey: uuid); answered.remove(uuid)
    endingFromApp.remove(uuid); endedByApp.remove(uuid)
    audioTicket += 1
    audioFallbackTicket += 1
    if endFulfilled.contains(uuid) { forgetLive(uuid) }
    if calls.isEmpty {
      controls = [:]; audioActive = false; sessionActivated = false; callKitActivated = false; mediaReady = false
      micOpened = false
      configuredFor = nil
      stopRingback()
      restFlutterIfNeeded()
    }
  }
  private func sessionMode() -> AVAudioSession.Mode {
    // These calls start on the loudspeaker. voiceChat is tuned for the
    // earpiece; on the speaker its echo canceller leaves a loud noise.
    .videoChat
  }
  private var sessionOptions: AVAudioSession.CategoryOptions {
    // Speaker from the start. A2DP is the route restart that howled.
    // Without defaultToSpeaker the loudspeaker button is on and the audio
    // stays in the earpiece, so a video call sounds silent.
    [.allowBluetooth, .defaultToSpeaker]
  }
  /// Category only. The provider configuration is set once in init.
  /// Assigning a new configuration detaches the live call: perform
  /// CXEndCallAction never arrives, and the island stays after hangup.
  private func prepareAudioSession(for uuid: UUID) {
    if sessionActivated || configuredFor == uuid { return }
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(
      .playAndRecord,
      mode: sessionMode(),
      options: sessionOptions
    )
    // Speech capture is 16 kHz. Set it before CallKit activates, so the mic
    // opens on that rate instead of being retuned after the call is up.
    try? session.setPreferredSampleRate(16000)
    try? session.setPreferredIOBufferDuration(0.02)
    configuredFor = uuid
  }
  /// didActivate is sometimes skipped even after a fresh configuration.
  /// The phone logs for 136, 137 and 138 never called startLocalAudio: the
  /// player started with enable_record=0, and hangup said the microphone was
  /// not turned on. Never call setActive here. That restart is the noise.
  /// If the mic is still closed once the room is ready, open it once.
  private func scheduleAudioFallback() {
    audioFallbackTicket += 1
    let ticket = audioFallbackTicket
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
      guard ticket == self.audioFallbackTicket, !self.calls.isEmpty, self.mediaReady, !self.micOpened else { return }
      self.interrupted = false
      self.markSessionUsable()
      self.applyNativeAudio()
    }
  }
  /// startCallAudio will not run until these are set, and didActivate is the
  /// only other place that sets them. Do not touch the audio session.
  private func markSessionUsable() {
    guard mediaReady, !calls.isEmpty else { return }
    if !sessionActivated { sessionActivated = true }
    if !audioActive { audioActive = true }
  }
  private func externalAudio(_ port: AVAudioSession.Port?) -> Bool {
    guard let port else { return false }
    return port == .bluetoothHFP || port == .bluetoothLE || port == .bluetoothA2DP
      || port == .headphones || port == .carAudio
  }
  private func applyRoute() {
    guard !calls.isEmpty, sessionActivated else { return }
    let current = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType
    if externalAudio(current) { return }
    let speaker = controls["speaker"] as? Bool == true
    ignoreRouteChange = true
    try? AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .speaker : .none)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.ignoreRouteChange = false }
  }
  private func applyNativeAudio() {
    // Native TRTC controls still apply if Flutter is suspended by the lock screen.
    guard mediaReady, mediaProvider == "tencent", !calls.isEmpty, sessionActivated else { return }
    let held = controls["held"] as? Bool == true
    let cloud = TRTCCloud.sharedInstance()
    let speak = audioActive && !held && !interrupted
    cloud.muteAllRemoteAudio(held || interrupted)
    cloud.muteLocalVideo(.big, mute: held || controls["camera"] as? Bool != true)
    audioTicket += 1
    let ticket = audioTicket
    if !speak {
      cloud.muteLocalAudio(true)
      cloud.stopLocalAudio()
      micOpened = false
      return
    }
    startCallAudio(ticket)
  }
  private func startCallAudio(_ ticket: Int) {
    guard ticket == audioTicket, mediaReady, sessionActivated, audioActive, !calls.isEmpty else { return }
    let cloud = TRTCCloud.sharedInstance()
    cloud.setAudioCaptureVolume(100)
    cloud.setAudioPlayoutVolume(100)
    cloud.muteAllRemoteAudio(false)
    let video = controls["video"] as? Bool == true
    let cameraOn = video && controls["camera"] as? Bool == true && controls["held"] as? Bool != true
    // Open the mic first, then apply mute. Muting before the unit exists
    // leaves the microphone closed for the whole call.
    let session = AVAudioSession.sharedInstance()
    let port = session.currentRoute.outputs.first?.portType.rawValue ?? ""
    NSLog("linkx-audio start rate=%.0f mode=%@ port=%@ opened=%@", session.sampleRate, session.mode.rawValue as NSString, port as NSString, (micOpened ? "yes" : "no") as NSString)
    // The room was entered by the Dart FFI instance. That instance calls
    // startLocalAudio once. Calling it again here resets the microphone.
    if !micOpened { micOpened = true }
    cloud.muteLocalAudio(controls["muted"] as? Bool == true)
    cloud.muteLocalVideo(.big, mute: !cameraOn)
  }
  private func applyCallVideo() {
    guard mediaReady, mediaProvider == "tencent", !calls.isEmpty else { return }
    let held = controls["held"] as? Bool == true
    let cameraOn = controls["camera"] as? Bool == true
    TRTCCloud.sharedInstance().muteLocalVideo(.big, mute: held || !cameraOn)
  }
  /// Watch playback wants the loudspeaker. Cleared before 连麦 or a call takes
  /// the session, so a late route change cannot pull those back to this route.
  private var applyingLiveSpeaker = false
  func setLiveSpeakerLocked(_ locked: Bool) {
    liveSpeakerTicket += 1
    liveSpeakerLocked = locked && calls.isEmpty
    // Restoring the WebRTC configuration does not select the receiver.
    LinkxUseSpeakerWebRTCConfig(liveSpeakerLocked)
    guard liveSpeakerLocked else { return }
    applyLiveSpeaker()
    let ticket = liveSpeakerTicket
    for delay in [0.4, 1.2, 2.5] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        guard ticket == self.liveSpeakerTicket, self.liveSpeakerLocked, self.calls.isEmpty else { return }
        self.applyLiveSpeaker()
      }
    }
  }

  private func applyLiveSpeaker() {
    guard liveSpeakerLocked, calls.isEmpty, !applyingLiveSpeaker else { return }
    applyingLiveSpeaker = true
    LinkxForceWebRTCSpeakerPort()
    applyingLiveSpeaker = false
  }

  @objc private func routeChanged() {
    if liveSpeakerLocked && calls.isEmpty {
      applyLiveSpeaker()
      return
    }
    guard !calls.isEmpty, !ignoreRouteChange else { return }
    let port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType
    let speaker = port == .builtInSpeaker
    guard speaker != (controls["speaker"] as? Bool == true) else { return }
    controls["speaker"] = speaker
    controls["revision"] = (controls["revision"] as? Int ?? 0) + 1
    signal()
  }
  @objc private func audioInterrupted(_ notification: Notification) {
    // CallKit posts this while activating its own session. Treating that as an
    // interruption stops local audio and mutes the remote voice on this phone.
    guard calls.isEmpty else { return }
    guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
    interrupted = type == .began
    applyNativeAudio(); signal()
  }

  func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
    guard type == .voIP, self.registry === registry, enabled, !owner.isEmpty else { return }
    defaults.set(pushCredentials.token.map { String(format: "%02x", $0) }.joined(), forKey: prefix + "token")
    defaults.set(environment, forKey: prefix + "environment")
    LinkxNotifications.shared.voipTokenChanged()
  }
  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    guard type == .voIP, self.registry === registry, enabled, !owner.isEmpty else { return }
    defaults.removeObject(forKey: prefix + "token"); LinkxNotifications.shared.voipTokenChanged()
  }
  func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload,
                    for type: PKPushType, completion: @escaping () -> Void) {
    guard type == .voIP else { completion(); return }
    guard self.registry === registry, enabled, !owner.isEmpty else {
      // A delivery already queued by iOS still requires the legacy CallKit
      // report. End it anonymously; do not create or persist a business call.
      compliance(completion)
      return
    }
    let value = payload.dictionaryPayload.reduce(into: [String: Any]()) { result, item in
      if let key = item.key as? String { result[key] = item.value }
    }
    let action = text(value["action"]).lowercased()
    if action.isEmpty || action == "invite" {
      // Foreground polling owns the App incoming page. This delivery cannot
      // create a second CallKit overlay for the same business room.
      if UIApplication.shared.applicationState == .active || existing(room(value)) != nil {
        compliance(completion); signal()
      } else { incoming(value, completion: completion) }
    } else {
      let uuid = existing(room(value))
      compliance {
        DispatchQueue.main.async {
          if let uuid = uuid, let current = self.calls[uuid] {
            self.event("remote_end", uuid, current)
            if self.answered.contains(uuid) { self.requestAppEnd(uuid, attempt: 0) }
            else { self.end(uuid, reason: .remoteEnded) }
          }
          completion()
        }
      }
    }
  }
  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    guard let payload = calls[action.callUUID] else { action.fail(); return }
    answered.insert(action.callUUID); deadlines.removeValue(forKey: action.callUUID)
    controls["answered"] = true
    event("accept", action.callUUID, payload); action.fulfill()
    scheduleAudioFallback()
    wakeFlutter()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.wakeFlutter() }
  }
  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    guard calls[action.callUUID] != nil else { action.fail(); return }
    provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date()); action.fulfill()
  }
  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    let uuid = action.callUUID
    let payload = calls[uuid]
    let fromApp = endedByApp.contains(uuid)
    endedByApp.remove(uuid)
    // Fulfill first. The screen and the lock-screen banner stay up until this.
    endFulfilled.insert(uuid)
    action.fulfill()
    guard let payload = payload else { forgetLive(uuid); signal(); return }
    if !fromApp {
      event(answered.contains(uuid) ? "hangup" : text(payload["direction"]) == "outgoing" ? "cancel" : "reject", uuid, payload)
    }
    if mediaReady && mediaProvider == "tencent" { TRTCCloud.sharedInstance().exitRoom() }
    clear(uuid); signal()
  }
  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    guard calls[action.callUUID] != nil else { action.fail(); return }
    controls["muted"] = action.isMuted; controls["revision"] = (controls["revision"] as? Int ?? 0) + 1
    applyNativeAudio(); action.fulfill(); signal()
  }
  func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
    guard calls[action.callUUID] != nil else { action.fail(); return }
    controls["held"] = action.isOnHold; controls["revision"] = (controls["revision"] as? Int ?? 0) + 1
    applyNativeAudio(); action.fulfill(); signal()
  }
  func providerDidReset(_ provider: CXProvider) {
    for (uuid, payload) in calls { event("reset", uuid, payload) }
    if mediaReady && mediaProvider == "tencent" { TRTCCloud.sharedInstance().exitRoom() }
    calls.removeAll(); deadlines.removeAll(); answered.removeAll()
    endingFromApp.removeAll(); endedByApp.removeAll(); audioTicket += 1
    audioFallbackTicket += 1
    configuredFor = nil
    defaults.removeObject(forKey: prefix + "liveUUID")
    controls = [:]; audioActive = false; sessionActivated = false; callKitActivated = false; mediaReady = false
    micOpened = false
    signal()
  }
  func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    guard call.hasEnded else { return }
    // hasEnded can flip before the island is gone. perform CXEndCallAction
    // is what dismisses it. Forgetting the UUID here leaves nothing to end.
    guard endFulfilled.contains(call.uuid), calls[call.uuid] != nil else { return }
    clear(call.uuid)
    signal()
  }
  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    guard enabled, !calls.isEmpty else { return }
    interrupted = false
    audioActive = true; sessionActivated = true; callKitActivated = true
    stopRingback()
    let port = audioSession.currentRoute.outputs.first?.portType.rawValue ?? ""
    NSLog("linkx-audio didActivate rate=%.0f mode=%@ port=%@", audioSession.sampleRate, audioSession.mode.rawValue as NSString, port as NSString)
    // Do not override the port here. CallKit already has the speaker, and a
    // second route restart is the noise both phones hear instead of a voice.
    applyNativeAudio()
    wakeFlutter(); signal()
  }
  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    guard calls.isEmpty else { return }
    audioActive = false
    signal()
  }

  /// TRTC asks to change the session. During a CallKit call those calls are
  /// what silenced both sides, so acknowledge them and leave the session alone
  /// once CallKit has activated it. Outside a call, forward them.
  func setActive(_ active: Bool) throws {
    if !calls.isEmpty {
      // Deactivating while the system call is up leaves the island on screen.
      // CallKit deactivates after the end action is fulfilled. One activation
      // is applied only before CallKit has taken the session, so the mic can open.
      if active && !callKitActivated && !micOpened {
        try AVAudioSession.sharedInstance().setActive(true)
      }
      return
    }
    try AVAudioSession.sharedInstance().setActive(active)
  }
  func setActive(_ active: Bool, with options: AVAudioSession.SetActiveOptions) throws {
    if !calls.isEmpty {
      if active && !callKitActivated && !micOpened {
        try AVAudioSession.sharedInstance().setActive(true, options: options)
      }
      return
    }
    try AVAudioSession.sharedInstance().setActive(active, options: options)
  }
  func setMode(_ mode: String) throws {
    if !calls.isEmpty { return }
    try AVAudioSession.sharedInstance().setMode(AVAudioSession.Mode(rawValue: mode))
  }
  func setCategory(_ category: String) throws {
    try forwardCategory(category, mode: nil, options: [])
  }
  func setCategory(_ category: String, with options: AVAudioSession.CategoryOptions) throws {
    try forwardCategory(category, mode: nil, options: options)
  }
  func setCategory(_ category: String, mode: String, options: AVAudioSession.CategoryOptions) throws {
    try forwardCategory(category, mode: mode, options: options)
  }
  func overrideOutputAudioPort(_ portOverride: AVAudioSession.PortOverride) throws {
    if calls.isEmpty {
      try AVAudioSession.sharedInstance().overrideOutputAudioPort(portOverride)
      return
    }
    // TRTC asks many times a second. Each one restarts the speaker and howls.
    // The one route from didActivate is enough.
  }
  /// TRTC asks for these while opening the microphone. The first request has
  /// to be applied or the mic never starts. Later requests restart the unit,
  /// so they are ignored once the mic is already open.
  func setPreferredSampleRate(_ sampleRate: Double) throws {
    if micOpened {
      NSLog("linkx-audio keep sampleRate %.0f", sampleRate)
      return
    }
    NSLog("linkx-audio set sampleRate %.0f", sampleRate)
    try AVAudioSession.sharedInstance().setPreferredSampleRate(sampleRate)
  }
  func setPreferredIOBufferDuration(_ duration: TimeInterval) throws {
    if micOpened { return }
    try AVAudioSession.sharedInstance().setPreferredIOBufferDuration(duration)
  }
  func setPreferredOutputNumberOfChannels(_ count: Int) throws {
    if micOpened { return }
    try AVAudioSession.sharedInstance().setPreferredOutputNumberOfChannels(count)
  }
  func setPreferredInput(_ inPort: AVAudioSessionPortDescription?) throws {
    if micOpened { return }
    try AVAudioSession.sharedInstance().setPreferredInput(inPort)
  }
  private func forwardCategory(_ category: String, mode: String?, options: AVAudioSession.CategoryOptions) throws {
    if !calls.isEmpty {
      if sessionActivated { return }
      try AVAudioSession.sharedInstance().setCategory(
        .playAndRecord,
        mode: sessionMode(),
        options: sessionOptions
      )
      return
    }
    let session = AVAudioSession.sharedInstance()
    if let mode {
      try session.setCategory(AVAudioSession.Category(rawValue: category), mode: AVAudioSession.Mode(rawValue: mode), options: options)
    } else {
      try session.setCategory(AVAudioSession.Category(rawValue: category), options: options)
    }
  }
}
