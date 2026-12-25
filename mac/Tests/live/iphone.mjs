// A person with an iPhone: its real Safari, its real Vietnamese keyboard and its Face ID on a pretend
// iPhone, and the real app on this Mac. `iphone/Phone.swift` is the person and asks here for what
// happens on the Mac, one line for one line. It takes over the Mac, so it runs only on GitHub's.
import { execFile, spawn } from 'node:child_process'
import { cpSync, readFileSync } from 'node:fs'
import { request } from 'node:http'
import { createServer as createSecure } from 'node:https'
import { createServer } from 'node:net'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { promisify } from 'node:util'
import { begin, end, Field, root, sentences, shot, start, temporary, tool, until } from './tools.mjs'

const iphone = process.env.CAYHB_IPHONE // the number of a simulator
const address = 'https://localhost:8443'
// The phone reaches the Mac through this process, so nothing here may hold it up.
const run = async (program, args, more) => (await promisify(execFile)(program, args.map(String), { cwd: root, ...more })).stdout
const hand = (...args) => run(tool, args, { timeout: 90_000 })
const simulator = (...args) => run('xcrun', ['simctl', ...args], { timeout: 30_000 })
const inside = (...args) => simulator('spawn', iphone, ...args)

// Counts the pixels of a picture that have the colours of the patches in the window on the Mac.
function patches(bmp) {
  const [start, width, height, bits] = [bmp.readUInt32LE(10), bmp.readInt32LE(18), Math.abs(bmp.readInt32LE(22)), bmp.readUInt16LE(28)]
  const row = Math.ceil(width * bits / 32) * 4
  const colors = [[208, 32, 32], [32, 160, 32], [32, 64, 208]]
  const found = colors.map(() => 0)
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const at = start + y * row + x * bits / 8 // blue, green, red
      colors.forEach((color, i) => { if (color.every((part, j) => Math.abs(bmp[at + 2 - j] - part) < 40)) found[i]++ })
    }
  }
  return found
}

const TONES = { '\u0301': 's', '\u0300': 'f', '\u0309': 'r', '\u0303': 'x', '\u0323': 'j' }

// The keys for a text in Telex: the marks of a letter right after it, the tone at the end of the word.
function telex(text) {
  return text.replace(/\p{L}+/gu, word => {
    let keys = ''
    let tone = ''
    for (const letter of word) {
      if (letter === 'đ' || letter === 'Đ') {
        keys += letter === 'đ' ? 'dd' : 'Dd'
        continue
      }
      const [plain, ...marks] = letter.normalize('NFD')
      keys += plain
      for (const mark of marks) {
        if (mark === '\u0302') keys += plain.toLowerCase()
        else if (mark in TONES) tone = TONES[mark]
        else keys += 'w'
      }
    }
    return keys + tone
  })
}

begin()

// Safari keeps the cookie of a remembered phone only behind TLS. So there is some in front of the page,
// and the network part in this copy of the app is built for that address.
const bundle = join(temporary, 'cayhb-remote.app')
cpSync(join(root, 'build/cayhb-remote.app'), bundle, { recursive: true })
const helper = join(bundle, 'Contents/MacOS/cayhb-helper')
await run('go', ['build', '-ldflags', `-X main.origin=${address}`, '-o', helper, './cmd/cayhb-helper'], { env: { ...process.env, GOARCH: 'amd64', CGO_ENABLED: '0' } })
for (const signed of [helper, bundle]) await run('codesign', ['--force', '--options', 'runtime', '--sign', '-', signed])
await run('go', ['run', join((await run('go', ['env', 'GOROOT'])).trim(), 'src/crypto/tls/generate_cert.go'), '--host', 'localhost', '--ca', '--duration', '24h'], { cwd: temporary })
await simulator('keychain', iphone, 'add-root-cert', join(temporary, 'cert.pem'))
const [key, cert] = ['key.pem', 'cert.pem'].map(name => readFileSync(join(temporary, name)))
// TEMP: what the page on the phone does all the time.
const spies = {
  '/control.js': body => body.replace('function layout() {', `function layout() {
    globalThis.laid = (globalThis.laid ?? 0) + 1
    globalThis.shape = [visualViewport.width, visualViewport.height, visualViewport.offsetTop, visualViewport.scale, scrollX, scrollY].map(n => Math.round(n * 100) / 100)`),
  '/app.js': body => `${body}
    let before = performance.now(), late = 0, beats = 0
    setInterval(() => { const now = performance.now(); late = Math.max(late, now - before - 100); before = now; beats++ }, 100)
    setInterval(() => {
      const video = document.querySelector('video')
      fetch('/spy', { method: 'POST', body: [document.visibilityState, 'laid', globalThis.laid ?? 0, 'shape', globalThis.shape, 'late', Math.round(late), 'beats', beats, 'frames', video.getVideoPlaybackQuality().totalVideoFrames, video.paused ? 'paused' : '', document.getElementById('state').textContent].join(' ') }).catch(() => {})
      late = 0
      beats = 0
    }, 1000)
    let notes = []
    for (const type of ['touchstart', 'touchmove', 'touchend', 'touchcancel', 'gesturestart', 'gesturechange', 'gestureend']) {
      document.addEventListener(type, e => {
        const where = t => t.identifier + ' at ' + Math.round(t.clientX) + ',' + Math.round(t.clientY)
        notes.push(type + ' on ' + (e.target.id || e.target.tagName) + ' [' + Array.from(e.touches ?? [], where) + '] changed [' + Array.from(e.changedTouches ?? [], where) + '] scale ' + e.scale)
        if (notes.length > 6 && type.endsWith('move')) notes.splice(-2, 1)
      }, { capture: true, passive: true })
    }
    setInterval(() => {
      if (notes.length) fetch('/spy', { method: 'POST', body: 'touches ' + notes.join('; ') }).catch(() => {})
      notes = []
    }, 500)`,
}
const front = createSecure({ key, cert }, (from, to) => {
  const { method, url: path, headers } = from
  if (path === '/spy') { // TEMP
    from.setEncoding('utf8').on('data', text => console.log(`TEMP page ${new Date().toISOString().slice(11, 19)} ${text}`))
    return to.end()
  }
  from.pipe(request({ host: '127.0.0.1', port: 8787, method, path, headers }, reply => {
    if (path in spies) { // TEMP
      const parts = []
      return reply.on('data', part => parts.push(part)).on('end', () => {
        const body = Buffer.from(spies[path](Buffer.concat(parts).toString()))
        to.writeHead(reply.statusCode, { ...reply.headers, 'content-length': body.length }).end(body)
      })
    }
    to.writeHead(reply.statusCode, reply.headers)
    reply.pipe(to)
  }).on('error', () => to.destroy()))
}).listen(8443, '127.0.0.1')

