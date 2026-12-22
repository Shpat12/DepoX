import { lazy, Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Banknote, Camera, CreditCard, Minus, Pause, Percent, Plus, Printer, Search, Trash2, X } from 'lucide-react'
import { api, ApiError, net, NetworkError } from '../lib/api'
import { parseScale, parseScan, type ScaleMode } from '../lib/barcode'
import { cents, euro, lineGross, money, parseNum, qty as fq } from '../lib/money'
import { loadCatalog, queue, saveCatalog, sell, sync } from '../lib/offline'
import { printReceipt, type Receipt } from '../lib/print'
import type { Catalog, Method, Product } from '../lib/types'
import { useOnline, useSession } from '../session'
import { fail, Field, Form, Modal, Num, toast, useAction } from '../ui'
import { CloseShift } from './Shifts'

const Scanner = lazy(() => import('../Scanner'))

interface Line { id: string; name: string; unit: string; price: number; vat: number; qty: number; pct: number }
interface Held { at: string; lines: Line[] }
const gross = (l: Line) => lineGross(l.price, l.qty)
const disc = (l: Line) => Math.round((gross(l) * l.pct) / 100)
const net_ = (l: Line) => gross(l) - disc(l)
const byWeight = (unit: string) => /^(kg|l|m)$/i.test(unit)
const read = <T,>(k: string, d: T): T => { try { return JSON.parse(localStorage.getItem(k) ?? '') as T } catch { return d } }

