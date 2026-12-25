// Keys of the Mac by their position, as the ABC layout has them.

// Keys that are held meanwhile add up: Shift 1, Control 2, Option 4, Command 8.
export const SHIFT = 1
const CONTROL = 2
const OPTION = 4
export const COMMAND = 8

export const KEYS = { esc: 53, tab: 48, delete: 51, return: 36, left: 123, right: 124, down: 125, up: 126 }

// The same and more, as a browser names the keys of a PC. F11 is not here: the browser fills the screen with it.
const NAMED = {
  Escape: KEYS.esc, Tab: KEYS.tab, Backspace: KEYS.delete, Enter: KEYS.return,
  ArrowLeft: KEYS.left, ArrowRight: KEYS.right, ArrowDown: KEYS.down, ArrowUp: KEYS.up,
  Delete: 117, Home: 115, End: 119, PageUp: 116, PageDown: 121,
  F1: 122, F2: 120, F3: 99, F4: 118, F5: 96, F6: 97, F7: 98, F8: 100, F9: 101, F10: 109, F12: 111,
}

const CODES = {
  a: 0, s: 1, d: 2, f: 3, h: 4, g: 5, z: 6, x: 7, c: 8, v: 9, b: 11, q: 12, w: 13, e: 14, r: 15, y: 16, t: 17,
  1: 18, 2: 19, 3: 20, 4: 21, 6: 22, 5: 23, '=': 24, 9: 25, 7: 26, '-': 27, 8: 28, 0: 29, ']': 30,
  o: 31, u: 32, '[': 33, i: 34, p: 35, l: 37, j: 38, "'": 39, k: 40, ';': 41, '\\': 42, ',': 43, '/': 44,
  n: 45, m: 46, '.': 47, ' ': 49, '`': 50,
}

// What the same key gives with Shift.
const UPPER = {
  '~': '`', '!': '1', '@': '2', '#': '3', $: '4', '%': '5', '^': '6', '&': '7', '*': '8', '(': '9', ')': '0', _: '-', '+': '=',
  '{': '[', '}': ']', '|': '\\', ':': ';', '"': "'", '<': ',', '>': '.', '?': '/',
}

// The key and Shift to press for a character in a shortcut such as Command and C.
export function keyFor(character) {
  let plain = character.toLowerCase()
  let f = plain === character ? 0 : SHIFT
  if (Object.hasOwn(UPPER, plain)) {
    plain = UPPER[plain]
    f = SHIFT
  }
  // A Telex keyboard turns a lone w into ư, and nobody asks for a shortcut with ư.
  plain = plain === 'ư' ? 'w' : plain.normalize('NFD').replace(/\p{M}/gu, '').replace('đ', 'd')
  return Object.hasOwn(CODES, plain) ? { k: CODES[plain], f } : undefined
}

// What the mouse or a key of a PC says about the keys that are held.
export const held = e =>
  (e.shiftKey ? SHIFT : 0) | (e.metaKey ? CONTROL : 0) | (e.altKey ? OPTION : 0) | (e.ctrlKey ? COMMAND : 0)

// The key and the held keys to press on the Mac for a key of a PC's keyboard. Nothing if it writes
// something, or if an input method such as Unikey means the text field with it.
export function pressed(e) {
  // Keys that a program presses come from no place on the keyboard. 229 is one that Windows still works on.
  if (!e.code || e.keyCode === 229) return
  const f = held(e)
  if (Object.hasOwn(NAMED, e.key)) return { k: NAMED[e.key], f }
  if (f <= SHIFT || e.getModifierState('AltGraph')) return
  // Shift counts as it is held, because Caps Lock writes capital letters too.
  const key = keyFor(e.key) ?? keyFor(e.code.replace(/^(Key|Digit)/, ''))
  return key && { k: key.k, f }
}
