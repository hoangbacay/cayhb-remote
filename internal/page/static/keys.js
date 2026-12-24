// Keys of the Mac by their position, as the ABC layout has them.

// Keys that are held meanwhile add up: Shift 1, Control 2, Option 4, Command 8.
export const SHIFT = 1
export const COMMAND = 8

export const KEYS = { esc: 53, tab: 48, delete: 51, return: 36, left: 123, right: 124, down: 125, up: 126 }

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
