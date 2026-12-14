// Offline integration test. All browser requests are answered from the
// signed APK or simulated endpoints. No account, project or model is used.
const {chromium}=require(process.env.PLAYWRIGHT_CORE||'playwright-core'),path=require('node:path'),fs=require('node:fs')
const base='http://127.0.0.1:57999', dir='/root/workspace/中文', key=Buffer.from(dir).toString('base64url'),id='ses_local_01',now=Date.now()
const session={id,title:'本地测试',directory:dir,time:{created:now,updated:now},projectID:'global',version:'0.2.21',slug:'hello'}
const pid='phanthy_launcher_openai', mid='Phano-test', other='Phano-2', model={providerID:pid,modelID:mid}
const assistant={id:'msg_2',role:'assistant',sessionID:id,parentID:'msg_1',...model,agent:'build',mode:'build',time:{created:now,completed:now+120},tokens:{input:1,output:1,reasoning:0,cache:{read:0,write:0}},cost:0}
const user={id:'msg_1',role:'user',sessionID:id,agent:'build',model:{...model,variant:'high'},time:{created:now}}
const rows=[user,assistant].map((info,i)=>({info,parts:[{type:'text',id:'prt_'+i,text:i?'Fixture answer':'Fixture question',messageID:info.id,sessionID:id}]}))
const provider={id:pid,name:'Phanthy',source:'config',env:[],models:Object.fromEntries([mid,other].map(m=>[m,{id:m,name:m,providerID:pid,release_date:'2026-12-01',family:m,status:'active',cost:{input:1,output:1},limit:{context:200000,output:2000},capabilities:{input:{text:true},output:{text:true},reasoning:true},variants:{low:{},high:{}}}]))}
const providers={connected:[pid],all:[provider],default:{[pid]:other}}
const project={id:'global',worktree:dir,time:{created:now,updated:now},sandboxes:[]}
const agent=[{name:'build',mode:'primary',native:true,options:{},permission:[]}]
const replies={'/global/health':{healthy:true,version:'0.2.21',protocolVersion:2,backend:'phanthy-codeo'},'/path':{directory:dir,home:'/root',worktree:dir,config:'/root/.config',state:'/root/.local/state'},'/session':[session],['/session/'+id]:session,['/session/'+id+'/message']:rows,['/session/'+id+'/todo']:[],['/session/'+id+'/diff']:[],'/session/status':{},'/provider':providers,'/config/providers':{providers:[provider],default:providers.default},'/agent':agent,'/global/config':{},'/config':{model:pid+'/'+other},'/project':[project],'/project/current':project,'/command':[],'/permission':[],'/question':[],'/skill':[],'/file':[],'/lsp':[],'/formatter':[],'/mcp':{},'/vcs':{branch:'main'},'/provider/auth':{},'/file/status':[],'/global/project':[project],'/experimental/worktree':[]}
async function main(){
 const chrome=await chromium.launch({executablePath:process.env.CHROME||'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true,args:['--disable-background-networking']})
 try{
 const p=await chrome.newPage({viewport:{width:412,height:890},locale:'zh-CN',serviceWorkers:'block'})
 const seen=new Set(), mutating=[]
 p.on('pageerror',e=>{if(!seen.has(e.message)){console.log('ERR',e.message.slice(0,125));seen.add(e.message)}})
 p.on('console',m=>{if(m.type()==='error'&&!seen.has(m.text())){console.log('console',m.text().slice(0,180));seen.add(m.text())}})
 await p.route('**/*',async r=>{
   const u=new URL(r.request().url()),k=u.pathname
   if(u.origin!==base) return r.abort()
   // The original client attempts to POST its own UI telemetry on startup.
   // Keep it offline without ever reading the body. No other write is expected.
   if(k==='/api/telemetry/events'&&r.request().method()==='POST')return r.fulfill({status:204})
   if(!['GET','HEAD'].includes(r.request().method())){mutating.push(k);return r.abort()}
   const local=path.resolve(process.argv[2],'.'+k)
   if(local.startsWith(path.resolve(process.argv[2])+path.sep)&&fs.statSync(local,{throwIfNoEntry:false})?.isFile())return r.fulfill({path:local})
   if(k==='/global/health')return r.fulfill({json:replies[k]});
   if(r.request().isNavigationRequest())return r.fulfill({path:path.resolve(process.argv[2],'index.html'),contentType:'text/html'})
   if(!seen.has(k)){seen.add(k);console.log(r.request().method(),k,k in replies?'':'?')}
   if(k.endsWith('event'))return r.fulfill({contentType:'text/event-stream',body:': test\n\n'})
   return r.fulfill({json:replies[k]??{}})
 })

 const assert=require('node:assert/strict')
 const script=fs.readFileSync(path.join(__dirname,'../app/web-choice.js'),'utf8')
 const task=(args)=>p.evaluate('('+script+')('+JSON.stringify({origin:base,dir,...args})+')')
 const getmodel=()=>p.locator('[data-action="prompt-model"]').first().innerText({timeout:5500})
 const select=async m=>{
   await p.locator('[data-action="prompt-model"]').first().click({timeout:3000})
   await p.getByText(m,{exact:true}).last().click({timeout:2500})
   await p.waitForTimeout(470)
 }
 const run=async(blank,choice)=>{
  await p.goto(base+'/global/health',{waitUntil:'domcontentloaded'})
  const session=blank?null:id
  let msg=await task({session,draft:'aba23456-aaaa-bbbb-cccc-abcdef123456',choice,write:true})
  assert(msg)
  const target=session?base+'/'+key+'/session/'+id:base+'/new-session?draftId='+msg.draft
  await p.goto(target,{waitUntil:'domcontentloaded'})
  const button=p.locator('[data-action="prompt-model"]').first()
  await button.waitFor({timeout:5800})
  await p.waitForTimeout(700)
  console.log('start',blank,locationSafe(await p.url()),await getmodel(),await task({session,draft:msg.draft}))
  assert.equal((await getmodel()).trim(),choice.modelID)
  assert.equal((await task({session,draft:msg.draft})).variant,choice.variant)
  const labels=(await p.locator('body').innerText()).split('\n').map(s=>s.toLowerCase())
  console.log('labels',labels.slice(-5))
  if(choice.variant) assert(labels.includes(choice.variant))
  if(!blank){
   const ctl=p.locator('[contenteditable=true]').last()
   if(await ctl.count()){await ctl.fill('existing draft only'); await p.waitForTimeout(550)}
  }
  const after=choice.modelID===mid?other:mid
  await select(after)
  const record=await task({session,draft:msg.draft})
  console.log('changed',record)
  assert.equal(record.modelID,after)
  assert.equal(record.providerID,pid)
  assert(!JSON.stringify(record).includes('existing draft'))
  if(!blank){
   await p.goto(base+'/global/health')
   await task({session,draft:null,choice:{providerID:pid,modelID:other,variant:'low'},write:true})
   await p.goto(target)
   await button.waitFor({timeout:5800})
   await p.waitForTimeout(600)
   assert.equal((await getmodel()).trim(),other)
   assert((await p.locator('body').innerText()).includes('existing draft only'))
   console.log('PASS official web draft body intact')
  }
 }
 function locationSafe(href){return new URL(href).pathname}
 await run(false,{modelID:other,providerID:pid,variant:'low',agent:'build'})
 await run(true,{modelID:mid,providerID:pid,variant:'high'})
 await p.goto(base+'/global/health')
 await p.evaluate(()=>{
   const k='opencode.global.dat:model',s=JSON.parse(localStorage.getItem(k))
   s.variant['phanthy_launcher_openai/Phano-test']='high'
   localStorage.setItem(k,JSON.stringify(s))
 })
 await task({session:id,choice:model,write:true})
 await p.goto(base+'/'+key+'/session/'+id)
 await p.waitForTimeout(700)
 assert.equal((await getmodel()).trim(),mid)
 assert((await p.locator('body').innerText()).split('\n').includes('Default'))
 assert.equal((await task({session:id})).variant,undefined)
 console.log('PASS stale level cleared on default')
 await p.goto(base+'/global/health')
 await task({session:id,choice:{auto:true},write:true})
 await p.goto(base+'/'+key+'/session/'+id)
 await p.waitForTimeout(700)
 assert.equal((await getmodel()).trim(),other)
 assert.equal(await task({session:id,choice:{auto:true}}),null)
 assert((await p.locator('body').innerText()).includes('existing draft only'))
 console.log('PASS automatic selection respects project default without pinning')
 assert.equal(await task({session:id,write:true,choice:{providerID:'bad',modelID:other}}),null)
 assert.equal(await task({origin:'http://127.0.0.1:57998',session:id,write:false}),null)
 assert.deepEqual(mutating,[])
 console.log('PASS original web UI cross-checks')
 }finally{await chrome.close()}
}
main().catch(e=>{console.error(e);process.exitCode=1})
