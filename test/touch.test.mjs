import test from 'node:test'
import assert from 'node:assert/strict'
import { Trackpad } from '../internal/page/static/touch.js'

const portrait = { w: 390, h: 600 }
const screen = { w: 1440, h: 900 }

// Hand plays fingers on the glass, with its own clock.
class Hand {
  now = 1000
  sent = []
  sure = []
  jobs = []
  constructor(view = portrait) {
    this.pad = new Trackpad({
      send: (m, sure) => { this.sent.push(m); this.sure.push(Boolean(sure)) },
      later: (fn, ms) => {
        const job = { at: this.now + ms, fn }
        this.jobs.push(job)
        return () => { job.fn = null }
      },
    })
    this.pad.layout({ view, screen })
  }
  wait(ms) {
    this.now += ms
    for (const job of this.jobs.filter(j => j.at <= this.now)) {
      job.fn?.(this.now)
      job.fn = null
    }
    return this
  }
  // Lets time go by as it does, a picture after the other.
  watch(ms) {
    for (const end = this.now + ms; this.now < end;) this.wait(16)
    return this
  }
  down(...at) { this.pad.start(at.map(([x, y], i) => ({ id: i + 1, x, y })), this.now); return this }
  add(id, x, y) { this.pad.start([{ id, x, y }], this.now); return this }
  to(...at) { this.pad.move(at.map(([x, y], i) => ({ id: i + 1, x, y })), this.now); return this }
  up(...ids) { this.pad.end(ids.map(id => ({ id, x: 0, y: 0 })), this.now); return this }
  // Slides one finger in steps, as a real one does.
  slide(x0, y0, x1, y1, ms = 160) {
    const steps = Math.max(1, Math.round(ms / 16))
    for (let i = 1; i <= steps; i++) this.wait(16).to([x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps])
    return this
  }
  kinds() { return this.sent.map(m => m.t + (m.b ? m.b : '')).join(' ') }
  // Where the pointer is on the phone's glass.
  spot() {
    const s = this.pad.state
    return { x: s.left + s.x * s.width * s.scale, y: s.top + s.y * s.height * s.scale }
  }
}

const inside = (hand, view) => {
  const { x, y } = hand.spot()
  assert.ok(x >= -0.01 && x <= view.w + 0.01 && y >= -0.01 && y <= view.h + 0.01, `pointer at ${x}, ${y} outside ${view.w} x ${view.h}`)
}

test('one finger moves the pointer, a fast one moves it further', () => {
  const slow = new Hand().down([100, 300]).slide(100, 300, 160, 300, 1600)
  const fast = new Hand().down([100, 300]).slide(100, 300, 160, 300, 48)
  assert.equal(slow.pad.state.y, 0.5)
  const travel = hand => (hand.pad.state.x - 0.5) * 390
  assert.ok(travel(slow) > 45 && travel(slow) < 65, `slow ${travel(slow)}`)
  assert.ok(travel(fast) > 1.4 * travel(slow), `fast ${travel(fast)}`)
  assert.match(slow.kinds(), /^move( move)+$/)
})

test('the pointer cannot leave the Mac screen', () => {
  const hand = new Hand().down([10, 10])
  for (let i = 0; i < 20; i++) hand.slide(10, 10, 380, 590, 50).slide(10, 10, 380, 590, 50)
  for (let i = 0; i < 40; i++) hand.slide(380, 590, 10, 10, 50)
  for (const m of hand.sent) assert.ok(m.x >= 0 && m.x <= 1 && m.y >= 0 && m.y <= 1, JSON.stringify(m))
  assert.ok(hand.sent.some(m => m.x === 1 && m.y === 1) || hand.sent.some(m => m.x === 0 && m.y === 0))
})

test('a tap clicks where the pointer is, not where the finger is', () => {
  const hand = new Hand().down([20, 20]).wait(80).to([23, 22]).up(1)
  assert.deepEqual(hand.sent, [{ t: 'down', x: 0.5, y: 0.5, b: 0 }, { t: 'up', x: 0.5, y: 0.5, b: 0 }])
})

test('holding still grabs, moving drags, lifting lets go', () => {
  const hand = new Hand().down([100, 300]).wait(399)
  assert.equal(hand.kinds(), '')
  hand.wait(1)
  assert.equal(hand.kinds(), 'down')
  assert.equal(hand.pad.state.holding, true)
  hand.slide(100, 300, 200, 300).up(1)
  assert.match(hand.kinds(), /^down( move)+ up$/)
  assert.equal(hand.sent.at(-1).x, hand.pad.state.x)
  assert.ok(hand.pad.state.x > 0.6)
  assert.equal(hand.pad.state.holding, false)
})

test('a finger that moves first does not grab later', () => {
  const hand = new Hand().down([100, 300]).slide(100, 300, 130, 300).wait(1000).up(1)
  assert.doesNotMatch(hand.kinds(), /down/)
})

