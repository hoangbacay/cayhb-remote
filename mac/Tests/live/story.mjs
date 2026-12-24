// The whole way on a real Mac: the real app, its real menu and windows, Safari as the phone and a
// real text field. It takes over the screen and the keyboard, so it runs only on GitHub's Macs.
import test, { after, before } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'

if (process.env.CAYHB_LIVE !== '1') throw new Error('this would take over the Mac')

const root = new URL('../../..', import.meta.url).pathname
const site = 'http://localhost:8787'
const sentences = readFileSync(join(root, 'test/sentences.txt'), 'utf8').trim().split('\n')
const pause = ms => new Promise(done => setTimeout(done, ms))
const temporary = mkdtempSync(join(tmpdir(), 'story-'))
const tool = join(temporary, 'hand')

const hand = (...args) => execFileSync(tool, args.map(String), { encoding: 'utf8', timeout: 20_000 })

async function until(what, check, ms = 15_000) {
  let seen
  for (const end = Date.now() + ms; Date.now() < end; await pause(50)) {
    seen = await check()
    if (seen) return seen
  }
  assert.fail(`never happened: ${what} (${JSON.stringify(seen)})`)
}

// A picture of this Mac in the log, for whoever wants to see the windows.
function shot(name) {
  if (!process.env.SHOTS) return
  const file = join(temporary, `${name}.jpg`)
  execFileSync('screencapture', ['-x', '-t', 'jpg', file])
  execFileSync('sips', ['-Z', '1200', '-s', 'formatOptions', '60', file], { stdio: 'ignore' })
  console.log(`SHOT ${name} ${readFileSync(file).toString('base64')}`)
}

// The window with the text field.
class Field {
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
  ask(command) {
    return new Promise(done => {
      this.#answers.push(done)
      this.tell(command)
    })
  }
}

// Safari, told what to do over its own remote control.
class Safari {
  async open() {
    this.driver = spawn('safaridriver', ['-p', '4444'], { stdio: 'inherit' })
    await until('safaridriver answers', () => fetch('http://localhost:4444/status').then(r => r.ok, () => false))
    const { sessionId } = await this.#send('POST', '/session', { capabilities: { alwaysMatch: { browserName: 'safari' } } })
    this.path = `/session/${sessionId}`
    await this.#send('POST', `${this.path}/window/rect`, { x: 480, y: 30, width: 540, height: 700 })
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
  // A real click, because Face ID needs one.
  async click(id) {
    const [element] = Object.values(await this.#send('POST', `${this.path}/element`, { using: 'css selector', value: `#${id}` }))
    await this.#send('POST', `${this.path}/element/${element}/click`, {})
  }
  // Pretends to have Face ID and that it always sees the right face.
  faceId() {
    return this.#send('POST', `${this.path}/webauthn/authenticator`, {
      protocol: 'ctap2', transport: 'internal', hasResidentKey: true, hasUserVerification: true, isUserVerified: true,
    })
  }
  async close() {
    await this.#send('DELETE', this.path).catch(() => {})
    this.driver.kill()
  }
}

let app, field
const safari = new Safari()

async function start() {
  app = spawn(join(root, 'build/cayhb-remote.app/Contents/MacOS/cayhb-remote'), { stdio: ['ignore', 'inherit', 'inherit'] })
  app.ended = new Promise(done => app.on('exit', done))
  await until('the network part runs', () => fetch(site).then(r => r.ok, () => false))
}
const gone = () => until('nothing answers', () => fetch(site).then(() => false, () => true))

// Safari enters the code from the Mac. Returns the six digits that the owner is asked for then.
async function ask() {
  hand('menu', app.pid, 'Thêm thiết bị…')
  const code = await until('the code', () => hand('texts', app.pid).match(/^\d{3} \d{3} \d{4}$/m)?.[0])
  shot('ma')
  await safari.enter(code)
  await safari.sees('Gõ 6 số này trên MacBook')
  await until('the question', () => hand('texts', app.pid).includes('“iPhone” muốn điều khiển máy này'))
  return (await safari.run(() => document.getElementById('digits').textContent)).replace(' ', '')
}

