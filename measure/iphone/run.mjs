import { execFile, spawn } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { promisify } from 'node:util'
const run = promisify(execFile), iphone = process.env.CAYHB_IPHONE
let waiting = null
createServer(async (q, r) => {
  const [, what, more = ''] = decodeURIComponent(q.url).split('/')
  if (what === 'next') { waiting = r; return }
  if (what === 'say') console.log('PAGE', more)
  if (what === 'tell') { console.log('TELL', more); waiting?.end(more); waiting = null }
  if (what === 'shot') {
    await run('xcrun', ['simctl', 'io', iphone, 'screenshot', '--type=jpeg', '/tmp/s.jpg']).catch(console.log)
    await run('sips', ['-Z', '1000', '-s', 'formatOptions', '55', '/tmp/s.jpg'])
    console.log(`SHOT ${more} ${readFileSync('/tmp/s.jpg').toString('base64')}`)
  }
  if (what.startsWith('?') || what === '') { r.setHeader('content-type', 'text/html'); return r.end(readFileSync(new URL('page.html', import.meta.url))) }
  r.end('ok')
}).listen(9000)
const person = spawn('xcodebuild', ['test', '-quiet', '-project', new URL('phone.xcodeproj', import.meta.url).pathname, '-scheme', 'Phone', '-destination', `id=${iphone}`, '-derivedDataPath', '/tmp/phone', '-parallel-testing-enabled', 'NO'], { stdio: 'inherit' })
person.on('exit', code => process.exit(code))
