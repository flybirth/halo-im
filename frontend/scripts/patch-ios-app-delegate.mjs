import fs from 'node:fs'
import path from 'node:path'

const target = process.argv[2] ? path.resolve(process.argv[2]) : ''

if (!target) {
  console.error('Usage: npm run ios:patch-app-delegate -- /absolute/path/to/AppDelegate.m')
  process.exit(2)
}

const source = fs.readFileSync(target, 'utf8')
const legacyLaunchBlock = `    BOOL ret = [PDRCore initEngineWihtOptions:launchOptions
                                  withRunMode:PDRCoreRunModeNormal withDelegate:self];

    [self setupRemoteNotifications:launchOptions];`
const safeLaunchBlock = `    // Direct APNs is owned by LINKX. Persist the tapped notification first,
    // then remove it from the options passed to PDRCore. The DCloud Push
    // module is intentionally absent, so forwarding the same cold-start
    // payload lets two native paths consume it and can abort during startup.
    NSDictionary *remoteNotification = launchOptions[UIApplicationLaunchOptionsRemoteNotificationKey];
    if ([remoteNotification isKindOfClass:[NSDictionary class]]) {
        [self saveRemoteNotificationPayload:remoteNotification];
    }
    NSMutableDictionary *containerLaunchOptions = [launchOptions mutableCopy];
    [containerLaunchOptions removeObjectForKey:UIApplicationLaunchOptionsRemoteNotificationKey];

    BOOL ret = [PDRCore initEngineWihtOptions:(containerLaunchOptions.count > 0 ? containerLaunchOptions : nil)
                                  withRunMode:PDRCoreRunModeNormal withDelegate:self];

    [self setupRemoteNotifications];`
const legacySetupSignature = '- (void)setupRemoteNotifications:(NSDictionary *)launchOptions'
const safeSetupSignature = '- (void)setupRemoteNotifications'
const duplicatedPayloadBlock = `

    NSDictionary *remoteNotification = launchOptions[UIApplicationLaunchOptionsRemoteNotificationKey];
    if ([remoteNotification isKindOfClass:[NSDictionary class]]) {
        [self saveRemoteNotificationPayload:remoteNotification];
    }`

if (source.includes(safeLaunchBlock) && source.includes(safeSetupSignature)) {
  console.log(`iOS AppDelegate APNs cold-start guard already applied: ${target}`)
  process.exit(0)
}

if (!source.includes(legacyLaunchBlock) || !source.includes(legacySetupSignature) || !source.includes(duplicatedPayloadBlock)) {
  console.error(`Refusing to patch an unknown AppDelegate layout: ${target}`)
  process.exit(1)
}

const patched = source
  .replace(legacyLaunchBlock, safeLaunchBlock)
  .replace(legacySetupSignature, safeSetupSignature)
  .replace(duplicatedPayloadBlock, '')

fs.writeFileSync(target, patched)
console.log(`Patched iOS AppDelegate APNs cold-start handling: ${target}`)
