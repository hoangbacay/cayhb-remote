// TEMP: a page that notes every event of a field, one case after the other. The test on the Mac says
// here what comes next, and the page tells here what arrived.
import { createServer } from 'node:http'

const page = `<!doctype html><html lang="en" translate="no"><meta charset="utf-8"><title>Cases</title>
<style>html, body, body * { width: 100%; height: 100%; margin: 0; box-sizing: border-box }</style>
<body><script>
const sleep = ms => new Promise(done => setTimeout(done, ms))
async function run() {
  while (true) {
    const { n, kind, busy } = await (await fetch('/next', { method: 'POST' })).json()
    const field = document.createElement(kind === 'password' ? 'input' : kind)
    if (kind === 'password') field.type = 'password'
    if (kind === 'div') field.contentEditable = true
    const text = () => field.value ?? field.textContent
    const events = []
    const begin = performance.now()
    let last = begin + 4000
    for (const type of ['keydown', 'keypress', 'beforeinput', 'input', 'keyup']) {
      field.addEventListener(type, e => {
        const now = performance.now()
        events.push([Math.round(now - begin), type, e.key ?? e.inputType, e.code ?? e.data, e.keyCode ?? '', text().length, field.selectionStart ?? ''])
        if (type === 'input') while (performance.now() < now + busy);
        last = performance.now()
      })
    }
    document.body.replaceChildren(field)
    field.focus()
    document.title = 'Cases #' + n + ' ready'
    while (performance.now() - last < 1200) await sleep(50)
    await fetch('/log', { method: 'POST', body: JSON.stringify({ n, text: field.value ?? field.innerText, events }) })
    document.title = 'Cases #' + n + ' done'
  }
}
run()
</script>`

let next // the case that the page has not fetched yet
let asking // the page that waits for one
let now
const give = () => {
  if (!next || !asking) return
  now = next
  asking.end(JSON.stringify({ n: now.n, kind: now.kind, busy: now.busy }))
  next = asking = undefined
}
const seen = text => text.replaceAll('\u00a0', ' ').replaceAll('\u200b', '')
const visible = text => text.replaceAll(' ', '·').replaceAll('\n', '⏎')

createServer((from, to) => {
  let body = ''
  from.setEncoding('utf8').on('data', data => { body += data }).on('end', () => {
    switch (from.url) {
      case '/':
        return to.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }).end(page)
      case '/case':
        next = JSON.parse(body)
        give()
        return to.end('ok')
      case '/next':
        asking = to
        return give()
      case '/log': {
        const { text, events } = JSON.parse(body)
        const right = seen(text) === now.want
        console.log(`CASE ${now.browser} | ${now.name} | ${right ? 'right' : `“${visible(seen(text))}”`}`)
        if (now.show) for (const event of events) if (event[1] !== 'keyup') console.log(`  EVENT ${event.map(part => typeof part === 'string' ? JSON.stringify(part) : part).join(' ')}`)
        return to.end('ok')
      }
      default:
        return to.writeHead(404).end()
    }
  })
}).listen(9876, '127.0.0.1')
