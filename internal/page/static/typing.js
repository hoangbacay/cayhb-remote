// The phone's own field holds the text and the Mac follows it. A word leaves the phone once it is
// finished, because a Vietnamese keyboard keeps changing the word it is working on.

const MOST = 200 // characters in one message
const MOST_BYTES = 1900

const cutter = new Intl.Segmenter('vi', { granularity: 'grapheme' })
const encoder = new TextEncoder()

// What a person sees as one character is one entry, however many codes it takes.
const characters = text => Array.from(cutter.segment(text), part => part.segment)

// Control characters would press keys on the Mac, so a pasted line break becomes a space.
const clean = value => characters(value.replace(/\p{Cc}+/gu, ' ').normalize('NFC'))

const isLetter = character => /^[\p{L}\p{M}]+$/u.test(character)

export class Typist {
  #send
  #sent = [] // what the Mac has of this field

  constructor(send) {
    this.#send = send
  }

  // The field changed. Corrections go out at once, a new word when it is finished.
  input(value) {
    const want = clean(value)
    let ready = want.length
    while (ready > 0 && isLetter(want[ready - 1])) ready--
    this.#follow(want, ready)
  }

  // Send the unfinished word as well.
  flush(value) {
    const want = clean(value)
    this.#follow(want, want.length)
  }

  // Finish the line and press Return. The field starts afresh.
  enter(value) {
    this.flush(value)
    this.#send({ t: 'key', k: 36, down: true })
    this.#send({ t: 'key', k: 36 })
    this.reset()
  }

  // The caret on the Mac moved, so the text there is out of reach.
  reset() {
    this.#sent = []
  }

  #follow(want, ready) {
    let same = 0
    while (same < this.#sent.length && this.#sent[same] === want[same]) same++
    for (let left = this.#sent.length - same; left > 0; left -= MOST) {
      this.#send({ t: 'erase', n: Math.min(left, MOST) })
    }
    const end = Math.max(same, ready)
    this.#type(want.slice(same, end))
    this.#sent = want.slice(0, end)
  }

  #type(list) {
    let text = ''
    let count = 0
    let size = 0
    const go = () => {
      if (text) this.#send({ t: 'text', s: text })
      text = ''
      count = size = 0
    }
    for (const character of list) {
      const whole = encoder.encode(character).length
      // A letter buried under hundreds of marks does not fit into one message.
      for (const piece of whole > MOST_BYTES ? character : [character]) {
        const bytes = encoder.encode(piece).length
        if (count === MOST || size + bytes > MOST_BYTES) go()
        text += piece
        size += bytes
        count++
      }
    }
    go()
  }
}