test('the last move of a stroke is sent for sure', () => {
  const hand = new Hand().down([100, 300]).slide(100, 300, 160, 300).up(1)
  assert.deepEqual(hand.sent.at(-1), { t: 'move', x: hand.pad.state.x, y: hand.pad.state.y })
  assert.equal(hand.sure.at(-1), true)
  assert.ok(hand.sure.slice(0, -1).every(s => !s))
})

test('two fingers tapping is a right click, together or one after the other', () => {
  assert.equal(new Hand().down([100, 300], [200, 300]).wait(100).up(1, 2).kinds(), 'down1 up1')
  assert.equal(new Hand().down([100, 300]).wait(40).add(2, 200, 300).wait(60).up(1).wait(30).up(2).kinds(), 'down1 up1')
  assert.equal(new Hand().down([100, 300], [200, 300]).wait(900).up(1, 2).kinds(), '')
})

test('two fingers scroll and the page follows them', () => {
  const hand = new Hand().down([100, 400], [200, 400])
  for (let i = 1; i <= 10; i++) hand.wait(16).to([100, 400 - 10 * i], [200, 400 - 10 * i])
  hand.up(1).to([0, 0]).wait(16).to([100, 300]).up(2)
  assert.match(hand.kinds(), /^wheel( wheel)+$/)
  const down = hand.sent.reduce((sum, m) => sum + m.y, 0)
  assert.ok(down > 80 * 1440 / 390 && down < 100 * 1440 / 390 + 1, `scrolled ${down} points`)
  assert.ok(hand.sent.every(m => Math.abs(m.x) < 1 && Math.abs(m.y) <= 1000))
})

// Two fingers push the page up by 100, at this many CSS pixels a millisecond, and lift one after the other.
const flick = (speed, rest = 0) => push([10, 10, 10 / speed], [1, 0, rest])
// Each part is a number of steps, with their length and the milliseconds that each takes.
function push(...parts) {
  let y = 400
  const hand = new Hand().down([100, y], [200, y])
  for (const [steps, length, ms] of parts) {
    for (let i = 0; i < steps; i++) {
      y -= length
      hand.wait(ms)
      if (length) hand.to([100, y], [200, y])
    }
  }
  hand.up(1).wait(8).up(2)
  hand.sent.length = 0
  return hand
}
const scrolled = hand => hand.sent.splice(0).reduce((sum, m) => sum + m.y, 0)

test('after a flick the page goes on, slower and slower, and stops', () => {
  const hand = flick(1)
  const parts = Array.from({ length: 10 }, () => scrolled(hand.watch(160)))
  assert.ok(parts.every((part, i) => part > 0 && (i === 0 || part < parts[i - 1])), `scrolled ${parts}`)
  assert.ok(parts[0] > 0.8 * 160 * 1440 / 390, `it starts as fast as the fingers were, ${parts[0]}`)
  hand.watch(3000)
  scrolled(hand)
  hand.watch(1000)
  assert.equal(hand.kinds(), '')
})

test('a faster flick goes further', () => {
  const far = speed => scrolled(flick(speed).watch(5000)) * 390 / 1440
  assert.ok(Math.abs(far(1) - 500) < 40, `${far(1)}`)
  assert.ok(Math.abs(far(3) - 1500) < 80, `${far(3)}`)
})

test('fingers that stand still before they lift, or hardly move, do not flick', () => {
  assert.equal(flick(1, 150).watch(1000).kinds(), '')
  assert.equal(flick(0.05).watch(1000).kinds(), '')
  assert.equal(push([100, 1, 16]).watch(1000).kinds(), '')
})

test('only the end of a movement tells how fast the fingers were', () => {
  const [late, whole] = [push([100, 1, 16], [10, 10, 10]), flick(1)].map(hand => scrolled(hand.watch(5000)))
  assert.ok(Math.abs(late / whole - 1) < 0.15, `${late} of ${whole}`)
})

test('a touch stops the page and does nothing else, but may move the pointer', () => {
  const tap = flick(1).watch(200)
  tap.sent.length = 0
  assert.equal(tap.down([100, 300]).wait(60).up(1).watch(1000).kinds(), '')
  assert.equal(tap.down([100, 300]).wait(60).up(1).kinds(), 'down up', 'the next one is a click again')

  const hold = flick(1).watch(200)
  hold.sent.length = 0
  assert.equal(hold.down([100, 300]).wait(1000).up(1).kinds(), '')

  const both = flick(1).watch(200)
  both.sent.length = 0
  assert.equal(both.down([100, 300], [200, 300]).wait(60).up(1, 2).kinds(), '')

  const slide = flick(1).watch(200)
  slide.sent.length = 0
  assert.match(slide.down([100, 300]).slide(100, 300, 160, 300).up(1).kinds(), /^move( move)+$/)
})

