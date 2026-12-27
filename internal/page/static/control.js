import { call } from './call.js'
import { desk } from './desk.js'
import { DESK } from './device.js'
import { COMMAND, KEYS, keyFor } from './keys.js'
import { Line } from './line.js'
import { keepKeys } from './password.js'
import { Shape } from './shape.js'
import { Trackpad } from './touch.js'
import { Typist } from './typing.js'
import { Wire } from './wire.js'

const REPEAT_AFTER = 400
const REPEAT_EVERY = 60
const NAP = 2_000 // ms away from the page after which the connection is made anew
const PAUSE = 1000 // ms without a letter after which an unfinished word goes out too
const LOW = 240 // CSS pixels; less is left when the phone lies sideways with its keyboard open

const $ = id => document.getElementById(id)

// Shows the Mac and passes on what the person does, until the session is over.
export function control(token, over) {
  const view = $('control')
  const glass = $('glass')
  const video = $('screen')
  const pointer = $('pointer')
  const shape = new Shape(pointer)
  const hint = $('hint')
  const text = $('text')
  const password = $('password')
  const reveal = $('reveal')
  const flagKeys = view.querySelectorAll('[data-flag]')

  const listeners = new AbortController()
  const on = (target, type, fn) => target.addEventListener(type, fn, { signal: listeners.signal, passive: false })

  const wire = new Wire()
  const typist = new Typist(m => wire.send(m))
  const pad = new Trackpad({
    send: act,
    later: (fn, ms) => {
      const timer = setTimeout(() => { fn(performance.now()); draw() }, ms)
      return () => clearTimeout(timer)
    },
  })
  let screen = { w: 16, h: 10 } // until the Mac says it
  let flags = 0 // Command and the like, held for one key
  let field = text // the one that shows
  let secret = false // the Mac wants a password
  let works = false
  let away = 0
  let repeating
  let resting

  const line = new Line(token, wire, {
    picture(stream) {
      video.srcObject = stream
      video.play().catch(() => {}) // a saving iPhone waits for the first touch
    },
    message(m) {
      if (m.t === 'screen') {
        screen = { w: m.w, h: m.h }
        layout()
      } else if (m.t === 'pointer') {
        pad.place(m.x ?? 0, m.y ?? 0)
        draw()
      } else if (m.t === 'cursor') {
        shape.show(m)
      } else if (m.t === 'secret' && Boolean(m.on) !== secret) {
        hide(Boolean(m.on))
      }
    },
    works(yes) {
      works = yes
      if (!yes) pad.cancel()
      video.classList.toggle('old', !yes)
      $('state').textContent = yes ? '' : 'Đang nối lại…'
    },
    over: end,
  })

  // Text. The field on the phone and the text before the caret on the Mac belong together only
  // until something else moves that caret.

  function finish() {
    typist.flush(field.value)
    typist.reset()
    field.value = ''
  }

  // A password goes out letter by letter, because nobody sees what is still missing.
  function follow() {
    if (secret) typist.flush(field.value)
    else typist.input(field.value)
  }

  // The phone changes to a field for passwords, whose keyboard learns nothing. On a PC the field stays
  // the same for Unikey, and only its letters are hidden.
  function hide(yes) {
    finish()
    secret = yes
    reveal.hidden = !yes
    text.classList.toggle('secret', yes)
    if (DESK) return
    const [next, last] = yes ? [password, text] : [text, password]
    next.hidden = false
    if (document.activeElement === last) next.focus() // before the last one goes, or the keyboard would close
    last.hidden = true
    field = next
  }

  keepKeys(on, password)
  for (const one of [text, password]) {
    on(one, 'input', () => {
      clearTimeout(resting)
      resting = setTimeout(() => typist.flush(field.value), PAUSE)
      const key = flags && keyFor(field.value)
      if (key) {
        field.value = ''
        press(key.k, key.f | takeFlags())
      } else {
        takeFlags()
        follow()
      }
    })
    on(one, 'blur', () => typist.flush(field.value))
    on(one, 'paste', e => {
      e.preventDefault() // the browser would glue the lines together
      const pasted = e.clipboardData.getData('text/plain').replace(/\s*[\r\n]+\s*/g, ' ')
      field.setRangeText(pasted, field.selectionStart, field.selectionEnd, 'end')
      follow()
    })
  }
  on($('typing'), 'submit', e => {
    e.preventDefault()
    press(KEYS.return, takeFlags())
  })
  on(password, 'keydown', e => {
    if (e.key !== 'Enter') return
    e.preventDefault()
    press(KEYS.return, takeFlags())
  })
  // For an app on the Mac that always says it wants a password.
  on(reveal, 'touchstart', e => {
    e.preventDefault() // keeps the phone's keyboard open
    hide(false)
  })
  on(reveal, 'click', () => hide(false))

  // Keys

  function press(k, f) {
    finish()
    wire.send({ t: 'key', k, f, down: true })
    wire.send({ t: 'key', k, f })
  }

  function setFlags(value) {
    flags = value
    for (const key of flagKeys) key.setAttribute('aria-pressed', String(Boolean(flags & key.dataset.flag)))
  }

  function takeFlags() {
    const taken = flags
    if (taken) setFlags(0)
    return taken
  }

  // Returns how to press the same key again.
  function tap({ key, flag, command }) {
    if (flag) {
      finish() // or the phone's keyboard would mix the shortcut into the word
      setFlags(flags ^ flag)
      return
    }
    const f = command ? COMMAND : flags
    setFlags(0)
    const again = () => press(command ? keyFor(command).k : KEYS[key], f)
    again()
    return again
  }

  const keyAt = e => e.target.closest('#keys :is([data-key], [data-flag], [data-command])')
  const rest = () => clearTimeout(repeating)

  on($('keys'), 'touchstart', e => {
    const key = keyAt(e)
    if (!key) return
    e.preventDefault() // keeps the phone's keyboard open
    rest()
    const again = tap(key.dataset)
    if (!('repeat' in key.dataset)) return
    const next = () => {
      again()
      repeating = setTimeout(next, REPEAT_EVERY)
    }
    repeating = setTimeout(next, REPEAT_AFTER)
  })
  on($('keys'), 'touchend', rest)
  on($('keys'), 'touchcancel', rest)
  on($('keys'), 'click', e => keyAt(e) && tap(keyAt(e).dataset)) // VoiceOver or a mouse

  on($('leave'), 'click', async () => {
    finish()
    await line.settle(500)
    line.close()
    await call('leave', { token }).catch(() => {}) // without a network the Mac ends it by itself
    end()
  })

  // Picture and pointer

  function act(m, sure) {
    if (m.t === 'down') finish()
    if (flags && (m.t === 'down' || m.t === 'up')) m = { ...m, f: flags | m.f }
    wire.send(m, sure)
    if (m.t === 'up') takeFlags()
  }

  function draw() {
    const { x, y, scale, left, top, width, height, holding } = pad.state
    video.style.width = `${width}px`
    video.style.height = `${height}px`
    video.style.transform = `translate(${left}px, ${top}px) scale(${scale})`
    pointer.style.transform = `translate(${left + x * width * scale}px, ${top + y * height * scale}px)`
    pointer.classList.toggle('holding', holding)
  }

  function layout() {
    // Only this part of the page is not covered by the phone's keyboard.
    const { height, offsetTop } = visualViewport
    view.style.height = `${height}px`
    view.style.transform = `translateY(${offsetTop}px)`
    view.classList.toggle('low', height < LOW)
    pad.layout({ view: { w: glass.clientWidth, h: glass.clientHeight }, screen })
    // Below the picture or not at all, or a strip of it would show there.
    hint.style.visibility = pad.state.height + hint.offsetHeight > glass.clientHeight ? 'hidden' : ''
    draw()
  }

  const touch = (type, fn) => on(glass, type, e => {
    if (e.cancelable) e.preventDefault()
    // Fingers on different elements get an event each, and every one of them names all fingers.
    const own = Array.from(e.changedTouches).filter(t => t.target === e.target)
    if (works) fn(own.map(t => ({ id: t.identifier, x: t.clientX, y: t.clientY })), e.timeStamp)
    draw()
  })
  touch('touchstart', (points, t) => pad.start(points, t))
  touch('touchmove', (points, t) => pad.move(points, t))
  touch('touchend', (points, t) => {
    pad.end(points, t)
    if (video.paused) video.play().catch(() => {})
  })
  touch('touchcancel', () => pad.cancel())

  on(visualViewport, 'resize', layout)
  on(visualViewport, 'scroll', layout)

  // The phone may freeze the page as soon as it is out of sight.
  on(document, 'visibilitychange', () => {
    if (document.hidden) {
      away = Date.now()
      rest()
      pad.cancel()
      typist.flush(field.value)
    } else if (Date.now() - away > NAP) {
      line.renew()
    }
  })
  on(window, 'pagehide', () => {
    call('leave', { token }, { keepalive: true }).catch(() => {})
    end()
  })

  function end(reason) {
    if (listeners.signal.aborted) return
    listeners.abort()
    pad.cancel()
    line.close()
    rest()
    clearTimeout(resting)
    setFlags(0)
    video.srcObject = null
    if (document.fullscreenElement) document.exitFullscreen()
    field.value = ''
    field.blur()
    hide(false)
    view.hidden = true
    over(reason)
  }

  if (DESK) desk({ on, glass, field: text, pad, press, draw, works: () => works, takeFlags })
  $('state').textContent = 'Đang nối tới MacBook…'
  view.hidden = false
  layout()
}
