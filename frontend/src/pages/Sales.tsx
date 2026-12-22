import { useDeferredValue, useEffect, useState } from 'react'
import { Printer } from 'lucide-react'
import { api, qs } from '../lib/api'
import { money, parseNum, qty } from '../lib/money'
import { printReceipt } from '../lib/print'
import { METHODS } from '../lib/types'
import { useSession } from '../session'
import { Ask, Field, fmtTime, Form, Load, Modal, Num, PeriodPicker, Table, today, toast, useAction, useApi, type Period } from '../ui'

interface Row { id: string; number: number; soldAt: string; total: number; discount: number; status: string; offline: boolean; store: string; userName: string; customer?: string; methods?: string; items: number; returned: number }
interface Item { id: string; name: string; unit: string; qty: number; unitPrice: number; discount: number; total: number; vatRate: number; returnedQty: number }
interface Detail extends Row { storeId: string; register: string; tendered?: number; customerId?: string; voidedByName?: string; voidedAt?: string; voidReason?: string; shiftClosedAt?: string; items: never; payments: { method: string; amount: number }[]; returns: { id: string; createdAt: string; total: number; method: string; reason: string; restock: boolean; userName: string }[] }
type Full = Omit<Detail, 'items'> & { items: Item[] }

export const Status = ({ r }: { r: { status: string; returned: number; total: number } }) => r.status === 'voided' ? <span className="pill bad">Anuluar</span> : r.returned > 0 ? <span className="pill warn">{r.returned >= r.total ? 'Kthyer' : 'Kthyer pjesërisht'}</span> : <span className="pill good">Në rregull</span>

export default function Sales() {
  const { storeId, stores, can } = useSession()
  const [p, setP] = useState<Period>({ from: today(), to: today() })
  const [f, setF] = useState({ q: '', status: '', method: '', userId: '' })
  const [page, setPage] = useState(0)
  const [id, setId] = useState('')
  const text = useDeferredValue(f.q)
  useEffect(() => setPage(0), [p, f, storeId])
  const q = useApi<{ totals: { count: number; total: number }; rows: Row[] }>('/sales' + qs({ storeId, ...p, ...f, q: text, page }))
  const names = useApi<{ id: string; name: string }[]>(can('sales.view') ? '/staff/names' : null)
  return <div className="stack"><div className="head"><h1>Historia e shitjeve</h1>{q.data && <span className="muted">{q.data.totals.count} shitje, {money(q.data.totals.total)}</span>}</div><PeriodPicker value={p} onChange={setP} />
    <div className="row"><input style={{ flex: '1 1 200px' }} placeholder="Nr. i shitjes ose produkti" aria-label="Kërko" value={f.q} onChange={e => setF({ ...f, q: e.target.value })} />
      <select style={{ flex: '1 1 140px' }} aria-label="Statusi" value={f.status} onChange={e => setF({ ...f, status: e.target.value })}><option value="">Çdo status</option><option value="completed">Të kryera</option><option value="voided">Të anuluara</option><option value="returned">Me kthime</option></select>
      <select style={{ flex: '1 1 140px' }} aria-label="Pagesa" value={f.method} onChange={e => setF({ ...f, method: e.target.value })}><option value="">Çdo pagesë</option><option value="cash">Cash</option><option value="card">Kartelë</option><option value="credit">Borxh</option></select>
      {names.data && <select style={{ flex: '1 1 150px' }} aria-label="Punëtori" value={f.userId} onChange={e => setF({ ...f, userId: e.target.value })}><option value="">Çdo punëtor</option>{names.data.map(n => <option key={n.id} value={n.id}>{n.name}</option>)}</select>}</div>
    <Load q={q}><div className="panel flush"><Table rows={q.data?.rows ?? []} onRow={r => setId(r.id)} cls={r => r.status === 'voided' ? 'void' : ''} empty="Asnjë shitje për këto filtra." cols={[
      { h: 'Nr.', c: r => '#' + r.number }, { h: 'Koha', c: r => fmtTime(r.soldAt) }, { h: 'Punëtori', hideM: true, c: r => r.userName + (stores.length > 1 && !storeId ? ' · ' + r.store : '') },
      { h: 'Pagesa', hideM: true, c: r => (r.methods ?? '').split(',').filter(Boolean).map(m => METHODS[m]).join(' + ') + (r.customer ? ` (${r.customer})` : '') }, { h: 'Statusi', c: r => <><Status r={r} />{r.offline && <span className="pill" style={{ marginLeft: 5 }}>Offline</span>}</> }, { h: 'Totali', num: true, c: r => money(r.total) }]} /></div>
      {(page > 0 || (q.data?.rows.length ?? 0) === 100) && <div className="row"><button className="btn" disabled={!page} onClick={() => setPage(page - 1)}>Më të reja</button><button className="btn" disabled={(q.data?.rows.length ?? 0) < 100} onClick={() => setPage(page + 1)}>Më të vjetra</button></div>}</Load>
    {id && <SaleModal id={id} onClose={() => setId('')} onChange={q.reload} />}</div>
}

