import { extractIMArray } from '../../utils/imResponse.js'

export function createDesktopDraftStorage(storage = globalThis.localStorage, now = () => Date.now()) {
  const key = owner => `linkx.desktop.drafts.v1:${encodeURIComponent(owner)}`
  const cache=new Map(),pending=new Map();let timer=null
  function readAll(owner) { if (!owner) return {};if(cache.has(owner))return cache.get(owner);try { const value=JSON.parse(storage?.getItem(key(owner))||'{}'),rows=value&&typeof value==='object'&&!Array.isArray(value)?value:{};cache.set(owner,rows);return rows } catch { return {} } }
  function flush(){clearTimeout(timer);timer=null;for(const [owner,rows] of pending){try{storage?.setItem(key(owner),JSON.stringify(rows))}catch{}}pending.clear()}
  return {
    read(owner,id) { const value=readAll(owner)[id];return value&&now()-Number(value.at)<30*86400000?String(value.text||'').slice(0,10000):undefined },
    write(owner,id,text) { if(!owner||!id)return;const rows=readAll(owner);if(text)rows[id]={text:String(text).slice(0,10000),at:now()};else delete rows[id];const bounded=Object.fromEntries(Object.entries(rows).filter(([,v])=>v&&now()-Number(v.at)<30*86400000).sort((a,b)=>b[1].at-a[1].at).slice(0,200));cache.set(owner,bounded);pending.set(owner,bounded);clearTimeout(timer);timer=setTimeout(flush,180) },
    remove(owner,id) { this.write(owner,id,'') },
    clear(owner) { pending.delete(owner);cache.set(owner,{});try{storage?.removeItem?.(key(owner))}catch{} },
    flush,
  }
}
export function createDesktopInbox({sdk,getOwner,getSession,current=()=>true,onPage=()=>{},onCompleted=()=>{}}) {
  let disposed=false,busy=false,offset=0,more=true,identity=''
  function scope(){const owner=getOwner(),session=getSession();if(!owner||!current()||disposed||sdk.getLoginUserIDSync()!==owner||!sdk.isIMSessionReady())throw Error('消息服务正在连接，请稍后重试');return {owner,session}}
  function valid(captured){return !disposed&&current()&&getOwner()===captured.owner&&getSession()===captured.session&&sdk.getLoginUserIDSync()===captured.owner&&sdk.isIMSessionReady()}
  function response(value){if(Number(value?.errCode||0))throw Error('消息服务未完成操作');return value}
  return {
    async load(reset=false){if(busy)return null;const captured=scope(),key=`${captured.owner}:${captured.session}`;if(identity!==key){identity=key;offset=0;more=true}if(reset){offset=0;more=true}if(!more)return {hasMore:false};busy=true;try{const result=response(await sdk.IMSDK.getConversationListSplit({offset,count:100}));if(!valid(captured))return null;const list=extractIMArray(result,['conversationList','list']);if(!list)throw Error('会话列表暂时不可用');offset+=list.length;more=list.length===100;onPage(list);return {hasMore:more,count:offset}}finally{busy=false}},
    async batch(ids,kind){if(busy)throw Error('正在处理，请稍候');const captured=scope(),selected=[...new Set(ids)].slice(0,100);busy=true;const completed=[],failed=[];try{for(const id of selected){if(!valid(captured)){failed.push(...selected.filter(value=>!completed.includes(value)&&!failed.includes(value)));break}try{if(kind==='delete')response(await sdk.deleteConversationAndDeleteAllMsg(id));else if(kind==='read')response(await sdk.markConversationMessageAsRead(id));else throw Error('未知操作');if(valid(captured)){completed.push(id);onCompleted(kind,id)}else{failed.push(...selected.filter(value=>!completed.includes(value)&&!failed.includes(value)));break}}catch{failed.push(id)}}return {completed,failed}}finally{busy=false}},
    dispose(){disposed=true},
  }
}
