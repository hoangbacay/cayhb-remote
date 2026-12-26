// The glass of the phone works like the Mac's own trackpad: fingers move a pointer that is drawn
// on the phone, and the picture of the Mac moves along so that the pointer stays in view. A mouse
// on a PC points at the picture itself.

const SLOP = 8 // CSS pixels a resting finger may wander
const HOLD = 400 // ms; shorter is a tap, longer grabs
const PINCH = 24 // change of distance that means zooming, not scrolling
const MOST_ZOOM = 4
const MARGIN = 0.2 // part of the glass at each edge where the picture starts to move
const MOST_WHEEL = 1000

// After a flick the page goes on and slows down as on an iPhone. Speeds are CSS pixels in a ms.
const RECENT = 100 // ms before the fingers lift that tell how fast they were
const FLICK = 0.1 // slower fingers just stop
const END = 0.02
const SLOWER = Math.log(0.998) // in a ms
const STEP = 16 // ms

const between = (low, value, high) => Math.min(Math.max(value, low), high)
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y)
const short = value => Math.round(value * 1e5) / 1e5

export class Trackpad {
  #send
  #later
  #view = { w: 1, h: 1 }
  #screen = { w: 1, h: 1 }
  #x = 0.5
  #y = 0.5
  #zoom = 1
  #left = 0
  #top = 0

  #fingers = new Map()
  #mode = 'idle' // idle, still, point, hold, two, scroll, pinch, over
  #from = null // finger or pair of fingers at the start of the gesture
  #began = 0
  #last = 0
  #stay = () => {} // stops the timer that grabs
  #mouse = null // button that is held
  #trail = [] // where two scrolling fingers have been lately
  #halt = null // stops a page that goes on after a flick

  // send(message, sure) takes actions; later(fn, ms) starts a timer and returns how to stop it. fn gets
  // the time by the clock of the touches.
  constructor({ send, later }) {
    this.#send = send
    this.#later = later
  }

  // The glass changed: the phone was turned or its keyboard opened.
  layout({ view, screen }) {
    this.#view = view
    this.#screen = screen
    this.#show()
  }

  get state() {
    const { width, height } = this.#fit()
    return {
      x: this.#x, y: this.#y, scale: this.#zoom, left: this.#left, top: this.#top, width, height,
      holding: this.#mode === 'hold',
    }
  }

