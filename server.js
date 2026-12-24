import {registry} from './devices.js'
import {randomBytes} from 'node:crypto'
import http from 'node:http'
import {readFileSync} from 'node:fs'
import {spawn} from 'node:child_process'
import {randomInt, timingSafeEqual} from 'node:crypto'
import {createInterface} from 'node:readline'
import {WebSocketServer} from 'ws'
import {pathToFileURL} from 'node:url'

const local = 'http://127.0.0.1:8787'
const assets = new Map(['index.html','client.js','style.css','controls.js'].map(name =>
  [name==='index.html'?'/':'/'+name, readFileSync(new URL(name,import.meta.url))]))
const digits = n => String(randomInt(10**n)).padStart(n,'0')
const inputTypes = new Set(['key','text','down','up','move','wheel','reset','ack'])

export function createHost(origin, start, output = console.log, devices = registry()) {
  const url = new URL(origin)
  if (origin !== local && (url.protocol !== 'https:' || url.origin !== origin))
    throw Error('Use an exact HTTPS origin without a path')
  let lockedUntil=0, failures=0, deviceId, enrolling=false
  let code, expiry, misses = 0, pending, active, challenge, child, expires
  const valid = req => req.headers.host === url.host
  const server = http.createServer((req,res)=>{
    if (!valid(req) || req.method !== 'GET' || !assets.has(req.url)) return res.writeHead(404).end()
    res.writeHead(200,{
      'Content-Type': (req.url==='/'?'text/html':req.url.endsWith('.js')?'text/javascript':'text/css')+'; charset=utf-8',
      'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff',
      'Content-Security-Policy':"default-src 'none'; img-src blob:; script-src 'self'; style-src 'self'; connect-src "+origin.replace(/^http/,'ws')+"; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
    }).end(assets.get(req.url))
  })
  const hub = new WebSocketServer({noServer:true,maxPayload:8192,perMessageDeflate:false})
  server.on('upgrade',(req,socket,head)=>{
    if (!valid(req) || req.headers.origin!==origin || req.url!=='/connect' ||
        hub.clients.size>=6 || active || pending || Date.now()<lockedUntil) return socket.destroy()
    hub.handleUpgrade(req,socket,head,ws=>hub.emit('connection',ws))
  })
  function issue(){
    if(active || pending) return
    code=digits(10); expiry=Date.now()+120000; misses=0
    output(origin+'   Code (120s): '+code)
  }
  function stop(){
    code=null
    clearTimeout(expires)
    const ws=active || pending
    active=pending=null; deviceId=null; enrolling=false
    child?.stdin.end('{"t":"stop"}\n')
    child=null
    ws?.terminate()
    output('Stopped. Type new for another code.')
  }
  function command(line){
    if(line==='list') return output('Devices: '+devices.list().join(', '))
    if(line.startsWith('revoke ')){
      const id=line.slice(7)
      devices.revoke(id)
      if(deviceId===id) stop()
      return output('Remaining: '+devices.list().join(', '))
    }
    if(line==='new') return issue()
    if(line==='stop' || line==='deny') return stop()
    if(!pending || enrolling) return
    if(line==='trust '+challenge) {
      enrolling=true
      clearTimeout(expires); expires=setTimeout(stop,90000)
      pending.send('enroll');return
    }
    if(line!=='allow '+challenge) return
    activate()
  }
  function activate(){
    for(const peer of hub.clients) if(peer!==pending) peer.terminate()
    code=null; enrolling=false; failures=0
    active=pending; pending=null
    const ws=active
    clearTimeout(expires)
    expires=setTimeout(stop,30*60*1000)
    output('Sharing for up to 30 minutes. Type stop to revoke.')
    const proc=child=start()
    const fail=()=>{ if(child===proc) stop() }
    proc.once('error',fail); proc.once('exit',fail); proc.stdin.on('error',fail)
    let buffer=Buffer.alloc(0)
    proc.stdout.on('data',chunk=>{
      if(active!==ws) return
      buffer=Buffer.concat([buffer,chunk])
      while(buffer.length>=4){
        const n=buffer.readUInt32BE()
        if(n>8_000_000 || n===0) return stop()
        if(buffer.length<n+4) break
        if(ws.bufferedAmount>4_000_000) return stop()
        ws.send(buffer.subarray(4,4+n)); buffer=buffer.subarray(4+n)
      }
    })
    ws.send('active')
    proc.stdin.write('{"t":"start"}\n')
  }
  hub.on('connection',ws=>{
    let nonce=randomBytes(32).toString('hex'), busy=false
    ws.send('nonce '+nonce)
    let alive=true, count=0
    const limit=setTimeout(()=>{if(ws!==active && ws!==pending) ws.terminate()},15000)
    const ping=setInterval(()=>{
      if(!alive) return ws.terminate()
      alive=false; ws.ping()
    },5000)
    const rate=setInterval(()=>{count=0},1000)
    ws.on('pong',()=>{alive=true})
    ws.on('error',()=>ws.terminate())
    ws.on('close',()=>{
      clearTimeout(limit); clearInterval(rate); clearInterval(ping)
      if(active===ws || pending===ws) stop()
    })
    ws.on('message',async (data,binary)=>{
      if(binary || ++count>500) return ws.terminate()
      if(active!==ws){
        if(busy || active || Date.now()<lockedUntil) return ws.terminate()
        if(enrolling && pending===ws){
          busy=true
          try {
            const id=await devices.add(JSON.parse(data.toString()),()=>pending===ws && ws.readyState===1)
            deviceId=id;ws.send('saved '+id);output('Trusted device '+id)
            activate()
          } catch {ws.terminate()}
          return
        }
        if(pending) return ws.terminate()
        if(data[0]===123){
          busy=true
          try {
            const login=JSON.parse(data.toString())
            if(await devices.check(login,nonce) && !pending && !active && ws.readyState===1 && Date.now()>=lockedUntil){
              pending=ws; deviceId=login.id; output('Returning device '+deviceId); activate();return
            }
          } catch {}
          if(++failures>=5){lockedUntil=Date.now()+60000;failures=0}
          return ws.terminate()
        }
        if(!code || Date.now()>=expiry) return ws.terminate()
        if(data.length!==10 || !timingSafeEqual(data,Buffer.from(code))){
          if(++misses>=5) { code=null; output('Locked. Type new to retry.') }
          return ws.terminate()
        }
        code=null; pending=ws; challenge=digits(6)
        output('Verify viewer number '+challenge+'. Type allow '+challenge+' for once, trust '+challenge+' to remember, or deny within 45s.')
        ws.send('verify '+challenge)
        expires=setTimeout(stop,45000)
        return
      }
      let m
      try { m=JSON.parse(data.toString()) } catch { return ws.terminate() }
      if(!inputTypes.has(m?.t) || (m.t==='text' && (typeof m.s!=='string'||m.s.length>512)) ||
         child.stdin.writableLength>32768) return ws.terminate()
      child.stdin.write(JSON.stringify(m)+'\n')
    })
  })
  return {server,command,shutdown(){stop(); for(const ws of hub.clients) ws.terminate(); server.close()}}
}
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  if(!process.stdin.isTTY) throw Error('Interactive terminal required')
  const host=createHost(process.env.PUBLIC_ORIGIN || local,
    ()=>spawn('./host',[],{stdio:['pipe','pipe','inherit']}))
  const terminal=createInterface({input:process.stdin,output:process.stdout})
  terminal.on('line',line=>host.command(line.trim()))
  terminal.on('close',()=>host.shutdown())
  host.server.listen(8787,'127.0.0.1',()=>host.command('new'))
}