test('a page that goes on stops when the touch is taken away or the Mac is out of reach', () => {
  const hand = flick(1).watch(200)
  hand.sent.length = 0
  hand.pad.cancel()
  assert.equal(hand.watch(1000).kinds(), '')
})

test('pinching zooms from 1 to 4 and the pointer stays in view', () => {
  const hand = new Hand().down([100, 100]).slide(100, 100, 330, 100, 200).up(1).wait(500)
  hand.sent.length = 0
  hand.down([180, 300], [210, 300])
  for (let i = 1; i <= 30; i++) hand.wait(16).to([180 - 6 * i, 300], [210 + 6 * i, 300])
  assert.equal(hand.pad.state.scale, 4)
  inside(hand, portrait)
  for (let i = 30; i >= 0; i--) hand.wait(16).to([180 - 6 * i, 300], [210 + 6 * i, 300])
  for (let i = 0; i < 20; i++) hand.wait(16).to([180 + i / 2, 300], [210 - i, 300])
  assert.equal(hand.pad.state.scale, 1)
  assert.equal(hand.kinds(), '')
})

test('zoomed in, the picture follows the pointer and never shows an empty edge', () => {
  const hand = new Hand({ w: 390, h: 200 }).down([180, 100], [210, 100])
  for (let i = 1; i <= 12; i++) hand.wait(16).to([180 - 6 * i, 100], [210 + 6 * i, 100])
  hand.up(1, 2).wait(500)
  for (const [x, y] of [[380, 190], [10, 10], [380, 10], [10, 190]]) {
    for (let i = 0; i < 12; i++) hand.down([195, 100]).slide(195, 100, x, y, 80).up(1).wait(50)
    inside(hand, { w: 390, h: 200 })
    const s = hand.pad.state
    assert.ok(s.left <= 0.01 && s.left + s.width * s.scale >= 389.99, `left ${s.left}`)
    assert.ok(s.top <= 0.01 && s.top + s.height * s.scale >= 199.99, `top ${s.top}`)
  }
})

test('turning the phone or opening the keyboard keeps the pointer in place and in view', () => {
  const hand = new Hand().down([180, 300], [210, 300])
  for (let i = 1; i <= 20; i++) hand.wait(16).to([180 - 6 * i, 300], [210 + 6 * i, 300])
  hand.up(1, 2).wait(500).down([195, 300]).slide(195, 300, 390, 600, 100).up(1)
  const { x, y } = hand.pad.state
  for (const view of [{ w: 390, h: 240 }, { w: 844, h: 390 }, { w: 844, h: 120 }, { w: 320, h: 500 }, portrait]) {
    hand.pad.layout({ view, screen })
    assert.deepEqual([hand.pad.state.x, hand.pad.state.y], [x, y])
    inside(hand, view)
  }
})

test('the picture fits the glass without being stretched', () => {
  for (const view of [portrait, { w: 844, h: 390 }]) {
    const { width, height, left, top } = new Hand(view).pad.state
    assert.ok(Math.abs(width / height - 1.6) < 0.001)
    assert.ok(width <= view.w + 0.01 && height <= view.h + 0.01)
    assert.ok(Math.abs(width - view.w) < 0.01 || Math.abs(height - view.h) < 0.01)
    assert.ok(Math.abs(left - (view.w - width) / 2) < 0.01 && top === 0)
  }
})

test('an interrupted touch always lets go', () => {
  const drag = new Hand().down([100, 300]).wait(400).slide(100, 300, 200, 300)
  drag.pad.cancel()
  assert.match(drag.kinds(), /up$/)
  assert.equal(drag.pad.state.holding, false)
  drag.pad.cancel()
  assert.equal(drag.kinds().match(/up/g).length, 1)

  const still = new Hand().down([100, 300]).wait(100)
  still.pad.cancel()
  still.wait(1000).up(1)
  assert.equal(still.kinds(), '')
  assert.equal(still.down([50, 50]).wait(50).up(1).kinds(), 'down up')
})

test('a second finger does not disturb a drag', () => {
  const hand = new Hand().down([100, 300]).wait(400).add(2, 300, 300)
  hand.pad.move([{ id: 2, x: 10, y: 10 }], hand.now)
  const { x } = hand.pad.state
  assert.equal(x, 0.5)
  hand.up(2)
  assert.equal(hand.pad.state.holding, true)
  hand.slide(100, 300, 150, 300).up(1)
  assert.match(hand.kinds(), /^down( move)+ up$/)
})

test('a third finger ends the gesture without doing anything', () => {
  assert.equal(new Hand().down([100, 300], [200, 300], [300, 300]).wait(50).up(1, 2, 3).kinds(), '')
})

