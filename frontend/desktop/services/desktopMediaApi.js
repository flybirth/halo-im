// Desktop-only ownership boundary around the unchanged media HTTP contracts.
// Legacy/native callers continue through their original API functions.
const meeting = '/front/api/meeting', live = '/front/api/live'
const specs = {
  joinMeeting: ['post', `${meeting}/join`, data => data],
  getMeetingStatus: ['get', `${meeting}/status`, meeting_code => ({meeting_code})],
  getMeetingParticipants: ['get', `${meeting}/participants`, meeting_id => ({meeting_id})],
  renameMeetingParticipant: ['post', `${meeting}/participant/rename`, (meeting_id,display_name) => ({meeting_id,display_name})],
  getMeetingDiscussion: ['get', `${meeting}/discussion`, (meeting_id,after_id=0) => ({meeting_id,after_id,limit:100})],
  sendMeetingDiscussion: ['post', `${meeting}/discussion/send`, (meeting_id,content) => ({meeting_id,content})],
  leaveMeeting: ['post', `${meeting}/leave`, meeting_id => ({meeting_id})],
  endMeeting: ['post', `${meeting}/end`, meeting_id => ({meeting_id})],
  kickMeetingParticipant: ['post', `${meeting}/kick`, (meeting_id,user_id) => ({meeting_id,user_id})],
  muteAllMeetingParticipants: ['post', `${meeting}/mute-all`, (meeting_id,muted=true) => ({meeting_id,muted})],
  startMeetingScreenShare: ['post', `${meeting}/screen-share/start`, meeting_id => ({meeting_id})],
  stopMeetingScreenShare: ['post', `${meeting}/screen-share/stop`, meeting_id => ({meeting_id})],
  forceStopMeetingScreenShare: ['post', `${meeting}/screen-share/force-stop`, meeting_id => ({meeting_id})],
  getLiveAccess: ['get',`${live}/access`,()=>({})], getLiveList:['get',`${live}/list`,()=>({})],
  getLiveVirtualViewers: ['get',`${live}/virtual-viewers`,()=>({})],
  setLiveVirtualViewers: ['post',`${live}/virtual-viewers`,count=>({virtual_viewers:count})],
  getLiveReservations:['get',`${live}/reservations`,()=>({})],
  createLiveReservation:['post',`${live}/reservations`,(title,starts_at,pushFarm=false)=>({title,starts_at,push_farm:pushFarm?1:0})],
  cancelLiveReservation:['post',`${live}/reservations/cancel`,reservation_id=>({reservation_id})],
  subscribeLiveReservation:['post',`${live}/reservations/subscribe`,reservation_id=>({reservation_id})],
  unsubscribeLiveReservation:['post',`${live}/reservations/unsubscribe`,reservation_id=>({reservation_id})],
  updateLiveReservationFarmPush:['post',`${live}/reservations/push-farm`,(reservation_id,pushFarm=false)=>({reservation_id,push_farm:pushFarm?1:0})],
  getLivePermissionApplications:['get',`${live}/permission/applications`,params=>params || {}],
  applyLivePermission:['post',`${live}/permission/apply`,description=>({description})],
  startLive:['post',`${live}/start`,(title,pushFarm=false)=>({title,push_farm:pushFarm?1:0})],
  markLiveReady:['post',`${live}/ready`,(live_id,stream_id)=>({live_id,stream_id})],
  stopLive:['post',`${live}/stop`,(live_id,stream_id)=>({live_id,stream_id})],
  heartbeatLiveHost:['post',`${live}/heartbeat`,stream_id=>({stream_id})],
  joinLive:['post',`${live}/join`,stream_id=>({stream_id})],
  joinLiveAsCohost:['post',`${live}/join`,stream_id=>({stream_id,mode:'cohost'})],
  heartbeatLiveCohost:['post',`${live}/cohost/heartbeat`,stream_id=>({stream_id})],
  leaveLiveCohost:['post',`${live}/cohost/leave`,stream_id=>({stream_id})],
  getLiveInteraction:['get',`${live}/interaction`,stream_id=>({stream_id})],
  actLiveInteraction:['post',`${live}/interaction`,(stream_id,action,user_id='')=>({stream_id,action,user_id})],
  getLiveStatus:['get',`${live}/status`,stream_id=>({stream_id})],
  getLiveChat:['get',`${live}/chat`,(stream_id,after_id=0)=>({stream_id,after_id,limit:100})],
  sendLiveChat:['post',`${live}/chat/send`,(stream_id,content)=>({stream_id,content})],
}
// Same rule as frontend/api/meeting.js. Kept here so this file stays free of
// imports; the desktop test loads it as a standalone module.
function scheduledMeetingJoinBlock(meeting, userId, now = Date.now()) {
  if (String(meeting?.status || '').toLowerCase() !== 'scheduled') return ''
  const raw = String(meeting?.scheduled_start_at || meeting?.scheduledStartAt || '').trim()
  const hasZone = /(?:Z|[+-]\d{2}:?\d{2})$/i.test(raw)
  const start = Date.parse(hasZone ? raw : `${raw.replace(' ', 'T')}+08:00`)
  if (!raw || Number.isNaN(start) || start <= now) return ''
  const creator = String(meeting?.creator_id || meeting?.creatorId || '').trim()
  const self = String(userId || '').trim()
  if (!self || (creator && creator === self)) return ''
  const when = raw.replace('T', ' ').slice(0, 16)
  return when ? `会议尚未开始，预约时间：${when}` : '会议尚未开始'
}
export function createDesktopMediaApi({legacy,desktop,current,get,post,userId}) {
  const writing = new Set()
  const check = () => { if(!current()) { const error = new Error('账号或会话已改变，操作已停止'); error.mediaStale = true; throw error } }
  const result = {}
  for(const [name,fn] of Object.entries(legacy)) result[name] = async (...args) => {
    if(!desktop()) return fn(...args)
    check()
    if(name === 'ensureJoinableMeeting') { const response = await result.getMeetingStatus(String(args[0] || '').trim()); check(); const data=response?.data ?? response; if(!data?.meeting_id || ['ended','expired','cancelled'].includes(data.status)) throw new Error('会议已结束或不存在'); const waiting = scheduledMeetingJoinBlock(data, typeof userId === 'function' ? userId() : ''); if(waiting) throw new Error(waiting); return response }
    const spec = specs[name]
    if(!spec) throw new Error('当前操作暂不可用')
    if(spec[0] === 'post' && writing.has(name)) throw new Error('上一项操作尚未完成，请稍候')
    if(spec[0] === 'post') writing.add(name)
    try {
      const response = await (spec[0] === 'get' ? get : post)(spec[1],spec[2](...args),{silent:true,ignoreAuthExpired:true})
      check()
      if(!response || typeof response !== 'object' || (!Object.hasOwn(response,'data') && response.code == null) || (response.code != null && ![0,200].includes(Number(response.code)))) throw new Error('操作结果尚未确认，请刷新状态后再操作')
      return response
    } finally { if(spec[0] === 'post') writing.delete(name) }
  }
  return result
}
