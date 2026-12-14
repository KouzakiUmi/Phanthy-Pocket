const test = require('node:test')
const assert = require('node:assert/strict')
const {codeoVariants} = require('../shared/pcl-variants.cjs')
const entry=(id,...levels)=>({id,capabilities:{reasoning_efforts:levels},options:{credentials:'private-data'}})
test('only official catalog efforts for each PCL model family',()=>{
  const config=codeoVariants([entry('Phai-A1','low','high','max'),entry('Phana-5.5o','low','high'),
    entry('Phano-6.2s','xhigh'),entry('Phanthy-ultra','high'),entry('deepseek-v4.1-flash-1017','none','high')])
  const {provider:p}=config
  assert.deepEqual(Object.keys(config),['provider'])
  const variants=(sdk,id)=>p['phanthy_launcher_'+sdk].models[id].variants
  assert.deepEqual(Object.keys(variants('compatible','Phai-A1')),['low','high','max'])
  assert.deepEqual(variants('anthropic','Phana-5.5o').high,{thinking:{type:'adaptive'},effort:'high'})
  assert.deepEqual(variants('openai','Phano-6.2s').xhigh,{reasoningEffort:'xhigh',reasoningSummary:'auto',include:['reasoning.encrypted_content']})
  assert.deepEqual(variants('anthropic','Phanthy-ultra').high,{thinking:{type:'adaptive'},effort:'high'})
  assert.deepEqual(variants('compatible','deepseek-v4.1-flash-1017').none,{reasoningEffort:'none'})
  assert(!/private-data|headers|credentials|baseURL|apiKey|permission|disabled|default/.test(JSON.stringify(config)))
})
test('malformed, disabled and undeclared efforts never generate a configuration',()=>{
  for(const value of [null,{},undefined,[],[null,{id:'no-metadata'},entry('a','none:yes','all','undefined',null)],
      [entry('__proto__','low'),entry('constructor','high'),entry('x{env:secret}','high'),entry('a/../b','max')]]) {
    assert.equal(codeoVariants(value),undefined)
  }
})

