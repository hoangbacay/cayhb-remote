import test from 'node:test'
import assert from 'node:assert/strict'
import { keyFor, KEYS, pressed, SHIFT } from '../internal/page/static/keys.js'

test('letters, digits and signs have the Mac key of the ABC layout', () => {
  for (const [char, k] of [['a', 0], ['c', 8], ['v', 9], ['z', 6], ['1', 18], ['0', 29], [' ', 49], [',', 43], ['/', 44], ['`', 50]]) {
    assert.deepEqual(keyFor(char), { k, f: 0 }, char)
  }
  const all = [...'abcdefghijklmnopqrstuvwxyz0123456789-=[];\'\\,./` '].map(c => keyFor(c).k)
  assert.equal(new Set(all).size, all.length)
  assert.ok(all.every(k => Number.isInteger(k) && k >= 0 && k <= 126))
})

test('capital letters and upper signs come with Shift', () => {
  for (const [char, k] of [['Z', 6], ['+', 24], ['?', 44], ['_', 27], ['!', 18], ['~', 50]]) {
    assert.deepEqual(keyFor(char), { k, f: SHIFT }, char)
  }
  for (const char of '~!@#$%^&*()_+{}|:"<>?') assert.equal(keyFor(char).f, SHIFT, char)
})

test('a letter with marks counts as the key that was touched', () => {
  assert.equal(keyFor('á').k, keyFor('a').k)
  assert.equal(keyFor('đ').k, keyFor('d').k)
  assert.deepEqual(keyFor('Ê'), { k: keyFor('e').k, f: SHIFT })
  // A Telex keyboard turns a lone w into ư.
  assert.equal(keyFor('ư').k, keyFor('w').k)
})

test('anything else has no key', () => {
  for (const char of ['', '👍', '€', 'ab']) assert.equal(keyFor(char), undefined)
})

test('named keys', () => {
  for (const [name, k] of Object.entries({ esc: 53, tab: 48, delete: 51, return: 36, left: 123, right: 124, down: 125, up: 126 })) {
    assert.equal(KEYS[name], k, name)
  }
})

// A key of a PC's keyboard, as the browser reports it.
const event = (code, key, held = '', more = {}) => ({
  code, key, keyCode: 0, ctrlKey: held.includes('C'), altKey: held.includes('A'), shiftKey: held.includes('S'), metaKey: held.includes('W'),
  getModifierState: name => name === 'AltGraph' && held.includes('G'), ...more,
})

test('keys of a PC that write nothing', () => {
  for (const [key, k] of Object.entries({
    Escape: 53, Tab: 48, Backspace: 51, Delete: 117, Enter: 36, ArrowLeft: 123, ArrowRight: 124, ArrowDown: 125, ArrowUp: 126,
    Home: 115, End: 119, PageUp: 116, PageDown: 121, F1: 122, F2: 120, F3: 99, F4: 118, F5: 96, F6: 97, F7: 98, F8: 100, F9: 101, F10: 109, F12: 111,
  })) {
    assert.deepEqual(pressed(event(key, key)), { k, f: 0 }, key)
  }
  assert.deepEqual(pressed(event('ArrowLeft', 'ArrowLeft', 'S')), { k: 123, f: 1 })
  assert.deepEqual(pressed(event('NumpadEnter', 'Enter')), { k: 36, f: 0 })
  assert.equal(pressed(event('F11', 'F11')), undefined, 'the browser fills the screen with it')
})

test('Ctrl is Command, Alt is Option, the Windows key is Control', () => {
  assert.deepEqual(pressed(event('KeyC', 'c', 'C')), { k: 8, f: 8 })
  assert.deepEqual(pressed(event('KeyZ', 'Z', 'CS')), { k: 6, f: 9 })
  assert.deepEqual(pressed(event('KeyE', 'e', 'A')), { k: 14, f: 4 })
  assert.deepEqual(pressed(event('ArrowLeft', 'ArrowLeft', 'W')), { k: 123, f: 2 })
  assert.deepEqual(pressed(event('Digit4', '$', 'CS')), { k: 21, f: 9 })
  assert.deepEqual(pressed(event('Tab', 'Tab', 'C')), { k: 48, f: 8 })
  assert.deepEqual(pressed(event('KeyQ', 'q', 'CAW')), { k: 12, f: 14 })
  assert.deepEqual(pressed(event('Space', ' ', 'C')), { k: 49, f: 8 })
})

test('Caps Lock adds no Shift to a shortcut', () => {
  assert.deepEqual(pressed(event('KeyC', 'C', 'C')), { k: 8, f: 8 })
})

test('a shortcut goes by what is written on the key, and by its place if that says nothing', () => {
  assert.deepEqual(pressed(event('KeyQ', 'a', 'C')), { k: 0, f: 8 }) // French
  assert.deepEqual(pressed(event('KeyC', 'с', 'C')), { k: 8, f: 8 }) // Russian
  assert.deepEqual(pressed(event('Digit2', 'é', 'C')), { k: 14, f: 8 })
  assert.deepEqual(pressed(event('Digit5', 'Dead', 'A')), { k: 23, f: 4 })
  assert.equal(pressed(event('IntlRo', 'Dead', 'C')), undefined)
})

test('what writes something is left to the field', () => {
  for (const e of [event('KeyA', 'a'), event('KeyA', 'A', 'S'), event('Space', ' '), event('KeyA', 'ă'), event('BracketLeft', 'Dead'),
    event('KeyQ', '@', 'CAG'), event('Insert', 'Insert', 'S')]) {
    assert.equal(pressed(e), undefined, e.key)
  }
})

test('modifier keys alone do nothing', () => {
  for (const e of [event('ControlLeft', 'Control', 'C'), event('AltLeft', 'Alt', 'A'), event('ShiftLeft', 'Shift', 'S'), event('MetaLeft', 'Meta', 'W')]) {
    assert.equal(pressed(e), undefined, e.key)
  }
})

test('keys that an input method presses by itself are meant for the field', () => {
  // OpenKey and Unikey correct a word with them. They come from no place on the keyboard.
  assert.equal(pressed(event('', 'Backspace')), undefined)
  assert.equal(pressed(event('', 'ArrowLeft', 'S')), undefined)
  assert.equal(pressed(event('', 'Insert', 'S')), undefined)
  // The one of Windows is still working on this key.
  assert.equal(pressed(event('ArrowLeft', 'Process', '', { keyCode: 229 })), undefined)
  assert.equal(pressed(event('Enter', 'Enter', '', { keyCode: 229 })), undefined)
})
