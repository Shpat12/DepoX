import { openDB, type DBSchema } from 'idb'
import { api, ApiError, net, NetworkError } from './api'
import type { Catalog, SalePayload } from './types'

/**
 * Puna pa internet: katalogu ruhet në pajisje dhe veprimet e arkës futen në radhë (IndexedDB).
 * Çdo veprim ka id të krijuar në pajisje, prandaj ridërgimi nuk e regjistron dy herë.
 */
export interface QueueItem {
  seq?: number; id: string; businessId: string; userName: string; kind: 'shift' | 'sale'; path: string; payload: unknown
  total?: number; createdAt: string; error?: string
}
interface Schema extends DBSchema {
  catalog: { key: string; value: Catalog }
  queue: { key: number; value: QueueItem }
}
const db = openDB<Schema>('marketetos', 1, {
  upgrade(d) {
    d.createObjectStore('catalog')
    d.createObjectStore('queue', { keyPath: 'seq', autoIncrement: true })
  },
})

const listeners = new Set<() => void>()
let items: QueueItem[] = []
async function refresh() {
  items = await (await db).getAll('queue')
  listeners.forEach(l => l())
}
export const queue = {
  get: () => items,
  subscribe(l: () => void) { listeners.add(l); return () => { listeners.delete(l) } },
  async add(i: QueueItem) { await (await db).add('queue', i); await refresh() },
}
refresh()
// Kërko nga shfletuesi të mos i fshijë shitjet e padërguara kur mungon hapësira.
navigator.storage?.persist?.().catch(() => {})

export const saveCatalog = async (storeId: string, c: Catalog) => (await db).put('catalog', c, storeId)
export const loadCatalog = async (storeId: string) => (await db).get('catalog', storeId)
export const clearCatalogs = async () => (await db).clear('catalog')

let running: Promise<void> | null = null
/** Dërgon radhën me renditje. Ndalet kur s'ka rrjet; veprimet e refuzuara mbeten të dukshme, nuk fshihen vetë. */
export function sync(businessId: string, retryFailed = false): Promise<void> {
  running ??= navigator.locks.request('mos-sync', async () => {
    const d = await db
    for (const it of await d.getAll('queue')) {
      if (it.businessId !== businessId || (it.error && !retryFailed)) continue
      try {
        await api(it.path, { body: it.payload })
        await d.delete('queue', it.seq!)
      } catch (e) {
        if (e instanceof NetworkError) break
        const err = e as ApiError
        if ([401, 402, 429].includes(err.status) || err.status >= 500 || err.code === 'must_change_password') break
        // Arka ishte hapur ndërkohë nga një pajisje tjetër: shitjet do t'i bashkohen atij turni.
        if (it.kind === 'shift' && err.status === 409) await d.delete('queue', it.seq!)
        else await d.put('queue', { ...it, error: err.message })
      }
    }
  }).finally(async () => { running = null; await refresh() }) as Promise<void>
  return running
}

/** Regjistron shitjen menjëherë; pa rrjet e vë në radhë. */
export async function sell(p: SalePayload, who: { businessId: string; userName: string }, total: number): Promise<{ number?: number; queued: boolean }> {
  if (items.some(i => i.businessId === who.businessId && !i.error)) await sync(who.businessId).catch(() => {})
  const pending = (await (await db).getAll('queue')).some(i => i.businessId === who.businessId && !i.error)
  if (net.get() && !pending) {
    try {
      const r = await api<{ number: number }>('/sales', { body: p })
      return { number: r.number, queued: false }
    } catch (e) {
      if (!(e instanceof NetworkError)) throw e
    }
  }
  await queue.add({ id: p.id, businessId: who.businessId, userName: who.userName, kind: 'sale', path: '/sales', payload: { ...p, offline: true }, total, createdAt: p.soldAt })
  return { queued: true }
}
