import fs from 'node:fs'
import path from 'node:path'

const target = process.argv[2] ? path.resolve(process.argv[2]) : ''
if (!target) {
  console.error('Usage: node scripts/patch-ios-callkit.mjs /absolute/path/to/AppDelegate.m')
  process.exit(2)
}

const importAnchor = '#import "PDRCoreAppManager.h"'
const imports = `${importAnchor}
#import <PushKit/PushKit.h>
#import <CallKit/CallKit.h>
#import <AVFoundation/AVFoundation.h>
#import <TXLiteAVSDK_TRTC/TRTCCloud.h>`
const constantsAnchor = 'static NSTimeInterval const LinkxCallNotificationTTL = 60.0;'
const constants = `${constantsAnchor}
static NSString * const LinkxVoIPDeviceTokenKey = @"LinkxVoIPDeviceToken";
static NSString * const LinkxCallKitPendingEventKey = @"LinkxCallKitPendingEvent";
static NSString * const LinkxCallKitActivePayloadKey = @"LinkxCallKitActivePayload";
static NSString * const LinkxCallKitAudioActiveKey = @"LinkxCallKitAudioActive";
static NSString * const LinkxCallKitControlStateKey = @"LinkxCallKitControlState";`
const interfaceAnchor = '@interface AppDelegate()<PDRCoreDelegate>'
const interfaceBlock = `@interface AppDelegate()<PDRCoreDelegate, PKPushRegistryDelegate, CXProviderDelegate>
@property (strong, nonatomic) PKPushRegistry *linkxVoIPRegistry;
@property (strong, nonatomic) CXProvider *linkxCallProvider;
@property (strong, nonatomic) CXCallController *linkxCallController;
@property (strong, nonatomic) NSMutableDictionary<NSUUID *, NSDictionary *> *linkxCallPayloads;
@property (strong, nonatomic) NSMutableDictionary<NSUUID *, NSNumber *> *linkxCallDeadlines;
@property (strong, nonatomic) NSMutableSet<NSUUID *> *linkxAnsweredCalls;`
const launchAnchor = `- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{`
const guardedLaunch = `${launchAnchor}
    // PushKit must be ready before the uni-app WebView. iOS can launch this
    // process in the background for a VoIP push and requires CallKit to be
    // reported immediately.
    [self setupLinkxCallKit];`