before(async () => {
  execFileSync('swiftc', ['-O', join(root, 'mac/Tests/live/hand.swift'), '-o', tool], { stdio: 'inherit' })
  await start()
  field = new Field()
  await safari.open()
})

after(async () => {
  await safari.close()
  field?.child.stdin.end()
  app?.kill()
  rmSync(temporary, { recursive: true, force: true })
})

test('tắt sẵn, bật và thêm thiết bị từ menu, sai số thì chưa vào được', async () => {
  // A stranger does not learn whether access is on.
  await safari.sees('Thiết bị này chưa được phép')
  await safari.enter('1234567890')
  await until('the refusal', () => safari.run(() => document.getElementById('notice').textContent.startsWith('Mã không đúng')))
  hand('menu', app.pid, 'Bật điều khiển từ xa')
  const digits = await ask()
  hand('type', digits === '000000' ? '111111' : '000000')
  hand('press', app.pid, 'Chỉ lần này')
  await until('the refusal', () => hand('texts', app.pid).includes('Số chưa đúng'))
  shot('duyet')
  assert.equal(await safari.heading(), 'Gõ 6 số này trên MacBook')
  hand('type', digits)
  hand('press', app.pid, 'Chỉ lần này')
  await safari.controls()
})

test('Safari thấy đúng màn hình của Mac', async () => {
  const { patches } = await field.ask('where')
  const seen = await until('the right colours', async () => {
    const colors = await safari.run(patches => {
      const video = document.querySelector('video')
      if (!video.videoWidth) return null
      const canvas = Object.assign(document.createElement('canvas'), { width: video.videoWidth, height: video.videoHeight })
      const g = canvas.getContext('2d', { willReadFrequently: true })
      g.drawImage(video, 0, 0)
      return patches.map(([x, y]) => [...g.getImageData(x, y, 1, 1).data.slice(0, 3)])
    }, patches)
    const want = [[208, 32, 32], [32, 160, 32], [32, 64, 208], [128, 128, 128]]
    return colors?.every((c, i) => c.every((v, j) => Math.abs(v - want[i][j]) < 25)) && colors
  }).catch(async e => {
    shot('sai-mau')
    throw e
  })
  console.log('colours in Safari:', JSON.stringify(seen))
  assert.match(hand('texts', app.pid), /“iPhone” đang điều khiển máy này/)
  shot('dieu-khien')
})

test('gõ tiếng Việt từ Safari vào ô nhập trên Mac', async () => {
  const { field: [x, y], screen: [w, h] } = await field.ask('where')
  for (const t of ['down', 'up']) await safari.act({ t, x: x / (w - 1), y: y / (h - 1) })
  await until('the field is in front', async () => (await field.ask('where')).active)
  field.tell('clear')
  const all = sentences.join(' ')
  await safari.run(async words => {
    document.getElementById('text').focus()
    for (const word of words) {
      document.execCommand('insertText', false, word)
      await new Promise(done => setTimeout(done, 15))
    }
    document.getElementById('text').blur()
  }, all.match(/\S+ ?/g))
  await until('all sentences', () => field.text === all).catch(() => assert.equal(field.text, all))
  shot('go-chu')
})

test('từ xa không giấu được dải đỏ', async () => {
  const bar = () => {
    const seen = hand('bar', app.pid).trim()
    assert.notEqual(seen, 'gone', 'the owner cannot see it any more')
    const [x, y, w, h, screenW, screenH] = seen.split(' ').map(Number)
    assert.ok(x >= 0 && y >= 0 && x + w <= screenW && y + h <= screenH, `outside of the screen: ${seen}`)
    return { x, y, w, h, screenW, screenH }
  }
  const drag = async (dx, dy) => {
    const { x, y, h, screenW, screenH } = bar()
    const at = part => ({
      x: Math.min(Math.max((x + 8 + dx * part) / (screenW - 1), 0), 1), y: Math.min(Math.max((y + h / 2 + dy * part) / (screenH - 1), 0), 1),
    })
    await safari.act({ t: 'down', ...at(0) })
    for (let i = 1; i <= 10; i++) {
      await safari.act({ t: 'move', ...at(i / 10) }, true)
      await pause(20)
    }
    await pause(300)
    bar() // also while it is still held
    await safari.act({ t: 'up', ...at(1) })
    await pause(500)
    return bar()
  }
  const first = bar()
  const aside = await drag(-100, 100)
  assert.ok(Math.abs(aside.x - first.x + 100) < 20 && Math.abs(aside.y - first.y - 100) < 20, `it is in the way and does not move: ${JSON.stringify([first, aside])}`)
  await drag(5000, 5000)
  await drag(-5000, -5000)

  // Hide all other apps.
  for (const down of [true, false]) await safari.act({ t: 'key', k: 4, f: 12, down })
  await pause(1000)
  bar()
})

