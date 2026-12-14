// Private Java pipe (same frames as pty.cjs) <-> official PCL JSONL stdio.
// No shell, HTTP client, model SDK, credential lookup, PTY transcript or logging.
'use strict'
const fs = require('node:fs')
const {createHash} = require('node:crypto')
const { execFile, spawn } = require('node:child_process')
const { createInterface } = require('node:readline')
const agent = process.argv[1], claude = agent === 'claude'
const pcl = '/opt/pcl/node_modules/.bin/pcl'
const input = createInterface({input:process.stdin, terminal:false, crlfDelay:Infinity})
let cwd, probe, child, lines, opened = false, done = false, closing = false
let phase = 'init', thread, turn, message, seq = 0, serial = 0, alarm, interruptSent = false
let completedPreview
const pending = new Map(), requests = new Map(), texts = new Map(), tools = new Map()
const object = v => v && typeof v === 'object' && !Array.isArray(v)
const str = v => typeof v === 'string' ? v : ''
const validId = v => !!str(v) && v.length <= 256
const newId = () => 'p' + (++serial)
const b64 = s => Buffer.from(s,'utf8').toString('base64')
function emit(data) {
  if (!closing && !done && opened) process.stdout.write('D '+b64(JSON.stringify(data))+'\n')
}
function error(message) { emit({type:'error', message}) }
function finish(frame) {
  if (done) return
  done = true
  clearTimeout(alarm)
  input.close()
  process.stdout.write(frame+'\n', () => process.exit(0))
}
function signal(sig) {
  if (child?.pid > 1) {
    try { process.kill(-child.pid,sig) } catch { try { child.kill(sig) } catch {} }
  }
}
function close() {
  if (closing || done) return
  closing = true
  clearTimeout(alarm)
  clearTimeout(changing?.timer)
  clearTimeout(steering?.timer)
  for(const job of sideRequests.values())clearTimeout(job.timer)
  for (const row of texts.values()) clearTimeout(row.timer)
  if (probe) { try { probe.kill('SIGTERM') } catch {} }
  if (!child) return finish('X 130')
  child.stdin.end()
  setTimeout(() => { if (!done) signal('SIGTERM') },800).unref()
  setTimeout(() => { if (!done) signal('SIGKILL') },2300).unref()
  setTimeout(() => { if (!done) finish('X 130') },3000).unref()
}
function fail() {
  if (done || closing) return
  if (!opened) { signal('SIGKILL'); return finish('F pty') }
  error('官方程序未能完成会话，请返回后检查登录或使用原版终端。')
  close()
}
function timeout(ms) {
  clearTimeout(alarm)
  alarm = setTimeout(fail,ms)
  alarm.unref()
}
function write(frame) {
  if (!done && !closing && child?.stdin.writable) child.stdin.write(JSON.stringify(frame)+'\n')
}
function ready(data) {
  if (phase !== 'init') return
  clearTimeout(alarm)
  phase = 'idle'
  readyProfile(data)
  emit({type:'ready',discovery:!claude})
}
function idle(failed) {
  if (phase === 'init' || phase === 'idle') return
  for (const row of texts.values()) flush(row)
  const last=Array.from(texts.values()).at(-1)
  completedPreview=last?.sent?{type:'text',id:last.id,text:last.sent}:undefined
  if (failed && phase !== 'stopping') error('这轮对话未完成，请检查官方程序的访问权限或网络。')
  for (const tool of tools.values()) if (tool.status === 'running') {
    emit({type:'tool',id:tool.id,title:tool.title,status:'error'})
  }
  if(steering)finishSteer(false,true)
  steerKey=undefined
  phase = 'idle'
  clearTimeout(alarm)
  pending.clear(); requests.clear(); texts.clear(); tools.clear()
  turn = message = undefined
  interruptSent = false
  emit({type:'idle'})
}

