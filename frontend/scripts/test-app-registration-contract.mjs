import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = (relative) => readFileSync(new URL(`../${relative}`, import.meta.url), 'utf8')
const platformSource = read('utils/platform.js')
const platformModule = await import(`data:text/javascript;base64,${Buffer.from(platformSource).toString('base64')}`)
const { resolveOpenIMPlatformID } = platformModule

assert.equal(resolveOpenIMPlatformID({ uniPlatform: 'web', osName: 'android' }), 5, 'mobile H5 must use the Web platform token')
assert.equal(resolveOpenIMPlatformID({ uniPlatform: 'app', osName: 'ios', deviceType: 'phone' }), 1, 'iOS App must use the iOS platform token')
assert.equal(resolveOpenIMPlatformID({ uniPlatform: 'app', osName: 'android', deviceType: 'phone' }), 2, 'Android App must use the Android platform token')
assert.equal(resolveOpenIMPlatformID({ uniPlatform: 'app', osName: 'android', deviceType: 'pad' }), 8, 'Android tablets must use the AndroidPad platform token')
assert.equal(resolveOpenIMPlatformID({ uniPlatform: 'app', osName: 'ios', deviceType: 'pad' }), 9, 'iPads must use the iPad platform token')
assert.equal(resolveOpenIMPlatformID({}), 5, 'unknown runtimes must safely fall back to Web')

const login = read('pages/login/index.vue')
const register = read('pages/login/register.vue')
const sdk = read('composables/useIMSDK.js')
const packageJson = read('package.json')
const viteConfig = read('vite.config.js')
const manifest = read('manifest.json')
const runtimeConfig = read('config/index.js')
const backendUser = read('../backend/app/controller/UserController.php')
const backendEmailVerification = read('../backend/app/service/EmailVerificationService.php')
const backendOpenIM = read('../backend/app/service/OpenImService.php')
const appAuthentication = read('services/app-authentication.js')
const backendPlatform = read('../backend/app/service/OpenImPlatformService.php')
const backendAdminSystem = read('../backend/app/service/AdminSystemService.php')

