import { call } from './call.js'
import { control } from './control.js'
import { LOCK, NAME } from './device.js'
import { able, create, sign } from './passkey.js'

const FRESH = 90_000 // the Mac forgets its question to the key after 120 s
const LOOK = 5_000 // how often to look whether the Mac is there again
const OWNER = 130_000 // longer than the Mac lets its owner think

const WORDS = {
  busy: 'Một thiết bị khác đang dùng MacBook. Thử lại sau.',
  full: 'MacBook đã nhớ đủ số thiết bị. Xóa bớt trên MacBook rồi thử lại.',
  network: 'Không gọi được tới MacBook. Kiểm tra mạng rồi thử lại.',
  slow: 'Thử quá nhiều lần. Chờ một phút rồi thử lại.',
}
const ENDED = 'Phiên trước đã hết. MacBook tự ngắt khi rời trang này quá 1 phút, hoặc 10 phút không ai dùng.'
const words = (e, otherwise) => WORDS[e.reason] ?? otherwise

const $ = id => document.getElementById(id)
const pause = ms => new Promise(done => setTimeout(done, ms))
const screens = document.querySelectorAll('#door > :is(section, form)')

let shown = 'calling'
let turn = 0 // whoever comes back from the Mac after somebody else took a turn is too late
let asked = 0
let question // for the key

function show(name, notice = '') {
  shown = name
  for (const s of screens) s.hidden = s.id !== name
  $('notice').textContent = notice
  $('door').hidden = !name
}

// Asks the Mac who it takes this device for.
async function greet(notice = '') {
  const mine = ++turn
  const hello = await call('hello', {}).catch(e => ({ state: 'broken', notice: e.reason === 'network' ? '' : words(e, '') }))
  if (mine !== turn) return
  asked = Date.now()
  question = hello
  $('who').textContent = hello.name ?? ''
  show(hello.state, hello.state === 'known' ? notice : hello.notice)
}

function look() {
  const stale = shown === 'known' && Date.now() - asked > FRESH
  if (!document.hidden && (stale || shown === 'off' || shown === 'broken')) greet($('notice').textContent)
}
setInterval(look, LOOK)
document.addEventListener('visibilitychange', look)

function enter({ token }) {
  turn++
  show('')
  control(token, reason => greet(reason === 'denied' ? ENDED : ''))
}

// Runs one thing at a time, however often the button is touched.
function when(target, type, button, run) {
  target.addEventListener(type, async e => {
    e.preventDefault()
    if (button.disabled) return
    button.disabled = true
    turn++
    await run().finally(() => (button.disabled = false))
  })
}

when($('login'), 'click', $('login'), async () => {
  shown = 'scanning' // so that nobody asks for a new question meanwhile
  let answer
  try {
    answer = await sign(question.challenge, question.key)
  } catch {
    return greet(`Chưa xác nhận được bằng ${LOCK}. Bấm để thử lại.`)
  }
  try {
    enter(await call('login', answer))
  } catch (e) {
    await greet(words(e, 'MacBook không nhận lần quét này. Thử lại.'))
  }
})

when($('stranger'), 'submit', $('stranger').querySelector('button'), async () => {
  try {
    const { ticket, digits } = await call('code', { code: $('code').value.replace(/\D/g, ''), name: $('name').value })
    $('code').value = ''
    $('digits').textContent = `${digits.slice(0, 3)} ${digits.slice(3)}`
    show('matching')
    await decision(ticket)
  } catch (e) {
    show('stranger', words(e, 'Mã không đúng hoặc đã hết hạn. Xem lại mã trên MacBook.'))
  }
})

// Waits for the owner, who answers on the Mac.
async function decision(ticket) {
  for (const end = Date.now() + OWNER; ;) {
    let reply
    try {
      reply = await call('wait', { ticket }, { patience: 35_000 })
    } catch (e) {
      if (e.reason !== 'network' || Date.now() > end) throw e
      await pause(1000)
      continue
    }
    switch (reply.state) {
      case 'pending':
        continue
      case 'allowed':
        return enter(reply)
      case 'enroll':
        question = { ticket, challenge: reply.challenge }
        return show('enroll')
      default:
        return show('stranger', 'MacBook đã từ chối hoặc hết giờ chờ.')
    }
  }
}

when($('make'), 'click', $('make'), async () => {
  let key
  try {
    key = await create(question.challenge, $('name').value)
  } catch {
    if (await able()) return show('enroll', `Chưa tạo được khóa ${LOCK}. Bấm để thử lại.`)
    return show('stranger', `Thiết bị này chưa bật ${LOCK}. Bật lên rồi thêm lại, hoặc chọn Chỉ lần này trên MacBook.`)
  }
  try {
    enter(await call('enroll', { ticket: question.ticket, ...key }, { patience: 25_000 })) // the Mac writes it down
  } catch (e) {
    show('stranger', e.reason === 'failed'
      ? 'MacBook chưa nhớ được thiết bị này. Thêm lại từ đầu.'
      : words(e, 'Đã hết giờ chờ. Thêm lại từ đầu.'))
  }
})

$('name').value = NAME
for (const e of document.querySelectorAll('.lock')) e.textContent = LOCK
greet()
