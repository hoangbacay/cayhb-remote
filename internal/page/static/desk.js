import { held, KEYS, pressed } from './keys.js'

const PAUSE = 1000 // ms without a letter after which an unfinished word goes out too
const BUTTONS = { 0: 0, 2: 1 } // left and right by their numbers in the browser and on the Mac

const $ = id => document.getElementById(id)

// The mouse and the keyboard of a PC. The text field keeps the keyboard all the time, because
// Unikey and others correct a word in the field where it is written.
export function desk({ on, glass, field, pad, typist, press, draw, works, takeFlags }) {
  const full = $('full')
  let resting

  // Mouse

  function aim(e) {
    const { left, top } = glass.getBoundingClientRect()
    pad.aim(e.clientX - left, e.clientY - top)
    draw()
  }

  on(glass, 'mousedown', e => {
    e.preventDefault()
    field.focus()
    if (!works() || !(e.button in BUTTONS)) return
    aim(e)
    pad.press(BUTTONS[e.button], held(e))
  })
  on(window, 'mousemove', e => {
    if (works() && (pad.pressed || glass.contains(e.target))) aim(e)
  })
  on(window, 'mouseup', e => pad.release(BUTTONS[e.button], held(e)))
  on(glass, 'contextmenu', e => e.preventDefault())
  on(glass, 'wheel', e => {
    e.preventDefault()
    // Firefox counts in pixels only if nobody asks for deltaMode.
    if (works() && !e.ctrlKey) pad.wheel(e.deltaX, e.deltaY)
  })
  on($('bar'), 'mousedown', e => e.target === field || e.preventDefault())

  // Keyboard

  on(document, 'keydown', e => {
    field.focus()
    if (e.key === 'Alt') e.preventDefault() // it would open the menu of the browser
    const key = pressed(e)
    if (!key) return
    if (key.k === KEYS.delete && !key.f && field.value) return // the field takes it back, and the Mac follows
    e.preventDefault()
    press(key.k, key.f | takeFlags())
  })
  on(field, 'input', () => {
    clearTimeout(resting)
    resting = setTimeout(() => typist.flush(field.value), PAUSE)
  })

  // Window

  on(full, 'click', async () => {
    if (document.fullscreenElement) return document.exitFullscreen()
    try {
      await document.documentElement.requestFullscreen()
      await navigator.keyboard?.lock?.(['Escape']) // sends it to the Mac. Held for two seconds it still leaves.
    } catch {} // not allowed
  })
  on(document, 'fullscreenchange', () => full.setAttribute('aria-pressed', String(Boolean(document.fullscreenElement))))
  on(window, 'beforeunload', e => e.preventDefault()) // Ctrl and W closes the page and not a window on the Mac

  full.hidden = !document.fullscreenEnabled
  field.placeholder = 'Bấm vào hình rồi gõ. Ctrl là ⌘, Alt là ⌥.'
}
