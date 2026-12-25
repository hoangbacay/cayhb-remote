import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { Typist } from '../internal/page/static/typing.js'

const sentences = readFileSync(new URL('sentences.txt', import.meta.url), 'utf8').trim().split('\n')
const clusters = text => [...new Intl.Segmenter('vi', { granularity: 'grapheme' }).segment(text)].map(s => s.segment)

// Mac plays the text field on the Mac. It also refuses what the Mac side would refuse.
class Mac {
  constructor() {
    this.field = []
    this.sent = []
  }
  send = m => {
    this.sent.push(m)
    if (m.t === 'text') {
      assert.ok(Buffer.byteLength(m.s) >= 1 && Buffer.byteLength(m.s) <= 2000, `${Buffer.byteLength(m.s)} bytes at once`)
      assert.doesNotMatch(m.s, /\p{Cc}/u)
      assert.equal(m.s, m.s.normalize('NFC'))
      this.field = clusters(this.field.join('') + m.s)
    } else if (m.t === 'erase') {
      assert.ok(m.n >= 1 && m.n <= 200, `${m.n} erased at once`)
      assert.ok(m.n <= this.field.length, 'erased text that was there before')
      this.field.splice(-m.n)
    } else {
      assert.fail(`unexpected ${JSON.stringify(m)}`)
    }
  }
  get text() {
    return this.field.join('')
  }
  count(t) {
    return this.sent.filter(m => m.t === t).length
  }
}

const pair = () => {
  const mac = new Mac()
  return { mac, typist: new Typist(mac.send) }
}

// What the phone's field holds after each touch, when marks are typed at the end of the word.
function lateMarks(sentence) {
  const steps = []
  let done = ''
  for (const part of sentence.match(/\p{L}+|\P{L}/gu)) {
    const plain = part.normalize('NFD').replace(/\p{M}/gu, '').replace(/đ/g, 'd').replace(/Đ/g, 'D')
    for (let i = 1; i <= plain.length; i++) steps.push(done + plain.slice(0, i))
    const tone = /[\u0300\u0301\u0303\u0309\u0323]/g
    const shaped = part.normalize('NFD').replace(tone, '').normalize('NFC')
    if (shaped !== plain) steps.push(done + shaped)
    if (part !== shaped) steps.push(done + part)
    done += part
  }
  return steps
}

// The same when each mark follows its letter.
function earlyMarks(sentence) {
  const steps = []
  for (let i = 1; i <= sentence.length; i++) {
    const bare = sentence[i - 1].normalize('NFD')[0].replace('đ', 'd').replace('Đ', 'D')
    if (bare !== sentence[i - 1]) steps.push(sentence.slice(0, i - 1) + bare)
    steps.push(sentence.slice(0, i))
  }
  return steps
}

for (const [name, steps] of [['late', lateMarks], ['early', earlyMarks]]) {
  test(`30 Vietnamese sentences, ${name} marks: every word is sent once and nothing is erased`, () => {
    for (const sentence of sentences) {
      const { mac, typist } = pair()
      for (const value of steps(sentence)) typist.input(value)
      typist.flush(sentence)
      assert.equal(mac.text, sentence)
      assert.equal(mac.count('erase'), 0)
      const words = sentence.match(/\p{L}+/gu)
      for (const word of words) {
        const times = mac.sent.filter(m => m.s?.match(/\p{L}+/gu)?.includes(word)).length
        assert.ok(times <= words.filter(w => w === word).length, `"${word}" sent ${times} times`)
      }
    }
  })
}

test('the unfinished word stays on the phone', () => {
  const { mac, typist } = pair()
  typist.input('Xin chao')
  assert.equal(mac.text, 'Xin ')
  typist.input('Xin chào ')
  assert.equal(mac.text, 'Xin chào ')
  typist.input('Xin chào 12')
  assert.equal(mac.text, 'Xin chào 12')
})

test('the keyboard replaces a word that was already sent', () => {
  const { mac, typist } = pair()
  typist.input('toi di hoc ')
  typist.input('tôi đi học ')
  assert.equal(mac.text, 'tôi đi học ')
  typist.input('tôi đi học. ') // two spaces become a full stop
  assert.equal(mac.text, 'tôi đi học. ')
})

test('deleting shows on the Mac at once, also inside the last word', () => {
  const { mac, typist } = pair()
  typist.input('xin chào ')
  for (const [value, want] of [
    ['xin chào', 'xin chào'],
    ['xin chà', 'xin chà'],
    ['xin chàn', 'xin chà'], // new letters wait again
    ['xin chàng ', 'xin chàng '],
    ['', ''],
  ]) {
    typist.input(value)
    assert.equal(mac.text, want)
  }
})

