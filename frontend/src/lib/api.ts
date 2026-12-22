/** Rrjeti mungon ose serveri nuk u përgjigj: veprimi mund të ruhet dhe të dërgohet më vonë. */
export class NetworkError extends Error {
  constructor() { super('Nuk ka lidhje me serverin.') }
}
export class ApiError extends Error {
  constructor(public status: number, public code: string, message: string) { super(message) }
}

const listeners = new Set<() => void>()
let online = navigator.onLine
export const net = {
  get: () => online,
  set(v: boolean) { if (v !== online) { online = v; listeners.forEach(l => l()) } },
  subscribe(l: () => void) { listeners.add(l); return () => { listeners.delete(l) } },
}
addEventListener('offline', () => net.set(false))

let onUnauthorized = () => {}
export const setUnauthorizedHandler = (f: () => void) => { onUnauthorized = f }

export async function api<T = unknown>(path: string, opts: { method?: string; body?: unknown; form?: FormData } = {}): Promise<T> {
  let res: Response
  try {
    res = await fetch('/api' + path, {
      method: opts.method ?? (opts.body || opts.form ? 'POST' : 'GET'),
      headers: { 'X-Requested-With': 'marketetos', ...(opts.body ? { 'Content-Type': 'application/json' } : {}) },
      body: opts.form ?? (opts.body ? JSON.stringify(opts.body) : undefined),
      signal: AbortSignal.timeout(opts.form ? 60000 : 12000),
    })
  } catch {
    net.set(false)
    throw new NetworkError()
  }
  if ([502, 503, 504].includes(res.status)) { net.set(false); throw new NetworkError() }
  net.set(true)
  const data = await res.json().catch(() => null)
  if (!res.ok) {
    if (res.status === 401 && data?.code === 'unauthorized') onUnauthorized()
    throw new ApiError(res.status, data?.code ?? 'error', data?.message ?? 'Ndodhi një gabim.')
  }
  return data as T
}

export const qs = (o: Record<string, string | number | null | undefined>) => {
  const p = new URLSearchParams()
  for (const [k, v] of Object.entries(o)) if (v !== null && v !== undefined && v !== '') p.set(k, String(v))
  const s = p.toString()
  return s ? '?' + s : ''
}