test('hình vẫn chạy khi màn hình Mac chuyển động', async () => {
  const frames = () => safari.run(() => document.querySelector('video').getVideoPlaybackQuality().totalVideoFrames)
  const before = await frames()
  const start = Date.now()
  while (Date.now() - start < 3000) {
    await field.ask('flip')
    await pause(16)
  }
  const seconds = (Date.now() - start) / 1000
  const shown = await frames() - before
  console.log(`${shown} pictures in ${seconds.toFixed(1)} s, ${(shown / seconds).toFixed(1)} a second`)
  assert.ok(shown / seconds > 5)
})

test('đo độ trễ từ lúc màn hình Mac đổi tới lúc Safari hiện', async () => {
  const { patches: [[x, y]] } = await field.ask('where')
  await safari.run((x, y) => {
    const video = document.querySelector('video')
    const canvas = Object.assign(document.createElement('canvas'), { width: 1, height: 1 })
    const g = canvas.getContext('2d', { willReadFrequently: true })
    window.changes = []
    let last
    const look = () => {
      g.drawImage(video, x, y, 1, 1, 0, 0, 1, 1)
      const white = g.getImageData(0, 0, 1, 1).data[1] > 128
      if (last !== undefined && white !== last) window.changes.push(performance.timeOrigin + performance.now())
      last = white
      video.requestVideoFrameCallback(look)
    }
    video.requestVideoFrameCallback(look)
  }, x, y)
  const times = []
  for (let i = 0; i < 20; i++) {
    const { flipped } = await field.ask('flip')
    await pause(400)
    const seen = await safari.run(() => window.changes.splice(0))
    if (seen.length) times.push(seen[0] - flipped)
  }
  times.sort((a, b) => a - b)
  console.log(`from the Mac's screen to Safari: ${times.map(Math.round).join(' ')} ms`)
  assert.ok(times.length >= 15, 'changes got lost')
})

test('nút Dừng trên Mac cắt hình và chữ ngay', async () => {
  field.tell('clear')
  await until('empty', () => field.text !== sentences.join(' '))
  hand('press', app.pid, 'Dừng')
  await until('Safari is out', () => safari.run(() => document.getElementById('control').hidden))
  await safari.sees('Thiết bị này chưa được phép') // it was let in once
  assert.doesNotMatch(hand('texts', app.pid), /đang điều khiển/)
  const before = field.text
  await safari.run(() => {
    document.getElementById('text').focus()
    document.execCommand('insertText', false, 'không được tới ')
  })
  await pause(500)
  assert.equal(field.text, before)
})

test('nhớ thiết bị bằng Face ID giả của Safari', async t => {
  try {
    await safari.faceId()
  } catch (e) {
    return t.skip(`Safari here cannot pretend to have Face ID: ${e.message}`)
  }
  hand('menu', app.pid, 'Bật điều khiển từ xa')
  hand('type', await ask())
  hand('press', app.pid, 'Nhớ thiết bị này')
  await safari.sees('MacBook đã cho phép')
  await safari.click('make')
  await safari.controls().catch(async e => {
    console.log('TEMP the page says:', await safari.run(() => document.getElementById('notice').textContent))
    throw e
  })
  shot('nho')
  await safari.load()
  await pause(2000)
  console.log('TEMP Safari comes back and sees:', await safari.heading())
})

test('thoát ứng dụng, hay ứng dụng bị tắt ngang, thì phần mạng cũng hết', async () => {
  hand('menu', app.pid, 'Thoát')
  assert.equal(await app.ended, 0)
  await gone()
  assert.ok(existsSync(join(homedir(), 'Library/Application Support/cayhb-remote')))

  await start()
  app.kill('SIGKILL')
  await gone()
})
