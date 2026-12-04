#import "LinkxLiveSpeaker.h"

#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>

static BOOL speakerConfigOn = NO;
static BOOL savedConfig = NO;
static NSString *savedCategory = nil;
static NSString *savedMode = nil;
static AVAudioSessionCategoryOptions savedOptions = 0;
static int applyCount = 0;
static CFAbsoluteTime applyWindowStart = 0;

static id LiveRTCObject(NSString *className, SEL selector) {
  Class cls = NSClassFromString(className);
  if (!cls || ![cls respondsToSelector:selector]) return nil;
  return ((id (*)(id, SEL))objc_msgSend)(cls, selector);
}

@interface LinkxWebRTCSpeakerDelegate : NSObject
@end

@implementation LinkxWebRTCSpeakerDelegate
- (void)audioSessionDidStartPlayOrRecord:(id)session {
  dispatch_async(dispatch_get_main_queue(), ^{
    LinkxForceWebRTCSpeakerPort();
  });
}
@end

static LinkxWebRTCSpeakerDelegate *speakerDelegate;

static void EnsureDelegate(id session) {
  if (speakerDelegate || !session) return;
  if (![session respondsToSelector:@selector(addDelegate:)]) return;
  speakerDelegate = [LinkxWebRTCSpeakerDelegate new];
  ((void (*)(id, SEL, id))objc_msgSend)(session, @selector(addDelegate:), speakerDelegate);
}

// The peer connection factory is created on the first WebRTC call, which is
// after this lock. Create it here with voice processing off so a Playback
// session can actually play. A later Dart initialize sees the factory and
// does not build another one.
static void SetVoiceProcessingBypassed(BOOL bypass) {
  id plugin = LiveRTCObject(@"FlutterWebRTCPlugin", @selector(sharedSingleton));
  if (!plugin) return;
  SEL initSel = @selector(initialize:bypassVoiceProcessing:severity:);
  if ([plugin respondsToSelector:initSel]) {
    ((void (*)(id, SEL, NSArray *, BOOL, NSInteger))objc_msgSend)(
        plugin, initSel, @[], bypass, 4);
  }
  id adm = nil;
  @try {
    adm = [[plugin valueForKey:@"peerConnectionFactory"] valueForKey:@"audioDeviceModule"];
  } @catch (NSException *exception) {
    return;
  }
  if (![adm respondsToSelector:@selector(setVoiceProcessingBypassed:)]) return;
  ((void (*)(id, SEL, BOOL))objc_msgSend)(adm, @selector(setVoiceProcessingBypassed:), bypass);
}

void LinkxUseSpeakerWebRTCConfig(BOOL enabled) {
  BOOL starting = enabled && !speakerConfigOn;
  speakerConfigOn = enabled;
  if (starting) {
    applyCount = 0;
    applyWindowStart = 0;
  }
  id config = LiveRTCObject(@"RTCAudioSessionConfiguration", @selector(webRTCConfiguration));
  if (!config) return;
  if (enabled) {
    if (!savedConfig) {
      savedCategory = ((id (*)(id, SEL))objc_msgSend)(config, @selector(category));
      savedMode = ((id (*)(id, SEL))objc_msgSend)(config, @selector(mode));
      savedOptions = ((AVAudioSessionCategoryOptions (*)(id, SEL))objc_msgSend)(
          config, @selector(categoryOptions));
      savedConfig = savedCategory != nil && savedMode != nil;
    }
    // voiceChat is the receiver and the call-volume slider. Playback is the
    // loudspeaker and the same media volume as a video.
    ((void (*)(id, SEL, id))objc_msgSend)(
        config, @selector(setCategory:), AVAudioSessionCategoryPlayback);
    ((void (*)(id, SEL, AVAudioSessionCategoryOptions))objc_msgSend)(
        config, @selector(setCategoryOptions:), 0);
    ((void (*)(id, SEL, id))objc_msgSend)(
        config, @selector(setMode:), AVAudioSessionModeMoviePlayback);
    EnsureDelegate(LiveRTCObject(@"RTCAudioSession", @selector(sharedInstance)));
    SetVoiceProcessingBypassed(YES);
    return;
  }
  SetVoiceProcessingBypassed(NO);
  if (!savedConfig) return;
  ((void (*)(id, SEL, id))objc_msgSend)(config, @selector(setCategory:), savedCategory);
  ((void (*)(id, SEL, AVAudioSessionCategoryOptions))objc_msgSend)(
      config, @selector(setCategoryOptions:), savedOptions);
  ((void (*)(id, SEL, id))objc_msgSend)(config, @selector(setMode:), savedMode);
}

void LinkxForceWebRTCSpeakerPort(void) {
  if (!speakerConfigOn) return;
  AVAudioSession *live = AVAudioSession.sharedInstance;
  BOOL already =
      [live.category isEqualToString:AVAudioSessionCategoryPlayback] &&
      live.currentRoute.outputs.firstObject != nil &&
      ![live.currentRoute.outputs.firstObject.portType isEqualToString:AVAudioSessionPortBuiltInReceiver];
  if (already) return;

  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  if (applyWindowStart == 0 || now - applyWindowStart > 8) {
    applyWindowStart = now;
    applyCount = 0;
  }
  if (applyCount >= 6) return;
  applyCount += 1;
  SetVoiceProcessingBypassed(YES);
  id session = LiveRTCObject(@"RTCAudioSession", @selector(sharedInstance));
  if (!session) return;
  ((void (*)(id, SEL))objc_msgSend)(session, @selector(lockForConfiguration));
  NSError *error = nil;
  ((void (*)(id, SEL, NSString *, NSString *, AVAudioSessionCategoryOptions, NSError **))objc_msgSend)(
      session,
      @selector(setCategory:mode:options:error:),
      AVAudioSessionCategoryPlayback,
      AVAudioSessionModeMoviePlayback,
      0,
      &error);
  ((void (*)(id, SEL))objc_msgSend)(session, @selector(unlockForConfiguration));
}
