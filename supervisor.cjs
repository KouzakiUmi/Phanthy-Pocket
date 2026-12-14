// Private stdio only. The first line sets the local UI password, then stdin
// is a transparent pipe to the official CLI. EOF means the app has gone away.
const { spawn } = require('node:child_process')
const rl = require('node:readline').createInterface({ input: process.stdin, crlfDelay: Infinity })
const mode = process.argv[1]
const port = process.argv[2]
let child, stopping = false
// The Codeo file has lower precedence than project settings and PCL's
// own CONFIG_CONTENT. No proxy settings or CLI arguments are replaced.
function configureChoices(env) {
  if (env.PHANTHY_CODEO_CONFIG) return
  let fs, dir
  function cleanup() {
    if(!dir)return
    try{fs.unlinkSync(dir+'/variants.json')}catch{}
    try{fs.rmdirSync(dir)}catch{}
    dir=undefined
  }
  try {
    fs=require('node:fs')
    const config=catalogOptions('/root/.phanthy-code-launcher/models.json')
    if(!config)return
    dir=fs.mkdtempSync('/tmp/phanthy-pocket-')
    const file=dir+'/variants.json'
    fs.writeFileSync(file,JSON.stringify(config),{mode:0o600,flag:'wx'})
    process.once('exit',cleanup)
    env.PHANTHY_CODEO_CONFIG=file
  }catch{cleanup()} // On a cold cache, PCL fetches its catalog normally.
}
function signal(sig) {
  if (!child?.pid || child.exitCode !== null || child.signalCode !== null) return
  try { process.kill(-child.pid, sig) } catch (e) { if (e.code !== 'ESRCH') throw e }
}
rl.on('line', line => {
  if (child) {
    if (!stopping && child.stdin.writable) child.stdin.write(line + '\n')
    return
  }
  const env = { ...process.env }
  let args
  if (mode === 'codeo' && /^[1-9][0-9]{4}$/.test(port) && +port <= 65535 && /^[a-f0-9]{24}$/.test(line)) {
    const agent = 'phanthy-codeo'
    const key = 'PHANTHY_CODEO_'
    env[key+'SERVER_PASSWORD'] = line
    env[key+'SERVER_USERNAME'] = agent
    env[key+'DISABLE_AUTOUPDATE'] = '1'
    configureChoices(env)
    args = [agent, 'serve', '--hostname', '127.0.0.1', '--port', port, '--no-mdns']
  } else if (['login','status','logout','models'].includes(mode) && !line) {
    args = [mode]
  } else process.exit(64)
  child = spawn('/opt/pcl/node_modules/.bin/pcl', args, {
    stdio: ['pipe', 'inherit', 'inherit'], detached: true, env
  })
  child.stdin.on('error', () => {})
  child.on('error', () => process.exit(126))
  child.on('exit', (code, sig) => process.exit(code ?? (sig ? 130 : 1)))
})
function stop() {
  if (stopping) return
  stopping = true
  if (!child) process.exit(0)
  child.stdin.end()
  signal('SIGINT')
  setTimeout(() => signal('SIGTERM'), 3500).unref()
  setTimeout(() => signal('SIGKILL'), 7500).unref()
}
rl.on('close', stop)
process.on('SIGTERM', stop)
