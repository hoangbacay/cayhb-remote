// TEMP: does the window for adding a device come to the front while another app has the caret in a field for passwords?
import { begin, end, Field, hand, pause, shot, start } from '../mac/Tests/live/tools.mjs'
begin()
const app = await start()
const field = new Field()
await pause(3000)
hand('menu', app.pid, 'Bật điều khiển từ xa')
await pause(1000)
for (const mode of ['text', 'password', 'text', 'password']) {
  await field.ask(mode)
  execute('before', mode)
  hand('menu', app.pid, 'Thêm thiết bị…')
  await pause(2000)
  execute('after', mode)
  shot(`front-${mode}`)
  hand('press', app.pid, 'Đóng')
  await pause(1000)
  execute('closed', mode)
}
function execute(when, mode) { console.log(`MEASURE ${mode} ${when}: ${hand('front').trim()}`) }
app.kill()
field.child.kill()
end()
process.exit(0)
