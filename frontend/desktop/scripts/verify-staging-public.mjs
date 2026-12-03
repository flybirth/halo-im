import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

// Read-only checks of the REAL public staging site. No route interception,
// fixtures, saved browser profile, account login or business writes are used.
const frontend=fileURLToPath(new URL('../../',import.meta.url))
const artifactRoot=path.join(frontend,'dist/staging-release-verification')
const release=JSON.parse(readFileSync(path.join(artifactRoot,'staging-dist-manifest.json'),'utf8'))
const origin='https://test.linkx.buzz',entry=`${origin}/#/pages/desktop/index`
assert.equal(release.entry,entry)
assert.equal(release.manifest.length,159,'Review a changed release manifest before public verification')
const beganAt=new Date().toISOString(),hashes=[]
let cursor=0
await Promise.all(Array.from({length:6},async()=>{
  while(cursor<release.manifest.length){
    const item=release.manifest[cursor++]
    assert.ok(!item.path.includes('..') && !item.path.startsWith('/'))
    try{
      const response=await fetch(`${origin}/${item.path}`,{headers:{'Cache-Control':'no-cache'},redirect:'error',signal:AbortSignal.timeout(45000)})
      const body=Buffer.from(await response.arrayBuffer())
      const sha256=createHash('sha256').update(body).digest('hex')
      hashes.push({path:item.path,status:response.status,bytes:body.length,expectedSha256:item.sha256,sha256,matched:response.ok&&sha256===item.sha256})
    }catch(error){hashes.push({path:item.path,matched:false,error:String(error?.name||'RequestError')})}
  }
}))
hashes.sort((a,b)=>a.path.localeCompare(b.path))
console.log(`PUBLIC hashes: ${hashes.filter(row=>row.matched).length}/${hashes.length} matched`)
const browserEvidence={requests:[],failedRequests:[],httpErrors:[],pageErrors:[],consoleErrors:[],login:null,screenshot:null}
const safeUrl=raw=>{try{const u=new URL(raw);return {origin:u.origin,path:u.pathname}}catch{return {origin:'invalid',path:''}}}
const {chromium}=await import(process.env.LINKX_BROWSER_MODULE?pathToFileURL(process.env.LINKX_BROWSER_MODULE).href:'playwright-core')
const browser=await chromium.launch({headless:true,executablePath:process.env.LINKX_BROWSER_EXECUTABLE||'C:/Program Files/Google/Chrome/Application/chrome.exe'})
let browserFailure=''
try{
  const context=await browser.newContext({viewport:{width:1440,height:960},locale:'zh-CN',serviceWorkers:'block'})
  const page=await context.newPage()
  page.on('request',request=>browserEvidence.requests.push({...safeUrl(request.url()),method:request.method(),resourceType:request.resourceType()}))
  page.on('requestfailed',request=>browserEvidence.failedRequests.push({...safeUrl(request.url()),reason:request.failure()?.errorText||'request failed'}))
  page.on('response',response=>{if(response.status()>=400)browserEvidence.httpErrors.push({...safeUrl(response.url()),status:response.status()})})
  page.on('pageerror',error=>browserEvidence.pageErrors.push(String(error.name||'Error')))
  page.on('console',message=>{if(message.type()==='error')browserEvidence.consoleErrors.push({type:'error',location:safeUrl(message.location()?.url||'')})})
  const response=await page.goto(entry,{waitUntil:'networkidle',timeout:60000})
  await page.locator('.pc-login #pc-account').waitFor({state:'visible',timeout:30000})
  await page.evaluate(()=>document.fonts.ready)
  browserEvidence.login={status:response.status(),url:page.url(),title:await page.title(),accountVisible:await page.locator('#pc-account').isVisible(),passwordVisible:await page.locator('#pc-password').isVisible(),nativeAccountTag:await page.locator('#pc-account').evaluate(node=>node.tagName),submitCount:await page.locator('.pc-login form button[type="submit"]').count(),uniControlCount:await page.locator('.pc-login uni-input,.pc-login uni-button,.pc-login uni-form').count(),registerVisible:await page.getByRole('button',{name:'立即注册',exact:true}).isVisible(),recoveryVisible:await page.getByRole('button',{name:'忘记密码？',exact:true}).isVisible(),noHorizontalOverflow:await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1)}
  mkdirSync(artifactRoot,{recursive:true})
  browserEvidence.screenshot='desktop-public-1440.png'
  await page.screenshot({path:path.join(artifactRoot,browserEvidence.screenshot),fullPage:true})
}catch(error){browserFailure=String(error?.name||'BrowserError')}finally{await browser.close()}
const outsideOrigins=[...new Set(browserEvidence.requests.filter(row=>row.origin!==origin && !['data:','blob:'].some(prefix=>row.origin.startsWith(prefix))).map(row=>row.origin))]
// These two exact public dependencies were observed on the deployed site.
// Keep them visible in evidence: they are NOT LINKX production API fallbacks.
const reviewedThirdParty=row=>row.method==='GET'&&(
  row.origin==='https://static.cloudflareinsights.com'&&/^\/beacon\.min\.js(?:\/|$)/.test(row.path)||
  row.origin==='https://cdn.dcloud.net.cn'&&row.path==='/img/shadow-grey.png')