export default function Pos() {
  const { me, store, can, stores, setStore, storeId } = useSession()
  const online = useOnline()
  const [cat, setCat] = useState<Catalog | null>(null)
  const [error, setError] = useState('')
  const [regId, setRegId] = useState(localStorage.getItem('register:' + store.id) ?? '')
  const [lines, setLines] = useState<Line[]>(() => read('cart', []))
  const [held, setHeld] = useState<Held[]>(() => read('held', []))
  const [text, setText] = useState('')
  const [chip, setChip] = useState('quick')
  const [open, setOpen] = useState(false)
  const [dialog, setDialog] = useState<'' | 'pay' | 'card' | 'credit' | 'scan' | 'held' | 'discount' | 'close' | 'move'>('')
  const [ask, setAsk] = useState<{ p: Product; line?: Line } | null>(null)
  const [last, setLast] = useState<Receipt | null>(null)
  const search = useRef<HTMLInputElement>(null)
  const who = { businessId: me.business!.id, userName: me.name }

  const load = useCallback(async () => {
    try {
      const c = { ...(await api<Catalog>('/pos/catalog?storeId=' + store.id)), fetchedAt: Date.now() }
      // Derisa ka veprime të padërguara, turni i hapur pa internet mbahet nga kopja lokale.
      const pending = queue.get().find(i => i.kind === 'shift' && !i.error)
      if (pending) {
        const p = pending.payload as { id: string; registerId: string; openedAt: string }
        c.registers = c.registers.map(r => r.id === p.registerId && !r.shiftId ? { ...r, shiftId: p.id, openedAt: p.openedAt, openedBy: pending.userName } : r)
      }
      setCat(c)
      setError('')
      await saveCatalog(store.id, c)
    } catch (e) {
      const saved = await loadCatalog(store.id)
      if (saved) setCat(s => s ?? saved)
      else setError((e as Error).message)
      if (!(e instanceof NetworkError)) fail(e)
    }
  }, [store.id])
  useEffect(() => {
    setCat(null)
    setRegId(localStorage.getItem('register:' + store.id) ?? '')
    load()
    const t = setInterval(() => { if (net.get() && !document.hidden) load() }, 60000)
    return () => clearInterval(t)
  }, [load, store.id])
  useEffect(() => { localStorage.setItem('cart', JSON.stringify(lines)) }, [lines])
  useEffect(() => { localStorage.setItem('held', JSON.stringify(held)) }, [held])

  const reg = cat?.registers.find(r => r.id === regId) ?? (cat?.registers.length === 1 ? cat.registers[0] : undefined)
  const total = lines.reduce((a, l) => a + net_(l), 0)
  const discount = lines.reduce((a, l) => a + disc(l), 0)

  const add = useCallback((p: Product, q: number) => {
    setLines(ls => {
      const i = ls.findIndex(l => l.id === p.id && l.price === p.salePrice)
      if (i < 0) return [...ls, { id: p.id, name: p.name, unit: p.unit, price: p.salePrice, vat: p.vatRate, qty: q, pct: 0 }]
      const l = { ...ls[i], qty: Math.round((ls[i].qty + q) * 1000) / 1000 }
      return [...ls.filter((_, n) => n !== i), l]
    })
  }, [])
  const pick = useCallback((p: Product, q = 1) => { if (byWeight(p.unit) && q === 1) setAsk({ p }); else add(p, q) }, [add])

  const enter = useCallback((raw: string, scanned = false) => {
    if (!cat || !raw.trim()) return false
    const { qty: q, code } = parseScan(raw)
    const exact = cat.products.find(p => p.barcodes.includes(code))
    if (exact) { pick(exact, q); return true }
    const scale = parseScale(code)
    if (scale) {
      const p = cat.products.find(x => x.scaleCode && String(Number(x.scaleCode)) === scale.scaleCode)
      if (p) {
        const mode = (localStorage.getItem('scaleMode') ?? 'weight') as ScaleMode
        const w = mode === 'price' ? scale.value / 100 / (p.salePrice || 1) : scale.value / 1000
        add(p, Math.max(0.001, Math.round(w * 1000) / 1000))
        return true
      }
    }
    if (!scanned && !/^\d{6,}$/.test(code)) {
      const s = code.toLowerCase()
      const hit = cat.products.find(p => p.name.toLowerCase().startsWith(s)) ?? cat.products.find(p => p.name.toLowerCase().includes(s))
      if (hit) { pick(hit, q); return true }
    }
    toast(`«${code}» nuk u gjet në katalog.`, { bad: true })
    return false
  }, [cat, pick, add])

  // Skaneri fizik shkruan si tastierë: çdo shkronjë jashtë një fushe shkon te kërkimi.
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (document.querySelector('.modal')) return
      if (e.key === 'F2') { e.preventDefault(); search.current?.focus(); search.current?.select() }
      else if (e.key === 'F8' && lines.length) { e.preventDefault(); setDialog('pay') }
      else if (e.key === 'F9' && lines.length) { e.preventDefault(); setDialog('card') }
      else if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey && !(e.target as HTMLElement).matches('input,select,textarea')) search.current?.focus()
    }
    addEventListener('keydown', key)
    return () => removeEventListener('keydown', key)
  }, [lines.length])

  const shown = useMemo(() => {
    if (!cat) return []
    const s = parseScan(text).code.toLowerCase()
    if (s) return cat.products.filter(p => p.name.toLowerCase().includes(s) || p.barcodes.some(b => b.startsWith(s))).slice(0, 80)
    if (chip === 'quick') { const q = cat.products.filter(p => p.quick); return q.length ? q : cat.products.slice(0, 80) }
    return cat.products.filter(p => chip === 'all' || p.categoryId === chip).slice(0, 200)
  }, [cat, text, chip])

  const finish = async (payments: { method: Method; amount: number }[], extra: { tendered?: number; customerId?: string; customer?: string } = {}) => {
    const soldAt = new Date().toISOString()
    try {
      const r = await sell({
        id: crypto.randomUUID(), registerId: reg!.id, shiftId: reg!.shiftId!, customerId: extra.customerId, soldBy: me.id, soldAt, offline: false,
        items: lines.map(l => ({ productId: l.id, qty: l.qty, unitPrice: l.price, discount: euro(disc(l)) })), payments, tendered: extra.tendered,
      }, who, euro(total))
      const receipt: Receipt = {
        number: r.number, soldAt, cashier: me.name, register: reg!.name, customer: extra.customer, discount: euro(discount), total: euro(total), tendered: extra.tendered, payments,
        items: lines.map(l => ({ name: l.name, qty: l.qty, unit: l.unit, unitPrice: l.price, discount: euro(disc(l)), total: euro(net_(l)), vatRate: l.vat })),
      }
      setLast(receipt)
      const c = cat!
      const next = {
        ...c, products: c.products.map(p => { const l = lines.filter(x => x.id === p.id).reduce((a, x) => a + x.qty, 0); return l ? { ...p, qty: p.qty - l } : p }),
        customers: c.customers.map(x => x.id === extra.customerId ? { ...x, balance: x.balance + (payments.find(p => p.method === 'credit')?.amount ?? 0) } : x),
      }
      setCat(next)
      saveCatalog(store.id, next)
      setLines([]); setDialog(''); setOpen(false); setText('')
      const cash = payments.find(p => p.method === 'cash')?.amount ?? 0
      const change = extra.tendered ? extra.tendered - cash : 0
      if (localStorage.getItem('autoPrint') === '1') printReceipt(receipt, me.business!, store)
      toast((r.queued ? 'U ruajt në pajisje, dërgohet kur të kthehet interneti' : `Shitja #${r.number} u regjistrua`) + (change > 0 ? ` · Kusuri ${money(change)}` : ''),
        { action: { label: 'Printo', run: () => printReceipt(receipt, me.business!, store) } })
    } catch (e) {
      if (e instanceof ApiError && e.code === 'price_changed') { await load(); setDialog('') }
      throw e
    }
  }
  // Kur katalogu sjell çmim të ri, shporta e hapur e merr atë.
  useEffect(() => {
    if (!cat) return
    setLines(ls => {
      let changed = false
      const next = ls.map(l => { const p = cat.products.find(x => x.id === l.id); if (p && p.salePrice !== l.price) { changed = true; return { ...l, price: p.salePrice } } return l })
      if (changed) toast('Çmimet në shportë u përditësuan sipas katalogut.')
      return changed ? next : ls
    })
  }, [cat])

  if (error) return <div className="page"><div className="note bad row">{error} Katalogu nuk është ruajtur ende në këtë pajisje.<button className="btn sm right" onClick={load}>Provo përsëri</button></div></div>
  if (!cat) return <div className="empty">Duke hapur arkën…</div>
  if (stores.length > 1 && !storeId) return <div className="page"><div className="panel stack" style={{ maxWidth: 440, margin: 'auto' }}><h2>Në cilën pikë po punoni?</h2>{stores.map(s => <button key={s.id} className="btn" onClick={() => setStore(s.id)}>{s.name}</button>)}</div></div>
  if (!reg) return <div className="page"><div className="panel stack" style={{ maxWidth: 440, margin: 'auto' }}><h2>Zgjidhni arkën e kësaj pajisjeje</h2>{cat.registers.map(r => <button key={r.id} className="btn" onClick={() => { localStorage.setItem('register:' + store.id, r.id); setRegId(r.id) }}>{r.name}{r.shiftId ? ` (e hapur nga ${r.openedBy})` : ''}</button>)}{!cat.registers.length && <p>Kjo pikë nuk ka arkë. Shtojeni te Cilësimet.</p>}</div></div>
  if (!reg.shiftId) return <OpenShift name={reg.name} onOpen={async amount => {
    const body = { id: crypto.randomUUID(), registerId: reg.id, openingFloat: amount, openedAt: new Date().toISOString() }
    const local = { ...cat, registers: cat.registers.map(r => r.id === reg.id ? { ...r, shiftId: body.id, openedAt: body.openedAt, openedBy: me.name } : r) }
    try { await api('/shifts/open', { body }); await load() } catch (e) {
      if (e instanceof ApiError && e.status === 409) { await load(); throw e }
      if (!(e instanceof NetworkError)) throw e
      await queue.add({ id: body.id, ...who, kind: 'shift', path: '/shifts/open', payload: body, createdAt: body.openedAt })
      setCat(local); await saveCatalog(store.id, local)
      toast('Arka u hap pa internet.')
    }
  }} />

  const setLine = (l: Line, patch: Partial<Line> | null) => setLines(ls => patch ? ls.map(x => x === l ? { ...x, ...patch } : x) : ls.filter(x => x !== l))
  const count = lines.length
  return <div className="pos">
    <section className="pos-left">
      <form className="row" style={{ flexWrap: 'nowrap' }} onSubmit={e => { e.preventDefault(); if (enter(text)) setText('') ; else search.current?.select() }}>
        <div className="grow" style={{ position: 'relative' }}><Search size={18} style={{ position: 'absolute', left: 12, top: 13, opacity: .6 }} aria-hidden />
          <input ref={search} style={{ paddingLeft: 38 }} value={text} onChange={e => setText(e.target.value)} placeholder="Skano ose kërko (3*kod për tri copë)" aria-label="Skano ose kërko produkt" autoFocus={matchMedia('(min-width: 861px)').matches} autoComplete="off" enterKeyHint="done" /></div>
        <button type="button" className="btn icon" aria-label="Skano me kamerë" onClick={() => setDialog('scan')}><Camera /></button>
      </form>
      <div className="chips">{[['quick', 'Të shpejta'], ['all', 'Të gjitha'], ...cat.categories.map(c => [c.id, c.name])].map(([k, l]) => <button key={k} className={'chip' + (chip === k && !text ? ' on' : '')} onClick={() => { setChip(k); setText('') }}>{l}</button>)}</div>
      <div className="tiles">{shown.map(p => <button key={p.id} className="tile" onClick={() => { pick(p, parseScan(text).qty); setText('') }}><span>{p.name}</span><em>{money(p.salePrice)}<small>/{p.unit}</small></em></button>)}{!shown.length && <div className="empty" style={{ gridColumn: '1/-1' }}>Asnjë produkt.</div>}</div>
    </section>
    <button className="cart-toggle" onClick={() => setOpen(true)}><span>Shporta ({count})</span><b>{money(euro(total))}</b></button>
    <section className={'cart' + (open ? ' open' : '')} aria-label="Shporta">
      <div className="cart-head"><h2 className="grow">{reg.name}{!online && <span className="pill warn" style={{ marginLeft: 8 }}>Pa internet</span>}</h2>
        {held.length > 0 && <button className="btn sm" onClick={() => setDialog('held')}>Në pritje ({held.length})</button>}
        <button className="btn icon ghost" aria-label="Lëre shportën në pritje" title="Lëre në pritje" disabled={!count} onClick={() => { setHeld(h => [...h, { at: new Date().toISOString(), lines }]); setLines([]) }}><Pause /></button>
        {can('pos.discount') && <button className="btn icon ghost" aria-label="Zbritje" title="Zbritje" disabled={!count} onClick={() => setDialog('discount')}><Percent /></button>}
        <button className="btn icon ghost" aria-label="Zbraz shportën" title="Zbraz" disabled={!count} onClick={() => { const old = lines; setLines([]); toast('Shporta u zbraz.', { action: { label: 'Ktheje', run: () => setLines(old) } }) }}><Trash2 /></button>
        {open && <button className="btn icon ghost" aria-label="Mbyll shportën" onClick={() => setOpen(false)}><X /></button>}</div>
      <div className="cart-lines">{!count && <div className="empty">Skanoni produktin e parë.<div className="small" style={{ marginTop: 14 }}>
        {last && <p><button className="btn sm" onClick={() => printReceipt(last, me.business!, store)}><Printer />Printo kuponin e fundit</button></p>}
        <p style={{ marginTop: 10 }}><button className="btn sm" onClick={() => setDialog('move')}>Hyrje / dalje parash</button> <button className="btn sm" onClick={() => setDialog('close')}>Mbyll arkën</button></p></div></div>}
        {[...lines].reverse().map((l, i) => <div key={l.id + l.price} className={'line' + (i === 0 ? ' last' : '')}><b>{l.name}</b><b className="num">{money(euro(net_(l)))}</b>
          <span className="muted small">{money(l.price)}/{l.unit}{l.pct > 0 && <span className="neg"> −{fq(l.pct)}%</span>}</span>
          <span className="stepper"><button aria-label="Zvogëlo" onClick={() => setLine(l, l.qty - 1 > 0 && !byWeight(l.unit) ? { qty: l.qty - 1 } : null)}>{l.qty > 1 && !byWeight(l.unit) ? <Minus /> : <Trash2 />}</button>
            <button className="q" aria-label="Ndrysho sasinë" onClick={() => setAsk({ p: { name: l.name, unit: l.unit, salePrice: l.price } as Product, line: l })}>{fq(l.qty)}</button>
            <button aria-label="Shto" onClick={() => byWeight(l.unit) ? setAsk({ p: { name: l.name, unit: l.unit, salePrice: l.price } as Product, line: l }) : setLine(l, { qty: l.qty + 1 })}><Plus /></button></span></div>)}</div>
      {discount > 0 && <div className="line" style={{ borderTop: '1px solid var(--line)' }}><span>Zbritja</span><span className="num neg">−{money(euro(discount))}</span></div>}
      <div className="total"><span>Totali</span><b>{money(euro(total))}</b></div>
      <div className="pay"><button className="btn primary" disabled={!count} onClick={() => setDialog('pay')}><Banknote />Cash</button><button className="btn" disabled={!count || !total} onClick={() => setDialog('card')}><CreditCard />Kartelë</button>
        {can('pos.credit') && <button className="btn" style={{ gridColumn: '1/-1', minHeight: 42, fontSize: 15 }} disabled={!count || !total} onClick={() => setDialog('credit')}>Me borxh ose pagesë e ndarë</button>}</div>
    </section>

    {ask && <QtyDialog p={ask.p} start={ask.line?.qty} onClose={() => setAsk(null)} onOk={q => { if (ask.line) setLine(ask.line, { qty: q }); else add(ask.p, q); setAsk(null) }} />}
    {dialog === 'pay' && <CashDialog total={euro(total)} onClose={() => setDialog('')} onPay={t => finish(total ? [{ method: 'cash', amount: euro(total) }] : [], { tendered: t })} />}
    {dialog === 'card' && <Confirm title="Pagesë me kartelë" total={euro(total)} onClose={() => setDialog('')} onOk={() => finish([{ method: 'card', amount: euro(total) }])} />}
    {dialog === 'credit' && <SplitDialog total={euro(total)} cat={cat} onClose={() => setDialog('')} onPay={finish} />}
    {dialog === 'discount' && <DiscountDialog total={euro(total + discount)} onClose={() => setDialog('')} onOk={pct => { setLines(ls => ls.map(l => ({ ...l, pct }))); setDialog('') }} />}
    {dialog === 'held' && <Modal title="Shporta në pritje" onClose={() => setDialog('')}><ul className="list">{held.map(h => <li key={h.at}><span className="grow">{new Date(h.at).toLocaleTimeString('sq', { hour: '2-digit', minute: '2-digit' })} · {h.lines.length} artikuj · {money(euro(h.lines.reduce((a, l) => a + net_(l), 0)))}</span>
      <button className="btn sm primary" onClick={() => { setHeld(x => [...x.filter(y => y !== h), ...(lines.length ? [{ at: new Date().toISOString(), lines }] : [])]); setLines(h.lines); setDialog('') }}>Vazhdo</button></li>)}</ul></Modal>}
    {dialog === 'scan' && <Modal title="Skano barkodin" onClose={() => setDialog('')}><Suspense fallback={<div className="empty">Duke hapur kamerën…</div>}><Scanner onCode={c => { const ok = enter(c, true); if (ok) navigator.vibrate?.(60) }} /></Suspense><p className="muted small">Kamera mbetet e hapur që të skanoni disa artikuj radhazi. Në shportë: {count}</p></Modal>}
    {dialog === 'move' && <MoveDialog shiftId={reg.shiftId} onClose={() => setDialog('')} />}
    {dialog === 'close' && <CloseShift shiftId={reg.shiftId} before={async () => {
      await sync(who.businessId)
      if (queue.get().some(i => i.businessId === who.businessId)) throw new Error('Ka shitje të padërguara. Lidhuni me internet para mbylljes së arkës.')
    }} onClose={closed => { setDialog(''); if (closed) load() }} />}
  </div>
}

