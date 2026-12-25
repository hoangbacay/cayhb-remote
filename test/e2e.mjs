// The whole way in a real browser the size of an iPhone: page, simulated Face ID, network part, stand-in Mac.
// Needs Go, ffmpeg and Playwright on the development machine. SHOTS=folder keeps a picture of every screen.
import test, { after, before } from 'node:test'
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { mkdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { film, Mac } from './mac.mjs'
import { Relay } from './relay.mjs'

const { chromium, devices } = createRequire(import.meta.url)('playwright')
const site = 'http://localhost:8787/'
const sentences = readFileSync(new URL('sentences.txt', import.meta.url), 'utf8').trim().split('\n')
const pause = ms => new Promise(done => setTimeout(done, ms))

// A made-up desktop with plain areas of known colour in the corners.
const desktop = `<!doctype html><html lang="vi"><style>
  * { box-sizing: border-box; margin: 0 }
  body { width: 1440px; height: 900px; background: linear-gradient(160deg, #1b3a5c, #6b8f9c 60%, #d9b38c); font: 15px/1.6 sans-serif; position: relative }
  .menu { height: 28px; background: #f4f4f4; padding: 2px 80px; font-size: 14px }
  .corner { position: absolute; width: 60px; height: 60px }
  .window { position: absolute; left: 260px; top: 120px; width: 900px; height: 600px; background: #fff; border-radius: 12px; overflow: hidden; box-shadow: 0 20px 60px #0006 }
  .title { height: 40px; background: #e8e8e8; padding: 8px 16px; font-weight: bold }
  .text { padding: 24px 32px }
  .dock { position: absolute; bottom: 12px; left: 470px; width: 500px; height: 64px; border-radius: 16px; background: #fff8 }
</style><body>
  <div class="menu"><b>Ghi chú</b> &nbsp; Tệp &nbsp; Sửa &nbsp; Xem &nbsp; Cửa sổ</div>
  <div class="corner" style="left:0;top:0;background:#d02020"></div>
  <div class="corner" style="right:0;top:0;background:#20a020"></div>
  <div class="corner" style="left:0;bottom:0;background:#2040d0"></div>
  <div class="corner" style="right:0;bottom:0;background:#e0c020"></div>
  <div class="window"><div class="title">MacBook giả lập</div><div class="text"><h2>Danh sách việc hôm nay</h2>
    ${sentences.slice(0, 14).map(s => `<p>${s}</p>`).join('')}</div></div>
  <div class="dock"></div></body></html>`

let browser, frames

before(async () => {
  Mac.build()
  browser = await chromium.launch()
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
  await page.setContent(desktop)
  frames = film(await page.screenshot())
  await page.close()
  if (process.env.SHOTS) mkdirSync(process.env.SHOTS, { recursive: true })
})

after(async () => {
  await browser?.close()
  Mac.clean()
})

// Phone is one browser with its own cookies and its own Face ID.
class Phone {
  static async open(name = 'iPhone 15') {
    const phone = new Phone()
    phone.context = await browser.newContext({ ...devices[name], locale: 'vi-VN' })
    phone.context.setDefaultTimeout(10_000)
    phone.page = await phone.context.newPage()
    phone.cdp = await phone.context.newCDPSession(phone.page)
    phone.trouble = []
    phone.page.on('pageerror', e => phone.trouble.push(`error: ${e.message}`))
    phone.page.on('console', m => {
      // The browser reports refusals, which some tests provoke, and keys other than ES256, the one every iPhone makes.
      const expected = /^Failed to load resource|pubKeyCredParams is missing at least one/
      if (['error', 'warning'].includes(m.type()) && !expected.test(m.text())) phone.trouble.push(m.text())
    })
    phone.page.on('request', r => {
      if (!r.url().startsWith(site)) phone.trouble.push(`asked for ${r.url()}`)
    })
    await phone.cdp.send('WebAuthn.enable')
    const { authenticatorId } = await phone.cdp.send('WebAuthn.addVirtualAuthenticator', {
      options: {
        protocol: 'ctap2', transport: 'internal', hasResidentKey: true, hasUserVerification: true, isUserVerified: true,
        automaticPresenceSimulation: true,
      },
    })
    phone.faceId = authenticatorId
    await phone.page.goto(site)
    return phone
  }

  heading(name) {
    return this.page.getByRole('heading', { name, exact: true })
  }
  button(name) {
    return this.page.getByRole('button', { name, exact: true })
  }
  get field() {
    return this.page.getByLabel('Gõ chữ')
  }

  async sees(name, timeout = 10_000) {
    await this.heading(name).waitFor({ timeout })
    const wide = await this.page.locator('#door :visible').evaluateAll(list => list
      .filter(e => e.getBoundingClientRect().right > innerWidth - 20).map(e => e.outerHTML.slice(0, 60)))
    assert.deepEqual(wide, [], 'too wide for the phone')
  }

  async shot(name) {
    if (process.env.SHOTS) await this.page.screenshot({ path: join(process.env.SHOTS, `${name}.png`) })
  }

  // Waits until the picture of the Mac is there and right.
  async picture() {
    await this.page.waitForFunction(() => {
      const video = document.querySelector('video')
      if (!video?.videoWidth || video.offsetWidth === 0) return false
      const canvas = Object.assign(document.createElement('canvas'), { width: 1440, height: 900 })
      const g = canvas.getContext('2d', { willReadFrequently: true })
      g.drawImage(video, 0, 0)
      const close = (x, y, ...want) => g.getImageData(x, y, 1, 1).data.slice(0, 3).every((v, i) => Math.abs(v - want[i]) < 40)
      return close(30, 40, 208, 32, 32) && close(1410, 40, 32, 160, 32) && close(30, 870, 32, 64, 208) && close(1410, 870, 224, 192, 32)
    }, null, { timeout: 10_000 })
  }

  async touch(type, ...points) {
    await this.cdp.send('Input.dispatchTouchEvent', { type, touchPoints: points.map(([x, y], id) => ({ x, y, id })) })
  }

  // One finger, or several side by side, along a line.
  async slide(from, to, { fingers = 1, steps = 8, hold = 0, lift = true } = {}) {
    const at = part => Array.from({ length: fingers }, (_, i) => [
      from[0] + (to[0] - from[0]) * part + 60 * i, from[1] + (to[1] - from[1]) * part,
    ])
    await this.touch('touchStart', ...at(0))
    if (hold) await pause(hold)
    for (let i = 1; i <= steps; i++) {
      await this.touch('touchMove', ...at(i / steps))
      await pause(12)
    }
    if (lift) await this.touch('touchEnd')
  }

  async tap(x, y) {
    await this.touch('touchStart', [x, y])
    await pause(40)
    await this.touch('touchEnd')
  }

  // Where the tip of the pointer is, and the glass around it.
  async pointer() {
    return this.page.evaluate(() => {
      const box = e => { const r = e.getBoundingClientRect(); return { x: r.x, y: r.y, w: r.width, h: r.height } }
      return { tip: box(document.getElementById('pointer')), glass: box(document.getElementById('glass')), picture: box(document.querySelector('video')) }
    })
  }

  async close() {
    await this.context.close()
    assert.deepEqual(this.trouble, [])
  }
}

// Runs a test with a fresh Mac and one phone.
const story = (name, body) => test(name, async () => {
  const mac = await new Mac(frames).start()
  const phones = []
  const another = async kind => {
    const phone = await Phone.open(kind)
    phones.push(phone)
    return phone
  }
  try {
    await body(mac, await another(), another)
  } catch (e) {
    if (process.env.SHOTS) await phones[0]?.shot(`hong-${name.slice(0, 30).replaceAll(' ', '-')}`).catch(() => {})
    e.message += `\n  sổ ghi của phần mạng:\n${mac.log}`
    throw e
  } finally {
    const closed = await Promise.allSettled(phones.map(p => p.close()))
    await mac.quit()
    for (const { reason } of closed) if (reason) throw reason
  }
  // The network part only notes what happened.
  for (const secret of [...mac.secrets ?? [], ...sentences]) assert.ok(!mac.log.includes(secret), `the log has ${secret}`)
})

async function ask(mac, phone, name) {
  mac.send({ t: 'pair-open' })
  const { code } = await mac.expect('pair-code')
  await phone.page.getByLabel('Mã 10 số').fill(code)
  if (name) await phone.page.getByLabel('Tên thiết bị').fill(name)
  await phone.button('Tiếp tục').click()
  const { id, name: shown } = await mac.expect('pair-ask')
  await phone.sees('Gõ 6 số này trên MacBook')
  const digits = (await phone.page.locator('#digits').textContent()).replace(/\D/g, '')
  mac.secrets = [...mac.secrets ?? [], code, digits]
  return { id, digits, name: shown }
}

async function remember(mac, phone) {
  const { id, digits } = await ask(mac, phone)
  mac.send({ t: 'pair-answer', id, digits, allow: true, keep: true })
  await phone.button('Tạo khóa Face ID').click()
  await mac.expect('session', m => m.on)
  await phone.picture()
}

async function comeBack(mac, phone) {
  await phone.page.goto('about:blank')
  await mac.expect('session', m => !m.on)
  await phone.page.goto(site)
}

story('một iPhone mới: duyệt trên Mac, tạo khóa Face ID rồi thấy hình', async (mac, phone) => {
  await phone.sees('Thiết bị này chưa được phép')
  await phone.shot('1-thiet-bi-la')
  const { id, digits, name } = await ask(mac, phone, 'iPhone của tôi')
  assert.equal(name, 'iPhone của tôi')
  assert.match(digits, /^\d{6}$/)
  await phone.shot('2-sau-so')
  assert.equal(mac.session, false)

  mac.send({ t: 'pair-answer', id, digits: digits === '000000' ? '000001' : '000000', allow: true, keep: true })
  await mac.expect('pair-wrong')
  mac.send({ t: 'pair-answer', id, digits, allow: true, keep: true })
  await phone.sees('MacBook đã cho phép')
  await phone.shot('3-tao-khoa')
  assert.equal(mac.session, false, 'no session before the key exists')
  await phone.button('Tạo khóa Face ID').click()

  assert.equal((await mac.expect('session')).name, 'iPhone của tôi')
  const { devices: list } = await mac.expect('devices', m => m.devices?.length === 1)
  assert.equal(list[0].name, 'iPhone của tôi')
  await phone.picture()
  await phone.shot('4-dieu-khien')
})

story('lần sau chỉ cần quét Face ID', async (mac, phone) => {
  await remember(mac, phone)
  await comeBack(mac, phone)
  await phone.sees('Thiết bị đã được nhớ')
  await phone.shot('5-vao-lai')
  await pause(300)
  assert.equal(mac.session, false, 'the cookie alone must not open anything')
  await phone.button('Vào bằng Face ID').click()
  await mac.expect('session', m => m.on)
  await phone.picture()
})

story('không quét được Face ID thì không vào', async (mac, phone) => {
  await remember(mac, phone)
  await comeBack(mac, phone)
  await phone.cdp.send('WebAuthn.setUserVerified', { authenticatorId: phone.faceId, isUserVerified: false })
  await phone.button('Vào bằng Face ID').click()
  await phone.page.getByText('Chưa quét được Face ID').waitFor()
  await phone.shot('6-chua-quet-duoc')
  assert.equal(mac.session, false)
  await phone.cdp.send('WebAuthn.setUserVerified', { authenticatorId: phone.faceId, isUserVerified: true })
  await phone.button('Vào bằng Face ID').click()
  await mac.expect('session', m => m.on)
})

story('chỉ cho phép lần này thì lần sau phải duyệt lại', async (mac, phone) => {
  const { id, digits } = await ask(mac, phone)
  mac.send({ t: 'pair-answer', id, digits, allow: true })
  await mac.expect('session', m => m.on)
  await phone.picture()
  await comeBack(mac, phone)
  await phone.sees('Thiết bị này chưa được phép')
})

story('chủ máy từ chối', async (mac, phone) => {
  const { id } = await ask(mac, phone)
  mac.send({ t: 'pair-answer', id })
  await phone.page.getByText('MacBook đã từ chối').waitFor()
  await phone.sees('Thiết bị này chưa được phép')
  await phone.shot('7-bi-tu-choi')
  assert.equal(mac.has('session'), false)
})

story('người lạ không vào được khi chủ máy chưa bấm thêm thiết bị', async (mac, phone) => {
  await phone.page.getByLabel('Mã 10 số').fill('1234567890')
  await phone.button('Tiếp tục').click()
  await phone.page.getByText('Mã không đúng hoặc đã hết hạn').waitFor()
  for (let i = 0; i < 6; i++) await phone.button('Tiếp tục').click({ delay: 30 })
  await phone.page.getByText('Thử quá nhiều lần').waitFor()
  await pause(200)
  assert.equal(mac.has('pair-ask') || mac.has('session'), false)
})

story('bấm Dừng trong lúc iPhone đang quét Face ID', async (mac, phone) => {
  await remember(mac, phone)
  await comeBack(mac, phone)
  let release
  const held = new Promise(done => (release = done))
  await phone.page.route('**/api/login', async route => {
    await held // the face is scanned, the answer is still on its way
    await route.continue()
  })
  const sent = phone.page.waitForRequest('**/api/login')
  await phone.button('Vào bằng Face ID').click()
  await sent
  mac.access(false)
  await pause(100)
  release()
  await phone.sees('MacBook đang tắt truy cập từ xa')
  await phone.shot('8-dang-tat')
  mac.access(true)
  await phone.sees('Thiết bị đã được nhớ') // by itself, without a reload
  await pause(300)
  assert.equal(mac.has('session', m => m.on), false)
})

story('bấm Dừng khi đang điều khiển', async (mac, phone) => {
  await remember(mac, phone)
  await phone.field.fill('đang gõ ')
  await mac.until('the text', () => mac.text === 'đang gõ ')
  mac.access(false)
  await mac.expect('session', m => !m.on)
  await phone.sees('MacBook đang tắt truy cập từ xa')
  const { length } = mac.inputs
  await phone.page.keyboard.insertText('chữ sau khi dừng ')
  await pause(500)
  assert.equal(mac.inputs.length, length)
  assert.equal(await phone.page.evaluate(() => document.querySelector('video').srcObject), null, 'the last picture is gone')
  mac.access(true)
  await phone.sees('Thiết bị đã được nhớ')
  await pause(300)
  assert.equal(mac.session, false, 'turning it on again does not bring the old session back')
})

story('phiên hết trên Mac thì trang nói rõ và phải quét lại Face ID', async (mac, phone) => {
  const connect = phone.page.waitForRequest('**/api/connect')
  await remember(mac, phone)
  const { token } = (await connect).postDataJSON()
  // As after ten minutes without a touch: the Mac ends the session while the page still shows it.
  await phone.page.evaluate(token => fetch('/api/leave', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token }),
  }), token)
  await phone.sees('Thiết bị đã được nhớ')
  // The page cannot know which of the two it was.
  await phone.page.getByText('Phiên trước đã hết. MacBook tự ngắt khi rời trang này quá 1 phút, hoặc 10 phút không ai chạm iPhone.').waitFor()
  await phone.shot('18-phien-da-het')
  assert.equal(mac.session, false)
  await phone.button('Vào bằng Face ID').click()
  await mac.expect('session', m => m.on)
  await phone.picture()
})

