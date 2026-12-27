// Plays the Mac app: starts the real network part and talks to it over its pipes.
import { spawn, execFileSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const root = new URL('..', import.meta.url).pathname
const clusters = text => [...new Intl.Segmenter('vi', { granularity: 'grapheme' }).segment(text)].map(s => s.segment)

// Turns a picture into H.264 as the Mac encoder makes it: one list of units per frame, first a key frame.
export function film(png, frames = 60) {
  const stream = execFileSync('ffmpeg', [
    '-v', 'error', '-f', 'image2pipe', '-i', '-', '-vf', `loop=${frames - 1}:1,format=yuv420p`, '-r', '30', '-frames:v', String(frames),
    '-c:v', 'libx264', '-profile:v', 'baseline', '-tune', 'zerolatency', '-preset', 'veryfast', '-g', String(frames),
    '-x264-params', 'aud=1:sliced-threads=0', '-f', 'h264', '-',
  ], { input: png, maxBuffer: 1 << 28 })
  const starts = []
  const delimiter = Buffer.from([0, 0, 0, 1, 9])
  for (let i = stream.indexOf(delimiter); i >= 0; i = stream.indexOf(delimiter, i + 1)) starts.push(i)
  return starts.map((from, i) => stream.subarray(from, starts[i + 1]))
}

export class Mac {
  static build(origin) {
    Mac.dir = mkdtempSync(join(tmpdir(), 'cayhb-'))
    Mac.program = join(Mac.dir, 'helper')
    const flags = origin ? ['-ldflags', `-X main.origin=${origin}`] : []
    execFileSync('go', ['build', ...flags, '-o', Mac.program, './cmd/cayhb-helper'], { cwd: root, stdio: 'inherit' })
  }

  static clean() {
    rmSync(Mac.dir, { recursive: true, force: true })
  }

  #got = []
  #waiting = []
  #rest = Buffer.alloc(0)
  #frames
  #next = 0
  #timer
  #started = Date.now()
  round = 0
  session = false
  field = [] // the text field on the Mac
  lines = [] // what Return finished
  inputs = []
  log = ''
  devices = [] // those that it remembers
  welcome = '' // the one that was just remembered
  remembers = true

  constructor(frames) {
    this.#frames = frames
    this.child = spawn(Mac.program, { stdio: ['pipe', 'pipe', 'pipe'] })
    this.child.stdout.on('data', chunk => this.#read(chunk))
    this.child.stderr.on('data', chunk => (this.log += chunk))
    this.ended = new Promise(done => this.child.on('exit', done))
  }

  async start() {
    await this.expect('ready')
    this.send({ t: 'screen', w: 1440, h: 900 })
    this.send({ t: 'pointer', x: 0.5, y: 0.5 })
    this.access(true)
    return this
  }

  // The owner has typed the password of the Mac.
  remember(list) {
    this.devices = list
    this.send({ t: 'devices', devices: list })
  }

  // The switch in the menu. Off is the Stop button.
  access(on) {
    if (on) this.round++
    this.send(on ? { t: 'access', on, round: this.round, challenge: this.question() } : { t: 'access' })
  }

  // What the keys of the devices have to sign next.
  question() {
    return randomBytes(32).toString('base64')
  }

  async quit() {
    clearInterval(this.#timer)
    this.child.stdin.end()
    return this.ended
  }

  send(message) {
    this.#write('J', Buffer.from(JSON.stringify(message)))
  }

  #write(kind, body) {
    const head = Buffer.alloc(5)
    head.write(kind, 0)
    head.writeUInt32BE(body.length, 1)
    this.child.stdin.write(Buffer.concat([head, body]))
  }

  #read(chunk) {
    this.#rest = Buffer.concat([this.#rest, chunk])
    while (this.#rest.length >= 5) {
      const end = 5 + this.#rest.readUInt32BE(1)
      if (this.#rest.length < end) return
      this.#take(JSON.parse(this.#rest.subarray(5, end).toString()))
      this.#rest = this.#rest.subarray(end)
    }
  }

  #take(m) {
    if (m.t === 'session') {
      this.session = Boolean(m.on)
      if (m.on && m.round !== this.round) throw new Error(`session of round ${m.round} in round ${this.round}`)
      if (m.on && m.id && !m.proof && m.id !== this.welcome) throw new Error('it came in without an answer of its key')
      this.welcome = ''
      if (m.on) this.send({ t: 'challenge', round: this.round, challenge: this.question() })
    }
    if (m.t === 'pair-key') {
      if (this.remembers) this.remember([...this.devices, m.device])
      this.welcome = m.device.id
      this.send({ t: 'pair-kept', id: m.id, allow: this.remembers })
    }
    if (m.t === 'input') this.#act(m.input)
    if (m.t === 'keyframe') this.#next = 0
    if (m.t === 'bitrate') this.#play(m.kbps > 0)
    this.#got.push(m)
    for (const check of [...this.#waiting]) check()
  }

  #act(input) {
    this.inputs.push(input)
    if (input.t === 'text') this.field = clusters(this.field.join('') + input.s)
    if (input.t === 'erase') this.field.splice(-input.n)
    if (input.t === 'key' && input.down && !input.f) {
      if (input.k === 51) this.field.pop()
      if (input.k === 36) this.lines.push(this.field.splice(0).join(''))
    }
  }

  #play(on) {
    clearInterval(this.#timer)
    if (!on || !this.session || !this.#frames) return
    this.#next = 0
    this.#timer = setInterval(() => {
      const head = Buffer.alloc(9)
      head.writeUInt8(this.#next === 0 ? 1 : 0, 0)
      head.writeBigUInt64BE(BigInt(Date.now() - this.#started) * 1000n, 1)
      this.#write('V', Buffer.concat([head, this.#frames[this.#next]]))
      this.#next = (this.#next + 1) % this.#frames.length
    }, 33)
  }

  get text() {
    return this.field.join('')
  }

  // The kinds of input since the last call, such as "move down up".
  kinds() {
    const list = this.inputs.splice(0).map(i => i.t)
    return list.filter((t, i) => t !== list[i - 1]).join(' ')
  }

  // Waits until test holds.
  until(what, test, ms = 8000) {
    return new Promise((done, fail) => {
      const check = () => {
        const value = test()
        if (!value) return
        stop()
        done(value)
      }
      const stop = () => {
        clearTimeout(timer)
        clearInterval(again)
        this.#waiting = this.#waiting.filter(c => c !== check)
      }
      const timer = setTimeout(() => {
        stop()
        fail(new Error(`the Mac never saw ${what}`))
      }, ms)
      const again = setInterval(check, 50)
      this.#waiting.push(check)
      check()
    })
  }

  // Takes the next message of this kind; earlier ones of other kinds stay.
  expect(kind, test = () => true, ms) {
    return this.until(kind, () => {
      const i = this.#got.findIndex(m => m.t === kind && test(m))
      return i >= 0 && this.#got.splice(i, 1)[0]
    }, ms)
  }

  has(kind, test = () => true) {
    return this.#got.some(m => m.t === kind && test(m))
  }
}