function SaleModal({ id, onClose, onChange }: { id: string; onClose: () => void; onChange: () => void }) {
  const { me, can, stores } = useSession()
  const q = useApi<Full>('/sales/' + id)
  const [act, setAct] = useState<'' | 'void' | 'return'>('')
  const s = q.data
  const done = () => { setAct(''); q.reload(); onChange() }
  return <Modal title={s ? `Shitja #${s.number}` : 'Shitja'} onClose={onClose} wide><Load q={q}>{s && <div className="stack">
    <p className="muted">{fmtTime(s.soldAt)}, {s.userName}, {s.store}, {s.register}{s.customer && `, klienti ${s.customer}`}{s.offline && ', kryer pa internet'}</p>
    {s.status === 'voided' && <div className="note bad">Anuluar nga {s.voidedByName} më {fmtTime(s.voidedAt)}: {s.voidReason}</div>}
    <Table rows={s.items} cols={[{ h: 'Produkti', c: i => <>{i.name}{i.returnedQty > 0 && <div className="small neg">Kthyer {qty(i.returnedQty)}</div>}</> }, { h: 'Sasia', num: true, c: i => `${qty(i.qty)} ${i.unit}` }, { h: 'Çmimi', num: true, hideM: true, c: i => money(i.unitPrice) }, { h: 'Zbritja', num: true, hideM: true, c: i => i.discount ? money(i.discount) : '—' }, { h: 'Totali', num: true, c: i => money(i.total) }]} />
    <div className="pl">{s.discount > 0 && <div><span>Zbritje gjithsej</span><span>{money(s.discount)}</span></div>}{s.payments.map(p => <div key={p.method}><span>{METHODS[p.method]}</span><span>{money(p.amount)}</span></div>)}<div className="f"><span>Totali</span><span>{money(s.total)}</span></div></div>
    {s.returns.length > 0 && <ul className="list">{s.returns.map(r => <li key={r.id}><span className="grow">Kthim: {r.reason}<div className="muted small">{fmtTime(r.createdAt)}, {r.userName}, {METHODS[r.method]}{!r.restock && ', malli nuk u fut në stok'}</div></span><span className="num neg">−{money(r.total)}</span></li>)}</ul>}
    <div className="actions">{s.status === 'completed' && can('sales.void') && !s.shiftClosedAt && !s.returns.length && <button className="btn danger" onClick={() => setAct('void')}>Anulo shitjen</button>}
      {s.status === 'completed' && can('sales.refund') && s.items.some(i => i.returnedQty < i.qty) && <button className="btn" onClick={() => setAct('return')}>Kthim malli</button>}
      <button className="btn" onClick={() => printReceipt({ ...s, cashier: s.userName }, me.business!, stores.find(x => x.id === s.storeId))}><Printer />Printo</button></div>
    {act === 'void' && <Ask title={`Anulo shitjen #${s.number}`} danger="Malli kthehet në stok dhe paratë dalin nga arka." label="Arsyeja" submit="Anulo shitjen" onClose={() => setAct('')} onOk={async reason => { await api(`/sales/${id}/void`, { body: { reason } }); toast('Shitja u anulua.'); done() }} />}
    {act === 'return' && <ReturnModal s={s} onClose={() => setAct('')} onDone={done} />}</div>}</Load></Modal>
}
export interface OpenReg { id: string; name: string; storeId: string; store: string }
export function useTills(storeId?: string) {
  const q = useApi<OpenReg[]>('/settings/open-registers')
  return (q.data ?? []).filter(r => !storeId || r.storeId === storeId)
}
export function TillSelect({ tills, value, onChange }: { tills: OpenReg[]; value: string; onChange: (v: string) => void }) {
  const first = tills[0]?.id
  useEffect(() => { if (first && !tills.some(t => t.id === value)) onChange(first) }, [first])
  if (!tills.length) return <div className="note wide">Asnjë arkë nuk është e hapur në këtë pikë.</div>
  return <Field label="Nga cila arkë"><select value={value} onChange={e => onChange(e.target.value)}>{tills.map(t => <option key={t.id} value={t.id}>{t.name} · {t.store}</option>)}</select></Field>
}
function ReturnModal({ s, onClose, onDone }: { s: Full; onClose: () => void; onDone: () => void }) {
  const [q, setQ] = useState<Record<string, string>>({})
  const [f, setF] = useState({ reason: '', method: s.payments.some(p => p.method === 'credit') ? 'credit' : 'cash', restock: true, reg: '' })
  const [rid] = useState(() => crypto.randomUUID())
  const tills = useTills(s.storeId)
  const { busy, run } = useAction()
  const items = s.items.map(i => ({ i, n: parseNum(q[i.id]) ?? 0 })).filter(x => x.n > 0)
  const total = items.reduce((a, { i, n }) => a + Math.round((i.total * n / i.qty) * 100) / 100, 0)
  return <Modal title={`Kthim nga shitja #${s.number}`} onClose={onClose}><Form submit={`Kthe ${money(total)}`} busy={busy} onCancel={onClose} onSubmit={() => run(async () => {
    if (!items.length) throw new Error('Shkruani sasinë e kthyer.')
    const r = await api<{ total: number }>(`/sales/${s.id}/return`, { body: { id: rid, registerId: f.method === 'cash' ? f.reg : null, reason: f.reason, method: f.method, restock: f.restock, items: items.map(({ i, n }) => ({ saleItemId: i.id, qty: n })) } })
    toast(`Kthimi u regjistrua: ${money(r.total)}`); onDone()
  })}>
    <div className="wide"><Table rows={s.items.filter(i => i.returnedQty < i.qty)} cols={[{ h: 'Produkti', c: i => <>{i.name}<div className="muted small">deri në {qty(i.qty - i.returnedQty)} {i.unit}</div></> }, { h: 'Kthehet', num: true, c: i => <div className="row" style={{ flexWrap: 'nowrap', justifyContent: 'flex-end' }}><button type="button" className="btn sm" onClick={() => setQ({ ...q, [i.id]: String(Math.round((i.qty - i.returnedQty) * 1000) / 1000) })}>Krejt</button><Num label={'Sasia: ' + i.name} value={q[i.id] ?? ''} onChange={v => setQ({ ...q, [i.id]: v })} placeholder="0" /></div> }]} /></div>
    <Field label="Paratë kthehen"><select value={f.method} onChange={e => setF({ ...f, method: e.target.value })}><option value="cash">Cash nga arka</option><option value="card">Në kartelë</option>{s.customerId && <option value="credit">Zbritet nga borxhi</option>}</select></Field>
    {f.method === 'cash' && <TillSelect tills={tills} value={f.reg} onChange={reg => setF(x => ({ ...x, reg }))} />}<Field label="Arsyeja" wide><input value={f.reason} onChange={e => setF({ ...f, reason: e.target.value })} required /></Field>
    <label className="check wide"><input type="checkbox" checked={f.restock} onChange={e => setF({ ...f, restock: e.target.checked })} />Malli është i mirë dhe kthehet në stok</label></Form></Modal>
}