story('rớt mạng giữa lúc gõ rồi tự nối lại, chữ đủ và không lặp', async (mac, phone) => {
  const relay = new Relay()
  await phone.page.route('**/api/connect', async route => {
    if (!relay.toMac || !relay.toPhone) return route.abort('internetdisconnected')
    const response = await route.fetch()
    const json = await response.json()
    if (json.answer) json.answer = await relay.through(json.answer)
    await route.fulfill({ response, json })
  })
  try {
    await remember(mac, phone)
    const type = async text => { for (const c of text) await phone.page.keyboard.insertText(c) }
    await phone.field.focus()
    await type('Một hai ')
    await mac.until('the first words', () => mac.text === 'Một hai ')

    // What the phone says still arrives, but it hears nothing back, so it will repeat itself.
    relay.toPhone = false
    await type('ba bốn ')
    await mac.until('the next words', () => mac.text === 'Một hai ba bốn ')
    relay.toMac = false
    await type('năm sáu ')
    await phone.page.getByText('Đang nối lại').waitFor({ timeout: 12_000 })
    await phone.shot('9-dang-noi-lai')
    await phone.picture() // the last one stays, so that one can go on reading
    await type('bảy ')
    await phone.tap(200, 300) // nobody clicks on a frozen picture
    await pause(500)
    assert.equal(mac.text, 'Một hai ba bốn ')
    relay.toMac = relay.toPhone = true

    await mac.until('all words', () => mac.text === 'Một hai ba bốn năm sáu bảy ', 12_000)
    await phone.page.getByText('Đang nối lại').waitFor({ state: 'hidden' })
    await phone.picture()
    await pause(300)
    assert.equal(mac.text, 'Một hai ba bốn năm sáu bảy ')
    assert.equal(mac.inputs.some(i => i.t === 'down'), false)
    assert.equal(mac.has('session', m => !m.on), false, 'still the same session, no Face ID')
  } finally {
    relay.close()
  }
})

