import assert from 'node:assert/strict'
const target = 'https://test.linkx.buzz'
const pause = ms => new Promise(resolve => setTimeout(resolve, ms))

// Both pages are closed before the deadline. Read records BEFORE /status so
// lazy status cleanup cannot masquerade as the independent server worker.
export async function runStagingCallExpiry({ a, b, openPeer, report, shot }) {
  assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
  assert.deepEqual([a.record.account,b.record.account], ['flutter-test-0312-a','flutter-test-0312-b'])
  const tokens = [], writes = [], result = { status: 'pending', realTransport: true, pagesClosed: false }
  let room = '', ended = false
  const clients = [a,b]
  try {
    for (const client of clients) {
      const credentials = await client.page.evaluate(async () => {
        const storage = await import('/utils/storage.js')
        return { owner: storage.getIMUserID(), token: storage.getBusinessToken() }
      })
      assert.equal(credentials.owner, client.record.userID)
      assert.ok(credentials.token)
      tokens.push(credentials.token)
      await client.context.route('**/front/api/call/**', route => {
        const request=route.request(), path=new URL(request.url()).pathname
        if (request.method() === 'GET') return route.fallback()
        const body=request.postDataJSON()
        const initiate=client===a && !room && writes.length===0 && path.endsWith('/initiate') && body.userID===b.record.userID && body.callType==='c100'
        const refresh=room && body.roomName===room && path.endsWith('/getToken')
        if (!initiate && !refresh) return route.abort('blockedbyclient')
        writes.push({path})
        return route.fallback()
      })
      const response=await client.context.request.get(`${target}/front/api/call/status`, { headers: { Authorization: `Bearer ${credentials.token}` }, maxRedirects:0 })
      assert.equal(response.status(),200)
      const state=await response.json(); assert.equal(state.code,0); assert.equal(state.data.status,'idle')
    }
    await openPeer(a,b.record)
    const acknowledged=a.page.waitForResponse(response=>new URL(response.url()).pathname==='/front/api/call/initiate' && response.request().method()==='POST')
    await a.page.getByRole('button',{name:'发起视频通话',exact:true}).click()
    const response=await acknowledged, payload=await response.json()
    assert.equal(response.status(),200); assert.equal(payload.code,0)
    room=payload.data.roomName
    assert.match(room,/^call_user_ec09888ce1786563_user_e3ad4446be1a8eec_\d{13}$/)
    result.roomName=room
    const remaining=payload.data.expiresAt-payload.data.serverNow
    assert.ok(Number.isFinite(remaining) && remaining>0 && remaining<=60000,'Server must advertise the authoritative invite deadline')
    result.serverWaitMilliseconds=remaining
    await b.page.locator('#desktop-call-surface .incoming-actions .round-action.accept').waitFor({timeout:15000})
    await shot(b.page,'unanswered-before-close')
    await Promise.all(clients.map(client=>client.page.close()))
    result.pagesClosed=true
    report('unanswered call created; both browser pages closed, waiting for independent server expiry', { roomName:room, waitingMilliseconds:remaining+10000 })
    await pause(remaining+10000)
    // Do not send /status, /end, /signal or reopen the app during this interval.
    const read=async(index,path)=>{
      const response=await clients[index].context.request.get(`${target}${path}`,{headers:{Authorization:`Bearer ${tokens[index]}`},maxRedirects:0})
      assert.equal(response.status(),200);const payload=await response.json();assert.equal(payload.code,0);return payload.data
    }
    const matching=[]
    for(let i=0;i<2;i++) {
      const records=await read(i,'/front/api/call/records?page=1&pageSize=50')
      const rows=records.records.filter(row=>row.room_name===room)
      assert.equal(rows.length,1,'Worker must persist exactly one missed-call record before any status-triggered cleanup')
      assert.equal(Number(rows[0].status),0)
      matching.push({count:rows.length,status:Number(rows[0].status),duration:Number(rows[0].duration)})
    }
    for(let i=0;i<2;i++) assert.equal((await read(i,'/front/api/call/status')).status,'idle')
    ended=true; result.status='passed'; result.records=matching; result.bothIdle=true;result.statusReadAfterRecord=true
  } catch(error) {
    result.status='failed';result.reason=String(error.message).replace(/(?:https?|wss?):\/\/\S+/g,'[URL]').slice(0,500)
  } finally {
    if(room && !ended && tokens[0]) {
      // Exact room from this run's initiate ACK only. Maintenance fallback is
      // not accepted as successful worker cleanup.
      const response=await a.context.request.post(`${target}/front/api/call/end`,{headers:{Authorization:`Bearer ${tokens[0]}`},data:{roomName:room},maxRedirects:0}).catch(()=>null)
      const payload=await response?.json().catch(()=>null)
      result.maintenanceCleanup=response?.status()===200 && payload?.code===0
    }
    tokens.fill('')
    report('closed-page unanswered-call expiry',result)
  }
  return result
}
