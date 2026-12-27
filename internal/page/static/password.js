// The Vietnamese keyboard of an iPhone turns two letters into one also in a password field. The field
// keeps the keys that were pressed instead.

const SOON = 500 // ms after a key in which its letters come. What comes later is no key, but a known password.

export function keepKeys(on, field) {
  let kept

  on(field, 'keydown', e => {
    kept = undefined
    if ([...e.key].length !== 1 || e.ctrlKey || e.metaKey) return
    const { value, selectionStart: from, selectionEnd: to } = field
    kept = { value: value.slice(0, from) + e.key + value.slice(to), caret: from + e.key.length, until: performance.now() + SOON }
  })
  on(field, 'input', () => {
    if (!kept || performance.now() > kept.until) return
    field.value = kept.value
    field.setSelectionRange(kept.caret, kept.caret)
  })
}
