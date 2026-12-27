// The whole way in a real browser the size of an iPhone, then as on a PC: page, simulated Face ID or
// Windows Hello, network part, stand-in Mac.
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

const PC = 'Desktop Chrome'
const AT_ONCE = 700 // ms, less than what an unfinished word waits

// Phone is one browser with its own cookies and its own Face ID. With the name PC it is one on Windows.
class Phone {
  static async open(name = 'iPhone 15') {
    const phone = new Phone()
    phone.lock = name === PC ? 'Windows Hello' : 'Face ID'
    phone.context = await browser.newContext({ ...devices[name], locale: 'vi-VN' })
    phone.context.setDefaultTimeout(10_000)
    phone.page = await phone.context.newPage()
    phone.cdp = await phone.context.newCDPSession(phone.page)
    phone.trouble = []
    phone.page.on('pageerror', e => phone.trouble.push(`error: ${e.message}`))
    phone.page.on('console', m => {
      const expected = /^Failed to load resource/ // some tests provoke refusals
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

  // Keys as an input method presses them: they come from no place on the keyboard.
  async made(key, vk, modifiers = 0) {
    const same = { key, code: '', windowsVirtualKeyCode: vk, modifiers }
    await this.cdp.send('Input.dispatchKeyEvent', { type: 'rawKeyDown', ...same })
    await this.cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', ...same })
  }

  async close() {
    await this.context.close()
    assert.deepEqual(this.trouble, [])
  }
}

// Runs a test with a fresh Mac and one phone.
const story = (name, body, kind) => test(name, async () => {
  const mac = await new Mac(frames).start()
  const phones = []
  const another = async kind => {
    const phone = await Phone.open(kind)
    phones.push(phone)
    return phone
  }
  try {
    await body(mac, await another(kind), another)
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

const onPC = (name, body) => story(`PC: ${name}`, body, PC)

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
  await phone.button(`Tạo khóa ${phone.lock}`).click()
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

  const { name: controls, id: known } = await mac.expect('session')
  assert.equal(controls, 'iPhone của tôi')
  assert.deepEqual(mac.devices.map(d => d.id), [known])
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

story('gõ trong phiên thứ hai cũng đủ chữ', async (mac, phone) => {
  await remember(mac, phone)
  await phone.field.focus()
  await phone.page.keyboard.insertText('phiên đầu ')
  await mac.until('the first text', () => mac.text === 'phiên đầu ')
  await phone.button('Thoát').click()
  await mac.expect('session', m => !m.on)
  await phone.button('Vào bằng Face ID').click()
  await mac.expect('session', m => m.on)
  await phone.picture()
  mac.field = []
  await phone.field.focus()
  await phone.page.keyboard.insertText('một ')
  await phone.page.keyboard.insertText('hai ')
  await mac.until('the text of the second session', () => mac.text === 'một hai ')
})

story('không quét được Face ID thì không vào', async (mac, phone) => {
  await remember(mac, phone)
  await comeBack(mac, phone)
  await phone.cdp.send('WebAuthn.setUserVerified', { authenticatorId: phone.faceId, isUserVerified: false })
  await phone.button('Vào bằng Face ID').click()
  await phone.page.getByText('Chưa xác nhận được bằng Face ID').waitFor()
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
  await phone.page.getByText('Phiên trước đã hết. MacBook tự ngắt khi rời trang này quá 1 phút, hoặc 10 phút không ai dùng.').waitFor()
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
  mac.remember([])
  await mac.expect('session', m => !m.on)
  await phone.sees('Thiết bị này chưa được phép')
})

story('Mac không nhớ được thiết bị thì không cho vào', async (mac, phone) => {
  mac.remembers = false
  const { id, digits } = await ask(mac, phone, 'iPhone của tôi')
  mac.send({ t: 'pair-answer', id, digits, allow: true, keep: true })
  await phone.button('Tạo khóa Face ID').click()
  await phone.page.getByText('MacBook chưa nhớ được thiết bị này').waitFor()
  assert.equal(mac.session, false)
  assert.deepEqual(await phone.context.cookies(), [])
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

story('ngừng tay thì từ đang gõ dở cũng sang Mac, bỏ dấu sau vẫn đúng', async (mac, phone) => {
  await remember(mac, phone)
  const { keyboard } = phone.page
  await phone.field.focus()
  for (const letter of 'tieng') await keyboard.insertText(letter)
  await pause(500)
  assert.equal(mac.text, '')
  await mac.until('the half word', () => mac.text === 'tieng')
  await phone.field.evaluate(e => e.setSelectionRange(0, 5)) // the keyboard writes the word anew
  await keyboard.insertText('tiếng')
  await keyboard.insertText(' ')
  await mac.until('the word with its marks', () => mac.text === 'tiếng ')
})

// A key of the iPhone. In Telex it takes back some letters and writes others, one event for each.
async function key(phone, key, text = key, takes = 0) {
  const same = { key, code: '', windowsVirtualKeyCode: 0 }
  await phone.cdp.send('Input.dispatchKeyEvent', { type: 'rawKeyDown', ...same })
  for (; takes > 0; takes--) await phone.page.evaluate(() => document.execCommand('delete'))
  await phone.page.keyboard.insertText(text)
  await phone.cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', ...same })
}

story('Mac đang ở ô mật khẩu thì iPhone gõ vào ô mật khẩu, đúng từng phím', async (mac, phone) => {
  mac.secrets = ['vieetj', 'từ kho', 'tôi2']
  await remember(mac, phone)
  const { page } = phone
  const { keyboard } = page
  const password = page.getByLabel('Gõ mật khẩu')
  const focused = field => field.evaluate(e => e === document.activeElement)
  assert.equal(await password.isVisible(), false)
  await phone.field.focus()
  for (const letter of 'tên') await keyboard.insertText(letter)

  // The keyboard stays open, and what is unfinished was meant for the Mac.
  mac.send({ t: 'secret', on: true })
  await password.waitFor()
  await mac.until('the word before', () => mac.text === 'tên')
  assert.ok(await focused(password), 'the keyboard closes')
  assert.equal(await password.getAttribute('type'), 'password')
  assert.equal(await phone.field.isVisible(), false)
  assert.equal(await phone.field.inputValue(), '')

  // Telex goes on in a password field, but a password is made of the keys. Nobody waits for a word to end.
  mac.field = []
  for (const [letter, ...how] of [['v'], ['i'], ['e'], ['e', 'ê', 1], ['t'], ['j', 'ệt', 2]]) {
    await key(phone, letter, ...how)
    await mac.until(`the key ${letter}`, () => mac.text.endsWith(letter), AT_ONCE)
  }
  assert.equal(mac.text, 'vieetj')
  assert.equal(await password.inputValue(), 'vieetj')
  assert.equal(mac.inputs.some(i => i.t === 'erase'), false)
  await password.evaluate(e => e.setSelectionRange(4, 4))
  await key(phone, 'x')
  await mac.until('a letter in the middle', () => mac.text === 'vieextj')
  await keyboard.press('Backspace')
  await mac.until('without it', () => mac.text === 'vieetj')
  await phone.shot('18-mat-khau')
  await keyboard.press('Enter')
  await mac.until('Return', () => mac.lines.at(-1) === 'vieetj')
  assert.equal(await password.inputValue(), '')

  // The iPhone fills in a password that it knows. No key was pressed for that.
  await key(phone, 'a')
  await mac.until('a letter', () => mac.text === 'a')
  await pause(600)
  await password.evaluate(e => {
    e.value = 'từ kho'
    e.dispatchEvent(new Event('input', { bubbles: true }))
  })
  await mac.until('the known password', () => mac.text === 'từ kho')
  await phone.button('Xóa').tap()
  await mac.until('Delete', () => mac.text === 'từ kh')
  assert.ok(await focused(password), 'a key on the bar closes the keyboard')

  // The connection was renewed: the Mac says it again, and nothing gets lost.
  await key(phone, 'o')
  mac.send({ t: 'secret', on: true })
  await key(phone, '2')
  await mac.until('both letters', () => mac.text === 'từ kho2')
  assert.equal(await password.inputValue(), 'o2')

  mac.send({ t: 'secret' })
  await phone.field.waitFor()
  assert.ok(await focused(phone.field), 'the keyboard closes')
  assert.equal(await password.isVisible(), false)
  assert.equal(await password.inputValue(), '')
  mac.field = []
  await keyboard.insertText('tô')
  await pause(200)
  assert.equal(mac.text, '', 'a word is not finished')

  // Some apps on a Mac always say that they want a password.
  mac.send({ t: 'secret', on: true })
  await password.waitFor()
  await mac.until('the word before', () => mac.text === 'tô')
  await phone.button('Hiện chữ').tap()
  await phone.field.waitFor()
  assert.ok(await focused(phone.field), 'the keyboard closes')
  assert.equal(await phone.button('Hiện chữ').isVisible(), false)
  await keyboard.insertText('i')
  await pause(200)
  assert.equal(mac.text, 'tô')
  await keyboard.insertText(' ')
  await mac.until('the word', () => mac.text === 'tôi ')

  // With the keyboard closed it stays closed. The next one begins with the usual field.
  mac.send({ t: 'secret' })
  await phone.field.blur()
  mac.send({ t: 'secret', on: true })
  await password.waitFor()
  assert.equal(await focused(password), false)
  await phone.button('Thoát').tap()
  await phone.button('Vào bằng Face ID').tap()
  await phone.field.waitFor()
  assert.equal(await password.isVisible(), false)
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

  const marked = () => phone.page.evaluate(() => getComputedStyle(document.getElementById('pointer')).filter.includes('rgb(47, 111, 228)'))
  assert.equal(await marked(), false)
  await phone.slide([100, 300], [160, 300], { hold: 450, lift: false })
  assert.equal(await marked(), true, 'it shows that it holds something')
  await phone.touch('touchEnd')
  await mac.until('the end of the drag', () => mac.inputs.at(-1)?.t === 'up')
  assert.equal(await marked(), false)
  assert.equal(mac.kinds(), 'down move up')

  await phone.slide([100, 400], [100, 300], { fingers: 2 })
  await mac.until('scrolling', () => mac.inputs.length >= 6)
  assert.ok(mac.inputs.every(i => i.t === 'wheel' && i.y > 0))
  mac.kinds()
  await pause(300)
  const way = mac.inputs.splice(0).map(i => (assert.equal(i.t, 'wheel'), i.y))
  assert.ok(way.length > 8 && way[0] > way.at(-1) && way.at(-1) > 0, `after the fingers have lifted it goes on, slower and slower: ${way}`)
  await phone.tap(50, 500)
  mac.kinds()
  await pause(300)
  assert.equal(mac.kinds(), '', 'a touch stops it and does nothing else')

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

// A pointer as the Mac draws it: twice as many pixels as it is large.
async function drawn(color, w, h) {
  const page = await browser.newPage({ viewport: { width: 2 * w, height: 2 * h } })
  await page.setContent(`<style>body { margin: 0; background: ${color} }</style>`)
  const png = (await page.screenshot()).toString('base64')
  await page.close()
  return { t: 'cursor', w, h, png }
}

const pointerLooks = async (mac, phone) => {
  await remember(mac, phone)
  const look = () => phone.page.evaluate(() => {
    const shown = [...document.querySelectorAll('#pointer > *')].filter(e => e.getClientRects().length)
    const [r, tip] = [shown[0].getBoundingClientRect(), document.getElementById('pointer').getBoundingClientRect()]
    let color
    if (shown[0].getContext) {
      const g = document.createElement('canvas').getContext('2d', { willReadFrequently: true })
      g.drawImage(shown[0], 0, 0)
      color = g.getImageData(shown[0].width / 2, shown[0].height / 2, 1, 1).data
    }
    return { count: shown.length, x: Math.round(tip.x - r.x), y: Math.round(tip.y - r.y), w: r.width, h: r.height, color: color?.join() }
  })
  const until = async (what, want) => {
    for (const end = Date.now() + 3000; ;) {
      const now = await look()
      if (JSON.stringify(now) === JSON.stringify(want)) return
      assert.ok(Date.now() < end, `${what}: ${JSON.stringify(now)}`)
      await pause(30)
    }
  }
  const arrow = await look()
  assert.deepEqual([arrow.count, arrow.color], [1, undefined], 'an arrow until the Mac says more')
  const [red, green] = [{ ...await drawn('#f00', 24, 40), x: 3, y: 5 }, { ...await drawn('#0f0', 9, 18), x: 4, y: 9 }]
  mac.send(red)
  await until('the picture, its tip where the pointer is', { count: 1, x: 3, y: 5, w: 24, h: 40, color: '255,0,0,255' })
  for (let i = 0; i < 5; i++) for (const picture of [red, green]) mac.send(picture)
  await until('the last of many', { count: 1, x: 4, y: 9, w: 9, h: 18, color: '0,255,0,255' })
  await phone.shot(phone.lock === 'Face ID' ? '12-con-tro' : '24-pc-con-tro')
  mac.send({ t: 'cursor', w: 9, h: 18, png: 'aGk=' })
  await until('an arrow instead of a broken picture', arrow)
  mac.send(green)
  await until('a picture again', { count: 1, x: 4, y: 9, w: 9, h: 18, color: '0,255,0,255' })
  mac.send({ t: 'cursor' })
  await until('an arrow when there is none', arrow)
  mac.send(red)
  mac.send({ t: 'cursor' })
  await pause(300)
  await until('an arrow although the picture before it takes longer', arrow)
}
story('con trỏ đổi hình theo Mac', pointerLooks)
onPC('con trỏ đổi hình theo Mac', pointerLooks)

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
    const all = await phone.page.locator('#bar :is(button, input):visible').evaluateAll(list => list.map(e => {
      const r = e.getBoundingClientRect()
      return { name: e.getAttribute('aria-label') ?? e.textContent, x: r.x, y: r.y, right: r.right, bottom: r.bottom, wide: e.scrollWidth > e.clientWidth + 1 && e.tagName === 'BUTTON' }
    }))
    assert.equal(all.length, await phone.button('Hiện chữ').isVisible() ? 18 : 17)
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
  for (const secret of [false, true]) {
    mac.send({ t: 'secret', on: secret })
    for (const [name, width, height] of [
      ['14-doc-ban-phim', 393, 390], ['15-ngang', 734, 343], ['16-ngang-ban-phim', 734, 160], ['17-man-hinh-nho', 320, 454],
    ]) {
      await phone.page.setViewportSize({ width, height }) // the keyboard takes the rest
      await pause(200)
      await fits(phone, secret ? `${name}-mat-khau` : name)
    }
  }
})

// From here on with the mouse and the keyboard of a PC.

const keysOf = mac => mac.inputs.splice(0).filter(i => i.t === 'key' && i.down).map(i => `${i.k}${i.f ? `/${i.f}` : ''}`).join(' ')

// The place on the page of a place on the Mac.
async function spot(phone, x, y) {
  const { picture } = await phone.pointer()
  return [picture.x + picture.w * x, picture.y + picture.h * y]
}

onPC('nhớ bằng Windows Hello, lần sau vào bằng Windows Hello', async (mac, phone) => {
  await phone.sees('Thiết bị này chưa được phép')
  const { id, digits, name } = await ask(mac, phone)
  assert.equal(name, 'PC')
  mac.send({ t: 'pair-answer', id, digits, allow: true, keep: true })
  await phone.sees('MacBook đã cho phép')
  await phone.shot('20-pc-tao-khoa')
  assert.doesNotMatch(await phone.page.locator('#door').innerText(), /Face ID|iPhone/)
  await phone.button('Tạo khóa Windows Hello').click()
  await mac.expect('session', m => m.on)
  await phone.picture()
  await comeBack(mac, phone)
  await phone.sees('Thiết bị đã được nhớ')
  await phone.button('Vào bằng Windows Hello').click()
  await mac.expect('session', m => m.on)
  await phone.picture()
})

onPC('chưa bật Windows Hello thì trang nói phải làm gì', async (mac, phone) => {
  await phone.cdp.send('WebAuthn.removeVirtualAuthenticator', { authenticatorId: phone.faceId })
  await phone.cdp.send('WebAuthn.addVirtualAuthenticator', { options: { protocol: 'ctap2', transport: 'internal', hasUserVerification: false } })
  const { id, digits } = await ask(mac, phone)
  mac.send({ t: 'pair-answer', id, digits, allow: true, keep: true })
  await phone.button('Tạo khóa Windows Hello').click()
  await phone.page.getByText('Thiết bị này chưa bật Windows Hello.').waitFor()
  await phone.sees('Thiết bị này chưa được phép')
  assert.equal(mac.session, false)
})

onPC('chuột trên hình', async (mac, phone) => {
  await remember(mac, phone)
  const { mouse } = phone.page
  mac.inputs.length = 0
  await mouse.move(...await spot(phone, 0.25, 0.75))
  await mac.until('the pointer', () => Math.abs((mac.inputs.at(-1)?.x ?? 0) - 0.25) < 0.001)
  assert.ok(Math.abs(mac.inputs.at(-1).y - 0.75) < 0.001, JSON.stringify(mac.inputs.at(-1)))
  const { tip } = await phone.pointer()
  const [x, y] = await spot(phone, 0.25, 0.75)
  assert.ok(Math.abs(tip.x - x) < 1 && Math.abs(tip.y - y) < 1, 'the drawn pointer is under the mouse')
  assert.equal(await phone.page.locator('#glass').evaluate(e => getComputedStyle(e).cursor), 'none', 'there are two pointers')

  mac.kinds()
  await mouse.down()
  await mouse.up()
  await mac.until('a click', () => mac.inputs.length === 2)
  assert.deepEqual(mac.inputs.map(i => [i.t, i.b ?? 0, i.f ?? 0]), [['down', 0, 0], ['up', 0, 0]])
  mac.kinds()

  // Ctrl and Shift on the PC are Command and Shift on the Mac.
  await phone.page.evaluate(() => addEventListener('contextmenu', e => { globalThis.menu = !e.defaultPrevented }))
  await phone.page.keyboard.down('Control')
  await phone.page.keyboard.down('Shift')
  await mouse.down({ button: 'right' })
  await mouse.up({ button: 'right' })
  await phone.page.keyboard.up('Shift')
  await phone.page.keyboard.up('Control')
  await mac.until('a right click', () => mac.inputs.length === 2)
  assert.ok(mac.inputs.every(i => i.b === 1 && i.f === 9), JSON.stringify(mac.inputs))
  assert.equal(await phone.page.evaluate(() => globalThis.menu), false, 'the menu of the browser covers the Mac')
  mac.kinds()

  // Drag to a place outside of the picture, and let go there.
  await mouse.down()
  await mouse.move(...await spot(phone, 0.5, 0.9), { steps: 5 })
  const { width, height } = phone.page.viewportSize()
  await mouse.move(width - 3, height - 3, { steps: 5 })
  await mouse.up()
  await mac.until('the end of the drag', () => mac.inputs.at(-1)?.t === 'up')
  assert.equal(mac.inputs.at(-1).y, 1)
  assert.equal(mac.kinds(), 'down move up')
  await mouse.move(width / 2, height - 5, { steps: 5 })
  await pause(150)
  assert.equal(mac.kinds(), '', 'the mouse is on the keys, not on the Mac')

  // Two buttons at once: the Mac holds none afterwards.
  await mouse.move(...await spot(phone, 0.5, 0.5))
  await pause(100)
  mac.kinds()
  await mouse.down()
  await mouse.down({ button: 'right' })
  await mouse.up()
  await mouse.up({ button: 'right' })
  await mouse.down({ button: 'middle' })
  await mouse.up({ button: 'middle' })
  await pause(200)
  assert.deepEqual(mac.inputs.filter(i => i.t !== 'move').map(i => `${i.t}${i.b ?? 0}`), ['down0', 'up0'])
  mac.kinds()

  await mouse.wheel(0, 120)
  await mac.until('scrolling', () => mac.inputs.length === 1)
  assert.deepEqual([mac.inputs[0].t, mac.inputs[0].y], ['wheel', 120])
  mac.kinds()
  await phone.page.keyboard.down('Control')
  await mouse.wheel(0, 120)
  await phone.page.keyboard.up('Control')
  await pause(200)
  assert.equal(mac.kinds(), '', 'Ctrl and the wheel zoom on a PC, and the Mac knows no such thing')

  // The page goes out of sight while the button is held.
  await mouse.down()
  await mac.until('the button', () => mac.inputs.some(i => i.t === 'down'))
  await phone.page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { configurable: true, get: () => true })
    document.dispatchEvent(new Event('visibilitychange'))
  })
  await mac.until('the button let go', () => mac.inputs.some(i => i.t === 'up'))
  await mouse.up()
})

onPC('gõ thẳng sang Mac, phím và phím tắt', async (mac, phone) => {
  await remember(mac, phone)
  const { keyboard, mouse } = phone.page
  let loads = 0
  phone.page.on('load', () => loads++)

  // An input method of Windows needs the field before the first key.
  const inField = async when => assert.ok(await phone.field.evaluate(e => e === document.activeElement), `the field has no keyboard ${when}`)

  // Without a click it works too: the button that was pressed last has the keyboard then.
  await keyboard.type('xin ')
  await mac.until('the first word', () => mac.text === 'xin ')
  await mouse.click(...await spot(phone, 0.4, 0.4))
  await mac.until('the click', () => mac.inputs.at(-1)?.t === 'up')
  await inField('after a click on the picture')
  await keyboard.type('Hello, world 123')
  await keyboard.press('Enter')
  await mac.until('Return', () => mac.lines.length === 1)
  assert.deepEqual(mac.lines, ['xin Hello, world 123'])

  // Backspace first takes back what stands in the field, then what the Mac had before.
  mac.field = [...'cũ']
  await keyboard.type('ab c')
  mac.kinds()
  for (let i = 0; i < 4; i++) await keyboard.press('Backspace')
  assert.equal(await phone.field.inputValue(), '')
  await mac.until('the field and the Mac are the same', () => mac.text === 'cũ')
  assert.equal(mac.inputs.some(i => i.t === 'key'), false)
  await keyboard.press('Backspace')
  await mac.until('Delete', () => mac.text === 'c')
  mac.inputs.length = 0

  const expect = async (want, ...press) => {
    for (const key of press) await keyboard.press(key)
    const count = want.split(' ').length
    await mac.until(want, () => mac.inputs.filter(i => i.t === 'key' && i.down).length >= count)
    await pause(50)
    assert.equal(keysOf(mac), want)
  }
  await expect('8/8 9/8', 'Control+c', 'Control+v')
  await expect('6/9', 'Control+Shift+z')
  await expect('123/1 124/4', 'Shift+ArrowLeft', 'Alt+ArrowRight')
  await expect('53 48 117 115 119 116 121', 'Escape', 'Tab', 'Delete', 'Home', 'End', 'PageUp', 'PageDown')
  await expect('96 15/8 45/8', 'F5', 'Control+r', 'Control+n')
  await expect('36/1', 'Shift+Enter')
  assert.equal(loads, 0, 'the page was loaded again')
  await inField('after shortcuts')

  // A key on the bar holds for one key of the keyboard.
  await phone.button('Control').click()
  await inField('after a click on the bar')
  await expect('126/2', 'ArrowUp')
  await phone.button('Command').click()
  await expect('49/8', 'Space')
  assert.equal(await phone.field.inputValue(), '')

  // An arrow first finishes the word that is being typed.
  mac.field = []
  await keyboard.type('dở')
  await keyboard.press('ArrowLeft')
  await mac.until('the word and the arrow', () => mac.inputs.at(-1)?.t === 'key' && !mac.inputs.at(-1).down)
  assert.equal(mac.text, 'dở')
  assert.deepEqual(mac.inputs.map(i => i.t), ['text', 'key', 'key'])
})

onPC('ngừng tay thì từ đang gõ dở cũng sang Mac', async (mac, phone) => {
  await remember(mac, phone)
  const { keyboard } = phone.page
  await keyboard.type('safa')
  await pause(500)
  assert.equal(mac.text, '')
  await mac.until('the half word', () => mac.text === 'safa')
  await keyboard.type('ri ')
  await mac.until('the whole word', () => mac.text === 'safari ')
  assert.equal(mac.inputs.some(i => i.t === 'erase'), false)
})

onPC('Mac đang ở ô mật khẩu thì chữ trên PC bị che và sang ngay', async (mac, phone) => {
  mac.secrets = ['matkhau']
  await remember(mac, phone)
  const { keyboard } = phone.page
  const hidden = () => phone.field.evaluate(e => getComputedStyle(e).webkitTextSecurity)
  assert.equal(await hidden(), 'none')
  mac.send({ t: 'secret', on: true })
  await phone.button('Hiện chữ').waitFor()
  assert.equal(await hidden(), 'disc')
  let typed = ''
  for (const letter of 'matkhau') {
    await keyboard.type(letter)
    await mac.until(letter, () => mac.text === typed + letter, AT_ONCE)
    typed += letter
  }
  await phone.shot('25-pc-mat-khau')
  await keyboard.press('Enter')
  await mac.until('Return', () => mac.lines.at(-1) === 'matkhau')
  assert.equal(await phone.field.inputValue(), '')

  await phone.button('Hiện chữ').click()
  assert.equal(await hidden(), 'none')
  await keyboard.type('ab')
  await pause(200)
  assert.equal(mac.text, '', 'the click took the keyboard away, or a word is not finished')
  await keyboard.type(' ')
  await mac.until('the word', () => mac.text === 'ab ')
  mac.send({ t: 'secret' })
  mac.send({ t: 'secret', on: true })
  await phone.button('Hiện chữ').waitFor()
  assert.equal(await hidden(), 'disc')
})

// Types as a person does with Unikey or OpenKey: the letter comes from the keyboard, then the program
// takes it back and writes the one with marks. How it does that differs.
const remedies = {
  'xóa rồi viết lại': async (phone, letters) => {
    await phone.made('Backspace', 8)
    await phone.page.keyboard.insertText(letters)
  },
  'thêm ký tự rỗng rồi xóa': async (phone, letters) => {
    await phone.page.keyboard.insertText('\u202f')
    await phone.made('Backspace', 8)
    await phone.made('Backspace', 8)
    await phone.page.keyboard.insertText(letters)
  },
  'bôi đen rồi viết đè': async (phone, letters) => {
    await phone.made('ArrowLeft', 37, 8)
    await phone.page.keyboard.insertText(letters)
  },
  'dán': async (phone, letters) => {
    await phone.made('Backspace', 8)
    await phone.page.evaluate(text => navigator.clipboard.writeText(text), letters)
    await phone.made('Insert', 45, 8)
  },
}
for (const [way, correct] of Object.entries(remedies)) {
  onPC(`gõ tiếng Việt với Unikey, ${way}`, async (mac, phone) => {
    await phone.context.grantPermissions(['clipboard-read', 'clipboard-write'])
    await remember(mac, phone)
    await phone.page.mouse.click(...await spot(phone, 0.5, 0.5))
    const list = sentences.slice(0, 5)
    for (const [i, sentence] of list.entries()) {
      for (const [j, letter] of [...sentence].entries()) {
        const plain = letter.normalize('NFD').replace(/\p{M}/gu, '').replace('đ', 'd').replace('Đ', 'D')
        if (/^[ -~]$/.test(plain)) await phone.page.keyboard.press(plain === ' ' ? 'Space' : plain)
        else await phone.page.keyboard.insertText(plain)
        if (i === 1 && j % 9 === 4) await pause(1100) // thinks for a while in the middle of a word
        if (plain !== letter) await correct(phone, letter)
      }
      await phone.page.keyboard.press('Enter')
    }
    await mac.until('all sentences', () => mac.lines.length === list.length)
    assert.deepEqual(mac.lines, list)
    assert.equal(mac.inputs.some(i => i.t === 'key' && i.k !== 36), false, 'keys of the input method went to the Mac')
  })
}

onPC('bộ gõ có sẵn của Windows đang soạn dở mà bấm phím khác', async (mac, phone) => {
  await remember(mac, phone)
  const compose = (text, at = text.length) => phone.cdp.send('Input.imeSetComposition', { text, selectionStart: at, selectionEnd: at })
  await phone.page.mouse.click(...await spot(phone, 0.5, 0.5))
  await mac.until('the click', () => mac.inputs.at(-1)?.t === 'up')
  mac.inputs.length = 0
  for (const text of ['t', 'to', 'tô', 'tôi']) await compose(text)
  assert.equal(mac.text, '')
  await phone.page.keyboard.press('ArrowLeft')
  await mac.until('the arrow', () => mac.inputs.at(-1)?.t === 'key' && !mac.inputs.at(-1).down)
  assert.equal(mac.text, 'tôi')
  assert.deepEqual(mac.inputs.map(i => i.t), ['text', 'key', 'key'])
  assert.equal(await phone.field.inputValue(), '')
  await compose('đi')
  await phone.cdp.send('Input.insertText', { text: 'đi' })
  await phone.page.keyboard.press('Space')
  await mac.until('the next word', () => mac.text === 'tôiđi ')
})

onPC('hình chiếm gần hết cửa sổ, cửa sổ hẹp vẫn đủ phím', async (mac, phone) => {
  await remember(mac, phone)
  for (const [name, width, height] of [['21-pc', 1280, 720], ['22-pc-lon', 1920, 1080], ['23-pc-hep', 700, 520], ['24-pc-hep-mat-khau', 700, 520]]) {
    if (name.endsWith('mat-khau')) mac.send({ t: 'secret', on: true })
    await phone.page.setViewportSize({ width, height })
    await pause(200)
    const { glass, picture } = await phone.pointer()
    assert.ok(Math.abs(picture.w / picture.h - 1.6) < 0.01, `${name}: the picture is stretched`)
    assert.ok(picture.x >= -0.5 && picture.y >= -0.5 && picture.x + picture.w <= glass.w + 0.5 && picture.y + picture.h <= glass.h + 0.5, `${name}: the picture is cut off`)
    const parts = await phone.page.locator('#bar :is(button, input):visible').evaluateAll(list => list.map(e => {
      const r = e.getBoundingClientRect()
      return { name: e.getAttribute('aria-label') ?? e.textContent, x: r.x, y: r.y, right: r.right, bottom: r.bottom, wide: e.scrollWidth > e.clientWidth + 1 && e.tagName === 'BUTTON' }
    }))
    assert.equal(parts.length, name.endsWith('mat-khau') ? 19 : 18)
    for (const p of parts) {
      assert.ok(p.x >= 0 && p.right <= width && p.y >= glass.y + glass.h - 0.5 && p.bottom <= height && !p.wide, `${name}: "${p.name}" does not fit ${JSON.stringify(p)}`)
      assert.ok(p.right - p.x >= 24 && p.bottom - p.y >= 24, `${name}: "${p.name}" is too small`)
    }
    const field = await phone.field.boundingBox()
    assert.ok(field.width >= 240, `${name}: only ${field.width} are left for what one types`)
    if (width >= 1280) assert.ok(glass.h > height - 60, `${name}: the picture gets only ${glass.h} of ${height}`)
    assert.equal(await phone.page.locator('#hint').isVisible(), false, 'it explains fingers')
    await phone.shot(name)
  }
})

onPC('toàn màn hình', async (mac, phone) => {
  await phone.page.addInitScript(() => {
    globalThis.locked = []
    Object.defineProperty(navigator, 'keyboard', { value: { lock: async codes => { globalThis.locked.push(...codes) } } })
  })
  await phone.page.reload()
  await remember(mac, phone)
  // The page fills the screen or not, and the button says so.
  const full = yes => phone.page.waitForFunction(yes =>
    Boolean(document.fullscreenElement) === yes && document.getElementById('full').getAttribute('aria-pressed') === String(yes), yes)
  await phone.button('Toàn màn hình').click()
  await full(true)
  await phone.page.waitForFunction(() => globalThis.locked.length)
  assert.deepEqual(await phone.page.evaluate(() => globalThis.locked), ['Escape'], 'Escape leaves instead of going to the Mac')
  await phone.page.keyboard.type('vẫn gõ được ')
  await mac.until('the text', () => mac.text === 'vẫn gõ được ')
  await phone.button('Toàn màn hình').click()
  await full(false)

  await phone.button('Toàn màn hình').click()
  await full(true)
  await phone.button('Thoát').click()
  await phone.sees('Thiết bị đã được nhớ')
  await phone.page.waitForFunction(() => !document.fullscreenElement)
})

onPC('lỡ đóng trang thì trình duyệt hỏi lại', async (mac, phone) => {
  await remember(mac, phone)
  await phone.page.mouse.click(...await spot(phone, 0.5, 0.5)) // browsers ask only whoever has done something
  const asked = phone.page.waitForEvent('dialog')
  await phone.page.close({ runBeforeUnload: true })
  const dialog = await asked
  assert.equal(dialog.type(), 'beforeunload')
  await dialog.dismiss()
  await phone.page.keyboard.type('còn đây ')
  await mac.until('the text', () => mac.text === 'còn đây ')

  await phone.button('Thoát').click()
  await phone.sees('Thiết bị đã được nhớ')
  await phone.page.mouse.click(5, 5)
  phone.page.on('dialog', d => phone.trouble.push('asks although nothing is running'))
  await phone.page.goto('about:blank')
})