function OpenShift({ name, onOpen }: { name: string; onOpen: (n: number) => Promise<void> }) {
  const [v, set] = useState('')
  const { busy, run } = useAction()
  return <div className="page"><div className="panel" style={{ maxWidth: 440, margin: '4vh auto' }}><h2 style={{ marginBottom: 14 }}>Hap «{name}»</h2><Form submit="Hap arkën" busy={busy} onSubmit={() => run(async () => { const n = parseNum(v || '0'); if (n == null || n < 0) throw new Error('Shuma nuk është e vlefshme.'); await onOpen(n) })}>
    <Field label="Paratë në sirtar në fillim" hint="Kusuri me të cilin e filloni ditën" wide><Num value={v} onChange={set} placeholder="0,00" className="cash-in" autoFocus /></Field></Form></div></div>
}
function QtyDialog({ p, start, onClose, onOk }: { p: Product; start?: number; onClose: () => void; onOk: (q: number) => void }) {
  const [v, set] = useState(start ? String(start).replace('.', ',') : '')
  const n = parseNum(v)
  return <Modal title={p.name} onClose={onClose}><Form submit={start ? 'Ndrysho' : 'Shto në shportë'} onSubmit={() => { if (n && n > 0) onOk(Math.round(n * 1000) / 1000); else toast('Shkruani sasinë.', { bad: true }) }}>
    <Field label={`Sasia (${p.unit})`} wide><Num value={v} onChange={set} className="cash-in" autoFocus placeholder={byWeight(p.unit) ? '0,000' : '1'} /></Field><div className="change wide"><span>{money(p.salePrice)}/{p.unit}</span><b>{money(n ? euro(lineGross(p.salePrice, n)) : 0)}</b></div></Form></Modal>
}
function CashDialog({ total, onClose, onPay }: { total: number; onClose: () => void; onPay: (t?: number) => Promise<void> }) {
  const [v, set] = useState('')
  const { busy, run } = useAction()
  const t = parseNum(v)
  const bills = [...new Set([5, 10, 20, 50, 100].map(b => Math.ceil(total / b) * b).filter(b => b > total))].slice(0, 4)
  const change = t == null ? 0 : euro(cents(t) - cents(total))
  return <Modal title={'Për pagesë: ' + money(total)} onClose={onClose}><Form submit="Përfundo (Enter)" busy={busy} onSubmit={() => run(async () => { if (t != null && change < 0) throw new Error('Shuma e dhënë është më e vogël se totali.'); await onPay(t ?? undefined) })}>
    <Field label="Klienti dha" hint="Lëreni bosh nëse dha shumën e saktë" wide><Num value={v} onChange={set} className="cash-in" autoFocus placeholder={money(total)} /></Field>
    <div className="row wide">{bills.map(b => <button type="button" key={b} className="btn grow" onClick={() => set(String(b))}>{b} €</button>)}</div>
    <div className="change wide"><span>Kusuri</span><b className={change < 0 ? 'neg' : ''}>{money(change)}</b></div></Form></Modal>
}
function Confirm({ title, total, onClose, onOk }: { title: string; total: number; onClose: () => void; onOk: () => Promise<void> }) {
  const { busy, run } = useAction()
  return <Modal title={title} onClose={onClose}><div className="stack"><div className="change"><span>Totali</span><b>{money(total)}</b></div><p className="muted">Kryeni pagesën në terminalin e bankës, pastaj konfirmoni këtu.</p><div className="actions"><button className="btn" onClick={onClose}>Anulo</button><button className="btn primary" autoFocus disabled={busy} onClick={() => run(onOk)}>Pagesa u krye</button></div></div></Modal>
}
function SplitDialog({ total, cat, onClose, onPay }: { total: number; cat: Catalog; onClose: () => void; onPay: (p: { method: Method; amount: number }[], x: { customerId?: string; customer?: string }) => Promise<void> }) {
  const [cash, setCash] = useState(''), [card, setCard] = useState(''), [cust, setCust] = useState('')
  const { busy, run } = useAction()
  const a = cents(parseNum(cash) ?? 0), b = cents(parseNum(card) ?? 0), rest = cents(total) - a - b
  const c = cat.customers.find(x => x.id === cust)
  const over = c?.creditLimit != null && cents(c.balance) + rest > cents(c.creditLimit)
  return <Modal title={'Me borxh ose e ndarë: ' + money(total)} onClose={onClose}><Form submit="Përfundo shitjen" busy={busy} two onSubmit={() => run(async () => {
    if (a < 0 || b < 0 || rest < 0) throw new Error('Shumat e kalojnë totalin.')
    if (rest > 0 && !c) throw new Error('Zgjidhni klientin për pjesën me borxh.')
    await onPay(([['cash', a], ['card', b], ['credit', rest]] as [Method, number][]).filter(x => x[1] > 0).map(([method, n]) => ({ method, amount: euro(n) })), rest > 0 ? { customerId: c!.id, customer: c!.name } : {})
  })}>
    <Field label="Paguan cash"><Num value={cash} onChange={setCash} placeholder="0,00" /></Field><Field label="Paguan me kartelë"><Num value={card} onChange={setCard} placeholder="0,00" /></Field>
    <div className="change wide"><span>Mbetet borxh</span><b className={rest < 0 ? 'neg' : ''}>{money(euro(rest))}</b></div>
    {rest > 0 && <Field label="Klienti" wide hint={c ? `Borxhi tani ${money(c.balance)}${c.creditLimit != null ? `, limiti ${money(c.creditLimit)}` : ''}` : undefined}><select value={cust} onChange={e => setCust(e.target.value)} required><option value="">Zgjidh klientin…</option>{cat.customers.map(x => <option key={x.id} value={x.id}>{x.name}{x.phone ? ` (${x.phone})` : ''}</option>)}</select></Field>}
    {over && rest > 0 && <div className="note bad wide">Kjo shitje e kalon limitin e borxhit të klientit.</div>}</Form></Modal>
}
function DiscountDialog({ total, onClose, onOk }: { total: number; onClose: () => void; onOk: (p: number) => void }) {
  const [v, set] = useState('')
  const n = parseNum(v)
  return <Modal title="Zbritje për gjithë shportën" onClose={onClose}><Form submit="Zbato" onSubmit={() => { if (n == null || n < 0 || n > 100) toast('Përqindja duhet të jetë 0–100.', { bad: true }); else onOk(n) }}><Field label="Përqindja" wide><Num value={v} onChange={set} className="cash-in" autoFocus placeholder="0" /></Field>
    <div className="row wide">{[0, 5, 10, 20].map(x => <button key={x} type="button" className="btn grow" onClick={() => onOk(x)}>{x}%</button>)}</div><div className="change wide"><span>Rreth</span><b>−{money(((n ?? 0) * total) / 100)}</b></div></Form></Modal>
}
function MoveDialog({ shiftId, onClose }: { shiftId: string; onClose: () => void }) {
  const [type, setType] = useState('out'), [v, set] = useState(''), [note, setNote] = useState('')
  const { busy, run } = useAction()
  return <Modal title="Hyrje ose dalje parash" onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api(`/shifts/${shiftId}/cash`, { body: { type, amount: parseNum(v), note } }); toast('U regjistrua.'); onClose() })}>
    <Field label="Lloji"><select value={type} onChange={e => setType(e.target.value)}><option value="out">Dalje (tërheqje)</option><option value="in">Hyrje (depozitë)</option></select></Field><Field label="Shuma"><Num value={v} onChange={set} required autoFocus placeholder="0,00" /></Field><Field label="Arsyeja" wide><input value={note} onChange={e => setNote(e.target.value)} required placeholder="p.sh. iu dorëzuan pronarit" /></Field></Form></Modal>
}