const methodAnchor = '- (void)setupRemoteNotifications'
const methods = `- (void)setupLinkxCallKit
{
    // One provider must own every LINKX call. Multiple providers from the same
    // process share CallServices ringtone state on real devices; the previous
    // silent provider therefore made genuine calls play silence.
    CXProviderConfiguration *configuration = [[CXProviderConfiguration alloc] initWithLocalizedName:@"LINKX"];
    configuration.maximumCallGroups = 1;
    configuration.maximumCallsPerCallGroup = 1;
    configuration.supportsVideo = YES;
    configuration.supportedHandleTypes = [NSSet setWithObject:@(CXHandleTypeGeneric)];
    configuration.ringtoneSound = @"linkx-call.wav";
    self.linkxCallProvider = [[CXProvider alloc] initWithConfiguration:configuration];
    [self.linkxCallProvider setDelegate:self queue:dispatch_get_main_queue()];
    self.linkxCallController = [[CXCallController alloc] init];
    self.linkxCallPayloads = [NSMutableDictionary dictionary];
    self.linkxCallDeadlines = [NSMutableDictionary dictionary];
    self.linkxAnsweredCalls = [NSMutableSet set];
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:LinkxCallKitAudioActiveKey];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(linkxAudioRouteDidChange:)
                                                 name:AVAudioSessionRouteChangeNotification
                                               object:[AVAudioSession sharedInstance]];

    self.linkxVoIPRegistry = [[PKPushRegistry alloc] initWithQueue:dispatch_get_main_queue()];
    self.linkxVoIPRegistry.delegate = self;
    self.linkxVoIPRegistry.desiredPushTypes = [NSSet setWithObject:PKPushTypeVoIP];
}

- (NSString *)linkxHexToken:(NSData *)tokenData
{
    const unsigned char *bytes = tokenData.bytes;
    NSMutableString *token = [NSMutableString stringWithCapacity:tokenData.length * 2];
    for (NSUInteger index = 0; index < tokenData.length; index++) [token appendFormat:@"%02x", bytes[index]];
    return token;
}

- (void)pushRegistry:(PKPushRegistry *)registry didUpdatePushCredentials:(PKPushCredentials *)credentials forType:(PKPushType)type
{
    if (![type isEqualToString:PKPushTypeVoIP]) return;
    NSString *token = [self linkxHexToken:credentials.token];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:token forKey:LinkxVoIPDeviceTokenKey];
    [defaults synchronize];
    NSLog(@"[CallKit] registered VoIP token suffix: %@", token.length > 8 ? [token substringFromIndex:token.length - 8] : token);
}

- (void)pushRegistry:(PKPushRegistry *)registry didInvalidatePushTokenForType:(PKPushType)type
{
    if (![type isEqualToString:PKPushTypeVoIP]) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:LinkxVoIPDeviceTokenKey];
    [defaults synchronize];
}

- (NSString *)linkxStringValue:(id)value
{
    if (!value || value == [NSNull null]) return @"";
    return [[value description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSUUID *)linkxUUIDForPayload:(NSDictionary *)payload
{
    NSString *raw = [self linkxStringValue:payload[@"callUUID"]];
    NSUUID *uuid = raw.length > 0 ? [[NSUUID alloc] initWithUUIDString:raw] : nil;
    if (uuid) return uuid;
    NSString *room = [self linkxStringValue:payload[@"roomName"] ?: payload[@"callID"]];
    if (room.length == 0) return [NSUUID UUID];
    unsigned char digest[16] = {0};
    NSData *data = [room dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    for (NSUInteger index = 0; index < data.length; index++) {
        digest[index % 16] = (unsigned char)(digest[index % 16] * 31u + bytes[index]);
    }
    digest[6] = (digest[6] & 0x0f) | 0x40;
    digest[8] = (digest[8] & 0x3f) | 0x80;
    return [[NSUUID alloc] initWithUUIDBytes:digest];
}

- (BOOL)linkxVoIPPayloadIsExpired:(NSDictionary *)payload
{
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval expiresAt = [payload[@"expiresAt"] doubleValue];
    if (expiresAt > 100000000000.0) expiresAt /= 1000.0;
    return expiresAt > 0 && now >= expiresAt;
}

- (void)linkxPersistJSONObject:(NSDictionary *)object key:(NSString *)key
{
    if (![NSJSONSerialization isValidJSONObject:object]) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (json.length == 0) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:json forKey:key];
    [defaults synchronize];
}

- (void)linkxPersistCallEvent:(NSString *)action uuid:(NSUUID *)uuid payload:(NSDictionary *)payload
{
    NSMutableDictionary *event = [NSMutableDictionary dictionaryWithDictionary:@{
        @"action": action ?: @"",
        @"callUUID": uuid.UUIDString ?: @"",
        @"createdAt": @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0)),
        @"payload": payload ?: @{},
    }];
    [self linkxPersistJSONObject:event key:LinkxCallKitPendingEventKey];
}

- (NSUUID *)linkxActiveCallUUID
{
    NSUUID *answered = self.linkxAnsweredCalls.anyObject;
    return answered ?: self.linkxCallPayloads.allKeys.firstObject;
}

- (NSUUID *)linkxResolvedCallUUID:(NSString *)uuidString
{
    NSUUID *requested = [[NSUUID alloc] initWithUUIDString:uuidString];
    if (requested && self.linkxCallPayloads[requested]) return requested;
    // The backend and PushKit can carry different UUIDs for the same room.
    // Only the UUID used by reportNewIncomingCall is valid for CallKit actions.
    NSUUID *active = [self linkxActiveCallUUID];
    return active ?: requested;
}

- (NSUUID *)linkxExistingCallUUIDForPayload:(NSDictionary *)payload
{
    NSUUID *uuid = [self linkxUUIDForPayload:payload];
    if (uuid && self.linkxCallPayloads[uuid]) return uuid;
    NSString *room = [self linkxStringValue:payload[@"roomName"] ?: payload[@"callID"]];
    if (room.length == 0) return nil;
    for (NSUUID *existing in self.linkxCallPayloads) {
        NSDictionary *stored = self.linkxCallPayloads[existing] ?: @{};
        NSString *storedRoom = [self linkxStringValue:stored[@"roomName"] ?: stored[@"callID"]];
        if ([storedRoom isEqualToString:room]) return existing;
    }
    return nil;
}

- (NSString *)linkxCurrentAudioRoute
{
    AVAudioSessionPortDescription *output = [AVAudioSession sharedInstance].currentRoute.outputs.firstObject;
    NSString *port = output.portType ?: @"";
    if ([port isEqualToString:AVAudioSessionPortBuiltInSpeaker]) return @"speaker";
    if ([port isEqualToString:AVAudioSessionPortBuiltInReceiver]) return @"receiver";
    if ([port isEqualToString:AVAudioSessionPortHeadphones] || [port isEqualToString:AVAudioSessionPortHeadsetMic]) return @"headphones";
    if ([port isEqualToString:AVAudioSessionPortBluetoothA2DP] || [port isEqualToString:AVAudioSessionPortBluetoothHFP] || [port isEqualToString:AVAudioSessionPortBluetoothLE]) return @"bluetooth";
    if ([port isEqualToString:AVAudioSessionPortCarAudio]) return @"car";
    if ([port isEqualToString:AVAudioSessionPortAirPlay]) return @"airplay";
    return port.length > 0 ? port : @"system";
}

- (void)linkxPersistControlValues:(NSDictionary *)values uuid:(NSUUID *)uuid
{
    if (!uuid) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *previous = @{};
    NSString *raw = [defaults stringForKey:LinkxCallKitControlStateKey];
    NSData *data = [raw dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([decoded isKindOfClass:[NSDictionary class]]) previous = decoded;
    NSMutableDictionary *state = [NSMutableDictionary dictionaryWithDictionary:previous];
    [state addEntriesFromDictionary:values ?: @{}];
    state[@"callUUID"] = uuid.UUIDString ?: @"";
    state[@"revision"] = @([previous[@"revision"] longLongValue] + 1);
    state[@"updatedAt"] = @((long long)([[NSDate date] timeIntervalSince1970] * 1000.0));
    [self linkxPersistJSONObject:state key:LinkxCallKitControlStateKey];
}

- (BOOL)linkxControlBool:(NSString *)key fallback:(BOOL)fallback
{
    NSString *raw = [[NSUserDefaults standardUserDefaults] stringForKey:LinkxCallKitControlStateKey];
    NSData *data = [raw dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *state = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id value = [state isKindOfClass:[NSDictionary class]] ? state[key] : nil;
    return value ? [value boolValue] : fallback;
}

- (void)linkxAudioRouteDidChange:(NSNotification *)notification
{
    // Category and port changes can emit an intermediate notification. Wait
    // for the settled route so a stale speaker value cannot undo receiver.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSUUID *uuid = [self linkxActiveCallUUID];
        if (!uuid) return;
        NSString *route = [self linkxCurrentAudioRoute];
        // A TRTC capture restart can briefly publish the previous built-in
        // route. Keep the user's speaker/receiver selection authoritative so
        // that transient notification cannot flip the UI back. External
        // devices still force speaker off and are reflected immediately.
        BOOL builtInRoute = [route isEqualToString:@"speaker"] || [route isEqualToString:@"receiver"];
        NSMutableDictionary *values = [@{ @"audioRoute": route } mutableCopy];
        if (!builtInRoute) values[@"speaker"] = @NO;
        [self linkxPersistControlValues:values uuid:uuid];
        NSLog(@"[CallKit] settled audio route=%@", route);
    });
}

- (void)linkxApplyCallAudioRoute:(NSString *)route uuid:(NSUUID *)uuid
{
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    BOOL wantsSpeaker = [[route lowercaseString] isEqualToString:@"speaker"];
    NSDictionary *payload = self.linkxCallPayloads[uuid] ?: @{};
    NSString *callType = [self linkxStringValue:payload[@"callType"]];
    BOOL hasVideo = [callType isEqualToString:@"c100"] || [callType isEqualToString:@"100"];
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *categoryError = nil;
    // VideoChat defaults to loudspeaker on iPhone. VoiceChat is required when
    // the user explicitly selects the receiver during a video call.
    NSString *mode = (hasVideo && wantsSpeaker) ? AVAudioSessionModeVideoChat : AVAudioSessionModeVoiceChat;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:mode
                 options:(AVAudioSessionCategoryOptionAllowBluetooth | AVAudioSessionCategoryOptionAllowBluetoothA2DP)
                   error:&categoryError];
    NSError *routeError = nil;
    [session overrideOutputAudioPort:(wantsSpeaker ? AVAudioSessionPortOverrideSpeaker : AVAudioSessionPortOverrideNone)
                               error:&routeError];
    [self linkxPersistControlValues:@{
        @"audioRoute": wantsSpeaker ? @"speaker" : @"receiver",
        @"speaker": @(wantsSpeaker),
    } uuid:uuid];
    if (categoryError || routeError) {
        NSLog(@"[CallKit] audio route request=%@ categoryError=%@ routeError=%@", route,
              categoryError.localizedDescription ?: @"none", routeError.localizedDescription ?: @"none");
    } else {
        NSLog(@"[CallKit] requested audio route=%@", route);
    }
}

- (void)linkxReportComplianceCallWithUUID:(NSUUID *)preferredUUID completion:(void (^)(void))completion
{
    // PushKit requires every VoIP delivery to be reported to CallKit. For a
    // stale, duplicate or terminal lifecycle payload there is no new business
    // call to present, so report a unique placeholder and end it from the
    // report completion. The placeholder is intentionally never persisted or
    // bridged to the WebView.
    // A compliance placeholder must never reuse the UUID of the connected
    // business call. Otherwise later CXEndCallAction requests target an
    // ambiguous/unknown call and leave the green system status active.
    NSUUID *complianceUUID = (preferredUUID && !self.linkxCallPayloads[preferredUUID]) ? preferredUUID : [NSUUID UUID];
    CXCallUpdate *update = [[CXCallUpdate alloc] init];
    update.remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypeGeneric value:@"LINKX"];
    update.localizedCallerName = @"LINKX";
    update.hasVideo = NO;
    update.supportsHolding = NO;
    update.supportsGrouping = NO;
    update.supportsUngrouping = NO;
    update.supportsDTMF = NO;
    [self.linkxCallProvider reportNewIncomingCallWithUUID:complianceUUID update:update completion:^(NSError *error) {
        if (error) {
            NSLog(@"[CallKit] VoIP compliance report completed uuid=%@ error=%@", complianceUUID.UUIDString, error.localizedDescription);
        } else {
            NSLog(@"[CallKit] VoIP compliance report completed uuid=%@ error=none", complianceUUID.UUIDString);
            [self.linkxCallProvider reportCallWithUUID:complianceUUID endedAtDate:[NSDate date] reason:CXCallEndedReasonRemoteEnded];
        }
        if (completion) completion();
    }];
}

- (void)linkxReportIncomingPayload:(NSDictionary *)payload completion:(void (^)(void))completion
{
    if (![payload isKindOfClass:[NSDictionary class]] || [self linkxVoIPPayloadIsExpired:payload]) {
        NSLog(@"[CallKit] ignored invalid or expired VoIP invite after compliance report");
        NSUUID *expiredUUID = [payload isKindOfClass:[NSDictionary class]] ? [self linkxUUIDForPayload:payload] : nil;
        [self linkxReportComplianceCallWithUUID:expiredUUID completion:completion];
        return;
    }
    NSUUID *uuid = [self linkxUUIDForPayload:payload];
    if (self.linkxCallPayloads[uuid]) {
        NSLog(@"[CallKit] ignored duplicate VoIP invite after compliance report: %@", uuid.UUIDString);
        [self linkxReportComplianceCallWithUUID:uuid completion:completion];
        return;
    }
    NSMutableDictionary *normalizedPayload = [NSMutableDictionary dictionaryWithDictionary:payload];
    normalizedPayload[@"callUUID"] = uuid.UUIDString ?: @"";
    self.linkxCallPayloads[uuid] = normalizedPayload;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval deadline = [payload[@"expiresAt"] doubleValue];
    if (deadline > 100000000000.0) deadline /= 1000.0;
    if (deadline <= now) deadline = now + 60.0;
    self.linkxCallDeadlines[uuid] = @(deadline);
    [self linkxPersistJSONObject:normalizedPayload key:LinkxCallKitActivePayloadKey];
    [self linkxPersistCallEvent:@"incoming" uuid:uuid payload:normalizedPayload];

    CXCallUpdate *update = [[CXCallUpdate alloc] init];
    NSString *callerID = [self linkxStringValue:payload[@"callerID"]];
    NSString *callerName = [self linkxStringValue:payload[@"callerNickname"]];
    update.remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypeGeneric value:(callerID.length > 0 ? callerID : @"LINKX")];
    update.localizedCallerName = callerName.length > 0 ? callerName : @"LINKX 来电";
    NSString *callType = [self linkxStringValue:payload[@"callType"]];
    BOOL hasVideo = [callType isEqualToString:@"c100"] || [callType isEqualToString:@"100"];
    update.hasVideo = hasVideo;
    update.supportsHolding = YES;
    update.supportsGrouping = NO;
    update.supportsUngrouping = NO;
    update.supportsDTMF = NO;
    [self linkxPersistControlValues:@{
        @"muted": @NO,
        @"held": @NO,
        @"audioActive": @NO,
        @"audioRoute": hasVideo ? @"speaker" : @"receiver",
        @"speaker": @(hasVideo),
        @"hasVideo": @(hasVideo),
        @"cameraEnabled": @(hasVideo),
    } uuid:uuid];

    [self.linkxCallProvider reportNewIncomingCallWithUUID:uuid update:update completion:^(NSError *error) {
        if (error) {
            NSLog(@"[CallKit] report incoming failed: %@", error.localizedDescription);
            [self.linkxCallPayloads removeObjectForKey:uuid];
            [self.linkxCallDeadlines removeObjectForKey:uuid];
        }
        if (completion) completion();
    }];

    NSTimeInterval delay = MAX(1.0, deadline - now);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSNumber *currentDeadline = self.linkxCallDeadlines[uuid];
        if (!currentDeadline || fabs(currentDeadline.doubleValue - deadline) > 0.5) return;
        NSDictionary *activePayload = self.linkxCallPayloads[uuid] ?: payload;
        [self.linkxCallProvider reportCallWithUUID:uuid endedAtDate:[NSDate date] reason:CXCallEndedReasonUnanswered];
        [self linkxPersistCallEvent:@"timeout" uuid:uuid payload:activePayload];
        [self linkxClearCallUUID:uuid];
    });
}

- (void)pushRegistry:(PKPushRegistry *)registry didReceiveIncomingPushWithPayload:(PKPushPayload *)payload forType:(PKPushType)type withCompletionHandler:(void (^)(void))completion
{
    NSDictionary *dictionary = payload.dictionaryPayload;
    NSString *action = [[self linkxStringValue:dictionary[@"action"]] lowercaseString];
    NSLog(@"[CallKit] received VoIP push action=%@ room=%@", action.length > 0 ? action : @"invite", [self linkxStringValue:dictionary[@"roomName"] ?: dictionary[@"callID"]]);
    if ([action isEqualToString:@"invite"] || action.length == 0) {
        // When LINKX is already active, OpenIM owns the visible incoming-call
        // page and ringtone. PushKit still requires a CallKit report for every
        // VoIP delivery, so report and immediately end a non-persisted call.
        // The report completes before CallKit starts its repeating ringtone,
        // preventing a duplicate system overlay/sound without violating the
        // PushKit contract that previously caused iOS to throttle this App.
        if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
            NSUUID *foregroundUUID = [self linkxUUIDForPayload:dictionary];
            NSLog(@"[CallKit] foreground invite uses silent compliance report uuid=%@", foregroundUUID.UUIDString);
            [self linkxReportComplianceCallWithUUID:foregroundUUID completion:completion];
            return;
        }
        [self linkxReportIncomingPayload:dictionary completion:completion];
        return;
    }
    [self linkxReportTerminalVoIPPayload:dictionary action:action completion:completion];
}

- (void)linkxReportTerminalVoIPPayload:(NSDictionary *)payload action:(NSString *)action completion:(void (^)(void))completion
{
    NSUUID *existingUUID = [self linkxExistingCallUUIDForPayload:payload];
    NSDictionary *existingPayload = existingUUID ? (self.linkxCallPayloads[existingUUID] ?: payload) : payload;
    BOOL appIsActive = [UIApplication sharedApplication].applicationState == UIApplicationStateActive;
    // PushKit still requires a new CallKit report. Never reuse the ringing
    // business UUID here: reporting it again can fail silently and leave the
    // original incoming screen up after the caller hung up.
    [self linkxReportComplianceCallWithUUID:[NSUUID UUID] completion:^{
        if (existingUUID) {
            [self.linkxCallProvider reportCallWithUUID:existingUUID endedAtDate:[NSDate date] reason:CXCallEndedReasonRemoteEnded];
            [self linkxPersistCallEvent:@"remote_end" uuid:existingUUID payload:existingPayload];
            [self linkxClearCallUUID:existingUUID];
        }
        NSLog(@"[CallKit] handled terminal VoIP push action=%@ foreground=%@ ended=%@", action ?: @"", appIsActive ? @"yes" : @"no", existingUUID.UUIDString ?: @"none");
        if (completion) completion();
    }];
}

- (void)pushRegistry:(PKPushRegistry *)registry didReceiveIncomingPushWithPayload:(PKPushPayload *)payload forType:(PKPushType)type
{
    [self pushRegistry:registry didReceiveIncomingPushWithPayload:payload forType:type withCompletionHandler:^{}];
}

- (void)linkxClearCallUUID:(NSUUID *)uuid
{
    if (!uuid) return;
    [self.linkxCallPayloads removeObjectForKey:uuid];
    [self.linkxCallDeadlines removeObjectForKey:uuid];
    [self.linkxAnsweredCalls removeObject:uuid];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:LinkxCallKitActivePayloadKey];
    [defaults removeObjectForKey:LinkxCallKitControlStateKey];
    [defaults setBool:NO forKey:LinkxCallKitAudioActiveKey];
    [defaults synchronize];
}

- (void)provider:(CXProvider *)provider performAnswerCallAction:(CXAnswerCallAction *)action
{
    if (!self.linkxCallPayloads[action.callUUID]) {
        [action fulfill];
        [self.linkxCallProvider reportCallWithUUID:action.callUUID endedAtDate:[NSDate date] reason:CXCallEndedReasonRemoteEnded];
        return;
    }
    NSDictionary *payload = self.linkxCallPayloads[action.callUUID] ?: @{};
    [self.linkxCallDeadlines removeObjectForKey:action.callUUID];
    [self.linkxAnsweredCalls addObject:action.callUUID];
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSString *callType = [self linkxStringValue:payload[@"callType"]];
    NSString *mode = ([callType isEqualToString:@"c100"] || [callType isEqualToString:@"100"])
        ? AVAudioSessionModeVideoChat
        : AVAudioSessionModeVoiceChat;
    NSError *audioError = nil;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:mode
                 options:(AVAudioSessionCategoryOptionAllowBluetooth | AVAudioSessionCategoryOptionAllowBluetoothA2DP)
                   error:&audioError];
    if (audioError) NSLog(@"[CallKit] configure audio session failed: %@", audioError.localizedDescription);
    [self linkxPersistCallEvent:@"accept" uuid:action.callUUID payload:payload];
    [action fulfill];
}

- (void)provider:(CXProvider *)provider performStartCallAction:(CXStartCallAction *)action
{
    if (!self.linkxCallPayloads[action.callUUID]) {
        [action fail];
        return;
    }
    NSDictionary *payload = self.linkxCallPayloads[action.callUUID] ?: @{};
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *audioError = nil;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:(action.isVideo ? AVAudioSessionModeVideoChat : AVAudioSessionModeVoiceChat)
                 options:(AVAudioSessionCategoryOptionAllowBluetooth | AVAudioSessionCategoryOptionAllowBluetoothA2DP)
                   error:&audioError];
    if (audioError) NSLog(@"[CallKit] configure outgoing audio failed: %@", audioError.localizedDescription);
    [self.linkxCallProvider reportOutgoingCallWithUUID:action.callUUID startedConnectingAtDate:[NSDate date]];
    [self linkxPersistControlValues:@{ @"direction": @"outgoing" } uuid:action.callUUID];
    [action fulfillWithDateStarted:[NSDate date]];
}

- (void)provider:(CXProvider *)provider performSetMutedCallAction:(CXSetMutedCallAction *)action
{
    if (!self.linkxCallPayloads[action.callUUID]) {
        [action fulfill];
        return;
    }
    BOOL held = [self linkxControlBool:@"held" fallback:NO];
    [[TRTCCloud sharedInstance] muteLocalAudio:(action.muted || held)];
    [self linkxPersistControlValues:@{ @"muted": @(action.muted) } uuid:action.callUUID];
    [action fulfill];
}

- (void)provider:(CXProvider *)provider performSetHeldCallAction:(CXSetHeldCallAction *)action
{
    if (!self.linkxCallPayloads[action.callUUID]) {
        [action fulfill];
        return;
    }
    BOOL muted = [self linkxControlBool:@"muted" fallback:NO];
    BOOL cameraEnabled = [self linkxControlBool:@"cameraEnabled" fallback:NO];
    TRTCCloud *cloud = [TRTCCloud sharedInstance];
    [cloud muteLocalAudio:(action.onHold || muted)];
    [cloud muteAllRemoteAudio:action.onHold];
    [cloud muteLocalVideo:TRTCVideoStreamTypeBig mute:(action.onHold || !cameraEnabled)];
    [self linkxPersistControlValues:@{ @"held": @(action.onHold) } uuid:action.callUUID];
    [action fulfill];
}

- (void)provider:(CXProvider *)provider performEndCallAction:(CXEndCallAction *)action
{
    if (!self.linkxCallPayloads[action.callUUID]) {
        [action fulfill];
        return;
    }
    NSDictionary *payload = self.linkxCallPayloads[action.callUUID] ?: @{};
    BOOL answered = [self.linkxAnsweredCalls containsObject:action.callUUID];
    BOOL outgoing = [[self linkxStringValue:payload[@"direction"]] isEqualToString:@"outgoing"];
    NSString *eventAction = answered ? @"hangup" : (outgoing ? @"cancel" : @"reject");
    [self linkxPersistCallEvent:eventAction uuid:action.callUUID payload:payload];
    [[TRTCCloud sharedInstance] exitRoom];
    [self linkxClearCallUUID:action.callUUID];
    [action fulfill];
}

- (void)providerDidReset:(CXProvider *)provider
{
    NSUUID *uuid = [self linkxActiveCallUUID];
    NSDictionary *payload = uuid ? (self.linkxCallPayloads[uuid] ?: @{}) : @{};
    if (uuid) [self linkxPersistCallEvent:@"reset" uuid:uuid payload:payload];
    [[TRTCCloud sharedInstance] exitRoom];
    [self.linkxCallPayloads removeAllObjects];
    [self.linkxCallDeadlines removeAllObjects];
    [self.linkxAnsweredCalls removeAllObjects];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:LinkxCallKitActivePayloadKey];
    [defaults removeObjectForKey:LinkxCallKitControlStateKey];
    [defaults setBool:NO forKey:LinkxCallKitAudioActiveKey];
    [defaults synchronize];
}

- (void)provider:(CXProvider *)provider didActivateAudioSession:(AVAudioSession *)audioSession
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:LinkxCallKitAudioActiveKey];
    [defaults synchronize];
    NSUUID *uuid = [self linkxActiveCallUUID];
    if (uuid) {
        BOOL speaker = [self linkxControlBool:@"speaker" fallback:NO];
        [self linkxPersistControlValues:@{ @"audioActive": @YES } uuid:uuid];
        [self linkxApplyCallAudioRoute:(speaker ? @"speaker" : @"receiver") uuid:uuid];
    }
    [[TRTCCloud sharedInstance] startLocalAudio:TRTCAudioQualitySpeech];
    NSLog(@"[CallKit] audio session activated");
}

- (void)provider:(CXProvider *)provider didDeactivateAudioSession:(AVAudioSession *)audioSession
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:NO forKey:LinkxCallKitAudioActiveKey];
    [defaults synchronize];
    NSUUID *uuid = [self linkxActiveCallUUID];
    if (uuid) [self linkxPersistControlValues:@{ @"audioActive": @NO } uuid:uuid];
    [[TRTCCloud sharedInstance] stopLocalAudio];
    NSLog(@"[CallKit] audio session deactivated");
}

// Methods below are invoked by the iOS-only uni-app bridge through plus.ios.
- (void)linkxStartOutgoingCall:(NSString *)uuidString roomName:(NSString *)roomName handle:(NSString *)handle name:(NSString *)name hasVideo:(BOOL)hasVideo
{
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:uuidString];
    if (!uuid || self.linkxCallPayloads[uuid]) return;
    NSDictionary *payload = @{
        @"callUUID": uuid.UUIDString ?: @"",
        @"callID": roomName ?: @"",
        @"roomName": roomName ?: @"",
        @"callType": hasVideo ? @"c100" : @"c101",
        @"direction": @"outgoing",
        @"peerID": handle ?: @"",
        @"peerName": name ?: @"",
    };
    self.linkxCallPayloads[uuid] = payload;
    [self linkxPersistJSONObject:payload key:LinkxCallKitActivePayloadKey];
    [self linkxPersistControlValues:@{
        @"muted": @NO,
        @"held": @NO,
        @"audioActive": @NO,
        @"audioRoute": hasVideo ? @"speaker" : @"receiver",
        @"speaker": @(hasVideo),
        @"hasVideo": @(hasVideo),
        @"cameraEnabled": @(hasVideo),
        @"direction": @"outgoing",
    } uuid:uuid];
    CXHandle *remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypeGeneric value:(handle.length > 0 ? handle : @"LINKX")];
    CXStartCallAction *start = [[CXStartCallAction alloc] initWithCallUUID:uuid handle:remoteHandle];
    start.contactIdentifier = name.length > 0 ? name : handle;
    start.video = hasVideo;
    [self.linkxCallController requestTransaction:[[CXTransaction alloc] initWithAction:start] completion:^(NSError *error) {
        if (error) {
            NSLog(@"[CallKit] start transaction failed: %@", error.localizedDescription);
            [self linkxClearCallUUID:uuid];
            return;
        }
        CXCallUpdate *update = [[CXCallUpdate alloc] init];
        update.remoteHandle = remoteHandle;
        update.localizedCallerName = name.length > 0 ? name : handle;
        update.hasVideo = hasVideo;
        update.supportsHolding = YES;
        update.supportsGrouping = NO;
        update.supportsUngrouping = NO;
        update.supportsDTMF = NO;
        [self.linkxCallProvider reportCallWithUUID:uuid updated:update];
    }];
}

- (void)linkxReportOutgoingConnected:(NSString *)uuidString
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    [self.linkxAnsweredCalls addObject:uuid];
    [self.linkxCallProvider reportOutgoingCallWithUUID:uuid connectedAtDate:[NSDate date]];
}

- (void)linkxAnswerCall:(NSString *)uuidString
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    CXAnswerCallAction *answer = [[CXAnswerCallAction alloc] initWithCallUUID:uuid];
    [self.linkxCallController requestTransaction:[[CXTransaction alloc] initWithAction:answer] completion:^(NSError *error) {
        if (error) NSLog(@"[CallKit] answer transaction failed: %@", error.localizedDescription);
    }];
}

- (void)linkxEndCall:(NSString *)uuidString
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    CXEndCallAction *end = [[CXEndCallAction alloc] initWithCallUUID:uuid];
    [self.linkxCallController requestTransaction:[[CXTransaction alloc] initWithAction:end] completion:^(NSError *error) {
        if (!error) {
            NSLog(@"[CallKit] end transaction accepted uuid=%@", uuid.UUIDString);
            return;
        }
        // A stale JS UUID or a CallServices provider race must not leave the
        // green in-call status alive. Provider reporting is the authoritative
        // fallback and is safe even when the transaction says unknown UUID.
        NSLog(@"[CallKit] end transaction failed uuid=%@ error=%@; reporting ended", uuid.UUIDString, error.localizedDescription);
        [self.linkxCallProvider reportCallWithUUID:uuid endedAtDate:[NSDate date] reason:CXCallEndedReasonRemoteEnded];
        [self linkxClearCallUUID:uuid];
    }];
}

- (void)linkxReportCallEnded:(NSString *)uuidString
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid) uuid = [self linkxActiveCallUUID];
    if (!uuid) return;
    [self.linkxCallProvider reportCallWithUUID:uuid endedAtDate:[NSDate date] reason:CXCallEndedReasonRemoteEnded];
    [self linkxClearCallUUID:uuid];
}

- (void)linkxSetCallMuted:(NSString *)uuidString muted:(BOOL)muted
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    CXSetMutedCallAction *mute = [[CXSetMutedCallAction alloc] initWithCallUUID:uuid muted:muted];
    [self.linkxCallController requestTransaction:[[CXTransaction alloc] initWithAction:mute] completion:^(NSError *error) {
        if (error) NSLog(@"[CallKit] mute transaction failed: %@", error.localizedDescription);
    }];
}

- (void)linkxSetCallHeld:(NSString *)uuidString held:(BOOL)held
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    CXSetHeldCallAction *hold = [[CXSetHeldCallAction alloc] initWithCallUUID:uuid onHold:held];
    [self.linkxCallController requestTransaction:[[CXTransaction alloc] initWithAction:hold] completion:^(NSError *error) {
        if (error) NSLog(@"[CallKit] hold transaction failed: %@", error.localizedDescription);
    }];
}

- (void)linkxSetCallAudioRoute:(NSString *)uuidString route:(NSString *)route
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    [self linkxApplyCallAudioRoute:route uuid:uuid];
}

- (void)linkxUpdateCallVideo:(NSString *)uuidString hasVideo:(BOOL)hasVideo
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    NSDictionary *payload = uuid ? self.linkxCallPayloads[uuid] : nil;
    if (!uuid || !payload) return;
    NSMutableDictionary *updatedPayload = [NSMutableDictionary dictionaryWithDictionary:payload];
    updatedPayload[@"callType"] = hasVideo ? @"c100" : @"c101";
    self.linkxCallPayloads[uuid] = updatedPayload;
    [self linkxPersistJSONObject:updatedPayload key:LinkxCallKitActivePayloadKey];
    [self linkxPersistControlValues:@{ @"hasVideo": @(hasVideo), @"cameraEnabled": @(hasVideo) } uuid:uuid];
    CXCallUpdate *update = [[CXCallUpdate alloc] init];
    update.hasVideo = hasVideo;
    update.supportsHolding = YES;
    update.supportsGrouping = NO;
    update.supportsUngrouping = NO;
    update.supportsDTMF = NO;
    [self.linkxCallProvider reportCallWithUUID:uuid updated:update];
}

- (void)linkxSetCallCameraEnabled:(NSString *)uuidString enabled:(BOOL)enabled
{
    NSUUID *uuid = [self linkxResolvedCallUUID:uuidString];
    if (!uuid || !self.linkxCallPayloads[uuid]) return;
    BOOL held = [self linkxControlBool:@"held" fallback:NO];
    [[TRTCCloud sharedInstance] muteLocalVideo:TRTCVideoStreamTypeBig mute:(held || !enabled)];
    [self linkxPersistControlValues:@{ @"cameraEnabled": @(enabled) } uuid:uuid];
}

${methodAnchor}`

