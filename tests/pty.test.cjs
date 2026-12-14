// Exercise the private pipe with fixtures. No programs, npm, or credentials.
const assert = require('node:assert/strict')
const {test} = require('node:test')
const {EventEmitter} = require('node:events')
const vm = require('node:vm')
const {readFileSync} = require('node:fs')
const {join} = require('node:path')
const source=readFileSync(join(__dirname,'../cli/pty.cjs'),'utf8')
const pcl='/opt/pcl/node_modules/.bin/pcl'
function pipe(agent,logged=true) {
  const input=new EventEmitter(), stdout=new EventEmitter()
  const mock={log:[],writes:[],size:[],signals:[],output:[]}
  input.close=()=>input.emit('close')
  stdout.write=(chunk,cb)=>{mock.output.push(chunk.trim());if(cb)cb();return true}
  const proc=Object.assign(new EventEmitter(), {
    argv:['node',agent],stdin:new EventEmitter(),stdout,env:{PATH:'/usr/bin'},
    exit:()=>{},kill:(pid,signal)=>mock.signals.push([pid,signal])
  })
  const libs={
    'node:fs':{statSync:()=>({isDirectory:()=>true}),accessSync:()=>{},constants:{X_OK:1}},
    'node:readline':{createInterface:()=>input},
    'node:child_process':{execFile(file,args,options,callback){
      mock.log.push([file,...args])
      queueMicrotask(()=>callback(null,logged?'登录状态: 已登录\n':'登录状态: 未登录\n'))
      return {kill(){}}
    }},
    '/opt/pcl/codeo/node_modules/@lydell/node-pty':{spawn(file,args,options){
      mock.log.push([file,...args]);mock.options=options
      return {pid:51,onData:fn=>mock.data=fn,onExit:fn=>mock.exit=fn,
        write:s=>mock.writes.push(s),resize:(x,y)=>mock.size.push([x,y])}
    }}
  }
  vm.runInNewContext(source,{process:proc,require:key=>libs[key],Buffer,setTimeout:()=>({unref(){}})})
  mock.send=line=>input.emit('line',line)
  mock.stop=()=>input.close()
  return mock
}
const b64=str=>Buffer.from(str).toString('base64')
for (const name of ['claude','codex']) {
  test(name+' calls PCL, keeps the working directory and relays UTF-8 plus resize',async()=>{
    const mock=pipe(name), dir='/root/workspace/示例 1'
    mock.send('I 70 30 '+b64(dir));await Promise.resolve()
    assert.deepEqual(mock.log,[[pcl,'status'],[pcl,name]])
    assert.equal(mock.options.cwd,dir)
    assert.equal(mock.options.env.PATH,'/root/.local/share/pocket-cli/'+name+'/bin:/usr/bin')
    mock.send('R 50 20');mock.send('W '+b64('中文\r'))
    assert.deepEqual(mock.size,[[50,20]]);assert.deepEqual(mock.writes,['中文\r'])
    mock.data('测试');mock.stop()
    assert.deepEqual(mock.signals,[[-51,'SIGHUP']])
    mock.exit({exitCode:0})
    assert.deepEqual(mock.output,['READY','D '+b64('测试'),'X 0'])
  })
  test(name+' stops before launch when PCL is signed out',async()=>{
    const m=pipe(name,false);m.send('I 60 20 '+b64('/root'));await Promise.resolve()
    assert.deepEqual(m.log,[[pcl,'status']]);assert.deepEqual(m.output,['F login'])
  })
}
test('standalone OpenCode and arbitrary arguments rejected',()=>{
  for(const name of ['opencode','codex --version','bash']){
    const m=pipe(name);m.send('I 60 20 '+b64('/root'))
    assert.deepEqual(m.output,['F agent']);assert.equal(m.log.length,0)
  }
})

test('History picker only runs a fixed official Claude resume command, with the same directory',async()=>{
  const m=pipe('claude'),dir='/root/workspace/项目'
  m.send('H 60 20 '+b64(dir));await Promise.resolve()
  assert.deepEqual(m.log,[[pcl,'status'],[pcl,'claude','--resume']])
  assert.equal(m.options.cwd,dir)
  m.stop()
  for(const [agent,suffix] of [['codex',''],['claude',' --extra']]){
    const fail=pipe(agent)
    fail.send('H 60 20 '+b64(dir)+suffix)
    await Promise.resolve()
    assert.deepEqual(fail.log,[])
    assert.deepEqual(fail.output,['F input'])
  }
})

