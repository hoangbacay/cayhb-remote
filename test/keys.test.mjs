import test from 'node:test'
import assert from 'node:assert/strict'
import { keyFor, KEYS, SHIFT } from '../internal/page/static/keys.js'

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
  assert.deepEqual(KEYS, { esc: 53, tab: 48, delete: 51, return: 36, left: 123, right: 124, down: 125, up: 126 })
})
