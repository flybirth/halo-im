import assert from 'node:assert/strict'
import { maskRegistrationAccount } from '../utils/maskAccount.mjs'

assert.equal(maskRegistrationAccount({ phone: '13812345678' }), '138****5678', 'mobile registration accounts must hide the middle four digits')
assert.equal(maskRegistrationAccount({ email: 'abcdef@example.com' }), 'ab****ef@example.com', 'email registration accounts must hide four characters while preserving the domain')
assert.equal(maskRegistrationAccount({ phone: '13812345678', email: 'user@example.com' }), '138****5678', 'phone is the deterministic fallback when historical profiles contain both account channels')
assert.equal(maskRegistrationAccount({}), '', 'missing registration account data must stay empty')

console.log('Registration account masking tests: PASS')
