// Existing account contracts, with native desktop forms and no automatic replay
// of registration, reset or email-code requests. No passwords are persisted.
export class DesktopAccountError extends Error {}

export function normalizedEmail(input) {
  const email = String(input || '').trim().toLowerCase()
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new DesktopAccountError('请输入有效的邮箱地址')
  return email
}

export function desktopAccountError(error, fallback = '操作未完成，请稍后重试') {
  if (error instanceof DesktopAccountError) return error.message
  const message = String(error?.message || '')
  // Only explicitly understood user errors are carried across this boundary.
  // Never display raw SDK exceptions, traces, credentials or server messages.
  if (/验证码.*(过于频繁|频繁)/.test(message)) return '验证码发送过于频繁，请稍后再试'
  if (/验证码.*(过期|失效)/.test(message)) return '验证码已过期，请重新获取'
  if (/验证码.*(错误|无效|不正确)/.test(message)) return '验证码不正确，请检查后重试'
  if (/验证码.*次数.*(多|限)/.test(message)) return '验证码尝试次数过多，请重新获取'
  if (/邀请码.*(停用|过期|无效|上限)/.test(message)) return '邀请码不可用，请检查或联系邀请人'
  if (/(邮箱|用户名|账号).*(已存在|已注册|被使用)/.test(message)) return '这个用户名或邮箱已被使用，请尝试登录或修改后再试'
  if (/(账号|账户|用户).*(不存在)/.test(message) || /(账号|账户|密码).*(错误|不正确)/.test(message) || /Incorrect password|User not found/i.test(message)) return '账号或密码不正确，请检查后重试'
  if (/服务器错误|Server error/i.test(message)) return '登录服务暂时不可用，请稍后重试'
  if (/聊天登录未完成|聊天账号校验未完成|聊天账号校验超时|聊天账号尚未就绪/.test(message)) return '聊天连接未完成，请稍后重试'
  if (/会话页面打开失败/.test(message)) return '登录已完成，但页面没有打开，请刷新后再进'
  if (/(邮箱服务|邮件服务).*(配置|不可用)/.test(message)) return '验证码暂时无法发送，请稍后重试或联系管理员'
  if (/timeout|network|网络|超时/i.test(message)) return '暂未确认操作结果，请检查网络后再操作'
  return fallback
}

export function accountFields(mode, form, { platformID, deviceID } = {}) {
  if (mode === 'login') {
    const account = String(form.account || '').trim(), password = String(form.password || '')
    if (!account || !password) throw new DesktopAccountError('请输入账号和密码')
    return { account, password, platform_id: platformID, device_id: deviceID }
  }
  if (!['register', 'recover'].includes(mode)) throw new DesktopAccountError('请重新打开账号页面')
  const email = normalizedEmail(form.email), code = String(form.code || '').trim()
  const password = String(form.password || '')
  if (!/^\d{6}$/.test(code)) throw new DesktopAccountError('请输入 6 位邮箱验证码')
  if (password.length < 6) throw new DesktopAccountError('密码至少需要 6 位字符')
  if (password !== form.confirmPassword) throw new DesktopAccountError('两次输入的密码不一致')
  if (mode === 'recover') return { email, code, new_password: password }
  const username = String(form.username || '').trim()
  if (!username) throw new DesktopAccountError('请输入用户名')
  return { username, email, email_code: code, password, invitation_code: String(form.invitationCode || '').trim(), platform_id: platformID, device_id: deviceID }
}

export function createDesktopAuth({ post, current = () => true, scope = () => 0, now = () => Date.now() }) {
  let writing = false
  const cooldowns = new Map()
  const codeKey = (mode, email) => `${mode}:${String(email || '').trim().toLowerCase()}`
  const remaining = (mode, email) => Math.max(0, Math.ceil(((cooldowns.get(codeKey(mode, email)) || 0) - now()) / 1000))
  async function write(path, fields, accept) {
    if (writing) throw new DesktopAccountError('上一项操作还在处理中，请稍候')
    const expected = scope()
    const check = () => { if (!current() || expected !== scope()) throw new DesktopAccountError('账号或页面已改变，请重新操作') }
    check(); writing = true
    try {
      const response = await post(path, fields, { silent: true, ignoreAuthExpired: true })
      check()
      if (!response || response.code !== 0 || !Object.prototype.hasOwnProperty.call(response, 'data')) throw new DesktopAccountError('暂未确认操作结果，请勿重复提交')
      return accept(response.data)
    } finally { writing = false }
  }
  return {
    remaining,
    async sendCode(mode, input) {
      if (!['register', 'recover'].includes(mode)) throw new DesktopAccountError('请重新打开验证码页面')
      const email = normalizedEmail(input)
      if (remaining(mode, email)) throw new DesktopAccountError('请稍候再获取验证码')
      const route = mode === 'register' ? 'register' : 'password'
      return write(`/front/api/${route}/send_code`, { email }, data => {
        if (data?.delivery_configured === false) throw new DesktopAccountError('验证码暂时无法发送，请稍后重试或联系管理员')
        if (data?.sent !== true) throw new DesktopAccountError('验证码发送结果尚未确认，请稍后查看邮箱')
        cooldowns.set(codeKey(mode, email), now() + 60000)
        // Reset uses a generic response even for a nonexistent email. Preserve
        // that anti-enumeration behavior; never infer that an account exists.
        return { email, message: mode === 'recover' ? '若该邮箱已绑定账号，你将收到验证码，请查看收件箱或垃圾邮件。' : '验证码已发送，请查看收件箱或垃圾邮件。' }
      })
    },
    submit(mode, form, device) {
      const fields = accountFields(mode, form, device)
      const path = { login: '/front/api/login', register: '/front/api/register/email', recover: '/front/api/password/reset' }[mode]
      return write(path, fields, data => {
        if (mode === 'recover') {
          // The unchanged reset endpoint returns { code: 0, data: null }.
          // A missing or contradictory payload is not evidence of a reset.
          if (data !== null) throw new DesktopAccountError('密码重置结果尚未确认，请先尝试使用新密码登录')
          return { email: fields.email, reset: true }
        }
        if (!data?.user_id || !data?.im_token || !data?.token || !data?.refresh_token) {
          throw new DesktopAccountError(mode === 'register' ? '注册结果尚未完整确认，请返回登录尝试，勿重复注册' : '登录信息暂不完整，请稍后重试')
        }
        return data
      })
    },
  }
}