story('chuyển sang ứng dụng khác rồi quay lại', async (mac, phone) => {
  await remember(mac, phone)
  const connects = []
  phone.page.on('request', r => r.url().endsWith('/api/connect') && connects.push(r))
  const show = state => phone.page.evaluate(state => {
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => state })
    Object.defineProperty(document, 'hidden', { configurable: true, get: () => state === 'hidden' })
    document.dispatchEvent(new Event('visibilitychange'))
  }, state)
  await phone.slide([100, 300], [150, 300], { hold: 500, lift: false })
  await mac.until('the button', () => mac.inputs.some(i => i.t === 'down'))
  await show('hidden')
  await mac.until('the button let go', () => mac.inputs.some(i => i.t === 'up'))
  await phone.touch('touchCancel')
  const { tip } = await phone.pointer()
  await pause(3500) // the phone sleeps, the Mac pauses
  await show('visible')
  await mac.until('a new connection', () => connects.length === 1)
  await phone.picture()
  const now = (await phone.pointer()).tip
  assert.ok(Math.abs(now.x - tip.x) < 1 && Math.abs(now.y - tip.y) < 1, `the pointer has jumped: ${JSON.stringify({ tip, now })}`)
  await phone.field.fill('còn đây ')
  await mac.until('the text', () => mac.text === 'còn đây ')
  assert.equal(mac.has('session', m => !m.on), false)
})