test('the Mac may put the pointer elsewhere, but not under a moving finger', () => {
  const hand = new Hand()
  hand.pad.place(0.25, 0.75)
  assert.deepEqual([hand.pad.state.x, hand.pad.state.y], [0.25, 0.75])
  hand.down([100, 300]).slide(100, 300, 150, 300)
  const { x } = hand.pad.state
  hand.pad.place(0.9, 0.9)
  assert.equal(hand.pad.state.x, x)
  assert.equal(hand.up(1).kinds().includes('down'), false)
})

// A mouse on a PC. The glass is wider than the picture, which stands in the middle of it.
const window = { w: 1280, h: 640 }
const side = (1280 - 1024) / 2

test('the pointer is where the mouse is', () => {
  const hand = new Hand(window)
  hand.pad.aim(side + 256, 160)
  assert.deepEqual(hand.sent, [{ t: 'move', x: 0.25, y: 0.25 }])
  assert.deepEqual(hand.sure, [false])
  assert.deepEqual(hand.spot(), { x: side + 256, y: 160 })
  hand.pad.aim(side + 256, 160)
  assert.equal(hand.sent.length, 1, 'a mouse that stays where it is says nothing')
  for (const [x, y, want] of [[0, 700, [0, 1]], [1280, -50, [1, 0]]]) {
    hand.pad.aim(x, y)
    assert.deepEqual([hand.pad.state.x, hand.pad.state.y], want, 'it stops at the edge of the picture')
  }
})

test('the pointer is where the mouse is, also when fingers have zoomed in', () => {
  const hand = new Hand(window)
  hand.down([600, 300], [640, 300])
  for (let i = 1; i <= 10; i++) hand.wait(16).to([600 - 10 * i, 300], [640 + 10 * i, 300])
  hand.up(1).up(2)
  assert.ok(hand.pad.state.scale > 1.5)
  const { left, top } = hand.pad.state
  for (const [x, y] of [[300, 200], [900, 500], [10, 630]]) {
    hand.pad.aim(x, y)
    const spot = hand.spot()
    assert.ok(Math.abs(spot.x - x) < 0.1 && Math.abs(spot.y - y) < 0.1, JSON.stringify({ x, y, spot }))
    assert.deepEqual([hand.pad.state.left, hand.pad.state.top], [left, top], 'the picture does not run away')
  }
})

test('buttons of the mouse, with the keys that are held', () => {
  const hand = new Hand(window)
  hand.pad.aim(side + 512, 320)
  hand.sent.length = 0
  hand.pad.press(0, 8)
  hand.pad.aim(side + 768, 320)
  hand.pad.release(0, 0)
  hand.pad.press(1, 0)
  hand.pad.release(1, 0)
  assert.deepEqual(hand.sent, [
    { t: 'down', x: 0.5, y: 0.5, b: 0, f: 8 }, { t: 'move', x: 0.75, y: 0.5 }, { t: 'up', x: 0.75, y: 0.5, b: 0, f: 0 },
    { t: 'down', x: 0.75, y: 0.5, b: 1, f: 0 }, { t: 'up', x: 0.75, y: 0.5, b: 1, f: 0 },
  ])
})

test('one button at a time, because the Mac knows only one', () => {
  const hand = new Hand(window)
  assert.equal(hand.pad.pressed, false)
  hand.pad.press(0, 0)
  assert.equal(hand.pad.pressed, true)
  hand.pad.press(1, 0)
  hand.pad.release(1, 0)
  assert.equal(hand.kinds(), 'down')
  hand.pad.release(0, 0)
  assert.equal(hand.kinds(), 'down up')
  hand.pad.release(0, 0)
  assert.equal(hand.kinds(), 'down up')
  assert.equal(hand.pad.pressed, false)
})

test('a held button of the mouse is let go when the page is no longer in front', () => {
  const hand = new Hand(window)
  hand.pad.press(1, 0)
  hand.pad.cancel()
  assert.equal(hand.kinds(), 'down1 up1')
  hand.pad.cancel()
  hand.pad.release(1, 0)
  assert.equal(hand.kinds(), 'down1 up1')
})

test('fingers and mouse do not get in the way of each other', () => {
  const hand = new Hand(window).down([600, 300]).wait(450)
  assert.equal(hand.kinds(), 'down')
  hand.pad.aim(100, 100)
  hand.pad.press(1, 0)
  hand.pad.release(1, 0)
  assert.equal(hand.kinds(), 'down')
  hand.up(1)
  assert.equal(hand.kinds(), 'down up')
})

test('the wheel, as far as the Mac takes it', () => {
  const hand = new Hand(window)
  hand.pad.wheel(0, 100)
  hand.pad.wheel(-3.14159, -5000)
  assert.deepEqual(hand.sent, [{ t: 'wheel', x: 0, y: 100 }, { t: 'wheel', x: -3.1, y: -1000 }])
})
