// Codeo 0.2.20/21 presentation preferences, executed only on the paired
// loopback origin. A single tab, model record and variant, never auth data.
// No fetch, network, DOM clicks, native interface or model execution.
(async function pocketWebChoice(args) {
  if (location.origin !== args.origin || !/^http:\/\/127\.0\.0\.1:[0-9]{1,5}$/.test(args.origin)) return null
  const {dir,session,write,choice}=args
  if(typeof dir!=='string'||dir.length>4096||!dir.startsWith('/')||dir.startsWith('//')||/[\x00-\x1f\x7f]/.test(dir))return null
  if(session!=null&&!/^ses_[A-Za-z0-9_-]{1,128}$/.test(session))return null
  const hash=s=>{let h=2166136261;for(let i=0;i<s.length;i++)h=Math.imul(h^s.charCodeAt(i),16777619);return (h>>>0).toString(36)}
  const storage=(type,s)=>'opencode.'+type+'.'+s.slice(0,12).replace(/[^a-zA-Z0-9._-]/g,'-')+'.'+hash(s)+'.dat:'
  const encoded=btoa(String.fromCharCode(...new TextEncoder().encode(dir))).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'')
  const allowed=new Set(['phanthy_launcher_openai','phanthy_launcher_anthropic','phanthy_launcher_compatible','phanthy'])
  const levels=new Set(['none','minimal','low','medium','high','xhigh','max'])
  const valid=s=>typeof s==='string'&&s.length<=256&&s.length>0&&!/[\x00-\x1f\x7f]/.test(s)
  const select=(m,v,a)=>m&&allowed.has(m.providerID)&&valid(m.modelID)?{
    providerID:m.providerID,modelID:m.modelID,
    ...(levels.has(v)?{variant:v}:{}),...(valid(a)?{agent:a}:{})
  }:null
  const initial=select(choice,choice?.variant,choice?.agent)
  if(write&&choice?.modelID&&!initial)return null
  const read=(k,fallback)=>{try{return JSON.parse(localStorage.getItem(k))??fallback}catch{return fallback}}
  const ws=storage('workspace',dir)+'workspace:model-selection'
  const set=read(ws,{session:{}})
  const record=set?.session?.[session]
  const tabsKey='opencode.window.browser.dat:tabs'
  const tabs=read(tabsKey,[])
  let draft=args.draft
  if(!session){
    if(!Array.isArray(tabs))return null
    if(write) {
      const lookup='pocket.currentDraft.'+hash(dir)
      const prior=localStorage.getItem(lookup)
      const exists=tabs.find(t=>t?.type==='draft'&&t.draftID===prior&&t.directory===dir&&t.server===args.origin)
      draft=exists?prior:args.draft
      if(!exists){
        tabs.push({type:'draft',draftID:draft,server:args.origin,directory:dir})
        localStorage.setItem(tabsKey,JSON.stringify(tabs))
        localStorage.setItem(lookup,draft)
      }
    }
    if(!/^[a-f0-9-]{36}$/.test(draft))return null
    if(!write&&!tabs.some(t=>t?.type==='draft'&&t.draftID===draft&&t.directory===dir&&t.server===args.origin))return null
  }
  const prompt=session?storage('workspace',encoded)+'session:'+session+':prompt':storage('draft',draft)+'draft:prompt'
  const wanted=initial?{providerID:initial.providerID,modelID:initial.modelID,...(initial.variant?{variant:initial.variant}:{})}:null
  if(write&&session&&set.session&&typeof set.session==='object'&&!Array.isArray(set.session)){
    if(wanted) {
      set.session[session]={model:{providerID:wanted.providerID,modelID:wanted.modelID},
        variant:wanted.variant??null,...(initial.agent?{agent:initial.agent}:{})}
      localStorage.setItem(ws,JSON.stringify(set))
    }else if(choice?.auto===true){
      set.session[session]=choice.agent?{agent:choice.agent}:{}
      localStorage.setItem(ws,JSON.stringify(set))
    }
  }
  if(!write&&session&&record?.model)
    return select(record.model, Object.hasOwn(record,'variant')?record.variant:record.model.variant, record.agent)
  if(!write&&session&&choice?.auto===true&&!record?.model)return null
  // Codeo also stores the picker in its input document. Change only that
  // property inside the page. Never return the document or touch its blobs.
  const result=await new Promise((resolve,reject)=>{
    const req=indexedDB.open('opencode-drafts',1)
    req.onupgradeneeded=()=>{
      for(const k of ['documents','blobs'])if(!req.result.objectStoreNames.contains(k))req.result.createObjectStore(k)
    }
    req.onerror=req.onblocked=()=>reject(new Error('storage'))
    req.onsuccess=()=>{
      const db=req.result
      try {
        const tx=db.transaction('documents',write?'readwrite':'readonly')
        const store=tx.objectStore('documents'),get=store.get(prompt)
        let picked=null
        tx.onabort=tx.onerror=()=>{db.close();reject(new Error('storage'))}
        tx.oncomplete=()=>{db.close();resolve(picked)}
        get.onsuccess=()=>{
          try{
            const raw=get.result
            if(raw!==undefined&&typeof raw!=='string')return
            const doc=raw===undefined?null:JSON.parse(raw)
            if(!write){picked=select(doc?.model,doc?.model?.variant,null);return}
            if(!wanted&&choice?.auto!==true)return
            if(doc&&typeof doc==='object'&&!Array.isArray(doc)){
              if(wanted)doc.model=wanted;else delete doc.model
              store.put(JSON.stringify(doc),prompt)
            }else if(!session&&raw===undefined&&wanted){
              store.put(JSON.stringify({prompt:[{type:'text',content:'',start:0,end:0}],model:wanted,context:{items:[]}}),prompt)
            }
          }catch{tx.abort()}
        }
      }catch(e){db.close();reject(e)}
    }
  })
  if(write)return session?{saved:true}:{draft}
  return result
})
