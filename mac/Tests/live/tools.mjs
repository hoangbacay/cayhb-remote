// What the tests on GitHub's Macs share: the owner's hand, the app, and a window to type into.
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { createHash, generateKeyPairSync, randomBytes, randomUUID } from 'node:crypto'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'

if (process.env.CAYHB_LIVE !== '1') throw new Error('this would take over the Mac')

export const root = new URL('../../..', import.meta.url).pathname
export const site = 'http://localhost:8787'
export const sentences = readFileSync(join(root, 'test/sentences.txt'), 'utf8').trim().split('\n')

export const pause = ms => new Promise(done => setTimeout(done, ms))

export async function until(what, check, ms = 15_000) {
  let seen
  for (const end = Date.now() + ms; Date.now() < end; await pause(50)) {
    seen = await check()
    if (seen) return seen
  }
  assert.fail(`never happened: ${what} (${JSON.stringify(seen)})`)
}

// The owner's hand, see hand.swift.
export const temporary = mkdtempSync(join(tmpdir(), 'live-'))
export const tool = join(temporary, 'hand')
export const owner = ['owner', randomUUID()] // who may allow devices, with the password
export const hand = (...args) => execFileSync(tool, args.map(String), { encoding: 'utf8', timeout: 90_000 })

export function begin() {
  execFileSync('swiftc', ['-O', join(root, 'mac/Tests/live/hand.swift'), '-o', tool], { stdio: 'inherit' })
  // GitHub does not tell the password of its Mac, so somebody else is the administrator here.
  execFileSync('sudo', ['sysadminctl', '-addUser', owner[0], '-password', owner[1], '-admin'], { stdio: 'ignore' })
}
export function end() {
  rmSync(temporary, { recursive: true, force: true })
}

// A picture of this Mac in the log, for whoever wants to see the windows.
export function shot(name) {
  if (!process.env.SHOTS) return
  const file = join(temporary, `${name}.jpg`)
  execFileSync('screencapture', ['-x', '-t', 'jpg', file])
  execFileSync('sips', ['-Z', '1200', '-s', 'formatOptions', '60', file], { stdio: 'ignore' })
  console.log(`SHOT ${name} ${readFileSync(file).toString('base64')}`)
}

// The app itself, as double-clicked.
export async function start(bundle = join(root, 'build/cayhb-remote.app')) {
  const app = spawn(join(bundle, 'Contents/MacOS/cayhb-remote'), { stdio: ['ignore', 'inherit', 'inherit'] })
  app.ended = new Promise(done => app.on('exit', done))
  await until('the network part runs', () => fetch(site).then(() => true, () => false))
  return app
}

// The window with the text field.
export class Field {
  text = ''
  #answers = []
  constructor() {
    this.child = spawn(tool, ['field'], { stdio: ['pipe', 'pipe', 'inherit'] })
    createInterface({ input: this.child.stdout }).on('line', line => {
      const m = JSON.parse(line)
      if ('text' in m) this.text = m.text
      else this.#answers.shift()?.(m)
    })
  }
  tell(command) {
    this.child.stdin.write(`${command}\n`)
  }
  // Resolves when it is empty. On a busy Mac that can be seconds after the first words have come.
  async clear() {
    await this.ask('clear')
  }
  ask(command) {
    return new Promise(done => {
      this.#answers.push(done)
      this.tell(command)
    })
  }
}

