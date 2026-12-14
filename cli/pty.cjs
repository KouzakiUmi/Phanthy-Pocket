// One private pipe per Activity. No shell, socket, file logging or saved terminal history.
// I (new) or H (Claude history picker) cols rows base64(cwd), W base64(input), R cols rows. Closing stdin stops the PTY.
// READY, D base64(output), X status and F category are the only stdout frames.
'use strict'
const fs = require('node:fs')
const { execFile } = require('node:child_process')
const { createInterface } = require('node:readline')
const agent = process.argv[1]
const pcl = '/opt/pcl/node_modules/.bin/pcl'
const modulePath = '/opt/pcl/codeo/node_modules/@lydell/node-pty'
let pty, probe, initialized = false, stopping = false, done = false
const input = createInterface({ input: process.stdin, terminal: false, crlfDelay: Infinity })

function finish(frame) {
  if (done) return
  done = true
  input.close()
  process.stdout.write(frame + '\n', () => process.exit(0))
}

function signal(name) {
  // forkpty gives the launcher its own session. Include the actual agent and
  // tools in that foreground process group, not the Android process group.
  if (!pty || !Number.isInteger(pty.pid) || pty.pid < 2) return
  try { process.kill(-pty.pid, name) }
  catch { try { pty.kill(name) } catch {} }
}

function stop() {
  if (done || stopping) return
  stopping = true
  if (probe) { try { probe.kill('SIGTERM') } catch {} }
  if (!pty) return finish('X 130')
  signal('SIGHUP')
  setTimeout(() => { if (!done) signal('SIGTERM') }, 900).unref()
  setTimeout(() => { if (!done) signal('SIGKILL') }, 2300).unref()
  setTimeout(() => { if (!done) process.exit(130) }, 3200).unref()
}

const dimension = value => /^[1-9]\d{0,3}$/.test(value) && +value <= 1000

function start(cols, rows, cwd, history) {
  if (agent !== 'claude' && agent !== 'codex') return finish('F agent')
  if (!cwd.startsWith('/') || /[\u0000-\u001f\u007f]/.test(cwd)) return finish('F directory')
  try { if (!fs.statSync(cwd).isDirectory()) return finish('F directory') }
  catch { return finish('F directory') }
  const bin = '/root/.local/share/pocket-cli/' + agent + '/bin'
  try {
    fs.accessSync(bin + '/' + agent, fs.constants.X_OK)
    fs.accessSync(pcl, fs.constants.X_OK)
  } catch { return finish('F missing') }
  const env = { ...process.env, PATH: bin + ':' + process.env.PATH,
    TERM: 'xterm-256color', COLORTERM: 'truecolor' }
  // Let the original PCL check its own login state. Do not read or forward
  // credential files, status output, or launch a browser from this helper.
  probe = execFile(pcl, ['status'], {
    cwd, env, encoding: 'utf8', timeout: 30000, killSignal: 'SIGKILL', maxBuffer: 32768
  }, (error, output) => {
    probe = null
    if (done || stopping) return
    if (error) return finish('F status')
    if (!/^登录状态: 已登录\s*$/m.test(output)) return finish('F login')
    try {
      const nodePty = require(modulePath)
      pty = nodePty.spawn(pcl, history ? ['claude','--resume'] : [agent], { name: env.TERM, cwd, cols, rows, env, encoding: 'utf8' })
      pty.onData(text => {
        if (!done && !stopping && text &&
            !process.stdout.write('D ' + Buffer.from(text, 'utf8').toString('base64') + '\n')) {
          pty.pause()
        }
      })
      process.stdout.on('drain', () => { if (!done && !stopping) pty.resume() })
      pty.onExit(({ exitCode, signal }) => {
        const status = signal ? 128 + signal : exitCode
        finish('X ' + (Number.isInteger(status) && status >= 0 && status <= 255 ? status : 1))
      })
      process.stdout.write('READY\n')
    } catch {
      if (pty) signal('SIGKILL')
      finish('F pty')
    }
  })
}

input.on('line', line => {
  if (done || stopping) return
  const [cmd, a, b, c, extra] = line.split(' ')
  if (!initialized) {
    if ((cmd !== 'I' && !(cmd === 'H' && agent === 'claude')) || !dimension(a) || !dimension(b) || !c || c.length > 16384 || extra !== undefined)
      return finish('F input')
    initialized = true
    start(+a, +b, Buffer.from(c, 'base64').toString('utf8'), cmd === 'H')
    return
  }
  if (!pty) return
  if (cmd === 'W' && a && b === undefined && a.length <= 1048576) {
    pty.write(Buffer.from(a, 'base64').toString('utf8'))
  } else if (cmd === 'R' && dimension(a) && dimension(b) && c === undefined) {
    pty.resize(+a, +b)
  }
})
input.once('close', stop)
process.stdin.on('error', stop)
process.stdout.on('error', () => { signal('SIGKILL'); process.exit(1) })
for (const sig of ['SIGHUP', 'SIGINT', 'SIGTERM']) process.on(sig, stop)
process.on('uncaughtException', () => {
  signal('SIGKILL')
  finish(pty ? 'X 1' : 'F pty')
})
