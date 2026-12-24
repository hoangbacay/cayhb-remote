// A person with an iPhone: its real Safari, its real Vietnamese keyboard and its Face ID on a pretend
// iPhone, and the real app on this Mac. `iphone/Phone.swift` is the person and asks here for what
// happens on the Mac, one line for one line. It takes over the Mac, so it runs only on GitHub's.
import { execFileSync, spawn } from 'node:child_process'
import { cpSync, readFileSync } from 'node:fs'
import { request } from 'node:http'
import { createServer as createSecure } from 'node:https'
import { createServer } from 'node:net'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { begin, end, Field, hand, root, sentences, start, temporary, until } from './tools.mjs'

const iphone = process.env.CAYHB_IPHONE // the number of a simulator
const address = 'https://localhost:8443'
const run = (program, args, more) => execFileSync(program, args, { cwd: root, encoding: 'utf8', ...more })
const inside = (...args) => run('xcrun', ['simctl', 'spawn', iphone, ...args])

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
run('go', ['build', '-ldflags', `-X main.origin=${address}`, '-o', helper, './cmd/cayhb-helper'], { env: { ...process.env, GOARCH: 'amd64', CGO_ENABLED: '0' } })
for (const signed of [helper, bundle]) run('codesign', ['--force', '--options', 'runtime', '--sign', '-', signed])
run('go', ['run', join(run('go', ['env', 'GOROOT']).trim(), 'src/crypto/tls/generate_cert.go'), '--host', 'localhost', '--ca', '--duration', '24h'], { cwd: temporary })
run('xcrun', ['simctl', 'keychain', iphone, 'add-root-cert', join(temporary, 'cert.pem')])
const [key, cert] = ['key.pem', 'cert.pem'].map(name => readFileSync(join(temporary, name)))
const front = createSecure({ key, cert }, (from, to) => {
  const { method, url: path, headers } = from
  from.pipe(request({ host: '127.0.0.1', port: 8787, method, path, headers }, reply => {
    to.writeHead(reply.statusCode, reply.headers)
    reply.pipe(to)
  }).on('error', () => to.destroy()))
}).listen(8443, '127.0.0.1')

const app = await start(bundle)
const field = new Field()

async function answer(digits, button) {
  await until('the question', () => hand('texts', app.pid).includes('muốn điều khiển máy này'))
  hand('type', digits.replace(' ', ''))
  hand('press', app.pid, button)
}
const does = {
  say: text => console.log('TEMP', text.replaceAll('\\n', '\n')),
  shot(name) {
    const file = join(temporary, `${name}.jpg`)
    run('xcrun', ['simctl', 'io', iphone, 'screenshot', '--type=jpeg', file], { stdio: 'ignore' })
    run('sips', ['-Z', '1100', '-s', 'formatOptions', '60', file], { stdio: 'ignore' })
    console.log(`SHOT ${name} ${readFileSync(file).toString('base64')}`)
  },
  menu: title => hand('menu', app.pid, title),
  press: title => hand('press', app.pid, title),
  async code() {
    hand('menu', app.pid, 'Thêm thiết bị…')
    return (await until('the code', () => hand('texts', app.pid).match(/^\d{3} \d{3} \d{4}$/m)?.[0])).replaceAll(' ', '')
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
    const [nowX, nowY] = hand('pointer').split(' ').map(Number)
    return `${(x - nowX) / w} ${(y - nowY) / h}`
  },
  finder: () => run('open', ['-a', 'Finder']),
  active: async () => (await field.ask('where')).active,
}
const server = createServer(socket => {
  socket.on('error', () => {})
  createInterface({ input: socket }).on('line', async line => {
    const [, what, more] = line.match(/^(\S+) ?(.*)$/s)
    try {
      socket.end(String((await does[what](more)) ?? ''))
    } catch (e) {
      console.log(`${what} failed: ${e}`)
      socket.end('')
    }
  })
}).listen(8788, '127.0.0.1')

// It has a face that Face ID knows.
inside('notifyutil', '-s', 'com.apple.BiometricKit.enrollmentChanged', '1')
inside('notifyutil', '-p', 'com.apple.BiometricKit.enrollmentChanged')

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