// A device that talks to the network part without a page and makes its key itself.
export class Phone {
  #cookie = ''
  async call(name, body) {
    const reply = await fetch(`${site}/api/${name}`, {
      method: 'POST', body: JSON.stringify(body),
      headers: { 'Content-Type': 'application/json', Origin: site, Cookie: this.#cookie },
    })
    this.#cookie = reply.headers.getSetCookie()[0]?.split(';')[0] ?? this.#cookie
    const answer = reply.status === 204 ? null : await reply.json()
    if (!reply.ok) throw new Error(`${name}: ${answer.error}`)
    return answer
  }
  register(challenge) {
    const { x, y } = generateKeyPairSync('ec', { namedCurve: 'P-256' }).publicKey.export({ format: 'jwk' })
    const id = randomBytes(20)
    const authData = Buffer.concat([
      createHash('sha256').update('localhost').digest(), Buffer.from([0x45, 0, 0, 0, 0]), Buffer.alloc(16), Buffer.from([0, id.length]), id,
      Buffer.from('a5010203262001215820', 'hex'), Buffer.from(x, 'base64url'), Buffer.from('225820', 'hex'), Buffer.from(y, 'base64url'),
    ])
    const clientData = Buffer.from(JSON.stringify({ type: 'webauthn.create', challenge, origin: site, crossOrigin: false }))
    return { clientData: clientData.toString('base64url'), authData: authData.toString('base64url') }
  }
}

// Keys that write nothing, as Safari's remote control calls them.
export const BACKSPACE = '\ue003'
export const ENTER = '\ue007'
export const LEFT = '\ue012'

// Safari, told what to do over its own remote control.
export class Safari {
  async open() {
    this.driver = spawn('safaridriver', ['-p', '4444'], { stdio: 'inherit' })
    await until('safaridriver answers', () => fetch('http://localhost:4444/status').then(r => r.ok, () => false))
    const { sessionId } = await this.#send('POST', '/session', { capabilities: { alwaysMatch: { browserName: 'safari' } } })
    this.path = `/session/${sessionId}`
    await this.#send('POST', `${this.path}/window/rect`, { x: 480, y: 30, width: 540, height: 700 })
    await this.#send('POST', `${this.path}/url`, { url: site })
    // Lets a test send any action over the connection of the page, as a phone that means harm could.
    await this.run(async () => {
      const { Wire } = await import('/wire.js')
      const { open } = Wire.prototype
      Wire.prototype.open = function (...channels) {
        window.wire = this
        return open.apply(this, channels)
      }
    })
  }
  act(action, sure) {
    return this.run((action, sure) => window.wire.send(action, sure ?? undefined), action, sure)
  }
  // An app that is not in front ignores a click, also one that comes over the remote control.
  async front() {
    execFileSync('open', ['-a', 'Safari'])
    await until('Safari is in front', () => hand('front').trim() === 'com.apple.Safari')
  }
  // A click of a mouse at this place of the page.
  click([x, y]) {
    return this.#do({ type: 'pointer', id: 'mouse', parameters: { pointerType: 'mouse' }, actions: [
      { type: 'pointerMove', duration: 0, origin: 'viewport', x, y }, { type: 'pointerDown', button: 0 }, { type: 'pointerUp', button: 0 },
    ] })
  }
  press(...keys) {
    return this.#do({ type: 'key', id: 'keyboard', actions: keys.flatMap(value => [{ type: 'keyDown', value }, { type: 'keyUp', value }]) })
  }
  #do(...actions) {
    return this.#send('POST', `${this.path}/actions`, { actions })
  }
  async #send(method, path, body) {
    const reply = await fetch(`http://localhost:4444${path}`, { method, body: body && JSON.stringify(body) })
    const { value } = await reply.json()
    if (!reply.ok) throw new Error(`${path}: ${value.error} ${value.message}`)
    return value
  }
  // Runs in the page. The function may be async.
  run(fn, ...args) {
    const script = `const done = arguments[arguments.length - 1]; (async () => (${fn})(...arguments[0]))().then(value => done({ value }), e => done({ error: String(e) }))`
    return this.#send('POST', `${this.path}/execute/async`, { script, args: [args] }).then(({ value, error }) => {
      if (error) throw new Error(error)
      return value
    })
  }
  heading() {
    return this.run(() => [...document.querySelectorAll('#door h1')].find(h => h.offsetWidth)?.textContent ?? '')
  }
  sees(title) {
    return until(`Safari shows “${title}”`, async () => (await this.heading()) === title)
  }
  controls() {
    return until('Safari controls', () => this.run(() => !document.getElementById('control').hidden))
  }
  enter(code) {
    return this.run(code => {
      document.getElementById('code').value = code
      document.getElementById('stranger').requestSubmit()
    }, code)
  }
  // The six digits for the owner.
  async digits() {
    await this.sees('Gõ 6 số này trên MacBook')
    return (await this.run(() => document.getElementById('digits').textContent)).replace(' ', '')
  }
  async close() {
    await this.#send('DELETE', this.path).catch(() => {})
    this.driver.kill()
  }
}
