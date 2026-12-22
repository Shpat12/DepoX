import { useMemo, useState } from 'react'
import { api, qs } from '../lib/api'
import { money, parseNum, qty } from '../lib/money'
import type { Product } from '../lib/types'
import { useSession } from '../session'
import { Diff, Field, fmtDate, fmtTime, Form, Load, Modal, Num, PeriodPicker, ProductSearch, Stat, Table, Tabs, today, toast, useAction, useApi, type Period } from '../ui'

const TYPES: Record<string, string> = { sale: 'Shitje', return: 'Kthim', void: 'Anulim', purchase: 'Pranim malli', adjust: 'Korrigjim', waste: 'Dëmtim/skadim', inventory: 'Inventar', transfer_in: 'Transfer (hyrje)', transfer_out: 'Transfer (dalje)', initial: 'Stok fillestar' }
type Tab = 'now' | 'moves' | 'exp' | 'inv' | 'tr'

export default function Stock() {
  const { store, stores, can, storeId } = useSession()
  const [tab, setTab] = useState<Tab>('now')
  const q = useApi<Product[]>('/products' + qs({ storeId: store.id }))
  const edit = can('stock.adjust')
  const items: [Tab, string][] = [['now', 'Gjendja'], ['moves', 'Lëvizjet'], ['exp', 'Skadencat'], ...(edit ? [['inv', 'Inventarizimi'] as [Tab, string]] : []), ...(edit && stores.length > 1 ? [['tr', 'Transferi'] as [Tab, string]] : [])]
  return <div className="stack"><div className="head"><h1>Stoku</h1>{stores.length > 1 && <span className="muted">{store.name}{!storeId && ' (zgjidhni pikën lart)'}</span>}</div><Tabs value={tab} onChange={setTab} items={items} />
    {tab === 'now' && <Load q={q}><Now list={q.data ?? []} reload={q.reload} edit={edit} /></Load>}{tab === 'moves' && <Moves products={q.data ?? []} />}{tab === 'exp' && <Expiring reload={q.reload} edit={edit} products={q.data ?? []} />}
    {tab === 'inv' && <Load q={q}><Inventory list={q.data ?? []} onDone={() => { q.reload(); setTab('now') }} /></Load>}{tab === 'tr' && <Load q={q}><Transfer list={q.data ?? []} onDone={() => { q.reload(); setTab('now') }} /></Load>}</div>
}
function Now({ list, reload, edit }: { list: Product[]; reload: () => void; edit: boolean }) {
  const { can } = useSession()
  const [text, setText] = useState(''), [f, setF] = useState(''), [p, setP] = useState<Product | null>(null)
  const low = (x: Product) => x.minStock > 0 && x.qty <= x.minStock
  const rows = useMemo(() => list.filter(x => (!text || x.name.toLowerCase().includes(text.toLowerCase()) || x.barcodes.some(b => b.includes(text))) && (!f || (f === 'low' ? low(x) : f === 'neg' ? x.qty < 0 : x.qty === 0))), [list, text, f])
  return <><div className="stats"><Stat label="Produkte" value={list.length} /><Stat label="Afër përfundimit" value={list.filter(low).length} /><Stat label="Pa stok" value={list.filter(x => x.qty <= 0).length} />{can('products.cost') && <Stat label="Vlera e stokut (blerje)" value={money(list.reduce((a, x) => a + Math.max(0, x.qty) * (x.costPrice ?? 0), 0))} />}</div>
    <div className="row"><input style={{ flex: '2 1 200px' }} placeholder="Emri ose barkodi" aria-label="Kërko" value={text} onChange={e => setText(e.target.value)} /><select style={{ flex: '1 1 160px' }} aria-label="Filtri" value={f} onChange={e => setF(e.target.value)}><option value="">Të gjitha</option><option value="low">Afër përfundimit</option><option value="zero">Zero</option><option value="neg">Nën zero</option></select></div>
    <div className="panel flush"><Table rows={rows} onRow={edit ? setP : undefined} cols={[{ h: 'Produkti', c: x => x.name }, { h: 'Kategoria', hideM: true, c: x => x.category ?? '—' }, { h: 'Minimumi', num: true, c: x => x.minStock ? qty(x.minStock) : '—' }, { h: 'Stoku', num: true, c: x => <span className={'pill ' + (x.qty <= 0 ? 'bad' : low(x) ? 'warn' : '')}>{qty(x.qty)} {x.unit}</span> }]} /></div>
    {p && <Adjust p={p} onClose={() => setP(null)} onDone={() => { setP(null); reload() }} />}</>
}
function Adjust({ p, waste, onClose, onDone }: { p: Pick<Product, 'id' | 'name' | 'unit' | 'qty'>; waste?: number; onClose: () => void; onDone: () => void }) {
  const { store } = useSession()
  const [type, setType] = useState(waste ? 'waste' : 'in'), [v, set] = useState(waste ? String(waste).replace('.', ',') : ''), [note, setNote] = useState(waste ? 'Skaduar' : '')
  const { busy, run } = useAction()
  const n = parseNum(v) ?? 0
  return <Modal title={p.name} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { if (n <= 0) throw new Error('Shkruani sasinë.'); await api('/stock/adjust', { body: { storeId: store.id, productId: p.id, type: type === 'waste' ? 'waste' : 'adjust', qty: type === 'in' ? n : -n, note } }); toast('Stoku u korrigjua.'); onDone() })}>
    <Field label="Veprimi"><select value={type} onChange={e => setType(e.target.value)}><option value="in">Shto në stok</option><option value="out">Hiq nga stoku</option><option value="waste">Dëmtuar ose skaduar</option></select></Field><Field label={`Sasia (${p.unit})`} hint={`Tani ${qty(p.qty)}, pas ruajtjes ${qty(p.qty + (type === 'in' ? n : -n))}`}><Num value={v} onChange={set} required autoFocus /></Field><Field label="Arsyeja" wide><input value={note} onChange={e => setNote(e.target.value)} required /></Field></Form></Modal>
}
function Moves({ products }: { products: Product[] }) {
  const { store } = useSession()
  const [p, setP] = useState<Period>({ from: today(-6), to: today() }), [pr, setPr] = useState<Product | null>(null)
  const q = useApi<{ id: number; createdAt: string; type: string; qty: number; qtyAfter: number; note?: string; product: string; unit: string; userName: string }[]>('/stock/movements' + qs({ storeId: store.id, productId: pr?.id, ...p }))
  return <><PeriodPicker value={p} onChange={setP} />{pr ? <div className="row"><span className="pill">{pr.name}</span><button className="btn sm" onClick={() => setPr(null)}>Hiq filtrin</button></div> : <ProductSearch products={products} onPick={setPr} />}<Load q={q}><div className="panel flush"><Table rows={q.data ?? []} id={r => String(r.id)} empty="Asnjë lëvizje në këtë periudhë." cols={[{ h: 'Koha', c: r => fmtTime(r.createdAt) }, { h: 'Produkti', c: r => r.product }, { h: 'Lloji', c: r => <>{TYPES[r.type]}{r.note && <div className="muted small">{r.note}</div>}</> }, { h: 'Punëtori', hideM: true, c: r => r.userName }, { h: 'Sasia', num: true, c: r => <span className={r.qty < 0 ? 'neg' : 'plus'}>{r.qty > 0 ? '+' : ''}{qty(r.qty)}</span> }, { h: 'Mbeti', num: true, hideM: true, c: r => qty(r.qtyAfter) }]} /></div></Load></>
}
function Expiring({ reload, edit, products }: { reload: () => void; edit: boolean; products: Product[] }) {
  const { store } = useSession()
  const [days, setDays] = useState(30)
  type E = { productId: string; product: string; unit: string; expiryDate: string; qty: number }
  const [w, setW] = useState<E | null>(null)
  const q = useApi<E[]>('/stock/expiring' + qs({ storeId: store.id, days }))
  return <><div className="row"><select style={{ width: 210 }} aria-label="Afati" value={days} onChange={e => setDays(+e.target.value)}>{[7, 14, 30, 60, 90].map(d => <option key={d} value={d}>Brenda {d} ditësh</option>)}</select><span className="muted small">Llogaritet nga datat e shënuara gjatë pranimit, duke supozuar se malli i vjetër shitet i pari.</span></div>
    <Load q={q}><div className="panel flush"><Table rows={q.data ?? []} id={r => r.productId + r.expiryDate} empty="Asnjë produkt nuk skadon në këtë afat." cols={[{ h: 'Produkti', c: r => r.product }, { h: 'Skadon', c: r => <span className={'pill ' + (r.expiryDate <= today(2) ? 'bad' : 'warn')}>{fmtDate(r.expiryDate)}</span> }, { h: 'Sasia', num: true, c: r => `${qty(r.qty)} ${r.unit}` }, ...(edit ? [{ h: '', num: true, c: (r: E) => <button className="btn sm" onClick={() => setW(r)}>Hiqe nga stoku</button> }] : [])]} /></div></Load>
    {w && <Adjust p={{ id: w.productId, name: w.product, unit: w.unit, qty: products.find(p => p.id === w.productId)?.qty ?? w.qty }} waste={w.qty} onClose={() => setW(null)} onDone={() => { setW(null); q.reload(); reload() }} />}</>
}
function Inventory({ list, onDone }: { list: Product[]; onDone: () => void }) {
  const { store, can } = useSession()
  const key = 'inventory:' + store.id
  const [counts, setCounts] = useState<Record<string, string>>(() => { try { return JSON.parse(localStorage.getItem(key) ?? '{}') } catch { return {} } })
  const { busy, run } = useAction()
  const set = (c: Record<string, string>) => { setCounts(c); localStorage.setItem(key, JSON.stringify(c)) }
  const rows = Object.keys(counts).reverse().map(id => list.find(p => p.id === id)).filter(p => !!p)
  const diff = (p: Product) => { const n = parseNum(counts[p.id]); return n == null ? null : Math.round((n - p.qty) * 1000) / 1000 }
  return <><p className="muted">Skanoni ose kërkoni produktin dhe shkruani sasinë e numëruar. Numërimi ruhet në këtë pajisje derisa ta përfundoni.</p><ProductSearch products={list} autoFocus onPick={p => { const { [p.id]: old, ...rest } = counts; set({ ...rest, [p.id]: old ?? '' }) }} />
    <div className="panel flush"><Table rows={rows} empty="Asnjë produkt i numëruar ende." cols={[{ h: 'Produkti', c: p => p.name }, { h: 'Sistemi', num: true, c: p => `${qty(p.qty)} ${p.unit}` }, { h: 'Numëruar', num: true, c: p => <Num label={'Numëruar: ' + p.name} value={counts[p.id]} onChange={v => set({ ...counts, [p.id]: v })} /> }, { h: 'Diferenca', num: true, c: p => { const d = diff(p); return d == null ? '—' : <span className={d < 0 ? 'neg' : d > 0 ? 'plus' : ''}>{d > 0 ? '+' : ''}{qty(d)}</span> } }, ...(can('products.cost') ? [{ h: 'Vlera', num: true, hideM: true, c: (p: Product) => <Diff v={(diff(p) ?? 0) * (p.costPrice ?? 0)} /> }] : [])]} /></div>
    <div className="actions"><button className="btn" disabled={!rows.length} onClick={() => set({})}>Fillo nga e para</button><button className="btn primary" disabled={busy || !rows.length} onClick={() => run(async () => { const items = rows.map(p => ({ productId: p.id, counted: parseNum(counts[p.id]) })); if (items.some(i => i.counted == null || i.counted < 0)) throw new Error('Disa produkte janë pa sasi të numëruar.'); const r = await api<{ changed: number }>('/stock/inventory', { body: { storeId: store.id, items } }); set({}); toast(`Inventari u ruajt, ${r.changed} produkte me diferencë.`); onDone() })}>Përfundo inventarin</button></div></>
}
function Transfer({ list, onDone }: { list: Product[]; onDone: () => void }) {
  const { store, stores } = useSession()
  const others = stores.filter(s => s.id !== store.id)
  const [to, setTo] = useState(others[0]?.id ?? ''), [items, setItems] = useState<{ p: Product; q: string }[]>([])
  const { busy, run } = useAction()
  return <><div className="row"><span>Nga <b>{store.name}</b> te</span><select style={{ width: 220 }} aria-label="Te pika" value={to} onChange={e => setTo(e.target.value)}>{others.map(s => <option key={s.id} value={s.id}>{s.name}</option>)}</select></div><ProductSearch products={list} onPick={p => setItems(x => x.some(i => i.p.id === p.id) ? x : [...x, { p, q: '1' }])} />
    <div className="panel flush"><Table rows={items} id={i => i.p.id} empty="Shtoni produktet për transfer." cols={[{ h: 'Produkti', c: i => i.p.name }, { h: 'Në stok', num: true, c: i => qty(i.p.qty) }, { h: 'Sasia', num: true, c: i => <Num label={'Sasia: ' + i.p.name} value={i.q} onChange={q => setItems(x => x.map(y => y === i ? { ...y, q } : y))} /> }, { h: '', num: true, c: i => <button className="btn sm" onClick={() => setItems(x => x.filter(y => y !== i))}>Hiq</button> }]} /></div>
    <div className="actions"><button className="btn primary" disabled={busy || !items.length} onClick={() => run(async () => { await api('/stock/transfer', { body: { fromStoreId: store.id, toStoreId: to, items: items.map(i => ({ productId: i.p.id, qty: parseNum(i.q) })) } }); toast('Transferi u krye.'); onDone() })}>Kryej transferin</button></div></>
}