assert.match(login, /platform_id:\s*getOpenIMPlatformID\(\)/, 'normal login must request a token for the active runtime')
assert.match(register, /platform_id:\s*getOpenIMPlatformID\(\)/, 'registration must request a token for the active runtime')
assert.match(sdk, /platformID:\s*getOpenIMPlatformID\(\)/, 'OpenIM login must use the same runtime platform as the token request')
assert.doesNotMatch(register, /registration_invite_required|inviteRequired/, 'registration UI must not make the required invite code configurable')
assert.match(register, /邀请码（可选）/, 'registration invite code must be optional')
assert.match(register, /sendRegistrationCode[\s\S]*?email_code/, 'registration must request and submit an email verification code')
assert.doesNotMatch(register, /手机号|registerByPhone|registerType/, 'registration must not expose phone registration')
assert.doesNotMatch(register, /defineComponent|h\('input'/, 'registration fields must not use runtime controlled inputs')
assert.match(register, /@click="triggerRegister"/, 'registration button must retain the standard cross-runtime click action')
assert.match(register, /addEventListener\('click', handleNativeRegisterClick, true\)/, 'H5 must capture the native button click when uni-button does not forward its first click')
assert.match(register, /removeEventListener\('click', handleNativeRegisterClick, true\)/, 'H5 native click compatibility listener must be cleaned up')
assert.match(register, /closest\('\.register-page'\)\?\.querySelectorAll\('input'\)/, 'H5 native click compatibility must flush current DOM input values before registration')
assert.match(register, /submitTriggerLocked/, 'rapid or duplicate registration triggers must be deduplicated')
assert.match(register, /<input[^>]*@input="updateFormField\('username', \$event\)"/, 'registration fields must update form state from native input events')
assert.match(register, /@blur="updateFormField\('confirmPassword', \$event\)"/, 'registration must synchronize the final input value before the submit click')
assert.doesNotMatch(register, /v-model="form\./, 'registration fields must stay uncontrolled to avoid H5 model-value replacement during typing')
assert.match(register, /v-if="submitError"[^>]*class="form-error"/, 'registration errors must remain visible after submission')
assert.match(appAuthentication, /useCallStore\(\)[\s\S]*?startStatusPolling\(\)/, 'registered sessions must initialize call polling like normal login')
assert.match(appAuthentication, /loginSDK\(data\.user_id,\s*data\.im_token,\s*\{\s*waitForSync:\s*false\s*\}\)/, 'registration must enter the inbox after OpenIM authentication without waiting for message sync')
assert.doesNotMatch(register, /loadAppConfig|ensureAndroidKeepAlive/, 'registration must not block navigation on config or notification permission')
assert.match(appAuthentication, /uni\.switchTab\([\s\S]*?startPostAuthBootstrap/, 'registration must defer profile, contact, conversation, and push loading')
assert.doesNotMatch(appAuthentication, /setTimeout\([\s\S]{0,120}uni\.switchTab/, 'registration must not retain a fixed navigation delay')
assert.match(backendPlatform, /\[1, 2, 5, 8, 9\]/, 'backend platform allowlist must match supported clients')
assert.ok(
  backendUser.indexOf('OpenImPlatformService::validate') < backendUser.indexOf('User::create'),
  'registration must reject invalid platforms before creating a business user',
)
assert.match(
  backendUser,
  /EmailVerificationService::verifyRegistrationCode\(\$email,\s*\$emailCode\)/,
  'registration must verify the submitted code through the email verification service',
)
for (const [name, page] of [['login', login], ['registration', register]]) {
  assert.match(page, /completeAppAuthentication\(data\)/, `${name} must use the shared App authentication completion flow`)
  assert.doesNotMatch(page, /saveAuthPayload\(|loginSDK\(/, `${name} must not maintain a partial authentication flow`)
}
assert.ok(
  appAuthentication.indexOf('await loginSDK') < appAuthentication.indexOf('saveAuthPayload(data)'),
  'credentials must only be persisted after OpenIM accepts the new session',
)
assert.match(
  appAuthentication,
  /restorePreviousSession[\s\S]*?loginSDK\(previousSession\.userID, previousSession\.token[\s\S]*?catch[\s\S]*?restorePreviousSession\(previousSession\)/,
  'a failed account switch must attempt to restore the previous OpenIM session',
)
assert.match(
  backendEmailVerification,
  /public static function verifyRegistrationCode\(string \$email,\s*string \$code\): void/,
  'the registration verification call must resolve to a declared service method',
)
const registrationTransactionStart = backendUser.indexOf('Db::startTrans()', backendUser.indexOf('public function register'))
const registrationVerification = backendUser.indexOf('EmailVerificationService::verifyRegistrationCode', backendUser.indexOf('public function register'))
const registrationCommit = backendUser.indexOf('Db::commit()', backendUser.indexOf('public function register'))
assert.ok(
  registrationTransactionStart < registrationVerification && registrationVerification < registrationCommit,
  'registration must consume the email code inside the local user transaction',
)
const registrationEnsureOpenIM = backendUser.indexOf('OpenImService::ensureUserRegistered', backendUser.indexOf('public function register'))
assert.ok(
  registrationCommit < registrationEnsureOpenIM,
  'registration must commit the local account before idempotently ensuring its OpenIM identity',
)
assert.match(
  backendOpenIM,
  /function ensureUserRegistered[\s\S]*?userExists[\s\S]*?registerUser[\s\S]*?userExists/,
  'OpenIM registration must treat an existing identity and a concurrent already-registered result as success',
)
const backendLoginStart = backendUser.indexOf('public function login')
const backendRefreshStart = backendUser.indexOf('public function refreshSession')
const backendLoginFlow = backendUser.slice(backendLoginStart, backendRefreshStart)
assert.match(backendLoginFlow, /OpenImService::ensureUserRegistered/, 'normal login must repair a missing OpenIM identity before issuing a session')
assert.doesNotMatch(backendLoginFlow, /\$imToken\s*=\s*''/, 'normal login must not issue a durable session with an empty IM token')
assert.match(
  backendUser,
  /password_verify\(\$password,\s*\$existingByEmail->password\)[\s\S]*?\$registrationRecovered = true/,
  'an exact credential retry must recover a locally committed registration',
)
assert.match(
  backendUser,
  /'registration_recovered'\s*=>\s*\$registrationRecovered/,
  'the App must be told when registration completed by recovering an earlier committed attempt',
)
assert.match(
  backendUser,
  /catch \(\\Throwable \$e\)[\s\S]*?Db::rollback\(\)[\s\S]*?recoverConcurrentRegistration\(\$email, \$username, \$password\)/,
  'a concurrent identical request must recover the account committed by the winning request',
)
assert.match(backendAdminSystem, /Cache::delete\('app_config_v2'\)/, 'admin config updates must invalidate the public App config cache')
assert.match(packageJson, /test-app-registration-contract\.mjs/, 'App registration contract must run in the verification suite')
assert.match(viteConfig, /['"]\/front['"][\s\S]*?target:\s*serverOrigin/, 'Vite must proxy local business API requests to the configured backend')
assert.match(viteConfig, /conversation[\s\S]*?target:\s*serverOrigin/, 'Vite must proxy local OpenIM HTTP requests to avoid browser CORS')
assert.match(viteConfig, /conversation\|third\|manager[\s\S]*?target:\s*serverOrigin/, 'Vite must preserve the OpenIM /third proxy independently of the retired business SSO route')
assert.doesNotMatch(manifest, /localhost:8080/, 'manifest must not override the Vite backend proxy')
assert.match(runtimeConfig, /#ifdef H5[\s\S]*?useDevelopmentProxy = import\.meta\.env\.DEV[\s\S]*?#endif/, 'only H5 development may use the same-origin Vite proxy')
assert.match(runtimeConfig, /const businessOrigin = useDevelopmentProxy \? getRuntimeOrigin\(\) : runtimeOrigin/, 'App development must retain its configured absolute origin; H5 must provide the nonempty local proxy origin')
assert.match(runtimeConfig, /const openIMApiOrigin = useDevelopmentProxy \? getRuntimeOrigin\(\) : runtimeOrigin[\s\S]*?API_URL:\s*openIMApiOrigin/, 'H5 development must send OpenIM HTTP requests through the absolute same-origin Vite proxy')
assert.match(runtimeConfig, /function getTrustedWebSocketUrl[\s\S]*?\^\(wss\?\):\\\/\\\/[\s\S]*?IM_RUNTIME_HOSTS\.has\(hostname\)/, 'App media URL validation must not depend on the browser-only URL constructor')
assert.match(runtimeConfig, /getLiveKitUrl\(fallback = ''\)[\s\S]*?getTrustedWebSocketUrl\(fallback\) \|\| defaultURL/, 'CN2 media URLs must preserve their server-issued node path in App runtimes')

console.log('App registration integration contract: PASS')
