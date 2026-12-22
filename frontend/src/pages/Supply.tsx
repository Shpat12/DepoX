import { useEffect, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Paperclip, Plus } from 'lucide-react'
import { api, qs } from '../lib/api'
import { cents, euro, money, parseNum, qty } from '../lib/money'
import { METHODS, type Category, type Product } from '../lib/types'
import { groupBy } from '../lib/group'
import { useSession } from '../session'
import { Ask, Field, fmtDate, fmtTime, Form, Load, Modal, Num, PeriodPicker, ProductSearch, Stat, Table, Tabs, today, toast, useAction, useApi, type Period } from '../ui'
import { ProductForm } from './Products'
import { TillSelect, useTills } from './Sales'

interface Supplier { id: string; name: string; contact?: string; phone?: string; email?: string; taxNumber?: string; address?: string; note?: string; debt: number; overdue: number; lastPurchase?: string; products: number }
interface Order { id: string; number: number; status: string; note?: string; createdAt: string; storeId: string; store: string; supplierId: string; supplier: string; supplierPhone?: string; createdBy: string; items: number; total: number }
interface OrderFull extends Omit<Order, 'items'> { items: { productId: string; name: string; unit: string; qty: number; unitCost: number }[] }
interface Purchase { id: string; number: number; invoiceNumber?: string; invoiceDate: string; dueDate?: string; total: number; paid: number; store: string; supplier: string; hasFile: boolean }
type Tab = 'buy' | 'orders' | 'suggest' | 'sup'
interface Draft { supplierId: string; orderId?: string; items: { productId: string; qty: number; unitCost: number }[] }
const n2s = (n?: number | null) => n == null ? '' : String(n).replace('.', ',')
const lineTotal = (q: string, c: string) => euro(Math.round((parseNum(q) ?? 0) * (parseNum(c) ?? 0) * 100 + 1e-7))

