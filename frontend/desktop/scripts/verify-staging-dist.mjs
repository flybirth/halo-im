import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

// Verify the actual release bundle at a synthetic test.linkx.buzz browser
// origin. Every request is fulfilled from local dist or an offline fixture:
// this script does not contact, modify, log in to, or deploy to that server.
const frontend=fileURLToPath(new URL('../../',import.meta.url))
const dist=path.join(frontend,'dist/build/h5')
const artifacts=path.join(frontend,'dist/staging-release-verification')
const origin='https://test.linkx.buzz'
const entry=`${origin}/#/pages/desktop/index`
const html=readFileSync(path.join(dist,'index.html'),'utf8')
const entryScript=html.match(/<script\b[^>]*src="([^"]+\.js)"/)?.[1]
assert.ok(entryScript,'Release entry script missing')
const walk=directory=>readdirSync(directory,{withFileTypes:true}).flatMap(item=>item.isDirectory()?walk(path.join(directory,item.name)):[path.join(directory,item.name)])
const files=walk(dist)
const relative=file=>path.relative(dist,file).replaceAll('\\','/')
const hash=file=>createHash('sha256').update(readFileSync(file)).digest('hex')
const manifest=files.filter(file=>/\.(?:js|css)$/.test(file)||relative(file)==='index.html').map(file=>({path:relative(file),sha256:hash(file),bytes:readFileSync(file).length})).sort((a,b)=>a.path.localeCompare(b.path))
const desktopFiles=manifest.filter(item=>/Desktop|pages-desktop-index/.test(item.path))
assert.ok(desktopFiles.length>=10,'New desktop application chunks missing')
assert.ok(manifest.some(item=>/pages-live-index/.test(item.path)),'Live studio missing')
assert.ok(manifest.some(item=>/pages-live-watch/.test(item.path)),'Live watcher missing')
const mime={'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json','.png':'image/png','.svg':'image/svg+xml','.woff2':'font/woff2','.wasm':'application/wasm'}
const observations={external:[],reviewedThirdParty:[],api:[],writes:[],pageErrors:[]}
// Uni's bundled body:after shadow-preload animation starts after 3 seconds.
// Keep this exact reviewed decorative GET visible; it is not a business/API
// origin and does not authorize any other DCloud path, method or query string.
const isReviewedDecoration=(request,url)=>request.method()==='GET'&&request.resourceType()==='image'
  &&url.href==='https://cdn.dcloud.net.cn/img/shadow-grey.png'
const {chromium}=await import(process.env.LINKX_BROWSER_MODULE?pathToFileURL(process.env.LINKX_BROWSER_MODULE).href:'playwright-core')
const browser=await chromium.launch({headless:true,executablePath:process.env.LINKX_BROWSER_EXECUTABLE||'C:/Program Files/Google/Chrome/Application/chrome.exe'})
let configEvidence
try{
  const context=await browser.newContext({viewport:{width:1440,height:960},locale:'zh-CN',serviceWorkers:'block'})
  await context.addInitScript(()=>{
    localStorage.setItem('LinkxRuntimeOrigin','https://stale-production.invalid')
    localStorage.setItem('LinkxRemoteRuntimeOrigins',JSON.stringify({configUrl:'https://stale-config.invalid/origins.json',domains:['https://stale-production.invalid']}))
  })
  await context.route('**/*',async route=>{
    const request=route.request(),url=new URL(request.url())
    if(url.origin!==origin){
      const record={origin:url.origin,path:url.pathname,method:request.method(),resourceType:request.resourceType(),hasQuery:Boolean(url.search)}
      observations.external.push(record)
      if(isReviewedDecoration(request,url))observations.reviewedThirdParty.push(record)
      return route.abort()
    }
    if(!['GET','HEAD'].includes(request.method())){observations.writes.push(url.pathname);return route.abort()}
    if(/^\/(front|auth|user|msg|group|friend|conversation|manager|object|jssdk)(\/|$)/.test(url.pathname)){
      observations.api.push({origin:url.origin,path:url.pathname})
      return route.fulfill({contentType:'application/json',body:JSON.stringify({code:0,data:{}})})
    }
    const file=path.resolve(dist,`.${decodeURIComponent(url.pathname==='/'?'/index.html':url.pathname)}`)
    const rel=path.relative(dist,file)
    if(rel.startsWith('..')||path.isAbsolute(rel)||!existsSync(file))return route.fulfill({status:404,body:'Not found'})
    return route.fulfill({contentType:mime[path.extname(file)]||'application/octet-stream',body:readFileSync(file)})
  })
  const page=await context.newPage()
  page.on('pageerror',error=>observations.pageErrors.push(error.message))
  await page.goto(entry,{waitUntil:'networkidle'})
  await page.locator('#pc-account').waitFor({state:'visible'})
  // Cover delayed framework decoration consistently rather than reporting
  // zero external requests merely because the probe ended before its timer.
  await page.waitForTimeout(3300)
  configEvidence=await page.evaluate(async script=>{
    const namespace=await import(script)
    const configs=Object.values(namespace).filter(value=>value&&typeof value==='object'&&typeof value.getBusinessUrl==='function'&&typeof value.getApiUrl==='function'&&typeof value.getWsUrl==='function')
    if(configs.length!==1)throw Error(`Expected one exported release config, found ${configs.length}`)
    const config=configs[0]
    const initialized=await config.initializeRuntimeOrigin()
    return {location:location.origin,initialized,business:config.getBusinessUrl(),openIM:config.getApiUrl(),socket:config.getWsUrl(),livekit:config.getLiveKitUrl('wss://stale-production.invalid/livekit'),remoteStorage:localStorage.getItem('LinkxRuntimeOrigin')}
  },entryScript)
  assert.equal(configEvidence.location,origin)
  assert.equal(configEvidence.initialized,origin)
  assert.equal(configEvidence.business,origin)
  assert.equal(configEvidence.openIM,origin)
  assert.equal(configEvidence.socket,'wss://test.linkx.buzz/ws')
  assert.equal(configEvidence.livekit,'wss://test.linkx.buzz/livekit')
  assert.equal(configEvidence.remoteStorage,'https://stale-production.invalid','Poisoned legacy cache must remain ignored, not become the origin')
  assert.deepEqual(observations.external.filter(record=>!observations.reviewedThirdParty.includes(record)),[],'Release page requested an unreviewed external resource or API origin')
  assert.deepEqual(observations.writes,[])
  assert.deepEqual(observations.pageErrors,[])
  mkdirSync(artifacts,{recursive:true})
  await page.screenshot({path:path.join(artifacts,'desktop-test-origin-1440.png'),fullPage:true})
}finally{await browser.close()}
const report={builtAt:new Date().toISOString(),scope:'Local release artifact verification at synthetic HTTPS staging origin; NOT deployed or backend acceptance',entry,entryScript,configEvidence,observations,desktopChunks:desktopFiles.length,manifest}
writeFileSync(path.join(artifacts,'staging-dist-manifest.json'),JSON.stringify(report,null,2))
console.log(`PASS actual release config at ${origin}: business/OpenIM same origin, WebSocket /ws, stale runtime cache ignored, no unreviewed external requests; ${observations.reviewedThirdParty.length} exact reviewed decorative request(s) recorded and blocked offline`)
console.log(`PASS ${desktopFiles.length} new desktop chunks; ${manifest.length} index/JS/CSS hashes in dist/staging-release-verification/staging-dist-manifest.json`)
console.log(JSON.stringify({entry,index:manifest.find(item=>item.path==='index.html'),entryScript:manifest.find(item=>'/'+item.path===entryScript)},null,2))