const app = await start(bundle)
const field = new Field()

async function answer(digits, button) {
  await until('the question', async () => (await hand('texts', app.pid)).includes('muốn điều khiển máy này'))
  await hand('type', digits.replace(' ', ''))
  await hand('press', app.pid, button)
}
const does = {
  say: text => console.log('TEMP', text.replaceAll('\\n', '\n')),
  async shot(name) {
    const file = join(temporary, `${name}.jpg`)
    await simulator('io', iphone, 'screenshot', '--type=jpeg', file)
    await run('sips', ['-Z', 1100, '-s', 'formatOptions', 60, file])
    console.log(`SHOT ${name} ${readFileSync(file).toString('base64')}`)
  },
  async picture() {
    const file = join(temporary, 'phone')
    await simulator('io', iphone, 'screenshot', `${file}.png`)
    await run('sips', ['-Z', 844, '-s', 'format', 'bmp', `${file}.png`, '--out', `${file}.bmp`])
    return patches(readFileSync(`${file}.bmp`)).join(' ')
  },
  menu: title => hand('menu', app.pid, title),
  press: title => hand('press', app.pid, title),
  async code() {
    await hand('menu', app.pid, 'Thêm thiết bị…')
    return (await until('the code', async () => (await hand('texts', app.pid)).match(/^\d{3} \d{3} \d{4}$/m)?.[0])).replaceAll(' ', '')
  },
  once: digits => answer(digits, 'Chỉ lần này'),
  keep: digits => answer(digits, 'Nhớ thiết bị này'),
  face: () => inside('notifyutil', '-p', 'com.apple.BiometricKit_Sim.pearl.match'),
  telex,
  sentence: number => sentences[Number(number)],
  text: () => field.text,
  clear: () => field.tell('clear'),
  // How far the pointer has to go to the text field, in parts of the Mac's screen.
  async way() {
    const { field: [x, y], screen: [w, h] } = await field.ask('where')
    const [nowX, nowY] = (await hand('pointer')).split(' ').map(Number)
    return `${(x - nowX) / w} ${(y - nowY) / h}`
  },
  finder: () => run('open', ['-a', 'Finder']),
  active: async () => (await field.ask('where')).active,
}
const server = createServer(socket => {
  socket.on('error', () => {})
  const lines = createInterface({ input: socket })
  lines.on('error', () => {})
  lines.on('line', async line => {
    const [, what, more] = line.match(/^(\S+) ?(.*)$/s)
    const since = Date.now()
    try {
      socket.end(String((await does[what](more)) ?? ''))
      if (Date.now() - since > 1000) console.log(`TEMP ${what} took ${Date.now() - since} ms`)
    } catch (e) {
      console.log(`${what} failed: ${e}`)
      shot(`mac-${what}`)
      socket.end('')
    }
  })
}).listen(8788, '127.0.0.1')

// It has a face that Face ID knows.
await inside('notifyutil', '-s', 'com.apple.BiometricKit.enrollmentChanged', '1')
await inside('notifyutil', '-p', 'com.apple.BiometricKit.enrollmentChanged')

const person = spawn('xcodebuild', [
  'test', '-project', 'mac/Tests/live/iphone/phone.xcodeproj', '-scheme', 'Phone', '-destination', `id=${iphone}`,
  '-derivedDataPath', 'build/phone', '-parallel-testing-enabled', 'NO',
], { cwd: root, stdio: 'inherit' })
const code = await new Promise(done => person.on('exit', done))
server.close()
front.close()
field.child.stdin.end()
app.kill()
await app.ended
end()
process.exit(code)