const thirdPartyResources=browserEvidence.requests.filter(row=>row.origin!==origin&&reviewedThirdParty(row))
const unreviewedExternalRequests=browserEvidence.requests.filter(row=>row.origin!==origin&&!reviewedThirdParty(row))
const telemetryWrites=browserEvidence.requests.filter(row=>row.origin===origin&&row.method==='POST'&&row.path==='/cdn-cgi/rum')
const unexpectedWrites=browserEvidence.requests.filter(row=>!['GET','HEAD','OPTIONS'].includes(row.method)&&!(row.origin===origin&&row.method==='POST'&&row.path==='/cdn-cgi/rum'))
const report={beganAt,completedAt:new Date().toISOString(),scope:'Actual public staging HTTPS resources and isolated real browser; no mocks, no authentication, no business writes; Cloudflare telemetry and one DCloud decorative asset recorded separately',entry,hashSummary:{total:hashes.length,matched:hashes.filter(row=>row.matched).length},hashes,browserEvidence,browserFailure,outsideOrigins,thirdPartyResources,unreviewedExternalRequests,telemetryWrites,unexpectedWrites}
mkdirSync(artifactRoot,{recursive:true})
writeFileSync(path.join(artifactRoot,'staging-public-verification.json'),JSON.stringify(report,null,2))
assert.equal(hashes.filter(row=>row.matched).length,release.manifest.length,'Public content hashes differ; inspect staging-public-verification.json')
assert.equal(browserFailure,'','Public browser verification failed')
assert.equal(browserEvidence.login?.status,200)
assert.equal(browserEvidence.login?.nativeAccountTag,'INPUT')
assert.equal(browserEvidence.login?.uniControlCount,0)
assert.equal(browserEvidence.login?.submitCount,1)
assert.equal(browserEvidence.login?.noHorizontalOverflow,true)
assert.deepEqual(browserEvidence.failedRequests,[])
assert.deepEqual(browserEvidence.httpErrors,[])
assert.deepEqual(browserEvidence.pageErrors,[])
assert.deepEqual(browserEvidence.consoleErrors,[])
assert.deepEqual(unreviewedExternalRequests,[],'Public login requested an unreviewed external origin')
assert.deepEqual(unexpectedWrites,[])
console.log('PASS real public staging: 159 artifact hashes, new native desktop login, no resource errors, no production API origins or business writes')
console.log(`NOTE observed ${thirdPartyResources.length} reviewed third-party static resources and ${telemetryWrites.length} Cloudflare telemetry POST(s); these are explicitly retained in evidence`)
console.log('Evidence: dist/staging-release-verification/staging-public-verification.json')
