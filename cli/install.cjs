// /opt/node/bin/node -e <contents> claude|codex
// Only the requested platform package is fetched. No npm scripts or agent
// processes are run here. The outer PCL launch remains a separate user action.
'use strict'

const fs = require('node:fs')
const path = require('node:path')
const https = require('node:https')
const crypto = require('node:crypto')
const { spawnSync } = require('node:child_process')
const { pipeline } = require('node:stream/promises')

const root = '/root/.local/share/pocket-cli'
const platform = 'aarch64-unknown-linux-musl'
// Pinned from the Linux ARM64 optional dependency of each official CLI.
const packages = new Map([
  ['claude', {
    name: '@anthropic-ai/claude-code-linux-arm64',
    version: '2.1.346',
    tarball: '/@anthropic-ai/claude-code-linux-arm64/-/claude-code-linux-arm64-2.1.346.tgz',
    bytes: 159358979,
    binaryBytes: 327739136,
    sha512: 'iQs5/P0ZcPgI3pkT8wN3m1eQFGrIO9YotOAGJic7Zsx5YNJzMxi2oBroNsj1SJgcY7f2nyQeDj5T/qaYw+lYcA==',
  }],
  ['codex', {
    name: '@openai/codex',
    version: '0.177.4-linux-arm64',
    tarball: '/@openai/codex/-/codex-0.177.4-linux-arm64.tgz',
    bytes: 158903045,
    binaryBytes: 296758304,
    sha512: 'vjnkpPe0ZsQRgJSin3gjQ7pxkwXwjNKl6JCVna1aATurelz76ezktRGvjhkZY+T8GK/bGsjFiBgVAtOXt1nM1Q==',
  }],
])

function check(ok) {
  if (!ok) throw new Error('invalid component')
}

async function download(pin, archive) {
  // No persisted credentials or .npmrc, no redirects or alternative hosts.
  const response = await new Promise((resolve, reject) => {
    const request = https.get({
      hostname: 'registry.npmjs.org', port: 443, path: pin.tarball,
      agent: false, rejectUnauthorized: true,
      headers: { 'Accept-Encoding': 'identity' },
      signal: AbortSignal.timeout(15 * 60 * 1000),
    }, resolve)
    request.setTimeout(60000, () => request.destroy(new Error('timeout')))
    request.on('error', reject)
  })
  const length = response.headers['content-length']
  if (response.statusCode !== 200 || (length != null && Number(length) !== pin.bytes)) {
    response.destroy()
    throw new Error('unexpected registry reply')
  }
  const sha = crypto.createHash('sha512')
  let size = 0
  await pipeline(response, async function* (source) {
    for await (const chunk of source) {
      size += chunk.length
      check(size <= pin.bytes)
      sha.update(chunk)
      yield chunk
    }
  }, fs.createWriteStream(archive, { flags: 'wx', mode: 0o600 }))
  check(size === pin.bytes && sha.digest('base64') === pin.sha512)
}

function regular(file) {
  const st = fs.lstatSync(file)
  check(st.isFile())
  return st
}

function arm64(file, bytes) {
  const st = regular(file)
  check(st.size === bytes && (st.mode & 0o7777) === 0o755)
  const fd = fs.openSync(file, 'r')
  try {
    const hdr = Buffer.alloc(20)
    check(fs.readSync(fd, hdr, 0, hdr.length, 0) === hdr.length &&
          hdr.subarray(0, 6).toString('hex') === '7f454c460201' &&
          hdr.readUInt16LE(18) === 183)
  } finally {
    fs.closeSync(fd)
  }
}

function verify(dir, agent, pin) {
  check(fs.lstatSync(dir).isDirectory())
  check(fs.lstatSync(path.join(dir, 'bin')).isDirectory())
  const manifest = path.join(dir, 'package.json')
  check(regular(manifest).size < 65536)
  const pkg = JSON.parse(fs.readFileSync(manifest, 'utf8'))
  check(pkg.name === pin.name && pkg.version === pin.version)
  arm64(path.join(dir, 'bin', agent), pin.binaryBytes)
  if (agent === 'codex') {
    const resources = path.join(dir, 'codex-resources')
    check(fs.lstatSync(resources).isDirectory())
    arm64(path.join(resources, 'bwrap'), 529304)
  }
}

function unpack(temp, archive, agent, pin) {
  // The distribution is hash-checked before invoking Ubuntu's own tar.
  const child = spawnSync('/usr/bin/tar',
    ['-xzf', archive, '--no-same-owner', '--same-permissions', '-C', temp],
    { stdio: 'ignore', env: { PATH: '/usr/bin:/bin', LANG: 'C', TMPDIR: temp } })
  check(child.status === 0)
  const release = path.join(temp, 'package')
  check(fs.lstatSync(release).isDirectory())
  if (agent === 'claude') {
    fs.mkdirSync(path.join(release, 'bin'), {mode: 0o755})
    fs.renameSync(path.join(release, 'claude'), path.join(release, 'bin', 'claude'))
  } else {
    // Preserve every sibling of bin, e.g. bwrap and any bundled search tools.
    const vendor = path.join(release, 'vendor', platform)
    check(fs.lstatSync(vendor).isDirectory())
    for (const name of fs.readdirSync(vendor)) {
      const dest = path.join(release, name)
      check(!fs.existsSync(dest))
      fs.renameSync(path.join(vendor, name), dest)
    }
    fs.chmodSync(path.join(release, 'codex-resources', 'bwrap'), 0o755)
  }
  fs.chmodSync(path.join(release, 'bin', agent), 0o755)
  verify(release, agent, pin)
  return release
}

async function main() {
  const agent = process.argv[1]
  const pin = packages.get(agent)
  if (!pin || process.argv.length !== 2) return 2
  if (process.platform !== 'linux' || process.arch !== 'arm64') return 3
  process.umask(0o077)
  const dest = path.join(root, agent)
  for (const folder of ['/root/.local', '/root/.local/share', root]) {
    if (!fs.existsSync(folder)) fs.mkdirSync(folder, {recursive: true, mode: 0o700})
    check(fs.lstatSync(folder).isDirectory())
  }
  if (fs.existsSync(dest)) {
    verify(dest, agent, pin)
    return 0
  }
  const temp = fs.mkdtempSync(path.join(root, '.' + agent + '-'))
  try {
    const archive = path.join(temp, 'native.tgz')
    await download(pin, archive)
    const release = unpack(temp, archive, agent, pin)
    // Publish a complete directory only. A concurrent successful installation
    // is also a success, but an unknown existing directory is never erased.
    try {
      fs.renameSync(release, dest)
    } catch (error) {
      if (error.code !== 'EEXIST' && error.code !== 'ENOTEMPTY') throw error
    }
    verify(dest, agent, pin)
    return 0
  } finally {
    fs.rmSync(temp, {recursive: true, force: true})
  }
}

main().then(code => { process.exitCode = code }, () => { process.exitCode = 1 })