let output = fs.readFileSync(target, 'utf8')
// Repair AppDelegate files patched by the first CallKit integration revision.
output = output.replaceAll('reportCallWithUUID:uuid endedAt:', 'reportCallWithUUID:uuid endedAtDate:')
if (!output.includes('#import <PushKit/PushKit.h>')) {
  if (!output.includes(importAnchor)) throw new Error('AppDelegate import anchor not found')
  output = output.replace(importAnchor, imports)
}
if (!output.includes('#import <TXLiteAVSDK_TRTC/TRTCCloud.h>')) {
  const avFoundationImport = '#import <AVFoundation/AVFoundation.h>'
  if (!output.includes(avFoundationImport)) throw new Error('AVFoundation import anchor not found')
  output = output.replace(avFoundationImport, `${avFoundationImport}\n#import <TXLiteAVSDK_TRTC/TRTCCloud.h>`)
}
if (!output.includes('LinkxVoIPDeviceTokenKey')) {
  if (!output.includes(constantsAnchor)) throw new Error('AppDelegate constants anchor not found')
  output = output.replace(constantsAnchor, constants)
}
if (!output.includes('PKPushRegistryDelegate')) {
  if (!output.includes(interfaceAnchor)) throw new Error('AppDelegate interface anchor not found')
  output = output.replace(interfaceAnchor, interfaceBlock)
}
output = output.replace('\n@property (strong, nonatomic) CXProvider *linkxComplianceProvider;', '')
if (!output.includes('[self setupLinkxCallKit];')) {
  if (!output.includes(launchAnchor)) throw new Error('AppDelegate launch anchor not found')
  output = output.replace(launchAnchor, guardedLaunch)
}
if (!output.includes('- (void)setupLinkxCallKit')) {
  if (!output.includes(methodAnchor)) throw new Error('AppDelegate notification setup anchor not found')
  output = output.replace(methodAnchor, methods)
}