// All display text is bounded. No account fields, raw errors, environment,
// shell transcript or unfiltered stderr are forwarded.
function clean(value, limit=96000) {
  return str(value).slice(0,limit)
    .replace(/\x1b\][^\x07\r\n]*(?:\x07|$)/gm,'')
    .replace(/\x1b\[[0-?]*[ -/]*[@-~]/g,'')
    .replace(/-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)/g,'[已隐藏]')
    .replace(/\b(?:PCL1|PCLO)-\d{5}-[a-f0-9]{24}|eyJ[\w-]+\.[\w-]+\.[\w-]+|\b(?:gho_|npm_|xox[baprs]-)[\w-]{8,}/gi,'[已隐藏]')
    .replace(/[\x00-\x08\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g,'')
    .replace(/\b(?:[a-z0-9]{1,40}_){0,9}(?:authorization|env|api[_-]?key|auth[_-]?token|access[_-]?token|refresh[_-]?token|token|password|secret|cookie)\b["'\s]*[:=].*$/gim,'[已隐藏]')
    .replace(/\b(?:Bearer|Basic)\s+\S+|(?:sk-|ghp_|github_pat_)[\w-]{6,}/gi,'[已隐藏]')
    .replace(/https?:\/\/[^\s/@:]+:[^\s/@]+@/gi,'[已隐藏]@')
    + (str(value).length>limit ? '\n[内容过长，已截断]' : '')
}
function flush(row) {
  clearTimeout(row.timer)
  row.timer = null
  const next = clean(row.text)
  if (row.sent === next) return
  row.sent = next
  emit({type:'text', id:row.id, text:next})
}
function text(key, value, append=false) {
  if (!validId(key) || !str(value)) return
  let row = texts.get(key)
  if (!row) texts.set(key,row={id:newId(),text:'',sent:''})
  if (append && row.text.length > 96000) return
  row.text = ((append ? row.text : '') + value).slice(0,96001)
  if (!append || !row.sent) return flush(row)
  if (!row.timer) row.timer = setTimeout(()=>flush(row),65)
}
function tool(key,title,status,extra) {
  if (!validId(key)) return
  let row = tools.get(key)
  if (!row) tools.set(key,row={id:newId(),title:clean(title,100)||'工具',extra})
  if (row.status === status) return
  row.status = status
  emit({type:'tool',id:row.id,title:row.title,status})
}
function questions(raw) {
  if (!Array.isArray(raw) || !raw.length || raw.length > 16) return null
  const qs = raw.map(q => ({
    question:clean(q?.question,2048), multiple:q?.multiSelect === true,
    options:Array.isArray(q?.options) ? q.options.slice(0,32).map(o=>({
      label:clean(o?.label,512), description:clean(o?.description,1024)
    })) : []
  }))
  return qs.every((q,i)=>q.question && q.question===raw[i]?.question &&
    (claude || validId(raw[i].id)) &&
    q.options.every((o,n)=>o.label && o.label===raw[i].options[n].label)) ? qs : null
}
function ask(remote, raw, reply) {
  const qs = questions(raw)
  if (!qs || phase !== 'busy') return reply(null)
  const id = newId()
  const event={type:'question',id,questions:qs}
  pending.set(id,{remote,qs,reply,event})
  emit(event)
}
function approve(remote,title,details,reply,scope) {
  if (phase !== 'busy') return reply(false)
  const id = newId()
  const detail = clean(details,8192)
  const event={type:'approval',id,title:clean(title,128),detail,scope}
  pending.set(id,{remote,reply,event})
  emit(event)
}
function forget(remote) {
  for (const [id,req] of pending) if (req.remote === remote) {
    pending.delete(id)
    emit({type:'resolved',id})
  }
}
function respond(data) {
  const p = pending.get(data.id)
  if (!p || phase !== 'busy') return
  let value
  if (p.qs) {
    if (data.type === 'approval' && data.allow === false) value = null
    else if (data.type === 'answer') {
      const a = data.answers
      if (a == null || (Array.isArray(a) && !a.length)) value = null
      else if (Array.isArray(a) && a.length === p.qs.length && a.every((row,i)=>
        Array.isArray(row) && row.length && row.length <= (p.qs[i].multiple ? 32 : 1)
        && row.every(v=>str(v).trim() && v.length<=8192))) value = a
      else return
    } else return
  } else {
    if (data.type !== 'approval' || typeof data.allow !== 'boolean') return
    value = data.allow
  }
  pending.delete(data.id)
  p.reply(value)
}

function claudeControl(data) {
  const id = data.request_id, r = data.request
  if (!validId(id)) return
  const reply = response => write({type:'control_response',response:{
    subtype:'success',request_id:id,response
  }})
  const deny = () => reply({behavior:'deny',message:'未授权此操作'})
  if (r?.subtype !== 'can_use_tool') return write({type:'control_response',response:{
    subtype:'error',request_id:id,error:'Unsupported request'
  }})
  if (!object(r.input) || !validId(r.tool_name)) return deny()
  const allow = updatedInput => reply({behavior:'allow',updatedInput})
  if (r.tool_name === 'AskUserQuestion') {
    return ask(id,r.input.questions,rows => {
      if (!rows) return deny()
      const answers = Object.fromEntries(rows.map((row,i)=>[r.input.questions[i].question,row.join(', ')]))
      allow({...r.input,answers})
    })
  }
  const preview = JSON.stringify(r.input,(k,v)=> /^(env|environment|headers|credentials)$/i.test(k) ? '[已隐藏]' : v,2)
  approve(id,'允许 '+r.tool_name+'？',preview,ok=>ok ? allow(r.input) : deny())
}
function claudeEvent(data) {
  if (data.type === 'control_request') return claudeControl(data)
  if (data.type === 'control_cancel_request') return forget(data.request_id)
  if (data.type === 'system') return agentSystem(data)
  if (data.type === 'control_response') {
    const reply=data.response
    if(changing && reply?.request_id===changing.id){
      if(changing.settings){
        if(reply.subtype!=='success'){
          selectedEffort=asEffort(current,selectedEffort)
          return changed(false,'Claude Code 未确认思考深度，已显示当前模型，请检查档位。',true)
        }
        selectedEffort=changing.effort
        return changed(true)
      }
      if(reply.subtype!=='success')return changed(false,'Claude Code 未接受该模型，保留原选择。')
      current=changing.next
      selected=changing.automatic?undefined:current
      if(selectedEffort!==changing.effort){
        clearTimeout(changing.timer)
        return sendControl(current,changing.automatic,changing.effort,true)
      }
      return changed(true)
    }
    if(/^aux-\d+$/.test(str(reply?.request_id)))return sideResult(Number(reply.request_id.slice(4)),reply.subtype==='success'?reply.response:null)
    if (data.response?.request_id === 'pocket-init' && phase === 'init') {
      return data.response.subtype === 'success' ? ready(data.response.response) : fail()
    }
    return
  }
  if (phase === 'idle' || phase === 'init') return
  if (data.type === 'result') {
    updateUsage(data.usage,{input_tokens:'input',output_tokens:'output',cache_creation_input_tokens:'write',cache_read_input_tokens:'cached'})
    const failed = data.is_error || data.subtype !== 'success'
    if (!failed && !texts.size && phase === 'busy') text('final', data.result)
    return idle(failed)
  }
  if (data.parent_tool_use_id || phase !== 'busy') return
  if(data.type==='user' && typeof data.message?.content==='string'){
    const m=/^<local-command-stdout>([\s\S]*?)<\/local-command-stdout>\s*$/.exec(data.message.content)
    if(m)return text(data.uuid||'command',m[1])
  }
  if (data.type === 'stream_event') {
    const e = data.event
    if (e?.type === 'message_start') message = e.message?.id
    if (e?.type === 'content_block_delta' && e.delta?.type === 'text_delta') text(message,e.delta.text,true)
    if (e?.type === 'content_block_start' && e.content_block?.type === 'tool_use') {
      tool(e.content_block.id,e.content_block.name,'running')
    }
  }
  if (data.type === 'assistant' && !data.error && !data.isApiErrorMessage && Array.isArray(data.message?.content)) {
    const blocks = data.message.content
    const full = blocks.filter(b=>b?.type==='text').map(b=>str(b.text)).join('\n')
    text(data.message.id || message || data.uuid,full)
    for (const b of blocks) if (b?.type === 'tool_use') tool(b.id,b.name,'running')
  }
  if (data.type === 'user' && Array.isArray(data.message?.content)) {
    for (const b of data.message.content) if (b?.type === 'tool_result') {
      tool(b.tool_use_id,'工具',b.is_error ? 'error':'completed')
    }
  }
}

// Narrow, in-memory presentation of PCL and native session metadata. Never send
// an account object, command template, request headers or raw protocol frame.
const list = v => Array.isArray(v) ? v : []
const entries = new Map(), actions = new Map(), sideRequests = new Map()
const levels = new Set(['none','minimal','low','medium','high','xhigh','max'])
const validName = n => typeof n==='string' && /^[\p{L}\p{N}_][\p{L}\p{N}_.:-]{0,119}$/u.test(n)
const scalar = (s,n=160) => clean(s,n).replace(/[\r\n\t]+/g,' ').trim()
const safeId = id => /^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,159}$/.test(str(id)) &&
  !/(?:^|\/)(?:__proto__|constructor|prototype|\.{1,2})(?:$|\/)/i.test(id) &&
  clean(id)===id
let initial, current, selected, selectedEffort, changing, override=false, nativeVersion
let activeEffort,activeExplicit=false,threadKey,acceptedSettings
function asEffort(id,value) {
  return entries.get(id)?.efforts.includes(value)?value:undefined
}
function threadToken(){
  return thread ? createHash('sha256').update(thread).digest('hex') : undefined
}
const terminalOnly=new Set(['terminal-setup','statusline','theme','keybindings','vim'])
let startupBytes = 0, startupRows = 0, startingTurn, lastUsage
let startupLimitShown = false
const omitted=Symbol('omitted startup names')
function startupNotice(text){
  emit({type:'startup',source:'Phanthy Pocket',text})
}
function publicLine(text, source='stdout') {
  if (phase!=='init'||typeof text!=='string'||text.length>1600)return
  const value=clean(text,1600).trim()
  if(!value||/^[{[<]|^at\s|[{}]|-----BEGIN|(?:access|refresh|auth)[-_ ]?token|api[-_ ]?key|authorization|bearer|password|cookie|secret|proxy request|private key|https?:\/\/|\S+@\S+|[a-z0-9_+/-]{48}/i.test(value))return
  if(source!=='pcl status'&&source!=='app-server'&&!/^(?:\[[^\]]{1,20}\]\s*)?(?:PCL\b|Phanthy\b|WARNING\b|WARN\b|Claude Code\b|Codex\b|本地|正在|警告|提示|连接|模型|已加载|已就绪|Loading\b|Welcome to (?:Claude Code|Codex)\b|OpenAI Codex\b)/i.test(value))return
  if(startupRows>=48||startupBytes+Buffer.byteLength(value)>12288){
    if(!startupLimitShown)startupNotice('启动日志较长，已省略后续日志行。初始化信息仍会单独显示。')
    startupLimitShown=true
    return
  }
  startupRows++
  startupBytes+=Buffer.byteLength(value)
  emit({type:'startup',source,text:value})
}
function wire(source, v) {
  // Only whitelisted, individually bounded fields enter here. Do not slice
  // through the middle of a command list. Keep large records below the pipe
  // limit by separating fields, retaining valid JSON in every section.
  let record={},bytes=0
  const notices=[]
  function flushRecord(){
    if(!Object.keys(record).length)return
    const value=JSON.stringify(record,null,2)
    emit({type:'startup',source,text:clean(value,value.length)})
    record={}
    bytes=0
  }
  for(const [key,x] of Object.entries(v)){
    if(Array.isArray(x)&&x[omitted])notices.push(key+' 另有 '+x[omitted]+' 项')
    if(x===undefined||x===''||(Array.isArray(x)&&!x.length))continue
    const n=Buffer.byteLength(JSON.stringify(x,null,2))
    if(bytes+n>192*1024)flushRecord()
    record[key]=x
    bytes+=n
  }
  flushRecord()
  if(notices.length)startupNotice('已达到启动信息的列表上限，'+notices.join('、')+'未显示。')
}
function strings(items,key='name') {
  const rows=list(items)
  const result=rows.slice(0,512).map(x=>scalar(typeof x==='string'?x:x?.[key],120)).filter(Boolean)
  if(rows.length>512)result[omitted]=rows.length-512
  return result
}
function readCatalog() {
  try {
    const path='/root/.phanthy-code-launcher/models.json'
    const stat=fs.lstatSync(path)
    if(!stat.isFile()||stat.size>4194304)return
    const catalog=JSON.parse(fs.readFileSync(path,'utf8'))?.catalog
    for (const item of list(catalog?.models).slice(0,512)) {
      if(!safeId(item?.id)||entries.has(item.id))continue
      const id=item.id
      const context=[item.limits?.context_window,item.context_window].find(n=>Number.isSafeInteger(n)&&n>0)
      const name=scalar(item.name||item.label,100)||id
      const catalogEfforts=[...new Set(list(item.capabilities?.reasoning_efforts).filter(v=>levels.has(v)))]
      const efforts=claude?[]:catalogEfforts
      entries.set(id,{id,name,context,efforts,catalogEfforts,wire:claude&&context>=1000000?id+'[1m]':id})
    }
    initial=entries.has(catalog?.default_model)?catalog.default_model:entries.keys().next().value
  } catch {}
}
function resolveId(value) {
  if(entries.has(value))return value
  if(claude && str(value).endsWith('[1m]')){
    const base=value.slice(0,-4)
    if(entries.get(base)?.wire===value)return base
  }
}
function nativeModels(models) {
  for(const row of list(models).slice(0,512)){
    const id=resolveId(claude ? row?.value : row?.model) || resolveId(claude?row?.resolvedModel:row?.id)
    const model=entries.get(id)
    if(!model)continue
    if (claude && typeof row?.value==='string' && resolveId(row.value)===id) {
      // PCL may append [1m] to the catalog id when constructing the CLI picker.
      if(row.value.endsWith('[1m]'))model.wire=row.value
      const options=list(row.supportedEffortLevels).filter(v=>['low','medium','high','xhigh','max'].includes(v))
      if(row.supportsEffort===false)model.efforts=[]
      else if(options.length)model.efforts=model.catalogEfforts.length?
        options.filter(v=>model.catalogEfforts.includes(v)):options
    }
    if (!claude) {
      const advertised=list(row?.supportedReasoningEfforts).map(e=>e?.reasoningEffort).filter(l=>levels.has(l))
      if(Array.isArray(row?.supportedReasoningEfforts))
        model.efforts=model.catalogEfforts.length?model.catalogEfforts.filter(l=>advertised.includes(l)):[...new Set(advertised)]
      model.defaultEffort=asEffort(id,row?.defaultReasoningEffort)
    }
  }
}
function modelState(extra) {
  const model=selected||(override?initial:current)||initial
  emit({type:'modelState',model,defaultModel:initial,threadKey,
    activeModel:current,activeEffort:asEffort(current,activeEffort),effort:asEffort(model,selectedEffort),
    next:!claude&&override,automatic:!selected,...extra})
}
function publishModels() {
  const models=[]
  let bytes=0
  for(const e of entries.values()){
    const row={modelID:e.id,providerID:'phanthy_launcher',name:e.name,context:e.context,variants:e.efforts,defaultEffort:e.defaultEffort}
    bytes+=Buffer.byteLength(JSON.stringify(row))
    if(bytes>400000)break
    models.push(row)
  }
  emit({type:'models',models})
  modelState()
}
function publishCommands() {
  const commands=[]
  let bytes=0
  for(const {name,description,hint,source} of actions.values()){
    const item={name,description,hint,source}
    bytes+=Buffer.byteLength(JSON.stringify(item))
    if(bytes>350000||commands.length>=512)break
    commands.push(item)
  }
  emit({type:'commands',commands})
}
function claudeCommands(data, merge=false) {
  if(!Array.isArray(data))return
  const old=new Map(actions)
  actions.clear()
  for(const c of data.slice(0,512)) {
    const rawName=typeof c==='string'?c:c?.name
    const name=str(rawName).replace(/ \(MCP\)$/,'')
    if(!validName(name))continue
    const prev=merge ? old.get(name) : null
    const item={name,description:scalar(c?.description,232)||prev?.description,
      hint:scalar(c?.argumentHint,100)||prev?.hint,source:terminalOnly.has(name)?'terminal':'claude',
      aliases:list(c?.aliases).length?c.aliases:prev?.aliases}
    actions.set(name,item)
    for(const alias of list(item.aliases).slice(0,6))if(validName(alias)&&!actions.has(alias))
      actions.set(alias,{...item,name:alias,source:terminalOnly.has(alias)?'terminal':item.source})
  }
  publishCommands()
}
function snapshotClaude(v) {
  if(!object(v))return
  claudeCommands(v.commands)
  nativeModels(v.models)
  const status={}
  for(const field of ['resumes_deferred_tool','hooks_applied','hook_on_failure_supported','plugins_applied','settings_applied','mcp_servers_applied']){
    if(typeof v[field]==='boolean')status[field]=v[field]
  }
  if(['off','cooldown','on'].includes(v.fast_mode_state))status.fast_mode_state=v.fast_mode_state
  wire('initialize',{claude_code_version:scalar(v.claude_code_version,48),output_style:scalar(v.output_style),
    ...status,available_output_styles:strings(v.available_output_styles),
    commands:strings(v.commands),agents:strings(v.agents),models:strings(v.models,'value')})
  emit({type:'details',version:scalar(v.claude_code_version,48),agents:strings(v.agents),style:scalar(v.output_style)})
}
function agentSystem(data) {
  if(data.parent_tool_use_id)return
  if(data.subtype==='commands_changed')return claudeCommands(data.commands)
  if(data.subtype==='init'){
    for(const n of list(data.terminal_slash_commands))if(validName(n))terminalOnly.add(n)
    claudeCommands(data.slash_commands,true)
    const id=resolveId(data.model)
    if(id){
      const previous=current||initial
      current=id
      if(!changing&&selected!==id)selected=current===initial?undefined:current
      if(!changing){
        const explicit=Object.hasOwn(data,'effort')||Object.hasOwn(data,'effortLevel')
        if(explicit || previous!==current) selectedEffort=asEffort(current,data.effort??data.effortLevel)
        else selectedEffort=asEffort(current,selectedEffort)
      }
    }
    modelState({nativeUpdate:!!id})
    const init={model:scalar(data.model),claude_code_version:scalar(data.claude_code_version,60),cwd:scalar(data.cwd,720),
      permissionMode:scalar(data.permissionMode,50),output_style:scalar(data.output_style),tools:strings(data.tools),
      agents:strings(data.agents),plugins:strings(data.plugins),skills:strings(data.skills),
      slash_commands:strings(data.slash_commands),terminal_slash_commands:strings(data.terminal_slash_commands),
      mcp_servers:list(data.mcp_servers).slice(0,100).map(m=>({name:scalar(m?.name,120),status:scalar(m?.status,32)}))}
    const signature=JSON.stringify(init)
    if(signature!==nativeVersion){
      nativeVersion=signature
      wire('system/init',init)
      emit({type:'details',version:init.claude_code_version,agents:init.agents,permissions:init.permissionMode,tools:init.tools,
        plugins:init.plugins,mcp:init.mcp_servers.map(m=>[m.name,m.status].filter(Boolean).join(' · '))})
    }
    return
  }
  if(phase==='busy'&&data.subtype==='local_command_output'&&str(data.content))text(data.uuid||'command',data.content)
  if(phase==='busy'&&data.subtype==='compact_boundary')text('compact','上下文已压缩。')
}
function readyProfile(data,restoring=false) {
  if(!entries.size)readCatalog()
  if(claude) snapshotClaude(data)
  else {
    current=resolveId(data.model)||(!restoring?initial:undefined)
    threadKey=threadToken()
    activeExplicit=!!current&&current!==initial
    selected=activeExplicit?current:undefined
    activeEffort=levels.has(data.reasoningEffort)?data.reasoningEffort:undefined
    selectedEffort=activeEffort
    const approval=scalar(data.approvalPolicy,64),sandbox=scalar(data.sandbox?.type,64)
    const version=scalar(data.thread?.cliVersion,64)
    wire(restoring?'thread/resume':'thread/start',{cwd:scalar(data.cwd||data.thread?.cwd,700),model:scalar(data.model),
      modelProvider:'phanthy_launcher',reasoningEffort:scalar(data.reasoningEffort,32),approvalPolicy:approval,sandbox,cliVersion:version})
    emit({type:'details',version,permissions:approval,sandbox})
  }
  publishModels()
}
function changed(ok, tip,partial=false) {
  if(changing)clearTimeout(changing.timer)
  changing=undefined
  modelState()
  emit({type:'modelResult',ok,tip,...(partial?{partial:true}:{})})
}
function setModel(data){
  if(phase!=='idle'||changing||[...sideRequests.values()].some(x=>x.category==='resume'))return emit({type:'modelResult',ok:false,tip:'请在本轮结束后切换。'})
  const next=data.model===''?initial:data.model
  const item=entries.get(next)
  if(!item|| (data.effort!=null && !item.efforts.includes(data.effort)))return changed(false,'该模型或档位不在本次 PCL 目录中。')
  if(!claude){
    selected=data.model||undefined
    // In Codex 0.177.4 null is an omitted override. Use only a default
    // advertised for this exact model. Never send a previous model's effort.
    selectedEffort=data.effort || item.defaultEffort
    const inherits=!selectedEffort && !!activeEffort
    if(inherits && current===next)selectedEffort=asEffort(next,activeEffort)
    override=true
    changed(true)
    if(inherits && item.efforts.length)
      emit({type:'selectionNotice',message:'Codex 未提供可核对的默认档位，可能沿用会话设置。可用 /effort 明确选择。'})
    return
  }
  const same=next===(current||initial)&&(!selected)===(data.model==='')
  const effort=data.effort||undefined
  sendControl(next,data.model==='',effort,same && (effort!==undefined || selectedEffort!==undefined))
}
function sendControl(next,automatic,effort,settings) {
  const id=newId()
  changing={id,next,automatic,effort,settings,timer:setTimeout(()=>{
    if(changing?.id!==id||closing||done)return
    // No second control or prompt until the native state can be known again.
    error('Claude Code 未确认模型切换。请结束并重新打开对话。')
    close()
  },25000)}
  changing.timer.unref()
  const request=settings?{subtype:'apply_flag_settings',settings:{effortLevel:effort??null}}:
    {subtype:'set_model',model:entries.get(next).wire}
  write({type:'control_request',request_id:id,request})
}

// The app-server, not the mobile UI, owns the history. Offer only inactive
// PCL threads in this directory, and use ephemeral keys for user selection.
const saved = new Map()
function histories(result) {
  saved.clear()
  const sessions=[]
  for(const item of list(result.data).slice(0,50)){
    if(!validId(item?.id)||item.id===thread||item.modelProvider!=='phanthy_launcher'||
       item.cwd!==cwd||item.parentThreadId||item.ephemeral||item.status?.type==='active')continue
    const key=newId()
    saved.set(key,item.id)
    sessions.push({key,title:scalar(item.name||item.preview,140)||'未命名会话',
      updated:Number.isSafeInteger(item.updatedAt)?item.updatedAt:undefined})
  }
  emit({type:'sessions',sessions})
}
function resumeThread(key){
  if(claude||phase!=='idle'||!thread||changing||!saved.has(key))return emit({type:'unavailable',category:'resume'})
  const target=saved.get(key)
  if([...sideRequests.values()].some(x=>x.category==='resume'))return
  side('thread/resume',{threadId:target,cwd},'resume',target)
}
function restored(result,target){
  const item=result?.thread
  // A changed provider, different directory or live foreign turn must never
  // become an active destination for the next user message.
  if((!initial&&!resolveId(result.model))||!object(item)||item.id!==target||item.cwd!==cwd||result.cwd!==cwd||
      result.modelProvider!=='phanthy_launcher'||item.modelProvider!=='phanthy_launcher'||
      item.status?.type==='active'||item.parentThreadId||item.ephemeral||
      list(item.turns).some(t=>t?.status==='inProgress'))return emit({type:'unavailable',category:'resume'})
  const history=[]
  let bytes=0
  outer: for(const t of list(item.turns).slice(-64).reverse()){
    for(const part of list(t?.items).slice(-64).reverse()){
      const user=part?.type==='userMessage'
      if(!user&&part?.type!=='agentMessage')continue
      const body=user ? list(part.content).filter(v=>v?.type==='text').map(v=>str(v.text)).join('\n') : part.text
      const text=clean(body,16000)
      if(!text.trim())continue
      bytes+=Buffer.byteLength(JSON.stringify(text))
      if(bytes>350000||history.length===80)break outer
      history.push({role:user?'user':'assistant',text})
    }
  }
  saved.clear()
  completedPreview=undefined
  thread=target
  selectedEffort=undefined
  startingTurn=undefined
  acceptedSettings=undefined
  lastUsage=undefined
  current=resolveId(result.model)
  selected=current===initial?undefined:current
  // If the previous model is no longer available, the next normal turn
  // explicitly restores the PCL default. Never pass an unknown model.
  override=!current && !!initial
  emit({type:'resumed',history:history.reverse()})
  readyProfile(result,true)
}


function side(method,params,category,target) {
  if([...sideRequests.values()].some(x=>x.category===category)||phase==='init'||closing||done)return
  const id=++seq
  const timer=setTimeout(()=>{
    if(!sideRequests.delete(id))return
    emit({type:'unavailable',category})
  },15000)
  timer.unref()
  sideRequests.set(id,{category,timer,method,target})
  if(claude)write({type:'control_request',request_id:'aux-'+id,request:{subtype:method,...params}})
  else write({id,method,params})
}
function inspect(category) {
  if(category==='sessions' && !claude)return side('thread/list',{cwd,modelProviders:['phanthy_launcher'],sourceKinds:['appServer','cli'],sortKey:'updated_at',limit:50,archived:false},'sessions')
  if(category==='context' && claude)return side('get_context_usage',{detail:'summary'},'context')
  if (category==='mcp')return claude?side('mcp_status',{},'mcp'):side('mcpServerStatus/list',{threadId:thread,limit:100},'mcp')
  if (category==='plugins'&&!claude)return side('plugin/list',{cwds:[cwd],marketplaceKinds:['local'],forceRefetch:false},'plugins')
  if (claude)return
  if(category==='models')return side('model/list',{limit:256},category)
  if(category==='skills')return side('skills/list',{cwds:[cwd],forceReload:false},category)
}
function sideResult(id,result) {
  const record=sideRequests.get(id)
  if(!record)return
  clearTimeout(record.timer)
  sideRequests.delete(id)
  const {category}=record
  if(!object(result))return emit({type:'unavailable',category})
  if(category==='sessions')return histories(result)
  if(category==='resume')return restored(result,record.target)
  if(category==='context'){
    const numbers={}
    for(const k of ['totalTokens','maxTokens','percentage'])if(Number.isFinite(result[k])&&result[k]>=0)numbers[k]=result[k]
    if(!Object.keys(numbers).length)return emit({type:'unavailable',category:'context'})
    emit({type:'context',values:numbers})
    return
  }
  if(category==='models'){
    nativeModels(result.data)
    if(override&&selectedEffort&&!asEffort(selected||initial,selectedEffort)){
      selectedEffort=entries.get(selected||initial)?.defaultEffort
      emit({type:'selectionNotice',message:selectedEffort?'原档位已不可用，下一轮使用官方目录的默认档位。':'原档位已不可用，请核对当前模型支持的思考深度。'})
    }
    return publishModels()
  }
  if(category==='skills'){
    const next=new Map(),duplicate=new Set()
    for (const row of list(result.data)) {
      if(row?.cwd!==cwd)continue
      for(const skill of list(row.skills).slice(0,512)){
        if(!skill?.enabled||!validName(skill.name)||!str(skill.path).startsWith('/')||/[\x00-\x1f]/.test(skill.path))continue
        const name=skill.name
        if(next.has(name)&&next.get(name).path!==skill.path)duplicate.add(name)
        next.set(name,{name,description:scalar(skill.shortDescription||skill.description,232),path:skill.path,source:'skill'})
      }
    }
    actions.clear()
    for(const [name,item] of next)if(!duplicate.has(name))actions.set(name,item)
    return publishCommands()
  }
  if(category==='mcp'){
    const mcp=list(claude?result.mcpServers:result.data).slice(0,100).map(m=>[
      scalar(m?.name,120),scalar(claude?m?.status:m?.runtimeStatus,42)
    ].filter(Boolean).join(' · ')).filter(Boolean)
    return emit({type:'details',mcp})
  }
  const plugins=list(result.marketplaces).flatMap(m=>list(m?.plugins)).filter(p=>p?.installed).slice(0,100).map(p=>[
    scalar(p.name,90),p.enabled?'已启用':'未启用'
  ].join(' · '))
  emit({type:'details',plugins})
}
function rejectCommand() {
  emit({type:'rejected',message:'当前程序未提供此命令，未发送。请查看 /help 或使用备用终端。'})
}
function startTurn(data) {
  if(phase!=='idle'||changing||[...sideRequests.values()].some(x=>x.category==='resume'))return rejectCommand()
  const slash=data.type==='slash'
  let value=str(data.text)
  const name=str(data.name)
  const args=str(data.args).trim()
  if(!slash){
    if(!value.trim())return
    if(/^\s*[/／]/u.test(value)&&data.literal!==true)return rejectCommand()
  }
  let skill
  if(slash){
    const command=actions.get(name)
    if(command?.source==='terminal'||!validName(name)||(!command && (claude||!['compact','review'].includes(name))))return rejectCommand()
    if(!claude && name==='compact' && args)return rejectCommand()
    if(claude)value='/'+name+(args?' '+args:'')
    else if(command){
      skill={type:'skill',name:command.name,path:command.path}
      value='$'+command.name+(args?' '+args:'')
    }
  }
  completedPreview=undefined
  phase='busy'
  if(claude)return write({type:'user',message:{role:'user',content:value},parent_tool_use_id:null,session_id:''})
  if(slash&&name==='compact')return rpc('thread/compact/start',{threadId:thread})
  if(slash&&name==='review')return rpc('review/start',{threadId:thread,delivery:'inline',
    target:args?{type:'custom',instructions:args}:{type:'uncommittedChanges'}})
  const params={threadId:thread,input:[{type:'text',text:value}]}
  if(skill)params.input.push(skill)
  if(override||selected||selectedEffort){
    const model=selected||initial
    const entry=entries.get(model)
    if(!entry || (override && selectedEffort && !entry.efforts.includes(selectedEffort))){
      phase='idle'
      return rejectCommand()
    }
    params.model=model
    if(asEffort(model,selectedEffort))params.effort=selectedEffort
    acceptedSettings=undefined
    startingTurn=model
  }
  rpc('turn/start',params)
}
function updateUsage(source,keys) {
  if(!object(source))return
  const usage={}
  for(const [key,label] of Object.entries(keys)){
    const value=source[key]
    if(Number.isSafeInteger(value)&&value>=0)usage[label]=value
  }
  if(!Object.keys(usage).length||JSON.stringify(usage)===lastUsage)return
  lastUsage=JSON.stringify(usage)
  emit({type:'usage',usage})
}


function rpc(method,params) {
  const id = ++seq
  requests.set(id,method)
  write({id,method,params})
}
// A steer belongs only to an acknowledged, ordinary Codex turn. Never
// implement an interruption by injecting a new prompt or stopping that turn.
let steerKey,steering
function finishSteer(ok,uncertain=false) {
  if(!steering)return
  clearTimeout(steering.timer)
  requests.delete(steering.id)
  emit({type:'steerResult',key:steering.key,ok,uncertain})
  steering=undefined
  if(uncertain)steerKey=undefined
}
function steer(data) {
  if(steering && data.key===steering.key)return
  const text=str(data.text)
  if(claude||phase!=='busy'||!thread||!turn||pending.size||!steerKey||
      steerKey!==data.key||!text.trim()||/^\s*[/／]/u.test(text)){
    if(validId(data.key))emit({type:'steerResult',key:scalar(data.key,48),ok:false})
    return
  }
  const id=++seq
  requests.set(id,'turn/steer')
  steering={id,key:steerKey,timer:setTimeout(()=>{
    if(steering?.id===id)finishSteer(false,true)
  },20000)}
  steering.timer.unref()
  write({id,method:'turn/steer',params:{threadId:thread,expectedTurnId:turn,input:[{type:'text',text}]}})
}
function stopTurn() {
  if (interruptSent || phase !== 'stopping') return
  if (claude) write({type:'control_request',request_id:newId(),request:{subtype:'interrupt'}})
  else if (turn) rpc('turn/interrupt',{threadId:thread,turnId:turn})
  else return
  interruptSent = true
}
function codexReply(data) {
  if(sideRequests.has(data.id))return sideResult(data.id,data.error?null:data.result)
  const method = requests.get(data.id)
  if (!method) return
  requests.delete(data.id)
  const result = data.result
  if(method==='turn/steer'){
    if(data.id===steering?.id)finishSteer(!data.error&&result?.turnId===turn,!data.error&&result?.turnId!==turn)
    return
  }
  if (data.error || !object(result)) {
    if (['turn/start','thread/compact/start','review/start'].includes(method)) {
      startingTurn=undefined
      acceptedSettings=undefined
      if(override && method==='turn/start'){
        selected=activeExplicit?current:undefined
        selectedEffort=activeEffort
        override=false
        modelState({rolledBack:true})
      }
      return idle(true)
    }
    return fail()
  }
  if (method === 'initialize') {
    const version=str(result.userAgent).match(/(?:codex[_-]?(?:cli|app[-_]server)?|codex_cli_rs)\/[0-9]+\.[0-9]+\.[0-9-]+/i)?.[0]
    if(version)wire('initialize',{userAgent:version})
    write({method:'initialized'})
    readCatalog()
    rpc('thread/start',{cwd,model:initial})
  } else if (method === 'thread/start') {
    thread = result.thread?.id
    const provider = result.modelProvider ?? result.thread?.modelProvider
    if (!validId(thread) || provider !== 'phanthy_launcher' ||
        (result.thread?.modelProvider!=null && result.thread.modelProvider!==provider)) return fail()
    ready(result)
  } else if (method === 'turn/start'||method==='review/start') {
    if (!validId(result.turn?.id) || (turn && turn!==result.turn.id)) return fail()
    if(startingTurn){
      current=startingTurn
      startingTurn=undefined
      activeExplicit=!!selected
      if(acceptedSettings)selectedEffort=acceptedSettings.effort
      acceptedSettings=undefined
      activeEffort=selectedEffort
      override=false
      modelState({committed:true})
    }
    turn = result.turn.id
    if(method==='turn/start'&&phase==='busy'){
      steerKey=newId()
      emit({type:'steerReady',key:steerKey})
    }
    stopTurn()
  }
}
function codexRequest({id,method,params:p}) {
  const reply = result => write({id,result})
  const reject = () => write({id,error:{code:-32601,message:'Unsupported request'}})
  if (phase !== 'busy' || !thread || p?.threadId !== thread ||
      (turn && p.turnId && p.turnId!==turn)) return reject()
  if (method === 'item/tool/requestUserInput') return ask(id,p.questions,rows=>{
    reply({answers: rows ? Object.fromEntries(rows.map((answers,i)=>[p.questions[i].id,{answers}])) : {}})
  })
  if (method === 'item/permissions/requestApproval' && object(p.permissions)) {
    return approve(id,'本轮允许以下权限？',JSON.stringify(p.permissions,null,2),
      ok=>reply({permissions:ok ? p.permissions : {},scope:'turn'}),'turn')
  }
  if (method === 'item/fileChange/requestApproval' || method === 'item/commandExecution/requestApproval') {
    const files = method === 'item/fileChange/requestApproval'
    const meta = tools.get(p.itemId)?.extra
    const title = files ? '允许修改文件？' : p.networkApprovalContext ? '允许网络访问？' : '允许执行命令？'
    const lines = [p.reason,p.cwd,files ? p.grantRoot : p.command,
      files ? meta?.paths : p.command ? '' : meta?.command,
      p.networkApprovalContext && JSON.stringify(p.networkApprovalContext),
      p.additionalPermissions && JSON.stringify(p.additionalPermissions)].filter(v=>str(v)).join('\n')
    if (!lines || (Array.isArray(p.availableDecisions) && !p.availableDecisions.includes('accept'))) return reply({decision:'decline'})
    return approve(id,title,lines,ok=>reply({decision:ok?'accept':'decline'}))
  }
  if (method === 'mcpServer/elicitation/request') return reply({action:'decline',content:null})
  reject()
}
function codexEvent(data) {
  if (Object.hasOwn(data,'id')) return data.method ? codexRequest(data) : codexReply(data)
  const p=data.params, method=data.method
  if(method==='skills/changed'&&thread)return inspect('skills')
  if(thread&&p?.threadId===thread&&method==='thread/settings/updated'){
    const config=p.threadSettings
    if(config?.modelProvider && config.modelProvider!=='phanthy_launcher')return fail()
    // The native notification can precede the turn/start response. Keep a
    // matching update tentative until the turn succeeds. An older thread or
    // a rejected turn must not overwrite the last confirmed selection.
    if(config && override && startingTurn && resolveId(config.model)===startingTurn &&
        (Object.hasOwn(config,'effort')||Object.hasOwn(config,'reasoningEffort'))){
      acceptedSettings={effort:asEffort(startingTurn,config.effort??config.reasoningEffort)}
      return
    }
    if(config&&!override){
      const model=resolveId(config.model)
      if(config.model!=null&&!model)return
      const changed=model && model!==current
      if(changed){
        current=model
        activeExplicit=current!==initial
        selected=activeExplicit?current:undefined
      }
      if(changed||Object.hasOwn(config,'effort')||Object.hasOwn(config,'reasoningEffort')){
        const level=config.effort??config.reasoningEffort
        activeEffort=selectedEffort=levels.has(level)?level:undefined
      }
      modelState({nativeUpdate:true})
    }
    return
  }
  if(phase==='init'&&(method==='warning'||method==='configWarning'))return publicLine(p?.message||p?.summary,'app-server')
  if(thread&&p?.threadId===thread&&method==='thread/tokenUsage/updated'){
    const counts=p.tokenUsage?.last
    if(object(counts))updateUsage({...counts,window:p.tokenUsage?.modelContextWindow},
      {inputTokens:'input',outputTokens:'output',reasoningOutputTokens:'reasoning',cachedInputTokens:'cached',totalTokens:'total',window:'window'})
    return
  }
  if (phase === 'init' || phase === 'idle' || p?.threadId !== thread) return
  if (method === 'turn/started' && validId(p.turn?.id) && !turn) {
    turn=p.turn.id
    return stopTurn()
  }
  if (turn && (p.turnId || p.turn?.id) && turn!==(p.turnId || p.turn?.id)) return
  if (method === 'turn/completed') return idle(p.turn?.status === 'failed')
  if (method === 'serverRequest/resolved') return forget(p.requestId)
  if (phase !== 'busy') return
  if (method==='turn/diff/updated'&&typeof p.diff==='string')return emit({type:'diff',text:clean(p.diff,64000)})
  if (method==='item/plan/delta')return text(p.itemId,p.delta,true)
  if (method === 'item/agentMessage/delta') return text(p.itemId,p.delta,true)
  if (method !== 'item/started' && method !== 'item/completed') return
  const i = p.item
  if (!validId(i?.id)) return
  if (i.type==='plan'||i.type==='agentMessage')return text(i.id,i.text)
  if (i.type==='exitedReviewMode'&&method==='item/completed')return text(i.id,i.review)
  if (i.type==='contextCompaction'&&method==='item/completed')return text(i.id,'上下文已压缩。')
  const title = ({commandExecution:'执行命令', fileChange:'修改文件',webSearch:'网页搜索',
    mcpToolCall:'MCP 工具',collabAgentToolCall:'子代理',dynamicToolCall:'调用工具'})[i.type]
  if (typeof title !== 'string') return
  const paths = Array.isArray(i.changes) ? i.changes.map(c=>str(c?.path)).join('\n') : ''
  tool(i.id,title,method === 'item/started'?'running':
    ['failed','declined','cancelled'].includes(i.status)?'error':'completed',{command:i.command,paths})
}
// Local UI reconciliation only. No new CLI, prompt, permission reply, or
// server-side operation is started when Android resumes the activity.
function syncProgress(data){
  if(!Number.isSafeInteger(data.seq)||data.seq<1)return
  modelState({snapshot:data.seq})
  emit({type:'sync',seq:data.seq,phase,changing:!!changing,steerKey,
    resuming:[...sideRequests.values()].some(v=>v.category==='resume'),
    pending:[...pending.keys()]})
  if(phase==='idle'&&completedPreview)emit({...completedPreview,snapshot:data.seq})
  if(phase!=='busy'&&phase!=='stopping')return
  for(const req of pending.values())if(req.event)emit({...req.event,snapshot:data.seq})
  for(const row of tools.values())if(row.status==='running')
    emit({type:'tool',id:row.id,title:row.title,status:row.status,snapshot:data.seq})
  const latest=Array.from(texts.values()).at(-1)
  if(latest?.text)emit({type:'text',id:latest.id,text:clean(latest.text),snapshot:data.seq})
}
function command(data) {
  if(data.type==='sync')return syncProgress(data)
  if (data.type === 'stop' && phase === 'busy') {
    phase = 'stopping'
    pending.clear()
    timeout(20000)
    return stopTurn()
  }
  if (data.type==='approval' || data.type==='answer') return respond(data)
  if(data.type==='steer')return steer(data)
  if(data.type==='resume')return resumeThread(data.key)
  if(data.type==='inspect')return inspect(data.category)
  if(data.type==='setModel')return setModel(data)
  if(data.type==='send'||data.type==='slash')return startTurn(data)
}

function start(dir) {
  if (!['claude','codex'].includes(agent) || process.argv.length!==3 || !/^\d+\.\d+\.\d+$/.test(process.argv[2])) return finish('F agent')
  if (!dir.startsWith('/') || /[\x00-\x1f\x7f]/.test(dir)) return finish('F directory')
  try { if (!fs.statSync(dir).isDirectory()) return finish('F directory') }
  catch { return finish('F directory') }
  cwd=dir
  const bin = '/root/.local/share/pocket-cli/'+agent+'/bin'
  try {
    fs.accessSync(bin+'/'+agent,fs.constants.X_OK)
    fs.accessSync(pcl,fs.constants.X_OK)
  } catch { return finish('F missing') }
  const env={...process.env,PATH:bin+':'+process.env.PATH}
  probe=execFile(pcl,['status'],{cwd,env,encoding:'utf8',timeout:30000,killSignal:'SIGKILL',maxBuffer:32768},(err,out)=>{
    probe=null
    if (done || closing) return
    if (err) return finish('F status')
    if (!/^登录状态: 已登录\s*$/m.test(out)) return finish('F login')
    const args=claude ? ['claude','-p','--input-format','stream-json','--output-format','stream-json',
      '--verbose','--permission-prompt-tool','stdio','--include-partial-messages'] : ['codex','app-server']
    child=spawn(pcl,args,{cwd,env,detached:true,stdio:['pipe','pipe','pipe']})
    child.on('error',fail)
    child.stdin.on('error',fail)
    child.stdout.on('error',fail)
    child.once('close',code=>finish(!opened?'F pty':closing?'X 130':'X '+(Number.isInteger(code)&&code>=0&&code<1000?code:1)))
    child.stderr.on('error',()=>{})
    const stderr=createInterface({input:child.stderr,terminal:false,crlfDelay:Infinity})
    stderr.on('line',line=>publicLine(line,'stderr'))
    lines=createInterface({input:child.stdout,terminal:false,crlfDelay:Infinity})
    lines.on('line',line=>{
      if (!opened || closing || done || line.length>8*1024*1024) return
      let data
      try { data=JSON.parse(line) } catch { return publicLine(line) }
      if (object(data)) (claude ? claudeEvent : codexEvent)(data)
    })
    child.once('spawn',()=>{
      if (closing || done) return
      opened=true
      process.stdout.write('READY\n')
      const statusLine=out.split(/\r?\n/).find(s=>/^登录状态: 已登录\s*$/.test(s))
      if(statusLine)publicLine(statusLine,'pcl status')
      const pathLine=out.split(/\r?\n/).find(s=>s===agent+': '+bin+'/'+agent)
      if(pathLine)publicLine(pathLine,'pcl status')
      timeout(90000)
      if (claude) write({type:'control_request',request_id:'pocket-init',request:{subtype:'initialize'}})
      else rpc('initialize',{clientInfo:{name:'phanthy_pocket',version:process.argv[2]}})
    })
  })
}
input.on('line',line=>{
  if (closing || done) return
  if (!cwd) {
    const init=/^I ([1-9]\d{0,3}) ([1-9]\d{0,3}) ([A-Za-z0-9+/=]{1,16384})$/.exec(line)
    if (!init || +init[1]>1000 || +init[2]>1000) return finish('F input')
    return start(Buffer.from(init[3],'base64').toString('utf8'))
  }
  if (!opened || !line.startsWith('W ') || line.length>1048578) return
  let data
  try { data=JSON.parse(Buffer.from(line.slice(2),'base64').toString('utf8')) } catch { return }
  if (object(data)) command(data)
})
input.once('close',close)
process.stdin.on('error',close)
process.stdout.on('error',()=>{signal('SIGKILL');process.exit(1)})
process.on('uncaughtException',()=>{signal('SIGKILL');finish(opened?'X 1':'F pty')})
for (const sig of ['SIGINT','SIGTERM','SIGHUP']) process.on(sig,close)

