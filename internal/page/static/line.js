import { call } from './call.js'

const KEPT = 60_000 // the Mac keeps the session this long after it lost the phone
const TRY = 6_000 // for one try to connect
const ANSWER = 4_000 // for the Mac to confirm an action
const REST = 500 // between two tries
const GATHER = 300 // for the browser to list its own addresses; some take ten seconds to say they are done

const pause = ms => new Promise(done => setTimeout(done, ms))

// One connection to the Mac.
class Connection {
  #pc = new RTCPeerConnection()
  #finish

  constructor(heard) {
    this.gone = new Promise(done => (this.#finish = done))
    const { receiver } = this.#pc.addTransceiver('video', { direction: 'recvonly' })
    if ('jitterBufferTarget' in receiver) receiver.jitterBufferTarget = 0
    this.picture = new MediaStream([receiver.track])
    this.keys = this.#pc.createDataChannel('keys')
    this.move = this.#pc.createDataChannel('move', { ordered: false, maxRetransmits: 0 })
    this.keys.onmessage = e => heard(e.data)
    this.keys.onclose = this.#finish
    this.#pc.onconnectionstatechange = () => {
      if (['disconnected', 'failed', 'closed'].includes(this.#pc.connectionState)) this.#finish()
    }
  }

  async open(token) {
    const pc = this.#pc
    const ready = new Promise(done => (this.keys.onopen = done))
    const gathered = new Promise(done => {
      pc.onicegatheringstatechange = () => pc.iceGatheringState === 'complete' && done()
    })
    await pc.setLocalDescription()
    await Promise.race([gathered, pause(GATHER)])
    const { answer } = await call('connect', { token, offer: pc.localDescription.sdp }, { patience: TRY })
    await pc.setRemoteDescription({ type: 'answer', sdp: answer })
    await ready
    return true
  }

  // Says that this connection is no good any more. Its last picture stays until it is closed.
  drop() {
    this.#finish()
  }

  close() {
    this.#pc.close()
    this.#finish()
  }
}

// Keeps the phone connected for as long as the session lasts.
export class Line {
  #token
  #wire
  #on
  #now = null // the last one that worked
  #next = null // being opened
  #works = false
  #over = false
  #late = { action: 0, since: 0 }
  #watch

  // on.picture(stream), on.message(m), on.works(yes) and on.over(reason) tell what happens.
  constructor(token, wire, on) {
    this.#token = token
    this.#wire = wire
    this.#on = on
    this.#watch = setInterval(() => this.#check(), 500)
    this.#run()
  }

  // The phone slept or changed networks, so nothing from before can be trusted.
  renew() {
    this.#now?.drop()
    this.#next?.drop()
  }

  // Waits a moment for the Mac to confirm the last actions.
  async settle(ms) {
    for (const end = Date.now() + ms; this.#wire.oldest && Date.now() < end;) await pause(20)
  }

  close() {
    this.#over = true
    clearInterval(this.#watch)
    this.#now?.close()
    this.#next?.close()
  }

  async #run() {
    for (let lost = Date.now(); !this.#over && Date.now() - lost < KEPT; await pause(REST)) {
      const next = this.#next = new Connection(body => this.#hear(body))
      try {
        const slow = pause(TRY).then(() => false)
        if (await Promise.race([next.open(this.#token), next.gone, slow])) {
          this.#change(next)
          this.#now?.close()
          this.#now = next
          await next.gone
          lost = Date.now()
          this.#change(null)
          continue
        }
      } catch (e) {
        if (e.reason && e.reason !== 'network') return this.#end(e.reason)
      }
      next.close()
    }
    this.#end('network')
  }

  #change(connection) {
    this.#works = Boolean(connection)
    this.#late.action = 0
    if (this.#over) return
    if (connection) {
      this.#wire.open(connection.keys, connection.move)
      this.#on.picture(connection.picture)
    } else {
      this.#wire.close()
    }
    this.#on.works(this.#works)
  }

  #hear(body) {
    const message = this.#wire.heard(body)
    if (message && !this.#over) this.#on.message(message)
  }

  // A browser needs long to notice a dead network. An action without an answer shows it sooner.
  #check() {
    const { oldest } = this.#wire
    if (oldest !== this.#late.action) this.#late = { action: oldest, since: Date.now() }
    else if (oldest && this.#works && Date.now() - this.#late.since > ANSWER) this.renew()
  }

  #end(reason) {
    if (this.#over) return
    this.close()
    this.#on.over(reason)
  }
}
