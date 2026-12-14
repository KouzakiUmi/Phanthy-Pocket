// Only --version in an empty working directory. No PCL login, service or model queries.
const {spawnSync} = require('node:child_process')
const fs = require('node:fs')
const cwd = fs.mkdtempSync('/tmp/pocket-check-')
const env = {...process.env,HOME:cwd,XDG_CONFIG_HOME:cwd+'/.config',XDG_DATA_HOME:cwd+'/.local/share'}
console.log('CHECK uid',process.getuid())
console.log('CHECK node',process.versions.node)
try {
  for (const [label,bin] of [['bun','bun'],['codeo','phanthy-codeo']]) {
    const x=spawnSync(bin,['--version'],{cwd,env,timeout:18000,killSignal:'SIGKILL',encoding:'utf8',maxBuffer:131072})
    const result=x.error?.code || x.signal || (x.status===0 ? ((x.stdout||'').trim().match(/^\d+\.\d+\.\d+$/)?.[0]||'OTHER') : 'FAIL'+x.status)
    console.log('CHECK',label,result)
  }
} finally {
  fs.rmSync(cwd,{recursive:true,force:true})
}
