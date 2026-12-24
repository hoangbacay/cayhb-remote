// Refused says why the Mac did not do what the page asked. "network" means it could not be asked.
export class Refused extends Error {
  constructor(reason) {
    super(reason)
    this.reason = reason
  }
}

export async function call(name, body, { patience = 10_000, keepalive = false } = {}) {
  let response, answer
  try {
    response = await fetch(`/api/${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(patience),
      keepalive,
    })
    answer = response.status === 204 ? null : await response.json()
  } catch {
    throw new Refused('network')
  }
  if (!response.ok) throw new Refused(answer.error)
  return answer
}