// Upgrade shells that were patched by an earlier CallKit revision. Offline
// packaging intentionally reuses the native project, so the patch must update
// existing methods as well as install them into a clean DCloud template.
if (!output.includes('LinkxCallKitAudioActiveKey')) {
  const activePayloadConstant = 'static NSString * const LinkxCallKitActivePayloadKey = @"LinkxCallKitActivePayload";'
  if (!output.includes(activePayloadConstant)) throw new Error('CallKit active payload constant not found')
  output = output.replace(activePayloadConstant, `${activePayloadConstant}\nstatic NSString * const LinkxCallKitAudioActiveKey = @"LinkxCallKitAudioActive";`)
}
if (!output.includes('LinkxCallKitControlStateKey')) {
  const audioActiveConstant = 'static NSString * const LinkxCallKitAudioActiveKey = @"LinkxCallKitAudioActive";'
  if (!output.includes(audioActiveConstant)) throw new Error('CallKit audio state constant not found')
  output = output.replace(audioActiveConstant, `${audioActiveConstant}\nstatic NSString * const LinkxCallKitControlStateKey = @"LinkxCallKitControlState";`)
}
const setupAudioStateAnchor = '    self.linkxAnsweredCalls = [NSMutableSet set];\n\n    self.linkxVoIPRegistry ='
if (output.includes(setupAudioStateAnchor)) {
  output = output.replace(
    setupAudioStateAnchor,
    '    self.linkxAnsweredCalls = [NSMutableSet set];\n    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:LinkxCallKitAudioActiveKey];\n\n    self.linkxVoIPRegistry =',
  )
}
if (!output.includes('configure audio session failed')) {
  const answerAnchor = '    [self.linkxAnsweredCalls addObject:action.callUUID];\n    [self linkxPersistCallEvent:@"accept" uuid:action.callUUID payload:payload];'
  const answerUpgrade = `    [self.linkxAnsweredCalls addObject:action.callUUID];
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSString *callType = [self linkxStringValue:payload[@"callType"]];
    NSString *mode = ([callType isEqualToString:@"c100"] || [callType isEqualToString:@"100"])
        ? AVAudioSessionModeVideoChat
        : AVAudioSessionModeVoiceChat;
    NSError *audioError = nil;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:mode
                 options:(AVAudioSessionCategoryOptionAllowBluetooth | AVAudioSessionCategoryOptionAllowBluetoothA2DP)
                   error:&audioError];
    if (audioError) NSLog(@"[CallKit] configure audio session failed: %@", audioError.localizedDescription);
    [self linkxPersistCallEvent:@"accept" uuid:action.callUUID payload:payload];`
  if (!output.includes(answerAnchor)) throw new Error('CallKit answer action anchor not found')
  output = output.replace(answerAnchor, answerUpgrade)
}
if (!output.includes('didDeactivateAudioSession')) {
  const activationMethod = `- (void)provider:(CXProvider *)provider didActivateAudioSession:(AVAudioSession *)audioSession
{
    NSLog(@"[CallKit] audio session activated");
}`
  const activationUpgrade = `- (void)provider:(CXProvider *)provider didActivateAudioSession:(AVAudioSession *)audioSession
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:LinkxCallKitAudioActiveKey];
    [defaults synchronize];
    NSLog(@"[CallKit] audio session activated");
}

- (void)provider:(CXProvider *)provider didDeactivateAudioSession:(AVAudioSession *)audioSession
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:NO forKey:LinkxCallKitAudioActiveKey];
    [defaults synchronize];
    NSLog(@"[CallKit] audio session deactivated");
}`
  if (!output.includes(activationMethod)) throw new Error('CallKit audio activation method not found')
  output = output.replace(activationMethod, activationUpgrade)
}

// Keep the whole generated CallKit block canonical. This is also the upgrade
// path for existing offline native projects when new bridged actions are added.
const callKitStart = output.indexOf('- (void)setupLinkxCallKit')
const remoteNotificationStart = output.indexOf(methodAnchor, callKitStart)
if (callKitStart < 0 || remoteNotificationStart < 0) throw new Error('CallKit method block boundaries not found')
output = output.slice(0, callKitStart) + methods + output.slice(remoteNotificationStart + methodAnchor.length)

fs.writeFileSync(target, output)
console.log(`Patched iOS PushKit and CallKit integration: ${target}`)
