function maskMiddleFour(value, prefixLength, suffixLength) {
  const text = String(value || '').trim()
  if (!text) return ''
  const visiblePrefix = text.slice(0, Math.min(prefixLength, text.length))
  const suffixStart = Math.max(visiblePrefix.length, text.length - suffixLength)
  return `${visiblePrefix}****${text.slice(suffixStart)}`
}

export function maskRegistrationAccount({ phone = '', email = '' } = {}) {
  const normalizedPhone = String(phone || '').trim()
  if (normalizedPhone) {
    if (normalizedPhone.length >= 7) return maskMiddleFour(normalizedPhone, 3, 4)
    return maskMiddleFour(normalizedPhone, 1, 1)
  }

  const normalizedEmail = String(email || '').trim()
  if (!normalizedEmail) return ''
  const separator = normalizedEmail.lastIndexOf('@')
  if (separator <= 0) return maskMiddleFour(normalizedEmail, 2, 2)
  const local = normalizedEmail.slice(0, separator)
  const domain = normalizedEmail.slice(separator)
  const maskedLocal = local.length >= 4
    ? maskMiddleFour(local, 2, 2)
    : maskMiddleFour(local, 1, 1)
  return `${maskedLocal}${domain}`
}
