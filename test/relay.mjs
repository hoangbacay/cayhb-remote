// Stands between the phone and the Mac like a network that can fail in either direction.
import { createSocket } from 'node:dgram'
import { once } from 'node:events'

export class Relay {
  toMac = true
  toPhone = true
  #sockets = []

  // Sends the phone's packets through this relay. sdp is the Mac's answer.
  async through(sdp) {
    const lines = sdp.split('\r\n')
    const isCandidate = line => line.startsWith('a=candidate:')
    const target = lines.filter(isCandidate).map(line => line.split(' ')).find(part => /^\d+\.\d+\.\d+\.\d+$/.test(part[4]))
    const [host, port] = [target[4], Number(target[5])]
    const inner = createSocket('udp4')
    const outer = createSocket('udp4')
    this.#sockets.push(inner, outer)
    let phone
    outer.on('message', (packet, from) => {
      phone = from
      if (this.toMac) inner.send(packet, port, host)
    })
    inner.on('message', packet => {
      if (this.toPhone && phone) outer.send(packet, phone.port, phone.address)
    })
    outer.bind(0, host)
    inner.bind(0, host)
    await Promise.all([once(outer, 'listening'), once(inner, 'listening')])
    let first = true
    return lines.flatMap(line => {
      if (!isCandidate(line)) return [line]
      if (!first) return []
      first = false
      return [target.with(5, String(outer.address().port)).join(' ')]
    }).join('\r\n')
  }

  close() {
    for (const socket of this.#sockets) socket.close()
  }
}
