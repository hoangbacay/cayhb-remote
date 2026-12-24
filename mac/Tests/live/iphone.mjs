// Fingers on a pretend iPhone: its real Safari and its real Vietnamese keyboard. The network part is
// the real one, the Mac behind it is the stand-in of the other stories.
import { execFileSync, spawn } from 'node:child_process'
import { request } from 'node:http'
import { createServer as createSecure } from 'node:https'
import { createServer } from 'node:net'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { Mac } from '../../../test/mac.mjs'
import { iphone, root } from './tools.mjs'

const simctl = (...args) => execFileSync('xcrun', ['simctl', ...args], { encoding: 'utf8' })
const inside = (...args) => simctl('spawn', iphone, ...args)

Mac.build('https://localhost:8443')
const mac = await new Mac().start()

// Safari keeps the cookie of a remembered phone only behind TLS, so there is some in front of the page.
const go = execFileSync('go', ['env', 'GOROOT'], { encoding: 'utf8' }).trim()
execFileSync('go', ['run', join(go, 'src/crypto/tls/generate_cert.go'), '--host', 'localhost', '--ca', '--duration', '24h'], { cwd: Mac.dir })
simctl('keychain', iphone, 'add-root-cert', join(Mac.dir, 'cert.pem'))
const [key, cert] = ['key.pem', 'cert.pem'].map(name => readFileSync(join(Mac.dir, name)))
const front = createSecure({ key, cert }, (from, to) => {
  const { method, url: path, headers } = from
  from.pipe(request({ host: '127.0.0.1', port: 8787, method, path, headers }, reply => {
    to.writeHead(reply.statusCode, reply.headers)
    reply.pipe(to)
  }).on('error', () => to.destroy()))
}).listen(8443, '127.0.0.1')

async function answer(digits, keep) {
  const { id } = await mac.expect('pair-ask')
  mac.send({ t: 'pair-answer', id, digits: digits.replace(' ', ''), allow: true, keep })
}
function shot(name) {
  const file = join(Mac.dir, `${name}.jpg`)
  simctl('io', iphone, 'screenshot', '--type=jpeg', file)
  execFileSync('sips', ['-Z', '1100', '-s', 'formatOptions', '60', file], { stdio: 'ignore' })
  console.log(`SHOT ${name} ${readFileSync(file).toString('base64')}`)
}
const does = {
  say: text => console.log('TEMP', text.replaceAll('\\n', '\n')),
  shot,
  async code() {
    mac.send({ t: 'pair-open' })
    return (await mac.expect('pair-code')).code
  },
  answer: digits => answer(digits, false),
  keep: digits => answer(digits, true),
  text: () => mac.text,
  lines: () => mac.lines.splice(0).join('|'),
  kinds: () => mac.kinds(),
  again: () => mac.access(true),
  face: () => inside('notifyutil', '-p', 'com.apple.BiometricKit_Sim.pearl.match'),
}
const server = createServer(socket => {
  socket.on('error', () => {})
  createInterface({ input: socket }).on('line', async line => {
    const [, what, more] = line.match(/^(\S+) ?(.*)$/s)
    try {
      socket.end(String((await does[what](more)) ?? ''))
    } catch (e) {
      console.log('TEMP', what, String(e))
      socket.end('')
    }
  })
}).listen(8788, '127.0.0.1')

inside('notifyutil', '-s', 'com.apple.BiometricKit.enrollmentChanged', '1')
inside('notifyutil', '-p', 'com.apple.BiometricKit.enrollmentChanged')

const phone = spawn('xcodebuild', [
  'test', '-project', 'mac/Tests/live/iphone/phone.xcodeproj', '-scheme', 'Phone', '-destination', `id=${iphone}`,
  '-derivedDataPath', 'build/phone', '-parallel-testing-enabled', 'NO',
], { cwd: root, stdio: 'inherit' })
const code = await new Promise(done => phone.on('exit', done))
server.close()
front.close()
console.log(mac.log)
await mac.quit()
Mac.clean()
process.exit(code)