story('đang có người điều khiển thì máy khác không vào được', async (mac, phone, another) => {
  await remember(mac, phone)
  await phone.button('Thoát').click()
  await mac.expect('session', m => !m.on)
  await phone.sees('Thiết bị đã được nhớ')
  assert.equal(await phone.page.locator('#notice').textContent(), '', 'whoever leaves knows why the session is over')
  const second = await another()
  await remember(mac, second)

  await phone.button('Vào bằng Face ID').click()
  await phone.page.getByText('Một thiết bị khác đang dùng MacBook').waitFor()
  mac.send({ t: 'pair-open' })
  assert.equal((await mac.expect('error')).error, 'busy', 'no new devices while somebody controls the Mac')
  await second.field.fill('vẫn đang dùng ')
  await mac.until('the text', () => mac.text === 'vẫn đang dùng ')

  await second.button('Thoát').click()
  await mac.expect('session', m => !m.on)
  await phone.button('Vào bằng Face ID').click()
  await mac.expect('session', m => m.on)
})

story('mất cookie thì phải duyệt lại, dù còn khóa Face ID', async (mac, phone) => {
  await remember(mac, phone)
  await phone.context.clearCookies()
  await comeBack(mac, phone)
  await phone.sees('Thiết bị này chưa được phép')
})

