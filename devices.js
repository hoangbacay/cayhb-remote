import {createPublicKey, randomBytes, scrypt, verify, timingSafeEqual} from 'node:crypto'
import {promisify} from 'node:util'
import {mkdirSync,readFileSync,writeFileSync,renameSync,existsSync} from 'node:fs'
import {homedir} from 'node:os'
const derive=promisify(scrypt)
const hash=(password,salt)=>derive(password,salt,32,{N:65536,r:8,p:1,maxmem:96*1024*1024})
export function registry(dir=homedir()+'/Library/Application Support/cayhb-remote'){
  const path=dir+'/devices.json'
  const db=new Map(existsSync(path)?JSON.parse(readFileSync(path,'utf8')):[])
  function save(){
    mkdirSync(dir,{recursive:true,mode:0o700})
    writeFileSync(path+'.tmp',JSON.stringify([...db]),{mode:0o600})
    renameSync(path+'.tmp',path)
  }
  return {
    list:()=>Array.from(db.keys()),
    revoke(id){db.delete(id);save()},
    async add({pub,password},valid){
      if(typeof password!=='string'||password.length<12||password.length>128) throw Error()
      const key=createPublicKey({key:Buffer.from(pub,'base64'),type:'spki',format:'der'})
      if(key.asymmetricKeyDetails?.namedCurve!=='prime256v1') throw Error()
      const id=randomBytes(8).toString('hex'), salt=randomBytes(16).toString('hex')
      const digest=(await hash(password,salt)).toString('hex')
      if(!valid()) throw Error()
      db.set(id,{salt,digest,pub});save();return id
    },
    async check({id,password,signature},nonce){
      const entry=db.get(id)
      if(!entry || typeof password!=='string'||password.length>128) return false
      const key=createPublicKey({key:Buffer.from(entry.pub,'base64'),type:'spki',format:'der'})
      if(!verify('sha256',Buffer.from(nonce),{key,dsaEncoding:'ieee-p1363'},Buffer.from(signature,'base64'))) return false
      return timingSafeEqual(await hash(password,entry.salt),Buffer.from(entry.digest,'hex')) && db.get(id)===entry
    }
  }
}
