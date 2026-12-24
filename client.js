import {controls} from './controls.js'
const $=id=>document.getElementById(id)
const status=s=>$('status').textContent=s
const b64=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes)))
const alg={name:'ECDSA',namedCurve:'P-256'}
const db=await new Promise((ok,fail)=>{
  const r=indexedDB.open('cayhb',1)
  r.onupgradeneeded=()=>r.result.createObjectStore('device')
  r.onsuccess=()=>ok(r.result)
  r.onerror=()=>fail(r.error)
}).catch(()=>null)
function storage(value){
  if(!db) return Promise.resolve(null)
  return new Promise((ok,fail)=>{
    const tx=db.transaction('device','readwrite')
    const store=tx.objectStore('device')
    const r=value?store.put(value,'current'):store.get('current')
    tx.oncomplete=()=>ok(r.result)
    tx.onabort=()=>fail(tx.error)
  })
}
let saved=await storage().catch(()=>null), socket, active=false, pair, mode
function promptFor(kind){
  mode=kind
  const code=kind==='code', setup=kind==='setup'
  $('login').hidden=false
  $('secret').inputMode=code?'numeric':'text'
  $('secret').placeholder=code?'Mã 10 chữ số':'Mật khẩu riêng của thiết bị'
  $('secret').minLength=code?10:12
  $('hint').textContent=code?'Nhập mã một lần trên Mac. Chỉ cấp quyền nếu hai số xác nhận trùng nhau.':
    setup?'Đặt mật khẩu riêng từ 12 ký tự. Không dùng mật khẩu đăng nhập Mac.':'Thiết bị '+saved.id+' · Nhập mật khẩu để kết nối lại.'
  $('submit').textContent=code?'Xin quyền truy cập':setup?'Đăng ký thiết bị':'Kết nối'
  $('switch').hidden=code||setup
}
promptFor(saved?'return':'code')
$('switch').onclick=()=>promptFor('code')
$('end').onclick=()=>socket?.close()
const view=$('view'), ctx=view.getContext('2d')
const send=m=>{if(active && socket?.readyState===1) socket.send(JSON.stringify(m))}
const reset=controls(send)
$('login').onsubmit=e=>{
  e.preventDefault()
  let password=$('secret').value
  $('secret').value=''
  $('login').hidden=$('switch').hidden=true
  $('end').hidden=false
  if(mode==='setup'){
    socket.send(JSON.stringify({password,pub:pair.pub}))
    password='';return
  }
  status('Đang kết nối…')
  const ws=socket=new WebSocket(location.origin.replace(/^http/,'ws')+'/connect')
  ws.onclose=()=>{
    password=''; active=false; pair=null; reset()
    $('draft').value=''; $('compose').hidden=true
    ctx.clearRect(0,0,view.width,view.height)
    $('desk').hidden=$('end').hidden=true
    $('gate').hidden=false
    status('Đã ngắt · Kiểm tra mã, quyền hoặc mạng')
    promptFor(saved?'return':'code')
  }
  ws.onmessage=async ({data})=>{
    try {
      if(typeof data!=='string'){
        const image=new Image(), url=URL.createObjectURL(data)
        image.src=url
        try{
          await image.decode()
          if(ws!==socket || !active) return
          if(view.width!==image.width || view.height!==image.height){
            view.width=image.width;view.height=image.height
          }
          ctx.drawImage(image,0,0)
          send({t:'ack'})
        }finally{URL.revokeObjectURL(url)}
      }else if(data.startsWith('nonce ')){
        if(mode==='return'){
          const signature=await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},saved.key,new TextEncoder().encode(data.slice(6)))
          ws.send(JSON.stringify({id:saved.id,signature:b64(signature),password}))
        }else ws.send(password)
        password=''
      }else if(data.startsWith('verify ')){
        status('Chờ Mac duyệt')
        $('hint').textContent='Số xác nhận '+data.slice(7)+' · Đối chiếu trên Mac. Không chia sẻ mã với người lạ.'
      }else if(data==='enroll'){
        if(!db) throw Error()
        const keys=await crypto.subtle.generateKey(alg,false,['sign','verify'])
        pair={key:keys.privateKey,pub:b64(await crypto.subtle.exportKey('spki',keys.publicKey))}
        promptFor('setup')
      }else if(data.startsWith('saved ')){
        saved={id:data.slice(6),key:pair.key}
        await storage(saved);pair=null
      }else if(data==='active'){
        active=true;status('Đang điều khiển')
        $('gate').hidden=true;$('desk').hidden=false;view.focus()
      }
    } catch { ws.close() }
  }
}