story('xóa thiết bị trên Mac thì bị ngắt và phải duyệt lại', async (mac, phone) => {
  await remember(mac, phone)
  const { devices: list } = await mac.expect('devices', m => m.devices?.length === 1)
  mac.send({ t: 'forget', id: list[0].id })
  await mac.expect('session', m => !m.on)
  await phone.sees('Thiết bị này chưa được phép')
})

story('gõ tiếng Việt, sửa chữ, dán và Enter', async (mac, phone) => {
  await remember(mac, phone)
  const sentence = sentences[0]
  await phone.field.focus()
  for (const c of sentence) await phone.page.keyboard.insertText(c)
  const cut = sentence.lastIndexOf(' ') + 1
  await mac.until('all finished words', () => mac.text === sentence.slice(0, cut) || mac.text === sentence)
  await phone.shot('10-go-chu')
  await phone.page.keyboard.press('Enter')
  await mac.until('Return', () => mac.lines.length === 1)
  assert.deepEqual(mac.lines, [sentence])
  assert.equal(await phone.field.inputValue(), '')
  assert.equal(mac.inputs.some(i => i.t === 'erase'), false)

  // The keyboard puts the marks on afterwards.
  await phone.page.keyboard.insertText('toi di hoc ')
  await mac.until('plain words', () => mac.text === 'toi di hoc ')
  await phone.field.evaluate(e => e.setSelectionRange(0, 10))
  await phone.page.keyboard.insertText('tôi đi học')
  await mac.until('words with marks', () => mac.text === 'tôi đi học ')

  await phone.field.evaluate(e => {
    e.setSelectionRange(e.value.length, e.value.length)
    const clipboardData = new DataTransfer()
    clipboardData.setData('text/plain', 'dòng một\ndòng hai 👨‍👩‍👧‍👦')
    e.dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }))
  })
  await mac.until('pasted text', () => mac.text === 'tôi đi học dòng một dòng hai 👨‍👩‍👧‍👦')
  assert.equal(mac.lines.length, 1, 'a pasted line break is not Return')

  // The unfinished word goes out when the keyboard is closed.
  await phone.page.keyboard.insertText(' xong')
  await pause(200)
  assert.doesNotMatch(mac.text, /xong/)
  await phone.field.blur()
  await mac.until('the last word', () => mac.text.endsWith(' xong'))
})

