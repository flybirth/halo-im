#import <Foundation/Foundation.h>

// Watch playback only. The call category is the receiver and the call-volume
// slider. While locked, WebRTC's configuration and the live session are
// Playback, and voice processing is bypassed so that category can play.
// Unlocking restores the previous configuration and turns voice processing
// back on. It does not select the receiver.
void LinkxUseSpeakerWebRTCConfig(BOOL enabled);
void LinkxForceWebRTCSpeakerPort(void);