export default function Supply() {
  const { can } = useSession()
  const manage = can('supply.manage')
  const [sp, setSp] = useSearchParams()
  const tab = (sp.get('tab') as Tab) || (manage ? 'buy' : 'sup')
  const [draft, setDraft] = useState<Draft | null>(null), [n, bump] = useState(0)
  const sup = useApi<Supplier[]>('/supply/suppliers')
  const items: [Tab, string][] = manage ? [['buy', 'Pranimet'], ['orders', 'Porositë'], ['suggest', 'Çfarë duhet porositur'], ['sup', 'Distributorët dhe borxhet']] : [['sup', 'Distributorët dhe borxhet']]
  return <div className="stack"><div className="head"><h1>Furnizimi</h1>{manage && <button className="btn primary" onClick={() => setDraft({ supplierId: '', items: [] })}><Plus />Prano mall</button>}</div><Tabs value={tab} onChange={t => setSp({ tab: t })} items={items} />
    {tab === 'buy' && <Purchases key={n} />}{tab === 'orders' && <Orders key={n} suppliers={sup.data ?? []} onReceive={setDraft} />}{tab === 'suggest' && <Suggest suppliers={sup.data ?? []} onDone={() => setSp({ tab: 'orders' })} />}{tab === 'sup' && <Suppliers q={sup} />}
    {draft && <Receive draft={draft} suppliers={sup.data ?? []} onClose={() => setDraft(null)} onDone={() => { setDraft(null); bump(x => x + 1); sup.reload() }} />}</div>
}
function Purchases() {
  const { storeId } = useSession()
  const [p, setP] = useState<Period>({ from: today(-30), to: today() }), [id, setId] = useState('')
  const q = useApi<Purchase[]>('/supply/purchases' + qs({ storeId, ...p }))
  return <><PeriodPicker value={p} onChange={setP} /><Load q={q}><div className="panel flush"><Table rows={q.data ?? []} onRow={r => setId(r.id)} empty="Asnjë pranim malli në këtë periudhë." cols={[{ h: 'Data', c: r => fmtDate(r.invoiceDate) }, { h: 'Distributori', c: r => <>{r.supplier}<div className="muted small">{r.invoiceNumber || 'Pranimi #' + r.number}{r.hasFile && ', me faturë'}</div></> }, { h: 'Afati', hideM: true, c: r => fmtDate(r.dueDate) }, { h: 'Totali', num: true, c: r => money(r.total) }, { h: 'Statusi', c: r => <PayState r={r} /> }]} /></div></Load>{id && <PurchaseModal id={id} onClose={() => { setId(''); q.reload() }} />}</>
}
const PayState = ({ r }: { r: { total: number; paid: number; dueDate?: string } }) => r.paid >= r.total ? <span className="pill good">Paguar</span> : <span className={'pill ' + (r.dueDate && r.dueDate < today() ? 'bad' : 'warn')}>Mbeten {money(r.total - r.paid)}</span>
function PurchaseModal({ id, onClose }: { id: string; onClose: () => void }) {
  const { can } = useSession()
  const q = useApi<Purchase & { createdByName: string; createdAt: string; note?: string; filename?: string; items: { productId: string; name: string; unit: string; qty: number; unitCost: number; expiryDate?: string }[] }>('/supply/purchases/' + id)
  const { busy, run } = useAction()
  const p = q.data
  return <Modal title={p ? `${p.supplier}, ${p.invoiceNumber || '#' + p.number}` : 'Pranimi'} onClose={onClose} wide><Load q={q}>{p && <div className="stack"><p className="muted">{fmtDate(p.invoiceDate)}, {p.store}, pranoi {p.createdByName}{p.dueDate && `, afati i pagesës ${fmtDate(p.dueDate)}`}{p.note && `. ${p.note}`}</p>
    <Table rows={p.items} id={i => i.productId + i.expiryDate + i.qty} cols={[{ h: 'Produkti', c: i => i.name }, { h: 'Skadon', hideM: true, c: i => fmtDate(i.expiryDate) }, { h: 'Sasia', num: true, c: i => `${qty(i.qty)} ${i.unit}` }, { h: 'Çmimi', num: true, c: i => money(i.unitCost) }, { h: 'Totali', num: true, hideM: true, c: i => money(i.qty * i.unitCost) }]} /><div className="pl"><div><span>Paguar</span><span>{money(p.paid)}</span></div><div className="f"><span>Totali</span><span>{money(p.total)}</span></div></div>
    <div className="row">{p.filename ? <a className="btn" href={`/api/supply/purchases/${id}/file`}><Paperclip />{p.filename}</a> : <span className="muted">Nuk ka faturë të bashkëngjitur.</span>}{can('supply.manage') && <label className="btn" aria-disabled={busy}><input type="file" accept="image/jpeg,image/png,image/webp,application/pdf" hidden onChange={e => { const f = e.target.files?.[0]; if (f) run(async () => { await upload(id, f); q.reload() }) }} />{busy ? 'Duke ngarkuar…' : p.filename ? 'Ndërro faturën' : 'Bashkëngjit faturën'}</label>}</div></div>}</Load></Modal>
}
async function upload(id: string, f: File) {
  if (f.size > 5.5e6) throw new Error('Skedari është më i madh se 5 MB.')
  const form = new FormData(); form.append('file', f)
  await api(`/supply/purchases/${id}/file`, { form })
  toast('Fatura u bashkëngjit.')
}