story('cử chỉ trên hình', async (mac, phone) => {
  await remember(mac, phone)
  mac.kinds()
  const before = await phone.pointer()
  await phone.slide([100, 400], [180, 360])
  await pause(150)
  const moved = await phone.pointer()
  assert.ok(moved.tip.x > before.tip.x + 60 && moved.tip.y < before.tip.y - 25, JSON.stringify({ before, moved }))
  const last = mac.inputs.at(-1)
  assert.equal(mac.kinds(), 'move')
  // The Mac's pointer and the drawn one are in the same place.
  const near = (tip, picture, at) => {
    assert.ok(Math.abs(picture.x + picture.w * (at.x ?? 0) - tip.x) < 2, 'left or right of it')
    assert.ok(Math.abs(picture.y + picture.h * (at.y ?? 0) - tip.y) < 2, 'above or below it')
  }
  near(moved.tip, moved.picture, last)

  await phone.tap(50, 500)
  await mac.until('a click', () => mac.inputs.length === 2)
  assert.deepEqual([mac.inputs[0].x, mac.inputs[0].y, mac.inputs[0].b ?? 0], [last.x, last.y, 0])
  assert.equal(mac.kinds(), 'down up')

  await phone.slide([100, 300], [160, 300], { hold: 450 })
  await mac.until('the end of the drag', () => mac.inputs.at(-1)?.t === 'up')
  assert.equal(mac.kinds(), 'down move up')

  await phone.slide([100, 400], [100, 300], { fingers: 2 })
  await mac.until('scrolling', () => mac.inputs.length >= 6)
  assert.ok(mac.inputs.every(i => i.t === 'wheel' && i.y > 0))
  mac.kinds()

  await phone.touch('touchStart', [100, 300], [160, 300])
  await phone.touch('touchEnd')
  await mac.until('a right click', () => mac.inputs.length === 2)
  assert.ok(mac.inputs.every(i => i.b === 1))

  await phone.touch('touchStart', [180, 200], [220, 200])
  for (let i = 1; i <= 10; i++) await phone.touch('touchMove', [180 - 8 * i, 200], [220 + 8 * i, 200])
  await phone.touch('touchEnd')
  await pause(100)
  const zoomed = await phone.pointer()
  assert.ok(zoomed.picture.w > 2 * moved.picture.w, 'zoomed in')
  await phone.shot('11-phong-to')
  mac.send({ t: 'pointer', x: 0.98, y: 0.98 }) // someone moved the mouse on the Mac
  await pause(200)
  const { tip, glass, picture } = await phone.pointer()
  near(tip, picture, { x: 0.98, y: 0.98 })
  assert.ok(tip.x < glass.x + glass.w && tip.y < glass.y + glass.h, 'the pointer stays in view')
})

