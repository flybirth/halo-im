export function callRecordPeer(record, owner) {
  const incoming = String(record?.receiver_id || '') === String(owner || '')
  return { userID: String(incoming ? record.caller_id || '' : record.receiver_id || ''), nickname: String((incoming ? record.caller_nickname : record.receiver_nickname) || 'LINKX 用户'), incoming }
}
export function callRecordStatus(record, owner) {
  const incoming = callRecordPeer(record, owner).incoming, status = Number(record.status)
  if(record.end_reason === 'busy') return incoming ? '忙线未接' : '对方忙线'
  if(record.end_reason === 'no_reply') return incoming ? '未接来电' : '无人接听'
  if(record.end_reason === 'connection_lost') return '网络中断'
  if(status === 0) return incoming ? '未接来电' : '对方未接听'
  if(status === 1) return '通话中'
  if(status === 2) return incoming ? '已拒绝' : '对方已拒绝'
  if(status === 3) return incoming ? '对方已取消' : '已取消'
  if(status === 4) { const seconds = Math.max(0, Number(record.duration) || 0); return seconds ? `${Math.floor(seconds / 60)}分${Math.floor(seconds % 60)}秒` : '通话已结束' }
  return '状态待确认'
}
export function filterCallRecords(records, filter) { return records.filter(row => filter === 'missed' ? [0,2,3].includes(Number(row.status)) : filter === 'video' ? row.call_type === 'c100' : filter === 'audio' ? row.call_type !== 'c100' : true) }
export function createDesktopCallRecords({ get, current = () => true }) {
  return async (page = 1) => {
    if(!current()) throw new Error('页面已改变')
    const response = await get('/front/api/call/records', {page, pageSize:20}, {silent:true})
    if(!current()) throw new Error('页面已改变')
    const value = response?.data ?? response
    if(!Array.isArray(value?.records)) throw new Error('通话记录内容不完整')
    return {items:value.records.filter(row => row && row.id), hasMore:value.records.length >= 20 && page * 20 < Number(value.total || 0)}
  }
}
