// The whole way on a real Mac: the real app, its real menu and windows, a real text field, and Safari
// as the phone, on this Mac or on a pretend iPhone. It takes over the screen and the keyboard, so it
// runs only on GitHub's Macs.
import test, { after, before } from 'node:test'
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { begin, end, hand, iphone, pause, root, Safari, sentences, shot, site, tool, until } from './tools.mjs'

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
  await until('the question', () => hand('texts', app.pid).includes('“iPhone” muốn điều khiển máy này'))
  return safari.digits()
}

before(async () => {
  begin()
  await start()
  field = new Field()
  await safari.open()
})

after(async () => {
  await safari.close()
  field?.child.stdin.end()
  app?.kill()
  end()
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
  const start = Date.now()
  await safari.run(async words => {
    document.getElementById('text').focus()
    for (const word of words) {
      document.execCommand('insertText', false, word)
      await new Promise(done => setTimeout(done, 15))
    }
    document.getElementById('text').blur()
  }, all.match(/\S+ ?/g))
  await until('all sentences', () => field.text === all, 60_000).catch(() => assert.equal(field.text, all))
  console.log(`${all.length} characters in ${Date.now() - start} ms`)
  shot('go-chu')
})

test('ngón tay trên iPhone di con trỏ của Mac rồi nhấp', { skip: !iphone && 'only on an iPhone' }, async () => {
  const { field: [x, y] } = await field.ask('where')
  const { left, top, width, height, scale } = await safari.run(() => {
    const glass = document.getElementById('glass').getBoundingClientRect()
    const video = document.querySelector('video')
    return { left: glass.left, top: glass.top, width: glass.width, height: glass.height, scale: video.getBoundingClientRect().width / video.videoWidth }
  })
  const start = [left + width / 2, top + height / 2]
  // As a person does it: look where the pointer is and move on until it is there.
  let away
  for (let i = 0; i < 25; i++) {
    const [nowX, nowY] = hand('pointer').split(' ').map(Number)
    away = [x - nowX, y - nowY]
    console.log('TEMP pointer', nowX, nowY, 'wants', x, y)
    if (Math.hypot(...away) < 30) break
    const [dx, dy] = away.map(d => Math.max(-120, Math.min(120, d * scale * 0.8)))
    const least = Math.max(1, 12 / Math.hypot(dx, dy)) // the first 8 only wake the page up
    await safari.finger([start, [start[0] + dx * least / 2, start[1] + dy * least / 2], [start[0] + dx * least, start[1] + dy * least]], 150)
    await pause(300)
  }
  assert.ok(Math.hypot(...away) < 30, `the pointer does not get there: ${away}`)
  await safari.finger([start])
  await until('the field is in front', async () => (await field.ask('where')).active)
  shot('ngon-tay')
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
  // Not into a corner, where macOS opens things of its own.
  for (const [dx, dy] of [[5000, 0], [0, 5000], [-5000, 0], [0, -5000]]) await drag(dx, dy)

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
  await until('empty', () => field.text === '')
  // A long text is on its way, and the app that gets it is slow.
  await safari.run(text => {
    document.getElementById('text').focus()
    document.execCommand('insertText', false, text)
  }, Array(4).fill(sentences.join(' ')).join(' '))
  await until('the text comes', () => field.text.length > 40)
  hand('press', app.pid, 'Dừng')
  const stopped = Date.now()
  await until('Safari is out', () => safari.run(() => document.getElementById('control').hidden))
  const [first, later] = [field.text.length, { length: field.text.length, at: stopped }]
  for (; Date.now() - stopped < 5000; await pause(20)) {
    if (field.text.length !== later.length) [later.length, later.at] = [field.text.length, Date.now()]
  }
  console.log(`${later.length - first} characters still came, the last one ${later.at - stopped} ms after Stop`)
  assert.ok(later.at - stopped < 2000, 'Stop does not stop')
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
    shot('nho-hong')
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