  // The pointer moved on the Mac itself.
  place(x, y) {
    if (this.#mode !== 'idle') return
    this.#x = between(0, x, 1)
    this.#y = between(0, y, 1)
    this.#show()
  }

  start(points, t) {
    for (const p of points) this.#fingers.set(p.id, p)
    if (this.#mode === 'hold') return
    const caught = Boolean(this.#halt) // such a touch only stops the page, or moves the pointer
    this.#halt?.()
    this.#trail = []
    const count = this.#fingers.size
    const fresh = this.#mode === 'idle' || this.#mode === 'still'
    this.#stay()
    if (count === 1 && this.#mode === 'idle') {
      this.#mode = 'still'
      this.#from = points[0]
      this.#began = caught ? -Infinity : t
      this.#last = t
      if (!caught) this.#stay = this.#later(() => this.#grab(), HOLD)
    } else if (count === 2 && (fresh || this.#mode === 'point')) {
      if (this.#mode === 'idle') this.#began = t
      if (!fresh || caught) this.#began = -Infinity // too late for a tap
      this.#mode = 'two'
      this.#from = this.#pair()
    } else {
      this.#mode = 'over'
    }
  }

  move(points, t) {
    const pair = this.#fingers.size === 2 ? this.#pair() : null
    let finger = this.#fingers.get(this.#from?.id)
    for (const p of points) if (this.#fingers.has(p.id)) this.#fingers.set(p.id, p)

    if (this.#mode === 'still') {
      const now = this.#fingers.get(this.#from.id)
      const gone = distance(now, this.#from)
      if (gone <= SLOP) return
      this.#stay()
      this.#mode = 'point'
      // What the finger wandered before does not count, so the pointer starts without a jump.
      const part = SLOP / gone
      finger = { x: this.#from.x + (now.x - this.#from.x) * part, y: this.#from.y + (now.y - this.#from.y) * part }
    }
    if (this.#mode === 'point' || this.#mode === 'hold') {
      const now = this.#fingers.get(this.#from.id)
      if (now && finger) this.#point(now.x - finger.x, now.y - finger.y, t - this.#last)
      this.#last = t
    } else if (pair && ['two', 'scroll', 'pinch'].includes(this.#mode)) {
      this.#both(pair, this.#pair(), t)
    }
  }

  end(points, t) {
    for (const p of points) this.#fingers.delete(p.id)
    const mode = this.#mode
    if (mode === 'hold') {
      if (this.#fingers.has(this.#from.id)) return
      this.#mode = this.#fingers.size ? 'over' : 'idle'
      this.#button('up', 0)
      return
    }
    if (this.#fingers.size) {
      if (mode !== 'two') this.#over()
      return
    }
    this.#stay()
    this.#mode = 'idle'
    const tapped = t - this.#began < HOLD
    if (mode === 'still' && tapped) this.#click(0)
    if (mode === 'two' && tapped) this.#click(1)
    if (mode === 'point') this.#sendMove(true)
    this.#flick(t)
  }

  // The system took the touch away, or the page is no longer in front.
  cancel() {
    this.#stay()
    this.#halt?.()
    const held = this.#mode === 'hold'
    this.#fingers.clear()
    this.#mode = 'idle'
    if (held) this.#button('up', 0)
    this.release(this.#mouse, 0)
  }

  // The mouse is at this place of the glass. The picture stays, or it would run away from the mouse.
  aim(x, y) {
    if (this.#mode !== 'idle') return
    const { width, height } = this.#fit()
    x = short(between(0, (x - this.#left) / (width * this.#zoom), 1))
    y = short(between(0, (y - this.#top) / (height * this.#zoom), 1))
    if (x === this.#x && y === this.#y) return
    this.#x = x
    this.#y = y
    this.#sendMove(false)
  }

  // The Mac knows one held button. A second one meanwhile does nothing.
  press(b, f) {
    if (this.#mode !== 'idle' || this.pressed) return
    this.#mouse = b
    this.#button('down', b, { f })
  }

  release(b, f) {
    if (!this.pressed || b !== this.#mouse) return
    this.#mouse = null
    this.#button('up', b, { f })
  }

  get pressed() {
    return this.#mouse !== null
  }

  // Positive y shows what is further down.
  wheel(x, y) {
    const wheel = travel => Math.round(between(-MOST_WHEEL, travel, MOST_WHEEL) * 10) / 10
    this.#send({ t: 'wheel', x: wheel(x), y: wheel(y) })
  }

  #over() {
    if (this.#mode === 'point') this.#sendMove(true)
    this.#mode = 'over'
  }

  #grab() {
    this.#mode = 'hold'
    this.#button('down', 0)
  }

  #click(b) {
    this.#button('down', b)
    this.#button('up', b)
  }

  #button(t, b, held) {
    this.#send({ t, x: this.#x, y: this.#y, b, ...held })
  }

  #sendMove(sure) {
    this.#send({ t: 'move', x: this.#x, y: this.#y }, sure)
  }

  #pair() {
    const [a, b] = this.#fingers.values()
    return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, apart: distance(a, b) }
  }

  #point(dx, dy, ms) {
    const speed = Math.hypot(dx, dy) / Math.max(ms, 1)
    const gain = 1 + 0.75 * Math.min(speed, 2)
    const { width, height } = this.#fit()
    this.#x = short(between(0, this.#x + dx * gain / (width * this.#zoom), 1))
    this.#y = short(between(0, this.#y + dy * gain / (height * this.#zoom), 1))
    this.#show()
    this.#sendMove(false)
  }

  #both(before, now, t) {
    if (this.#mode === 'two') {
      if (Math.abs(now.apart - this.#from.apart) > PINCH) {
        this.#mode = 'pinch'
        this.#from = { apart: now.apart, zoom: this.#zoom }
      } else if (distance(now, this.#from) > SLOP) {
        this.#mode = 'scroll'
      }
    } else if (this.#mode === 'pinch') {
      const { width, height } = this.#fit()
      const zoom = between(1, this.#from.zoom * now.apart / this.#from.apart, MOST_ZOOM)
      // The pointer stays where it is on the glass.
      this.#left += this.#x * width * (this.#zoom - zoom)
      this.#top += this.#y * height * (this.#zoom - zoom)
      this.#zoom = zoom
      this.#show()
    } else {
      this.#scroll(before.x - now.x, before.y - now.y)
      this.#trail = [...this.#trail.filter(place => t - place.t <= RECENT), { ...now, t }]
    }
  }

  // What lies under the fingers goes with them.
  #scroll(x, y) {
    const points = this.#screen.w / (this.#fit().width * this.#zoom)
    this.wheel(x * points, y * points)
  }

  #flick(t) {
    const [first, last] = [this.#trail[0], this.#trail.at(-1)]
    this.#trail = []
    if (!first || last.t === first.t || t - last.t > RECENT) return
    const speed = way => way / (last.t - first.t)
    const [x, y] = [speed(first.x - last.x), speed(first.y - last.y)]
    if (Math.hypot(x, y) > FLICK) this.#goOn(x, y, t)
  }

  #goOn(x, y, since) {
    const stop = this.#later(t => {
      this.#halt = null
      const left = Math.exp(SLOWER * (t - since))
      const way = (left - 1) / SLOWER
      this.#scroll(x * way, y * way)
      if (Math.hypot(x, y) * left > END) this.#goOn(x * left, y * left, t)
    }, STEP)
    this.#halt = () => {
      stop()
      this.#halt = null
    }
  }

  // Size of the whole Mac screen on the glass without zoom.
  #fit() {
    const scale = Math.min(this.#view.w / this.#screen.w, this.#view.h / this.#screen.h)
    return { width: this.#screen.w * scale, height: this.#screen.h * scale }
  }

  // Moves the picture as little as possible to keep the pointer away from the edges.
  #show() {
    const { width, height } = this.#fit()
    const place = (size, room, pointer, now, spare) => {
      if (size <= room) return spare
      const margin = room * MARGIN
      const wanted = between(margin - pointer, now, room - margin - pointer)
      return between(room - size, wanted, 0)
    }
    const w = width * this.#zoom
    const h = height * this.#zoom
    this.#left = place(w, this.#view.w, this.#x * w, this.#left, (this.#view.w - w) / 2)
    this.#top = place(h, this.#view.h, this.#y * h, this.#top, 0)
  }
}
