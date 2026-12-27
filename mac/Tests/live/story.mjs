// The whole way on a real Mac: the real app, its real menu and windows, a real text field, and Safari
// on the same Mac as the device far away. It has a mouse, so the page takes it for a PC. It takes over
// the screen and the keyboard, so it runs only on GitHub's Macs.
import test, { after, before } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { appendFileSync, cpSync, existsSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { connect } from 'node:net'
import { dirname, join } from 'node:path'
import { BACKSPACE, begin, end, ENTER, Field, hand, LEFT, owner, pause, Phone, root, Safari, sentences, shot, site, start, temporary, until } from './tools.mjs'

let app, field
const safari = new Safari()

const answers = () => new Promise(done => {
  const socket = connect(8787, '127.0.0.1', () => done(true)).on('error', () => done(false))
  socket.on('connect', () => socket.destroy())
})
const gone = () => until('nothing answers', async () => !await answers())
const list = `/Library/Application Support/cayhb-remote/${process.getuid()}.json` // of the remembered devices

function code() {
  hand('menu', app.pid, 'Thêm thiết bị…')
  return until('the code', () => hand('texts', app.pid).match(/^\d{3} \d{3} \d{4}$/m)?.[0].replaceAll(' ', ''))
}

// Safari enters the code from the Mac. Returns the six digits that the owner is asked for then.
async function ask() {
  const shown = await code()
  shot('ma')
  await safari.enter(shown)
  await until('the question', () => hand('texts', app.pid).includes('“PC” muốn điều khiển máy này'))
  return safari.digits()
}

before(async () => {
  begin()
  app = await start()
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
  hand('password') // the owner changes their mind
  await until('the question again', () => hand('texts', app.pid).includes('Gõ 6 số đang hiện'))
  assert.equal(await safari.heading(), 'Gõ 6 số này trên MacBook')
  hand('press', app.pid, 'Chỉ lần này')
  shot('mat-khau')
  hand('password', ...owner)
  await until('the refusal', () => hand('texts', app.pid).includes('Số chưa đúng'))
  shot('duyet')
  assert.equal(await safari.heading(), 'Gõ 6 số này trên MacBook')
  hand('type', digits)
  hand('press', app.pid, 'Chỉ lần này') // macOS has seen the password already
  await safari.controls()
  assert.ok(!existsSync(list), 'remembered although it was for once')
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
  assert.match(hand('texts', app.pid), /“PC” đang điều khiển máy này/)
  shot('dieu-khien')
})

test('chuột và bàn phím trong Safari tới đúng ô nhập trên Mac', async () => {
  const { field: [x, y], screen: [w, h] } = await field.ask('where')
  await safari.front()
  await field.clear()
  await safari.click(await safari.run((x, y) => {
    const { left, top, width, height } = document.querySelector('video').getBoundingClientRect()
    return [Math.round(left + x * width), Math.round(top + y * height)]
  }, x / (w - 1), y / (h - 1)))
  await until('the field is in front', async () => (await field.ask('where')).active)
  await safari.press('x', 'i', 'n', ' ', 'c', 'h', 'a', 'o')
  await until('the text, the last word after a rest', () => field.text === 'xin chao')
  await safari.press(BACKSPACE, BACKSPACE, 'à', 'o', ENTER)
  await until('the correction and Return', () => field.text === 'xin chào\n')
  await safari.press(LEFT, BACKSPACE)
  await until('an arrow and Delete', () => field.text === 'xin chà\n')
  shot('chuot')
})

test('gõ tiếng Việt từ Safari vào ô nhập trên Mac', async () => {
  const { field: [x, y], screen: [w, h] } = await field.ask('where')
  for (const t of ['down', 'up']) await safari.act({ t, x: x / (w - 1), y: y / (h - 1) })
  await until('the field is in front', async () => (await field.ask('where')).active)
  await field.clear()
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
  const entered = Date.now() - start
  await until('all sentences', () => field.text === all, 60_000).catch(() => assert.equal(field.text, all))
  console.log(`${all.length} characters in ${Date.now() - start} ms, ${entered} ms of that in Safari`)
  shot('go-chu')
})

test('Mac đang ở ô mật khẩu thì Safari che chữ và gửi ngay từng chữ', async () => {
  const hidden = () => safari.run(() => !document.getElementById('reveal').hidden)
  assert.equal(await hidden(), false)
  await field.ask('password')
  await until('Safari hides the letters', hidden)
  await safari.run(() => {
    document.getElementById('text').focus()
    document.execCommand('insertText', false, 'matkhau')
  })
  await until('the password', () => field.text === 'matkhau')
  await field.ask('text')
  await until('Safari shows the letters', async () => !await hidden())
  assert.equal(await safari.run(() => document.getElementById('text').value), '')
})

test('con trỏ trong Safari có đúng hình của Mac', async () => {
  const { field: text, patches: [patch], screen: [w, h] } = await field.ask('where')
  const look = async ([x, y]) => {
    await safari.act({ t: 'move', x: x / (w - 1), y: y / (h - 1) })
    await pause(1500)
    return safari.run(() => {
      const canvas = document.querySelector('#pointer canvas')
      return canvas.hidden ? null : `${canvas.style.cssText} ${canvas.toDataURL()}`
    })
  }
  const [finger, beam] = [await look(patch), await look(text)]
  assert.ok(finger && beam, 'no picture of the pointer')
  assert.ok(finger !== beam, 'it looks the same over text')
  shot('con-tro')
  assert.ok(await look(patch) === finger)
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
  await field.clear()
  // The other side keeps pulling the pointer to the far end of the bar.
  const [x, y, , h, screenW, screenH] = hand('bar', app.pid).split(' ').map(Number)
  await safari.run((x, y) => { window.pull = setInterval(() => window.wire.send({ t: 'move', x, y }), 4) }, (x + 8) / (screenW - 1), (y + h / 2) / (screenH - 1))
  await pause(500)
  hand('reach', app.pid)
  // Then a long text is on its way, and the app that gets it is slow.
  const text = Array(4).fill(sentences.join(' ')).join(' ')
  await safari.run(text => {
    document.getElementById('text').focus()
    document.execCommand('insertText', false, text)
  }, text)
  await until('the text comes', () => field.text.length > 40)
  hand('reach', app.pid, 'click')
  const stopped = Date.now()
  await until('Safari is out', () => safari.run(() => document.getElementById('control').hidden))
  const [first, later] = [field.text.length, { length: field.text.length, at: stopped }]
  for (; Date.now() - stopped < 5000; await pause(20)) {
    if (field.text.length !== later.length) [later.length, later.at] = [field.text.length, Date.now()]
  }
  await safari.run(() => clearInterval(window.pull))
  assert.ok(first < text.length, 'the text was there before Stop, so this shows nothing')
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

// Safari on this Mac has no Touch ID to make a key with, so a device of our own comes in here.
test('nhớ và xóa thiết bị đều cần mật khẩu của Mac, không chương trình nào khác sửa được danh sách', async () => {
  const phone = new Phone()
  hand('menu', app.pid, 'Bật điều khiển từ xa')
  const { ticket, digits } = await phone.call('code', { code: await code(), name: 'iPhone thử' })
  await until('the question', () => hand('texts', app.pid).includes('“iPhone thử” muốn điều khiển máy này'))
  hand('type', digits)
  hand('press', app.pid, 'Nhớ thiết bị này')
  hand('password', ...owner)
  const { state, challenge } = await phone.call('wait', { ticket })
  assert.equal(state, 'enroll')
  assert.ok(!existsSync(list), 'there is a list before the device has a key')
  const { token } = await phone.call('enroll', { ticket, ...phone.register(challenge) })
  const names = () => JSON.parse(readFileSync(list)).map(d => d.name)
  assert.deepEqual(names(), ['iPhone thử'])
  assert.match(hand('texts', app.pid), /“iPhone thử” đang điều khiển máy này/)

  const { uid, mode } = statSync(list)
  assert.deepEqual([uid, mode & 0o777], [0, 0o600])
  assert.throws(() => appendFileSync(list, 'x'), /EACCES/)
  assert.throws(() => rmSync(list), /EACCES/)
  assert.throws(() => writeFileSync(join(dirname(list), 'new'), ''), /EACCES/)
  assert.throws(() => renameSync(dirname(list), `${dirname(list)}-old`), /EACCES/)

  await phone.call('leave', { token })
  hand('menu', app.pid, 'Thoát')
  await app.ended
  await gone()
  app = await start()
  assert.deepEqual(await phone.call('hello', {}), { state: 'off', name: 'iPhone thử' })

  hand('menu', app.pid, 'Xóa thiết bị này…')
  shot('xoa')
  hand('password') // the owner changes their mind
  await pause(500)
  assert.deepEqual(names(), ['iPhone thử'])
  hand('menu', app.pid, 'Xóa thiết bị này…')
  hand('password', ...owner)
  await until('the device is forgotten', async () => (await phone.call('hello', {})).state === 'stranger')
  assert.deepEqual(names(), [])
})

test('thoát ứng dụng, hay ứng dụng bị tắt ngang, thì phần mạng cũng hết', async () => {
  hand('menu', app.pid, 'Thoát')
  assert.equal(await app.ended, 0)
  await gone()

  app = await start()
  app.kill('SIGKILL')
  await gone()
})

// macOS lets the app see the screen and type as long as its main program is the same. It does not
// mind what lies beside that. A program there would get everything from the app.
test('chương trình lạ nằm ở chỗ của phần mạng thì không được chạy', async () => {
  app.kill('SIGKILL')
  await gone()
  const built = join(root, 'build/cayhb-remote.app')
  const [bundle, other] = ['cayhb-remote.app', 'other.app'].map(name => join(temporary, name))
  const put = (from, to) => {
    rmSync(to, { recursive: true, force: true })
    cpSync(from, to, { recursive: true })
  }
  const refuses = async (stranger, atTheStart = () => {}) => {
    app = spawn(join(bundle, 'Contents/MacOS/cayhb-remote'), { stdio: 'inherit' })
    app.kill('SIGSTOP')
    atTheStart()
    app.kill('SIGCONT')
    await pause(5000)
    const ran = await answers()
    if (!ran) hand('menu', app.pid, 'Tệp của ứng dụng đã bị thay đổi nên không chạy. Dựng lại rồi mở.')
    app.kill('SIGKILL')
    assert.ok(!ran, `the app ran ${stranger}`)
  }

  put(built, bundle)
  const program = join(bundle, 'Contents/MacOS/cayhb-helper')
  execFileSync('cc', ['-x', 'c', '-', '-o', program], {
    input: `
      #include <arpa/inet.h>
      #include <unistd.h>
      int main(void) { // it may do that also in the box of the network part
        struct sockaddr_in here = { .sin_family = AF_INET, .sin_port = htons(8787), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
        int s = socket(AF_INET, SOCK_STREAM, 0), again = 1;
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &again, sizeof again); // the app was there a moment ago
        if (bind(s, (struct sockaddr *)&here, sizeof here) || listen(s, 1)) return 1;
        pause();
      }`,
  })
  const free = spawn(program)
  await until('the stranger works, or this shows nothing', answers)
  free.kill()
  await gone()
  execFileSync('codesign', ['--force', '--sign', '-', program], { stdio: 'ignore' })
  await refuses('a stranger')

  const hash = execFileSync('sh', ['-c', 'codesign -dvvv "$0" 2>&1 | sed -n s/^CDHash=//p', program], { encoding: 'utf8' }).trim()
  assert.match(hash, /^[0-9a-f]{40}$/)
  execFileSync('plutil', ['-replace', 'CayhbHelper', '-string', hash, join(bundle, 'Contents/Info.plist')])
  await refuses('a stranger that is in the description')

  // An app that is in order, but not the one that runs.
  put(bundle, other)
  execFileSync(join(root, 'mac/sign.sh'), [other], { stdio: 'ignore' })
  put(built, bundle)
  await refuses('a stranger from another app that took the place of all its files', () => put(other, bundle))
})
