// Carries what the person does to the Mac. Actions are numbered and kept until the Mac confirms
// them, so that a lost connection neither swallows nor repeats a letter. Pointer moves are not
// kept: the next one replaces them.

const FULL = 1000 // bytes of moves still waiting to leave

export class Wire {
  #keys = null
  #move = null
  #waiting = []
  #action = 0
  #moves = 0

  // sure sends a pointer move like an action, because no other will follow.
  send(message, sure = message.t !== 'move') {
    if (!sure) {
      if (this.#move?.bufferedAmount > FULL) return
      this.#moves++
      this.#put(this.#move, JSON.stringify({ ...message, q: this.#action, n: this.#moves }))
      return
    }
    const q = ++this.#action
    const body = JSON.stringify({ ...message, q })
    this.#waiting.push({ q, body })
    this.#put(this.#keys, body)
  }

  // A connection is there. What the Mac has not confirmed goes first.
  open(keys, move) {
    this.#keys = keys
    this.#move = move
    for (const { body } of this.#waiting) this.#put(keys, body)
  }

  close() {
    this.#keys = this.#move = null
  }

  // Takes confirmations out of what the Mac says and returns everything else.
  heard(body) {
    const message = JSON.parse(body)
    if (!message.a) return message
    this.#waiting = this.#waiting.filter(({ q }) => q > message.a)
    return null
  }

  // Number of the first action the Mac has not confirmed, or 0.
  get oldest() {
    return this.#waiting[0]?.q ?? 0
  }

  #put(channel, body) {
    if (channel?.readyState === 'open') channel.send(body)
  }
}
