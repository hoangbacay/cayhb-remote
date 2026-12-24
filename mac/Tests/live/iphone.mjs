// Vietnamese on the keyboard of a pretend iPhone, in its Safari. The network part is the real one, the
// Mac behind it is the stand-in of the other stories. It takes over the pointer, so it runs only on
// GitHub's Macs.
import test, { after, before } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { Mac } from '../../../test/mac.mjs'
import { begin, end, hand, iphone, pause, Safari, sentences, shot, until } from './tools.mjs'

const TONES = { '\u0301': 's', '\u0300': 'f', '\u0309': 'r', '\u0303': 'x', '\u0323': 'j' }

// The keys for a word in Telex: the marks of a letter right after it, the tone at the end.
function telex(word) {
  const keys = []
  let tone = []
  for (const letter of word) {
    if (letter === 'đ' || letter === 'Đ') {
      keys.push(letter === 'đ' ? 'd' : 'D', 'd')
      continue
    }
    const [plain, ...marks] = letter.normalize('NFD')
    keys.push(plain)
    for (const mark of marks) {
      if (mark === '\u0302') keys.push(plain.toLowerCase())
      else if (mark in TONES) tone = [TONES[mark]]
      else keys.push('w')
    }
  }
  return [...keys, ...tone]
}

let mac
const safari = new Safari()

before(async () => {
  begin()
  Mac.build()
  mac = await new Mac().start()
  await safari.open()
  mac.send({ t: 'pair-open' })
  await safari.enter((await mac.expect('pair-code')).code)
  const { id } = await mac.expect('pair-ask')
  mac.send({ t: 'pair-answer', id, digits: await safari.digits(), allow: true })
  await safari.controls()
})

after(async () => {
  await safari.close()
  await mac?.quit()
  Mac.clean()
  end()
})

test('TEMP bàn phím tiếng Việt của iPhone', async () => {
  const simulator = execFileSync('pgrep', ['-x', 'Simulator'], { encoding: 'utf8' }).trim()
  await safari.click('text')
  await pause(3000)
  shot('ban-phim')
  console.log(hand('tree', simulator))
  const field = () => safari.run(() => document.getElementById('text').value)
  for (const key of [...telex('tiếng'), ' ', ...telex('Việt'), ' ']) {
    try {
      hand('tap', simulator, key === ' ' ? 'space' : key)
    } catch (e) {
      console.log('no key', key, String(e.stderr))
      break
    }
    console.log('TEMP after', key, JSON.stringify([await field(), mac.text]))
  }
  shot('ban-phim-sau')
  console.log('TEMP the Mac has:', JSON.stringify(mac.text), JSON.stringify(mac.inputs.filter(i => i.t !== 'move')))
})
