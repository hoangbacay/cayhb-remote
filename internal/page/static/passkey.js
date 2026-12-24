// Makes and uses the key that Face ID guards. The key itself never leaves the phone.

const PATIENCE = 110_000 // the Mac forgets its question after 120 s

const decode = text => Uint8Array.from(atob(text.replaceAll('-', '+').replaceAll('_', '/')), c => c.charCodeAt(0))
const encode = buffer => btoa(String.fromCharCode(...new Uint8Array(buffer))).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '')

export async function create(challenge, name) {
  const { response } = await navigator.credentials.create({
    publicKey: {
      challenge: decode(challenge),
      rp: { name: 'Điều khiển MacBook' },
      // A new number each time, or the key of another phone on the same Apple account would be replaced.
      user: { id: crypto.getRandomValues(new Uint8Array(16)), name, displayName: name },
      pubKeyCredParams: [{ type: 'public-key', alg: -7 }],
      authenticatorSelection: { authenticatorAttachment: 'platform', residentKey: 'preferred', userVerification: 'required' },
      attestation: 'none',
      timeout: PATIENCE,
    },
  })
  return { clientData: encode(response.clientDataJSON), authData: encode(response.getAuthenticatorData()) }
}

export async function sign(challenge, key) {
  const { rawId, response } = await navigator.credentials.get({
    publicKey: {
      challenge: decode(challenge),
      allowCredentials: [{ type: 'public-key', id: decode(key), transports: ['internal'] }],
      userVerification: 'required',
      timeout: PATIENCE,
    },
  })
  return {
    keyId: encode(rawId),
    clientData: encode(response.clientDataJSON),
    authData: encode(response.authenticatorData),
    signature: encode(response.signature),
  }
}