test('a change in the middle keeps the rest', () => {
  const { mac, typist } = pair()
  typist.input('Nguyen Hue 2026 ')
  typist.input('Nguyễn Hue 2026 ')
  typist.input('Nguyễn Huệ 2026 ')
  assert.equal(mac.text, 'Nguyễn Huệ 2026 ')
  typist.input('Phố Nguyễn Huệ 2026 ')
  typist.flush('Phố Nguyễn Huệ 2026 ')
  assert.equal(mac.text, 'Phố Nguyễn Huệ 2026 ')
})

test('emoji are erased as a whole', () => {
  const { mac, typist } = pair()
  typist.input('👨 ')
  typist.input('👨‍👩‍👧‍👦 🇻🇳 👍🏽 1️⃣ ')
  assert.equal(mac.text, '👨‍👩‍👧‍👦 🇻🇳 👍🏽 1️⃣ ')
  typist.input('👨‍👩‍👧‍👦 🇻🇳 ')
  assert.equal(mac.text, '👨‍👩‍👧‍👦 🇻🇳 ')
  assert.equal(mac.sent.at(-1).n, 4)
})

test('loose marks are sent as whole letters', () => {
  const { mac, typist } = pair()
  const loose = 'Tiếng Việt đẹp '.normalize('NFD')
  for (let i = 1; i <= loose.length; i++) typist.input(loose.slice(0, i))
  assert.equal(mac.text, 'Tiếng Việt đẹp ')
  assert.equal(mac.count('erase'), 0)
})

test('a long paste arrives complete and in pieces', () => {
  const { mac, typist } = pair()
  const long = sentences.join(' ').repeat(3).slice(0, 3000)
  typist.input(long)
  typist.flush(long)
  assert.equal(mac.text, long)
  typist.input('')
  assert.equal(mac.text, '')
  const heavy = '👨🏽‍❤️‍💋‍👨🏿'.repeat(150) + 'e' + '\u0301\u0302'.repeat(1500)
  typist.flush(heavy)
  assert.equal(mac.text, heavy.normalize('NFC'))
})

test('line breaks and tabs in a paste become spaces, never keys', () => {
  const { mac, typist } = pair()
  typist.flush('một\r\nhai\tba\u0007bốn')
  assert.equal(mac.text, 'một hai ba bốn')
  assert.equal(mac.count('key'), 0)
})

test('after a reset old text is left alone', () => {
  const { mac, typist } = pair()
  typist.flush('cũ')
  typist.reset()
  typist.flush('mới')
  assert.equal(mac.text, 'cũmới')
  assert.equal(mac.count('erase'), 0)
})

test('2000 random edits: the Mac always ends up with the same text', () => {
  let seed = 20261224
  const random = n => {
    seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff
    return (seed >> 8) % n
  }
  const bits = [' ', 'a', 'ề', 'đ', 'Ư', 'nguyễn', ' việt', '\u0301', '\u0323', '\u200d', '👩', '🇻', '🇳', '👍🏽', '1', '.', '-', "'", 'xin chào ', '\ufe0f']
  const { mac, typist } = pair()
  let value = ''
  for (let i = 0; i < 2000; i++) {
    const at = random(4) ? value.length : random(value.length + 1)
    const cut = random(3) ? 0 : random(6)
    value = value.slice(0, at) + (random(5) ? bits[random(bits.length)] : '') + value.slice(at + cut)
    if (!random(4)) value = value.slice(0, -1 - random(4))
    if (value.length > 120) value = value.slice(0, random(60))
    value = value.toWellFormed()
    typist.input(value)
    if (!random(3)) {
      typist.flush(value)
      assert.equal(mac.text, value.normalize('NFC'), `step ${i}`)
    }
  }
})

test('the empty character of an input method on a PC never reaches the Mac', () => {
  // OpenKey writes one before it takes letters back, to close the suggestions of a browser.
  const mac = new Mac()
  const typist = new Typist(mac.send)
  for (const value of ['t', 'to', 'to\u202f', 'to', 't', 'tô', 'tôi', 'tôi ']) typist.input(value)
  assert.deepEqual(mac.sent, [{ t: 'text', s: 'tôi ' }])
})

test('a word that went out half done is finished and corrected', () => {
  const mac = new Mac()
  const typist = new Typist(mac.send)
  typist.input('ngu')
  typist.flush('ngu')
  assert.equal(mac.text, 'ngu')
  for (const value of ['nguy', 'nguye', 'nguyê', 'nguyên', 'nguyễn', 'nguyễn ']) typist.input(value)
  assert.equal(mac.text, 'nguyễn ')
  assert.equal(mac.sent.some(m => m.t === 'erase'), false)

  typist.flush('nguyễn toi')
  for (const value of ['nguyễn to', 'nguyễn t', 'nguyễn tô', 'nguyễn tôi', 'nguyễn tôi ']) typist.input(value)
  assert.equal(mac.text, 'nguyễn tôi ')
})
