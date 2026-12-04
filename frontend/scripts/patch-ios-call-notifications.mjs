import fs from 'node:fs'
import path from 'node:path'

const target = process.argv[2] ? path.resolve(process.argv[2]) : ''

if (!target) {
  console.error('Usage: node scripts/patch-ios-call-notifications.mjs /absolute/path/to/AppDelegate.m')
  process.exit(2)
}

const constantsAnchor = 'static NSString * const LinkxAPNsPendingPayloadKey = @"LinkxAPNsPendingPayload";'
const constants = `${constantsAnchor}
static NSString * const LinkxAPNsSeenCallNotificationsKey = @"LinkxAPNsSeenCallNotifications";
static NSTimeInterval const LinkxCallNotificationTTL = 60.0;`
const saveAnchor = `- (void)saveRemoteNotificationPayload:(NSDictionary *)payload
{
    if (![payload isKindOfClass:[NSDictionary class]]) return;`
const guardedSaveAnchor = `${saveAnchor}
    if ([self isLinkxIncomingCallPayload:payload] && ![self claimLinkxCallPayloadIfFresh:payload]) return;`
const helperMethods = `- (NSDictionary *)linkxEmbeddedPayload:(NSDictionary *)payload
{
    id embedded = payload[@"payload"];
    if ([embedded isKindOfClass:[NSDictionary class]]) return embedded;
    if (![embedded isKindOfClass:[NSString class]] || [(NSString *)embedded length] == 0) return @{};

    NSData *data = [(NSString *)embedded dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [decoded isKindOfClass:[NSDictionary class]] ? decoded : @{};
}

- (id)linkxPayloadValue:(NSDictionary *)payload embedded:(NSDictionary *)embedded keys:(NSArray<NSString *> *)keys
{
    for (NSString *key in keys) {
        id value = embedded[key] ?: payload[key];
        if (value && value != [NSNull null] && !([value isKindOfClass:[NSString class]] && [(NSString *)value length] == 0)) {
            return value;
        }
    }
    return nil;
}

- (BOOL)isLinkxIncomingCallPayload:(NSDictionary *)payload
{
    if (![payload isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *embedded = [self linkxEmbeddedPayload:payload];
    NSDictionary *aps = [payload[@"aps"] isKindOfClass:[NSDictionary class]] ? payload[@"aps"] : @{};
    NSString *sound = [[aps[@"sound"] description] lowercaseString];
    NSInteger contentType = [[self linkxPayloadValue:payload embedded:embedded keys:@[@"contentType", @"content_type"]] integerValue];
    NSInteger action = [[self linkxPayloadValue:payload embedded:embedded keys:@[@"action", @"callAction"]] integerValue];
    if (action != 0 && action != 1) return NO;
    return contentType == 1403
        || [sound isEqualToString:@"linkx-call.wav"]
        || [self linkxPayloadValue:payload embedded:embedded keys:@[@"callID", @"callId", @"roomName", @"roomID"]] != nil;
}

- (NSString *)linkxCallIdentifier:(NSDictionary *)payload embedded:(NSDictionary *)embedded
{
    id value = [self linkxPayloadValue:payload embedded:embedded keys:@[@"callID", @"callId", @"roomName", @"roomID", @"clientMsgID"]];
    if (!value) {
        NSDictionary *room = [embedded[@"room"] isKindOfClass:[NSDictionary class]] ? embedded[@"room"] : nil;
        value = room[@"id"];
    }
    return value ? [[value description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
}

- (NSTimeInterval)linkxEpochSeconds:(id)value
{
    NSTimeInterval timestamp = [value doubleValue];
    if (timestamp <= 0) return 0;
    return timestamp > 100000000000.0 ? timestamp / 1000.0 : timestamp;
}

- (BOOL)claimLinkxCallPayloadIfFresh:(NSDictionary *)payload
{
    NSDictionary *embedded = [self linkxEmbeddedPayload:payload];
    NSString *callIdentifier = [self linkxCallIdentifier:payload embedded:embedded];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval expiresAt = [self linkxEpochSeconds:[self linkxPayloadValue:payload embedded:embedded keys:@[@"expiresAt", @"expireAt", @"expiration"]]];
    NSTimeInterval sentAt = [self linkxEpochSeconds:[self linkxPayloadValue:payload embedded:embedded keys:@[@"sentAt", @"sendTime", @"createTime"]]];
    if ((expiresAt > 0 && now >= expiresAt) || (sentAt > 0 && now - sentAt >= LinkxCallNotificationTTL)) return NO;
    if (callIdentifier.length == 0) return YES;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *seen = [[defaults dictionaryForKey:LinkxAPNsSeenCallNotificationsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *key in [seen.allKeys copy]) {
        if ([seen[key] doubleValue] <= now) [seen removeObjectForKey:key];
    }
    if ([seen[callIdentifier] doubleValue] > now) return NO;

    NSTimeInterval shortExpiry = now + LinkxCallNotificationTTL;
    if (expiresAt > now) shortExpiry = MIN(shortExpiry, expiresAt);
    seen[callIdentifier] = @(shortExpiry);
    [defaults setObject:seen forKey:LinkxAPNsSeenCallNotificationsKey];
    [defaults synchronize];
    return YES;
}

`
const legacyPresentation = `- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)notification withCompletionHandler:(void (^)(UNNotificationPresentationOptions options))completionHandler API_AVAILABLE(ios(10.0))
{
    if (@available(iOS 14.0, *)) {`
const guardedPresentation = `- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)notification withCompletionHandler:(void (^)(UNNotificationPresentationOptions options))completionHandler API_AVAILABLE(ios(10.0))
{
    NSDictionary *payload = notification.request.content.userInfo;
    if ([self isLinkxIncomingCallPayload:payload]) {
        // OpenIM owns the in-app incoming call UI while the app is active.
        // Background and terminated delivery remains owned by APNs.
        [self claimLinkxCallPayloadIfFresh:payload];
        completionHandler(UNNotificationPresentationOptionNone);
        return;
    }
    if (@available(iOS 14.0, *)) {`

let output = fs.readFileSync(target, 'utf8')
if (!output.includes('LinkxAPNsSeenCallNotificationsKey')) {
  if (!output.includes(constantsAnchor)) throw new Error('AppDelegate APNs constants anchor not found')
  output = output.replace(constantsAnchor, constants)
}
if (!output.includes('- (NSDictionary *)linkxEmbeddedPayload:')) {
  if (!output.includes(saveAnchor)) throw new Error('AppDelegate pending-payload method anchor not found')
  output = output.replace(saveAnchor, helperMethods + saveAnchor)
}
if (!output.includes('claimLinkxCallPayloadIfFresh:payload]) return;')) {
  if (!output.includes(saveAnchor)) throw new Error('AppDelegate pending-payload guard anchor not found')
  output = output.replace(saveAnchor, guardedSaveAnchor)
}
if (!output.includes('completionHandler(UNNotificationPresentationOptionNone)')) {
  if (!output.includes(legacyPresentation)) throw new Error('AppDelegate foreground presentation anchor not found')
  output = output.replace(legacyPresentation, guardedPresentation)
}

fs.writeFileSync(target, output)
console.log(`Patched iOS incoming-call APNs dedupe and foreground suppression: ${target}`)