function Receive({ draft, suppliers, onClose, onDone }: { draft: Draft; suppliers: Supplier[]; onClose: () => void; onDone: () => void }) {
  const { store, can } = useSession()
  const products = useApi<Product[]>('/products' + qs({ storeId: store.id })), cats = useApi<Category[]>('/categories')
  const [id] = useState(() => crypto.randomUUID())
  const [f, setF] = useState({ supplierId: draft.supplierId, invoiceNumber: '', invoiceDate: today(), dueDate: '', note: '', paid: '', method: 'cash', reg: '' })
  const [items, setItems] = useState<{ id: string; name: string; unit: string; q: string; c: string; sale: string; exp: string }[]>([]), [file, setFile] = useState<File>(), [fresh, setFresh] = useState(false)
  const tills = useTills(store.id), { busy, run } = useAction()
  const list = products.data
  useEffect(() => { if (list && draft.items.length) setItems(draft.items.flatMap(i => { const p = list.find(x => x.id === i.productId); return p ? [{ id: p.id, name: p.name, unit: p.unit, q: n2s(i.qty), c: n2s(i.unitCost), sale: n2s(p.salePrice), exp: '' }] : [] })) }, [!!list])
  const total = euro(items.reduce((a, i) => a + cents(lineTotal(i.q, i.c)), 0))
  const upd = (i: number, k: 'q' | 'c' | 'sale' | 'exp') => (v: string) => setItems(x => x.map((y, n) => n === i ? { ...y, [k]: v } : y))
  const save = () => run(async () => {
    if (!items.length) throw new Error('Shtoni së paku një produkt.')
    const rows = items.map(i => { const q = parseNum(i.q), c = parseNum(i.c), s = parseNum(i.sale); if (!q || q <= 0 || c == null || c < 0) throw new Error(`Kontrolloni sasinë dhe çmimin e «${i.name}».`); return { productId: i.id, qty: q, unitCost: c, expiryDate: i.exp || null, salePrice: can('products.price') ? s : null } })
    await api('/supply/purchases', { body: { id, storeId: store.id, supplierId: f.supplierId, orderId: draft.orderId, invoiceNumber: f.invoiceNumber || null, invoiceDate: f.invoiceDate, dueDate: f.dueDate || null, note: f.note || null, items: rows, paidNow: parseNum(f.paid) ?? 0, payMethod: f.method, registerId: f.method === 'till' ? f.reg : null } })
    if (file) await upload(id, file).catch(e => toast('Malli u pranua, por fatura nuk u ngarkua: ' + e.message, { bad: true }))
    toast('Malli u fut në stok.'); onDone()
  })
  return <Modal title={`Prano mall në ${store.name}`} onClose={onClose} wide><Load q={products}><Form submit={`Prano, ${money(total)}`} busy={busy} onCancel={onClose} onSubmit={save} two>
    <Field label="Distributori" wide><select value={f.supplierId} onChange={e => setF({ ...f, supplierId: e.target.value })} required disabled={!!draft.orderId}><option value="">{suppliers.length ? 'Zgjidh…' : 'Shtoni fillimisht një distributor'}</option>{suppliers.map(s => <option key={s.id} value={s.id}>{s.name}</option>)}</select></Field>
    <Field label="Nr. i faturës"><input value={f.invoiceNumber} onChange={e => setF({ ...f, invoiceNumber: e.target.value })} /></Field><Field label="Data e faturës"><input type="date" value={f.invoiceDate} onChange={e => setF({ ...f, invoiceDate: e.target.value })} required /></Field>
    <div className="wide stack"><div className="row" style={{ flexWrap: 'nowrap' }}><div className="grow"><ProductSearch products={list ?? []} onPick={p => setItems(x => [...x, { id: p.id, name: p.name, unit: p.unit, q: '1', c: n2s(p.costPrice ?? 0), sale: n2s(p.salePrice), exp: '' }])} /></div>{can('products.manage') && <button type="button" className="btn" onClick={() => setFresh(true)}><Plus />Produkt i ri</button>}</div>
      <Table rows={items.map((i, n) => ({ ...i, n }))} id={i => String(i.n)} empty="Skanoni ose kërkoni produktet e faturës." cols={[{ h: 'Produkti', c: i => i.name }, { h: 'Sasia', num: true, c: i => <Num label={'Sasia: ' + i.name} value={i.q} onChange={upd(i.n, 'q')} /> }, { h: 'Blerja', num: true, c: i => <Num label={'Çmimi i blerjes: ' + i.name} value={i.c} onChange={upd(i.n, 'c')} /> }, ...(can('products.price') ? [{ h: 'Shitja', num: true, c: (i: { sale: string; n: number; name: string }) => <Num label={'Çmimi i shitjes: ' + i.name} value={i.sale} onChange={upd(i.n, 'sale')} /> }] : []), { h: 'Skadon', c: i => <input type="date" aria-label={'Skadenca: ' + i.name} value={i.exp} onChange={e => upd(i.n, 'exp')(e.target.value)} style={{ width: 150 }} /> }, { h: 'Totali', num: true, c: i => money(lineTotal(i.q, i.c)) }, { h: '', c: i => <button type="button" className="btn sm" onClick={() => setItems(x => x.filter((_, n) => n !== i.n))}>Hiq</button> }]} /></div>
    <Field label="Paguhet tani" hint={`Mbetet borxh ${money(total - (parseNum(f.paid) ?? 0))}`}><Num value={f.paid} onChange={paid => setF({ ...f, paid })} placeholder="0,00" /></Field><Field label="Afati për borxhin"><input type="date" value={f.dueDate} onChange={e => setF({ ...f, dueDate: e.target.value })} /></Field>
    {!!parseNum(f.paid) && <><Field label="Mënyra e pagesës"><PayMethod value={f.method} onChange={method => setF({ ...f, method })} /></Field>{f.method === 'till' && <TillSelect tills={tills} value={f.reg} onChange={reg => setF(x => ({ ...x, reg }))} />}</>}
    <Field label="Foto ose PDF e faturës" wide><input type="file" accept="image/jpeg,image/png,image/webp,application/pdf" onChange={e => setFile(e.target.files?.[0])} /></Field></Form></Load>
    {fresh && <ProductForm cats={cats.data ?? []} onClose={() => setFresh(false)} onDone={() => { setFresh(false); products.reload() }} />}</Modal>
}
export const PayMethod = ({ value, onChange }: { value: string; onChange: (v: string) => void }) => <select value={value} onChange={e => onChange(e.target.value)}><option value="cash">Cash (jashtë arkës)</option><option value="till">Cash nga arka</option><option value="bank">Bankë</option><option value="card">Kartelë</option></select>

