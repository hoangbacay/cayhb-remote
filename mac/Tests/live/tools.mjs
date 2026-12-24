// What the tests on GitHub's Macs share: the owner's hand, and Safari on this Mac or on a pretend iPhone.
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

if (process.env.CAYHB_LIVE !== '1') throw new Error('this would take over the Mac')

export const root = new URL('../../..', import.meta.url).pathname
export const site = 'http://localhost:8787'
export const sentences = readFileSync(join(root, 'test/sentences.txt'), 'utf8').trim().split('\n')
export const iphone = process.env.CAYHB_IPHONE // the number of a simulator; its Safari is used then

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
const temporary = mkdtempSync(join(tmpdir(), 'live-'))
export const tool = join(temporary, 'hand')
export const hand = (...args) => execFileSync(tool, args.map(String), { encoding: 'utf8', timeout: 20_000 })

export function begin() {
  execFileSync('swiftc', ['-O', join(root, 'mac/Tests/live/hand.swift'), '-o', tool], { stdio: 'inherit' })
}
export function end() {
  rmSync(temporary, { recursive: true, force: true })
}

// A picture of this Mac, and of the iPhone, in the log, for whoever wants to see the windows.
export function shot(name) {
  if (!process.env.SHOTS) return
  const file = join(temporary, `${name}.jpg`)
  const show = name => {
    execFileSync('sips', ['-Z', '1200', '-s', 'formatOptions', '60', file], { stdio: 'ignore' })
    console.log(`SHOT ${name} ${readFileSync(file).toString('base64')}`)
  }
  execFileSync('screencapture', ['-x', '-t', 'jpg', file])
  show(name)
  if (!iphone) return
  execFileSync('xcrun', ['simctl', 'io', iphone, 'screenshot', '--type=jpeg', file], { stdio: 'ignore' })
  show(`${name}-iphone`)
}

// Safari, told what to do over its own remote control.
export class Safari {
  async open() {
    this.driver = spawn('safaridriver', ['-p', '4444'], { stdio: 'inherit' })
    await until('safaridriver answers', () => fetch('http://localhost:4444/status').then(r => r.ok, () => false))
    const where = iphone ? { platformName: 'iOS', 'safari:useSimulator': true, 'safari:deviceUDID': iphone } : {}
    const { sessionId } = await this.#send('POST', '/session', { capabilities: { alwaysMatch: { browserName: 'safari', ...where } } })
    this.path = `/session/${sessionId}`
    if (!iphone) await this.#send('POST', `${this.path}/window/rect`, { x: 480, y: 30, width: 540, height: 700 })
    await this.load()
  }
  async load() {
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
  // A real click, because Face ID needs one.
  async click(id) {
    const [element] = Object.values(await this.#send('POST', `${this.path}/element`, { using: 'css selector', value: `#${id}` }))
    await this.#send('POST', `${this.path}/element/${element}/click`, {})
  }
  // A finger goes along these points of the page, only on an iPhone.
  finger(points, ms = 40) {
    const [[x, y], ...more] = points.map(point => point.map(Math.round))
    return this.#send('POST', `${this.path}/actions`, { actions: [{
      type: 'pointer', id: 'finger', parameters: { pointerType: 'touch' }, actions: [
        { type: 'pointerMove', duration: 0, x, y },
        { type: 'pointerDown', button: 0 },
        ...more.map(([x, y]) => ({ type: 'pointerMove', duration: ms, x, y })),
        { type: 'pointerUp', button: 0 },
      ],
    }] })
  }
  // Pretends to have Face ID and that it always sees the right face.
  faceId() {
    return this.#send('POST', `${this.path}/webauthn/authenticator`, {
      protocol: 'ctap2', transport: 'internal', hasResidentKey: true, hasUserVerification: true, isUserConsenting: true, isUserVerified: true,
    })
  }
  async close() {
    await this.#send('DELETE', this.path).catch(() => {})
    this.driver.kill()
  }
}
