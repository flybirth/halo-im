import { get } from './request.js'

export const loadPointsHistory = async data => (await get('/front/api/mines/history', data, { silent:true })).data
export const ledgerKinds = { send:'发红包', deduction:'系统扣除', receive:'抢包到账', payout:'中雷赔付', payout_income:'收到赔付', fee:'系统手续费', owner_share:'群主分成', expiry_refund:'到期退款', publish_refund:'发布失败退款', adjust:'后台调账', adjust_reversal:'调账冲回' }
Object.assign(ledgerKinds, {
  ordinary_send:'普通红包发出', ordinary_receive:'普通红包领取', ordinary_refund:'普通红包退款', ordinary_publish_refund:'普通红包发布失败退款',
})