const ST: Record<string, [string, string]> = { ordered: ['warn', 'Në pritje'], received: ['good', 'Pranuar'], cancelled: ['', 'Anuluar'] }
function Orders({ suppliers, onReceive }: { suppliers: Supplier[]; onReceive: (d: Draft) => void }) {
  const { storeId, me } = useSession()
  const q = useApi<Order[]>('/supply/orders' + qs({ storeId }))
  const [id, setId] = useState(''), [make, setMake] = useState(false)
  const o = useApi<OrderFull>(id ? '/supply/orders/' + id : null), d = o.data?.id === id ? o.data : undefined
  const { run } = useAction()
  const text = d && `Porosi nga ${me.business!.name} (#${d.number}):\n` + d.items.map(i => `- ${i.name}: ${qty(i.qty)} ${i.unit}`).join('\n')
  return <><div className="row"><button className="btn" onClick={() => setMake(true)}><Plus />Porosi e re</button></div><Load q={q}><div className="panel flush"><Table rows={q.data ?? []} onRow={r => setId(r.id)} empty="Asnjë porosi ende." cols={[{ h: 'Nr.', c: r => '#' + r.number }, { h: 'Data', c: r => fmtDate(r.createdAt) }, { h: 'Distributori', c: r => r.supplier }, { h: 'Produkte', num: true, hideM: true, c: r => r.items }, { h: 'Vlera', num: true, c: r => money(r.total) }, { h: 'Statusi', c: r => <span className={'pill ' + ST[r.status][0]}>{ST[r.status][1]}</span> }]} /></div></Load>
    {id && <Modal title={d ? `Porosia #${d.number}, ${d.supplier}` : 'Porosia'} onClose={() => setId('')}><Load q={o}>{d && <div className="stack"><Table rows={d.items} id={i => i.productId} cols={[{ h: 'Produkti', c: i => i.name }, { h: 'Sasia', num: true, c: i => `${qty(i.qty)} ${i.unit}` }, { h: 'Çmimi', num: true, c: i => money(i.unitCost) }]} />{d.note && <p className="muted">{d.note}</p>}<div className="actions">{d.status === 'ordered' && <button className="btn danger" onClick={() => run(async () => { await api(`/supply/orders/${id}/cancel`, { method: 'POST' }); toast('Porosia u anulua.'); setId(''); q.reload() })}>Anulo porosinë</button>}<button className="btn" onClick={() => { if (navigator.share) navigator.share({ text }).catch(() => {}); else navigator.clipboard.writeText(text!).then(() => toast('Porosia u kopjua, ngjiteni në mesazh.')) }}>Dërgo tekstin</button>{d.status === 'ordered' && <button className="btn primary" onClick={() => { onReceive({ supplierId: d.supplierId, orderId: d.id, items: d.items }); setId('') }}>Prano mallin</button>}</div></div>}</Load></Modal>}
    {make && <NewOrder suppliers={suppliers} onClose={() => setMake(false)} onDone={() => { setMake(false); q.reload() }} />}</>
}
function NewOrder({ suppliers, onClose, onDone }: { suppliers: Supplier[]; onClose: () => void; onDone: () => void }) {
  const { store } = useSession()
  const products = useApi<Product[]>('/products' + qs({ storeId: store.id }))
  const [sid, setSid] = useState(''), [note, setNote] = useState(''), [items, setItems] = useState<{ p: Product; q: string; c: string }[]>([])
  const cat = useApi<{ catalog: { productId: string; price: number }[] }>(sid ? '/supply/suppliers/' + sid : null), { busy, run } = useAction()
  return <Modal title="Porosi e re" onClose={onClose} wide><Form submit="Ruaj porosinë" busy={busy} onCancel={onClose} onSubmit={() => run(async () => { if (!items.length) throw new Error('Shtoni produkte.'); await api('/supply/orders', { body: { storeId: store.id, supplierId: sid, note: note || null, items: items.map(i => ({ productId: i.p.id, qty: parseNum(i.q), unitCost: parseNum(i.c) ?? 0 })) } }); toast('Porosia u ruajt.'); onDone() })}>
    <Field label="Distributori"><select value={sid} onChange={e => setSid(e.target.value)} required><option value="">Zgjidh…</option>{suppliers.map(s => <option key={s.id} value={s.id}>{s.name}</option>)}</select></Field><Field label="Shënim"><input value={note} onChange={e => setNote(e.target.value)} /></Field>
    <div className="wide stack"><ProductSearch products={products.data ?? []} onPick={p => setItems(x => x.some(i => i.p.id === p.id) ? x : [...x, { p, q: '1', c: n2s(cat.data?.catalog.find(c => c.productId === p.id)?.price ?? p.costPrice ?? 0) }])} /><Table rows={items} id={i => i.p.id} empty="Shtoni produktet." cols={[{ h: 'Produkti', c: i => i.p.name }, { h: 'Stoku', num: true, c: i => qty(i.p.qty) }, { h: 'Sasia', num: true, c: i => <Num label={'Sasia: ' + i.p.name} value={i.q} onChange={q => setItems(x => x.map(y => y === i ? { ...y, q } : y))} /> }, { h: 'Çmimi', num: true, c: i => <Num label={'Çmimi: ' + i.p.name} value={i.c} onChange={c => setItems(x => x.map(y => y === i ? { ...y, c } : y))} /> }, { h: '', c: i => <button type="button" className="btn sm" onClick={() => setItems(x => x.filter(y => y !== i))}>Hiq</button> }]} /></div></Form></Modal>
}
function Suggest({ suppliers, onDone }: { suppliers: Supplier[]; onDone: () => void }) {
  const { store } = useSession()
  const [days, setDays] = useState(14), [ed, setEd] = useState<Record<string, string>>({}), [sid, setSid] = useState('')
  type S = { productId: string; name: string; unit: string; qty: number; perDay: number; minStock: number; unitCost: number; supplierId?: string; supplier?: string; suggested: number }
  const q = useApi<S[]>('/supply/suggestions' + qs({ storeId: store.id, days })), { busy, run } = useAction()
  const groups = groupBy(q.data ?? [], s => s.supplierId ?? '')
  const order = (id: string, list: S[]) => run(async () => { const items = list.map(s => ({ productId: s.productId, qty: parseNum(ed[s.productId] ?? String(s.suggested)) ?? 0, unitCost: s.unitCost })).filter(i => i.qty > 0); if (!id) throw new Error('Zgjidhni distributorin.'); if (!items.length) throw new Error('Asnjë sasi për porosi.'); await api('/supply/orders', { body: { storeId: store.id, supplierId: id, items } }); toast('Porosia u krijua.'); onDone() })
  return <><div className="row"><span>Stoku duhet të mjaftojë për</span><select style={{ width: 130 }} aria-label="Ditët" value={days} onChange={e => setDays(+e.target.value)}>{[7, 14, 21, 30].map(d => <option key={d} value={d}>{d} ditë</option>)}</select><span className="muted small">Sipas shitjes mesatare të 4 javëve të fundit.</span></div>
    <Load q={q}>{!groups.size && <div className="panel empty">Për momentin nuk ka nevojë për porosi.</div>}{[...groups].map(([id, list]) => <div key={id} className="panel flush"><header><h2>{list[0].supplier ?? 'Pa distributor'}</h2>{!id && <select style={{ width: 180 }} aria-label="Distributori" value={sid} onChange={e => setSid(e.target.value)}><option value="">Zgjidh…</option>{suppliers.map(s => <option key={s.id} value={s.id}>{s.name}</option>)}</select>}<button className="btn sm primary" disabled={busy} onClick={() => order(id || sid, list)}>Krijo porosi</button></header>
      <Table rows={list} id={s => s.productId} cols={[{ h: 'Produkti', c: s => s.name }, { h: 'Stoku', num: true, c: s => <span className={s.qty <= 0 ? 'neg' : ''}>{qty(s.qty)}</span> }, { h: 'Në ditë', num: true, hideM: true, c: s => qty(Math.round(s.perDay * 10) / 10) }, { h: 'Porosit', num: true, c: s => <Num label={'Porosit: ' + s.name} value={ed[s.productId] ?? String(s.suggested)} onChange={v => setEd({ ...ed, [s.productId]: v })} /> }, { h: 'Çmimi', num: true, hideM: true, c: s => money(s.unitCost) }]} /></div>)}</Load></>
}
function Suppliers({ q }: { q: ReturnType<typeof useApi<Supplier[]>> }) {
  const { can } = useSession()
  const [edit, setEdit] = useState<Supplier | 'new' | null>(null), [id, setId] = useState('')
  const list = q.data ?? []
  return <><div className="stats"><Stat label="Borxhi gjithsej" value={money(list.reduce((a, s) => a + s.debt, 0))} /><Stat label="Me vonesë" value={money(list.reduce((a, s) => a + s.overdue, 0))} cls={list.some(s => s.overdue > 0) ? 'neg' : ''} /><Stat label="Distributorë" value={list.length} /></div>{can('supply.manage') && <div className="row"><button className="btn" onClick={() => setEdit('new')}><Plus />Distributor i ri</button></div>}
    <Load q={q}><div className="panel flush"><Table rows={list} onRow={s => setId(s.id)} empty="Asnjë distributor ende." cols={[{ h: 'Distributori', c: s => <>{s.name}<div className="muted small">{[s.contact, s.phone].filter(Boolean).join(', ')}</div></> }, { h: 'Blerja e fundit', hideM: true, c: s => fmtDate(s.lastPurchase) }, { h: 'Me vonesë', num: true, hideM: true, c: s => s.overdue > 0 ? <span className="neg">{money(s.overdue)}</span> : '—' }, { h: 'Borxhi', num: true, c: s => <b>{money(s.debt)}</b> }]} /></div></Load>
    {id && <SupplierModal s={list.find(x => x.id === id)!} onEdit={s => { setId(''); setEdit(s) }} onClose={() => setId('')} reload={q.reload} />}{edit && <SupplierForm s={edit === 'new' ? undefined : edit} onClose={() => setEdit(null)} onDone={() => { setEdit(null); q.reload() }} />}</>
}
function SupplierForm({ s, onClose, onDone }: { s?: Supplier; onClose: () => void; onDone: () => void }) {
  const [f, setF] = useState({ name: s?.name ?? '', contact: s?.contact ?? '', phone: s?.phone ?? '', email: s?.email ?? '', taxNumber: s?.taxNumber ?? '', address: s?.address ?? '', note: s?.note ?? '' }), [del, setDel] = useState(false), { busy, run } = useAction()
  const inp = (k: keyof typeof f, label: string, wide = false) => <Field label={label} wide={wide}><input value={f[k]} onChange={e => setF({ ...f, [k]: e.target.value })} required={k === 'name'} /></Field>
  return <Modal title={s ? s.name : 'Distributor i ri'} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/supply/suppliers' + (s ? '/' + s.id : ''), { method: s ? 'PUT' : 'POST', body: f }); toast('U ruajt.'); onDone() })} extra={s && <button type="button" className="btn danger" style={{ marginRight: 'auto' }} onClick={() => setDel(true)}>Fshi</button>}>{inp('name', 'Emri', true)}{inp('contact', 'Personi kontaktues')}{inp('phone', 'Telefoni')}{inp('email', 'Email')}{inp('taxNumber', 'Nr. fiskal (NUI)')}{inp('address', 'Adresa', true)}{inp('note', 'Shënim', true)}</Form>
    {del && s && <Ask title={`Fshi «${s.name}»`} danger="Historia e blerjeve ruhet." submit="Fshi" onClose={() => setDel(false)} onOk={async () => { await api('/supply/suppliers/' + s.id, { method: 'DELETE' }); onDone() }} />}</Modal>
}
function SupplierModal({ s, onClose, onEdit, reload }: { s: Supplier; onClose: () => void; onEdit: (s: Supplier) => void; reload: () => void }) {
  const { can } = useSession()
  const q = useApi<{ catalog: { productId: string; name: string; unit: string; price: number; updatedAt: string }[]; purchases: Purchase[]; payments: { id: string; amount: number; method: string; note?: string; paidAt: string; userName: string }[] }>('/supply/suppliers/' + s.id)
  const [tab, setTab] = useState<'inv' | 'pay' | 'cat'>('inv'), [pay, setPay] = useState<Purchase | 'any' | null>(null), [price, setPrice] = useState<{ id: string; name: string; v: string } | null>(null)
  const products = useApi<Product[]>(tab === 'cat' && can('supply.manage') ? '/products' : null), { busy, run } = useAction()
  return <Modal title={s.name} onClose={onClose} wide><div className="stack"><div className="row"><span>Borxhi <b>{money(s.debt)}</b></span><span className="right" />{can('supply.manage') && <button className="btn" onClick={() => onEdit(s)}>Ndrysho të dhënat</button>}{can('supply.pay') && s.debt > 0 && <button className="btn primary" onClick={() => setPay('any')}>Regjistro pagesë</button>}</div><Tabs value={tab} onChange={setTab} items={[['inv', 'Faturat'], ['pay', 'Pagesat'], ['cat', 'Katalogu']]} />
    <Load q={q}>{q.data && <>{tab === 'inv' && <Table rows={q.data.purchases} empty="Asnjë faturë." cols={[{ h: 'Data', c: p => fmtDate(p.invoiceDate) }, { h: 'Fatura', c: p => p.invoiceNumber || '#' + p.number }, { h: 'Afati', hideM: true, c: p => fmtDate(p.dueDate) }, { h: 'Totali', num: true, c: p => money(p.total) }, { h: 'Statusi', c: p => <PayState r={p} /> }, { h: '', c: p => p.paid < p.total && can('supply.pay') ? <button className="btn sm" onClick={() => setPay(p)}>Paguaj</button> : null }]} />}
      {tab === 'pay' && <Table rows={q.data.payments} empty="Asnjë pagesë." cols={[{ h: 'Koha', c: p => fmtTime(p.paidAt) }, { h: 'Mënyra', c: p => METHODS[p.method] }, { h: 'Shënim', hideM: true, c: p => p.note ?? '—' }, { h: 'Kush', hideM: true, c: p => p.userName }, { h: 'Shuma', num: true, c: p => money(p.amount) }]} />}
      {tab === 'cat' && <>{can('supply.manage') && <ProductSearch products={products.data ?? []} onPick={p => setPrice({ id: p.id, name: p.name, v: n2s(p.costPrice ?? 0) })} />}<Table rows={q.data.catalog} id={c => c.productId} empty="Katalogu plotësohet vetë gjatë pranimeve, ose shtoni produktet këtu." onRow={can('supply.manage') ? c => setPrice({ id: c.productId, name: c.name, v: n2s(c.price) }) : undefined} cols={[{ h: 'Produkti', c: c => c.name }, { h: 'Përditësuar', hideM: true, c: c => fmtDate(c.updatedAt) }, { h: 'Çmimi', num: true, c: c => money(c.price) }]} /></>}</>}</Load></div>
    {price && <Modal title={price.name} onClose={() => setPrice(null)}><Form busy={busy} onCancel={() => setPrice(null)} onSubmit={() => run(async () => { await api(`/supply/suppliers/${s.id}/catalog`, { method: 'PUT', body: { productId: price.id, price: parseNum(price.v) } }); setPrice(null); q.reload() })} extra={<button type="button" className="btn danger" style={{ marginRight: 'auto' }} onClick={() => run(async () => { await api(`/supply/suppliers/${s.id}/catalog/${price.id}`, { method: 'DELETE' }); setPrice(null); q.reload() })}>Hiq nga katalogu</button>}><Field label={`Çmimi nga ${s.name}`} wide><Num value={price.v} onChange={v => setPrice({ ...price, v })} autoFocus required /></Field></Form></Modal>}
    {pay && <PaySupplier s={s} p={pay === 'any' ? undefined : pay} onClose={() => setPay(null)} onDone={() => { setPay(null); q.reload(); reload() }} />}</Modal>
}
function PaySupplier({ s, p, onClose, onDone }: { s: Supplier; p?: Purchase; onClose: () => void; onDone: () => void }) {
  const { store } = useSession()
  const [id] = useState(() => crypto.randomUUID()), [f, setF] = useState({ amount: n2s(p ? euro(cents(p.total) - cents(p.paid)) : s.debt), method: 'cash', reg: '', note: '' }), tills = useTills(store.id), { busy, run } = useAction()
  return <Modal title={p ? `Paguaj faturën ${p.invoiceNumber || '#' + p.number}` : `Pagesë për ${s.name}`} onClose={onClose}><Form submit="Regjistro pagesën" busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/supply/payments', { body: { id, supplierId: s.id, purchaseId: p?.id, storeId: store.id, amount: parseNum(f.amount), method: f.method, registerId: f.method === 'till' ? f.reg : null, note: f.note || null } }); toast('Pagesa u regjistrua.'); onDone() })}>
    <Field label="Shuma" hint={p ? undefined : 'Mbulon faturat më të vjetra me radhë'}><Num value={f.amount} onChange={amount => setF({ ...f, amount })} required autoFocus /></Field><Field label="Mënyra"><PayMethod value={f.method} onChange={method => setF({ ...f, method })} /></Field>{f.method === 'till' && <TillSelect tills={tills} value={f.reg} onChange={reg => setF(x => ({ ...x, reg }))} />}<Field label="Shënim" wide><input value={f.note} onChange={e => setF({ ...f, note: e.target.value })} /></Field></Form></Modal>
}
