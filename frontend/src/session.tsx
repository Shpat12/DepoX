import { createContext, useCallback, useContext, useEffect, useMemo, useState, useSyncExternalStore, type ReactNode } from 'react'
import { api, ApiError, net, NetworkError, setUnauthorizedHandler } from './lib/api'
import { clearCatalogs, queue, sync } from './lib/offline'
import type { Me, Store } from './lib/types'

interface Session {
  me: Me; can: (...p: string[]) => boolean; stores: Store[]; storeId: string; setStore: (id: string) => void
  /** Pika konkrete për veprime (kur filtri është «të gjitha», e para) */
  store: Store; refresh: () => Promise<void>; logout: () => Promise<void>
}
const Ctx = createContext<Session | null>(null)
export const useSession = () => useContext(Ctx)!
export const useOnline = () => useSyncExternalStore(net.subscribe, net.get)
export const useQueue = () => useSyncExternalStore(queue.subscribe, queue.get)

const cached = (): Me | null => { try { return JSON.parse(localStorage.getItem('me') ?? 'null') } catch { return null } }

export function SessionProvider({ children, login }: { children: ReactNode; login: (done: () => Promise<void>) => ReactNode }) {
  const [me, setMe] = useState<Me | null | undefined>(undefined)
  const [storeId, setStoreId] = useState(localStorage.getItem('store') ?? '')
  const refresh = useCallback(async () => {
    try {
      const m = await api<Me>('/auth/me')
      localStorage.setItem('me', JSON.stringify(m))
      setMe(m)
    } catch (e) {
      // Pa internet vazhdohet me përdoruesin e fundit të kyçur në këtë pajisje.
      if (e instanceof NetworkError) setMe(cached())
      else if (e instanceof ApiError) { if (e.status === 401) localStorage.removeItem('me'); setMe(null) }
    }
  }, [])
  useEffect(() => { setUnauthorizedHandler(() => { localStorage.removeItem('me'); setMe(null) }); refresh() }, [refresh])

  const business = me?.business?.id
  useEffect(() => {
    if (!business) return
    const run = () => { if (queue.get().some(i => i.businessId === business && !i.error)) sync(business) }
    run()
    const t = setInterval(() => { if (!net.get()) api('/auth/me').then(run, () => {}); else run() }, 15000)
    const back = () => api('/auth/me').then(run, () => {})
    addEventListener('online', back)
    return () => { clearInterval(t); removeEventListener('online', back) }
  }, [business])

  const value = useMemo<Session | null>(() => {
    if (!me) return null
    const stores = me.stores ?? []
    const id = stores.some(s => s.id === storeId) ? storeId : stores.length === 1 ? stores[0].id : ''
    return {
      me, stores, storeId: id, store: stores.find(s => s.id === id) ?? stores[0], refresh,
      can: (...p) => p.some(x => me.permissions.includes(x)),
      setStore: s => { localStorage.setItem('store', s); setStoreId(s) },
      logout: async () => {
        await api('/auth/logout', { method: 'POST' })
        localStorage.removeItem('me'); localStorage.removeItem('cart'); localStorage.removeItem('held')
        await clearCatalogs()
        setMe(null)
      },
    }
  }, [me, storeId, refresh])

  if (me === undefined) return <div className="empty">Duke u hapur…</div>
  if (!value) return <>{login(refresh)}</>
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>
}