story('hai ngón chạm cùng lúc vào hai chỗ khác nhau trên hình', async (mac, phone) => {
  await remember(mac, phone)
  mac.kinds()
  const before = await phone.pointer()
  // Chromium reports one finger after the other. Safari may report both at once, to each of the
  // elements that they are on, and names all fingers each time.
  const both = (type, ...points) => phone.page.evaluate(({ type, points }) => {
    globalThis.under ??= points.map(([x, y]) => document.elementFromPoint(x, y))
    const all = points.map(([clientX, clientY], identifier) => new Touch({ identifier, target: under[identifier], clientX, clientY }))
    const touches = type === 'touchend' ? [] : all
    for (const target of new Set(under)) {
      target.dispatchEvent(new TouchEvent(type, {
        bubbles: true, cancelable: true, changedTouches: all, touches, targetTouches: touches.filter(t => t.target === target),
      }))
    }
    if (type === 'touchend') delete globalThis.under
  }, { type, points })
  const onPicture = [180, before.picture.y + before.picture.h - 20]
  const below = [180, before.picture.y + before.picture.h + 20]
  const places = await phone.page.evaluate(points => points.map(([x, y]) => document.elementFromPoint(x, y).id), [onPicture, below])
  assert.notEqual(places[0], places[1], 'the fingers are on different elements')

  await both('touchstart', onPicture, below)
  for (let i = 1; i <= 10; i++) await both('touchmove', [180, onPicture[1] - 8 * i], [180, below[1] + 8 * i])
  await both('touchend', [180, onPicture[1] - 80], [180, below[1] + 80])
  const zoomed = await phone.pointer()
  assert.ok(zoomed.picture.w > 2 * before.picture.w, `zoomed in, ${JSON.stringify({ before, zoomed })}`)
  assert.equal(mac.kinds(), '')

  await both('touchstart', onPicture, below)
  await both('touchend', onPicture, below)
  await mac.until('a right click', () => mac.inputs.length >= 2)
  await pause(100)
  assert.ok(mac.inputs.every(i => i.b === 1))
  assert.equal(mac.kinds(), 'down up')
})

story('thanh phím và phím tắt', async (mac, phone) => {
  await remember(mac, phone)
  const keys = () => mac.inputs.splice(0).filter(i => i.t === 'key').map(i => `${i.down ? '+' : '-'}${i.k}${i.f ? `/${i.f}` : ''}`).join(' ')
  const press = name => phone.button(name).tap()
  const expect = async want => {
    await mac.until(want, () => mac.inputs.filter(i => i.t === 'key').length >= want.split(' ').length)
    assert.equal(keys(), want)
  }
  await press('esc')
  await expect('+53 -53')
  await press('Lên')
  await expect('+126 -126')
  await press('Chép')
  await expect('+8/8 -8/8')
  await press('Dán')
  await expect('+9/8 -9/8')
  await press('Hoàn tác')
  await expect('+6/8 -6/8')

  // Command stays on for one key, also one from the phone's own keyboard.
  await press('Command')
  assert.equal(await phone.button('Command').getAttribute('aria-pressed'), 'true')
  await phone.shot('12-phim-command')
  await phone.field.focus()
  await phone.page.keyboard.insertText('t')
  await expect('+17/8 -17/8')
  assert.equal(await phone.button('Command').getAttribute('aria-pressed'), 'false')
  assert.equal(await phone.field.inputValue(), '')
  await press('Command')
  await press('Shift')
  await press('Trái')
  await expect('+123/9 -123/9')
  await phone.page.keyboard.insertText('t ')
  await mac.until('a plain letter', () => mac.text === 't ')

  // Command and a click, for example to open a link in a new tab.
  await press('Command')
  mac.inputs.length = 0
  await phone.tap(100, 300)
  await mac.until('the click', () => mac.inputs.length === 2)
  assert.ok(mac.inputs.every(i => i.f === 8))
  mac.inputs.length = 0

  // A key on the bar first finishes the word that is being typed.
  mac.field = []
  await phone.page.keyboard.insertText('xong rồi')
  await press('Xóa')
  await mac.until('the word and Delete', () => mac.text === 'xong rồ')
  assert.equal(await phone.field.inputValue(), '')
  await phone.page.keyboard.insertText('i nhé')
  await press('Enter')
  await mac.until('Return', () => mac.lines.at(-1) === 'xong rồi nhé')

  // Holding a key repeats it.
  mac.inputs.length = 0
  const box = await phone.button('Xóa').boundingBox()
  await phone.touch('touchStart', [box.x + box.width / 2, box.y + box.height / 2])
  await pause(1000)
  await phone.touch('touchEnd')
  await pause(300)
  const { length } = mac.inputs
  assert.ok(length > 10 && length % 2 === 0, `${length / 2} presses in one second`)
  await pause(300)
  assert.equal(mac.inputs.length, length, 'it stops with the finger')
  assert.equal(await phone.field.evaluate(e => e === document.activeElement), true, 'the keyboard stays open')
})

