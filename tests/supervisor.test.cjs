// No real command is run. The mock child records only the launcher contract.
const {test} = require('node:test')
const assert = require('node:assert/strict')
const {EventEmitter} = require('node:events')
const fs = require('node:fs')
const vm = require('node:vm')
const path = require('node:path')
const src=fs.readFileSync(path.join(__dirname,'../shared/pcl-variants.cjs'),'utf8')+'\n'+fs.readFileSync(path.join(__dirname,'../supervisor.cjs'),'utf8')
function run(mode,port='52475',io=undefined){
    const lines=new EventEmitter(), proc=new EventEmitter(), child=new EventEmitter()
    const calls=[], written=[], signals=[], exited=[]
    const stdin=Object.assign(new EventEmitter(),{writable:true, write:x=>written.push(x), end(){this.writable=false}})
    Object.assign(child,{pid:172,exitCode:null,signalCode:null,stdin})
    const libs={'node:fs':io,'node:child_process':{spawn(...args){calls.push(args);return child}},'node:readline':{createInterface:()=>lines}}
    Object.assign(proc,{argv:['node',mode,port],env:{HOME:'/root'},kill:(...a)=>signals.push(a),exit:(code)=>{exited.push(code);throw new Error('exit '+code)}})
    vm.runInNewContext(src,{module:{exports:{}},require:key=>libs[key],process:proc,setTimeout:()=>({unref(){}})})
    return {calls,written,signals,exited,lines,child,proc}
}
for (const name of ['codeo']) test(name+' is launched by unmodified PCL only',()=>{
    const {calls,lines,written,signals}=run(name)
    const secret='ab'.repeat(12)
    lines.emit('line',secret)
    assert.equal(calls.length,1)
    const [exe,argv,opt]=calls[0]
    assert.equal(exe,'/opt/pcl/node_modules/.bin/pcl')
    const key='PHANTHY_CODEO_'
    assert.deepEqual(Array.from(argv),['phanthy-codeo','serve','--hostname','127.0.0.1','--port','52475','--no-mdns'])
    assert.equal(opt.env[key+'SERVER_PASSWORD'],secret)
    assert(!Object.keys(opt.env).some(x=>/TOKEN|API_KEY|CONFIG_CONTENT|BASE_URL/.test(x)))
    assert.equal(opt.env[key+'SERVER_USERNAME'],argv[0])
    lines.emit('line','opaque-input')
    assert.deepEqual(written,['opaque-input\n'])
    lines.emit('close');assert.deepEqual(signals,[[-172,'SIGINT']])
})
for(const name of ['login','logout','status','models'])test(name+' passes no extra arguments',()=>{
    const {lines,calls}=run(name)
    lines.emit('line','')
    assert.deepEqual(Array.from(calls[0][1]),[name])
})
test('no custom command or remote URL accepted',()=>{
    for(const [name,port,password] of [['eval','54321',''],['serve','52475','ab'.repeat(12)],['codeo','65536','ab'.repeat(12)],['codeo','https://host','ab'.repeat(12)],['serve','49153','']]){
        const {lines,calls}=run(name,port)
        assert.throws(()=>lines.emit('line',password),/exit 64/)
        assert.equal(calls.length,0)
    }
})

test('only codeo gets a temporary variants file with a valid local catalog',()=>{
  const log=[]
  const fs={
    lstatSync(path){log.push(path);return {isFile:()=>true,size:200}},
    readFileSync(path){return JSON.stringify({catalog:{models:[{id:'glm-5.4',capabilities:{reasoning_efforts:['high']}}]}})},
    mkdtempSync(prefix){return prefix+'test'},
    writeFileSync(file,data,opts){log.push(file,JSON.parse(data),opts.mode,opts.flag)},
    unlinkSync(file){log.push('unlink '+file)},rmdirSync(file){log.push('rmdir '+file)}
  }
  const {calls,lines,proc}=run('codeo','51515',fs)
  lines.emit('line','ab'.repeat(12))
  assert.equal(calls[0][2].env.PHANTHY_CODEO_CONFIG,'/tmp/phanthy-pocket-test/variants.json')
  assert.equal(calls[0][2].env.PHANTHY_CODEO_CONFIG_CONTENT,undefined)
  proc.emit('exit',0)
  assert.deepEqual(log,['/root/.phanthy-code-launcher/models.json','/tmp/phanthy-pocket-test/variants.json',
    {provider:{phanthy_launcher_compatible:{models:{'glm-5.4':{variants:{high:{reasoningEffort:'high'}}}}}}},
    0o600,'wx','unlink /tmp/phanthy-pocket-test/variants.json','rmdir /tmp/phanthy-pocket-test'])
  for(const op of ['status','login','models','logout']){
    const instance=run(op,'51515',fs)
    instance.lines.emit('line','')
    assert.equal(instance.calls[0][2].env.PHANTHY_CODEO_CONFIG,undefined)
  }
  assert.equal(log.length,7)
})
