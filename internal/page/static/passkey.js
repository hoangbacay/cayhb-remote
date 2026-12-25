// Makes and uses the key that Face ID or Windows Hello guards. The key itself never leaves the device.

const PATIENCE = 110_000 // the Mac forgets its question after 120 s

const decode = text => Uint8Array.from(atob(text.replaceAll('-', '+').replaceAll('_', '/')), c => c.charCodeAt(0))
const encode = buffer => btoa(String.fromCharCode(...new Uint8Array(buffer))).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '')

// Whether this device has a lock that could guard a key.
export const able = () => PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()

export async function create(challenge, name) {
  const { response } = await navigator.credentials.create({
    publicKey: {
      challenge: decode(challenge),
      rp: { name: 'Điều khiển MacBook' },
      // A new number each time, or the key of another device on the same Apple account would be replaced.
      user: { id: crypto.getRandomValues(new Uint8Array(16)), name, displayName: name },
      // ES256, or RS256, the only one that Windows Hello has on many PCs.
      pubKeyCredParams: [-7, -257].map(alg => ({ type: 'public-key', alg })),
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