story('bố cục khi mở bàn phím và khi xoay ngang', async (mac, phone, another) => {
  const fits = async (phone, name) => {
    const { tip, glass, picture } = await phone.pointer()
    const { width, height } = phone.page.viewportSize()
    assert.ok(glass.h > 60 && glass.y >= 0, `${name}: the picture has no room`)
    assert.ok(tip.x >= glass.x && tip.x <= glass.x + glass.w && tip.y >= glass.y && tip.y <= glass.y + glass.h, `${name}: the pointer is out of view`)
    assert.ok(Math.abs(picture.w / picture.h - 1.6) < 0.01, `${name}: the picture is stretched`)
    const hint = phone.page.locator('#hint')
    if (await hint.isVisible()) assert.ok((await hint.boundingBox()).y >= picture.y + picture.h - 0.5, `${name}: the picture covers a part of the hint`)
    const all = await phone.page.locator('#bar button, #bar input').evaluateAll(list => list.map(e => {
      const r = e.getBoundingClientRect()
      return { name: e.getAttribute('aria-label') ?? e.textContent, x: r.x, y: r.y, right: r.right, bottom: r.bottom, wide: e.scrollWidth > e.clientWidth + 1 && e.tagName === 'BUTTON' }
    }))
    assert.equal(all.length, 17)
    for (const k of all) {
      assert.ok(k.x >= 0 && k.right <= width + 0.5 && k.y >= 0 && k.bottom <= height + 0.5, `${name}: "${k.name}" is cut off ${JSON.stringify(k)}`)
      assert.ok(k.y >= glass.y + glass.h - 0.5 || k.x >= glass.x + glass.w - 0.5, `${name}: "${k.name}" lies on the picture`)
      assert.ok(k.right - k.x >= 30 && k.bottom - k.y >= 32, `${name}: "${k.name}" is too small`)
      assert.equal(k.wide, false, `${name}: the words on "${k.name}" do not fit`)
    }
    await phone.shot(name)
  }
  await remember(mac, phone)
  await phone.slide([100, 300], [240, 420])
  await fits(phone, '13-doc')
  assert.ok(await phone.page.locator('#hint').isVisible(), 'nobody learns what the fingers do')
  await phone.page.setViewportSize({ width: 393, height: 390 }) // the keyboard takes the rest
  await pause(200)
  await fits(phone, '14-doc-ban-phim')
  await phone.page.setViewportSize({ width: 734, height: 343 })
  await pause(200)
  await fits(phone, '15-ngang')
  await phone.page.setViewportSize({ width: 734, height: 160 })
  await pause(200)
  await fits(phone, '16-ngang-ban-phim')
  await phone.page.setViewportSize({ width: 320, height: 454 }) // the smallest iPhone
  await pause(200)
  await fits(phone, '17-man-hinh-nho')
})
