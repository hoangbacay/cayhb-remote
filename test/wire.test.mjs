import test from 'node:test'
import assert from 'node:assert/strict'
import { Wire } from '../internal/page/static/wire.js'

const channel = () => ({ readyState: 'open', got: [], send(body) { this.got.push(JSON.parse(body)) } })

test('actions are numbered from 1', () => {
  const wire = new Wire(), keys = channel()
  wire.open(keys, channel())
  wire.send({ t: 'text', s: 'a' })
  wire.send({ t: 'key', k: 36, down: true })
  assert.deepEqual(keys.got, [{ t: 'text', s: 'a', q: 1 }, { t: 'key', k: 36, down: true, q: 2 }])
})

test('after a reconnect everything unconfirmed is sent again, in order, before anything new', () => {
  const wire = new Wire(), first = channel(), second = channel()
  wire.open(first, channel())
  for (const s of 'abcde') wire.send({ t: 'text', s })
  assert.equal(wire.heard('{"a":2}'), null)
  wire.close()
  wire.send({ t: 'text', s: 'f' }) // typed while the network was away
  assert.equal(first.got.length, 5)
  wire.open(second, channel())
  wire.send({ t: 'text', s: 'g' })
  assert.deepEqual(second.got.map(m => [m.q, m.s]), [[3, 'c'], [4, 'd'], [5, 'e'], [6, 'f'], [7, 'g']])
  wire.heard('{"a":7}')
  assert.equal(wire.oldest, 0)
})

test('moves are not repeated, and say which action came before them', () => {
  const wire = new Wire(), keys = channel(), move = channel()
  wire.send({ t: 'move', x: 0.1, y: 0 }) // no connection yet
  wire.open(keys, move)
  wire.send({ t: 'move', x: 0.2, y: 0 })
  wire.send({ t: 'text', s: 'a' })
  wire.send({ t: 'move', x: 0.3, y: 0 })
  assert.deepEqual(move.got.map(m => [m.x, m.q]), [[0.2, 0], [0.3, 1]])
  assert.ok(move.got[1].n > move.got[0].n && move.got[0].n > 0)
  assert.equal(wire.oldest, 1)
})

test('a move that must arrive goes with the actions', () => {
  const wire = new Wire(), keys = channel(), move = channel()
  wire.open(keys, move)
  wire.send({ t: 'move', x: 0.5, y: 0.5 }, true)
  assert.deepEqual(keys.got, [{ t: 'move', x: 0.5, y: 0.5, q: 1 }])
  assert.equal(move.got.length, 0)
})

test('other messages from the Mac are passed on', () => {
  assert.deepEqual(new Wire().heard('{"t":"pointer","x":0.5}'), { t: 'pointer', x: 0.5 })
})

test('while the network is slow only fresh moves are sent', () => {
  const wire = new Wire(), move = { ...channel(), bufferedAmount: 0 }
  wire.open(channel(), move)
  wire.send({ t: 'move', x: 0.1, y: 0 })
  move.bufferedAmount = 5000
  wire.send({ t: 'move', x: 0.2, y: 0 })
  move.bufferedAmount = 0
  wire.send({ t: 'move', x: 0.3, y: 0 })
  assert.deepEqual(move.got.map(m => m.x), [0.1, 0.3])
})

test('it knows the oldest action without an answer', () => {
  const wire = new Wire()
  assert.equal(wire.oldest, 0)
  wire.open(channel(), channel())
  wire.send({ t: 'text', s: 'a' })
  wire.send({ t: 'text', s: 'b' })
  assert.equal(wire.oldest, 1)
  wire.heard('{"a":1}')
  assert.equal(wire.oldest, 2)
  wire.heard('{"a":2}')
  assert.equal(wire.oldest, 0)
})
