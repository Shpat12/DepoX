import { useState } from 'react'
import { Plus } from 'lucide-react'
import { api, qs } from '../lib/api'
import { money, parseNum } from '../lib/money'
import { METHODS } from '../lib/types'
import { useSession } from '../session'
import { Ask, Field, fmtDate, Form, Load, Modal, Num, PeriodPicker, Stat, Table, today, toast, useAction, useApi, type Period } from '../ui'
import { TillSelect, useTills } from './Sales'
import { PayMethod } from './Supply'

interface F { revenue: number; vat: number; netRevenue: number; cost: number; profit: number; expenses: { category: string; amount: number }[]; expensesTotal: number; losses: number; netProfit: number; purchases: { total: number; count: number }; stockValue: { cost: number; retail: number }; supplierDebt: number; customerDebt: number }
interface E { id: string; category: string; amount: number; method: string; spentOn: string; note?: string; store: string; userName: string }
const CATS = ['Qiraja', 'Rryma', 'Uji', 'Internet/Telefon', 'Pagat', 'Transporti', 'Mirëmbajtja', 'Tatime', 'Tjetër']

export default function Finance() {
  const { storeId, can } = useSession()
  const [p, setP] = useState<Period>({ from: today().slice(0, 8) + '01', to: today() }), [add, setAdd] = useState(false), [del, setDel] = useState<E | null>(null)
  const f = useApi<F>(can('reports.view') && can('products.cost') ? '/reports/finance' + qs({ storeId, ...p }) : null), e = useApi<E[]>(can('expenses.manage') ? '/expenses' + qs({ storeId, ...p }) : null)
  const d = f.data
  return <div className="stack"><div className="head"><h1>Financat</h1>{can('expenses.manage') && <button className="btn primary" onClick={() => setAdd(true)}><Plus />Shpenzim i ri</button>}</div><PeriodPicker value={p} onChange={setP} />
    {can('reports.view') && can('products.cost') && <Load q={f}>{d && <><div className="cols"><div className="panel"><header><h2>Pasqyra e fitimit</h2></header><div className="pl">
      <div><span>Shitjet (pa kthimet)</span><span>{money(d.revenue)}</span></div><div><span>TVSH e përfshirë</span><span>−{money(d.vat)}</span></div><div><span>Kosto e mallit të shitur (pa TVSH)</span><span>−{money(d.cost)}</span></div><div className="t"><span>Fitimi bruto</span><span>{money(d.profit)}</span></div>
      {d.expenses.map(x => <div key={x.category}><span>{x.category}</span><span>−{money(x.amount)}</span></div>)}{d.losses !== 0 && <div><span>Humbje malli (dëmtime, inventar)</span><span>{d.losses > 0 ? '−' : '+'}{money(Math.abs(d.losses))}</span></div>}<div className="f"><span>Fitimi neto</span><span className={d.netProfit < 0 ? 'neg' : 'plus'}>{money(d.netProfit)}</span></div></div></div>
      <div className="stack"><div className="stats"><Stat label="Furnizime në periudhë" value={money(d.purchases.total)} sub={`${d.purchases.count} pranime`} /><Stat label="Vlera e stokut (blerje)" value={money(d.stockValue.cost)} sub={`Me çmim shitjeje ${money(d.stockValue.retail)}`} /><Stat label="U detyrohemi distributorëve" value={money(d.supplierDebt)} /><Stat label="Na detyrohen klientët" value={money(d.customerDebt)} /></div><p className="muted small">Furnizimet nuk zbriten nga fitimi: malli bëhet kosto kur shitet. Pasqyra shërben për drejtimin e marketit dhe nuk zëvendëson deklarimin tatimor.</p></div></div></>}</Load>}
    {can('expenses.manage') && <Load q={e}><div className="panel flush"><header><h2>Shpenzimet</h2></header><Table rows={e.data ?? []} empty="Asnjë shpenzim në këtë periudhë." cols={[{ h: 'Data', c: x => fmtDate(x.spentOn) }, { h: 'Lloji', c: x => <>{x.category}<div className="muted small">{x.note}</div></> }, { h: 'Pagesa', hideM: true, c: x => METHODS[x.method] }, { h: 'Kush', hideM: true, c: x => x.userName }, { h: 'Shuma', num: true, c: x => money(x.amount) }, { h: '', num: true, c: x => <button className="btn sm danger" onClick={() => setDel(x)}>Fshi</button> }]} /></div></Load>}
    {add && <Add onClose={() => setAdd(false)} onDone={() => { setAdd(false); e.reload(); f.reload() }} />}{del && <Ask title="Fshi shpenzimin" danger={`${del.category}, ${money(del.amount)}. Fshirja mbetet e shënuar në historinë e aktiviteteve.`} submit="Fshi" onClose={() => setDel(null)} onOk={async () => { await api('/expenses/' + del.id, { method: 'DELETE' }); e.reload(); f.reload() }} />}</div>
}
function Add({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const { store } = useSession()
  const [id] = useState(() => crypto.randomUUID()), [f, setF] = useState({ category: '', amount: '', method: 'cash', reg: '', spentOn: today(), note: '' }), tills = useTills(store.id), { busy, run } = useAction()
  return <Modal title={`Shpenzim i ri, ${store.name}`} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/expenses', { body: { id, storeId: store.id, category: f.category, amount: parseNum(f.amount), method: f.method, registerId: f.method === 'till' ? f.reg : null, spentOn: f.spentOn, note: f.note || null } }); toast('Shpenzimi u regjistrua.'); onDone() })}>
    <Field label="Lloji"><input list="cats" value={f.category} onChange={e => setF({ ...f, category: e.target.value })} required autoFocus /><datalist id="cats">{CATS.map(c => <option key={c}>{c}</option>)}</datalist></Field><Field label="Shuma"><Num value={f.amount} onChange={amount => setF({ ...f, amount })} required placeholder="0,00" /></Field><Field label="Paguar me"><PayMethod value={f.method} onChange={method => setF({ ...f, method })} /></Field>{f.method === 'till' ? <TillSelect tills={tills} value={f.reg} onChange={reg => setF(x => ({ ...x, reg }))} /> : <Field label="Data"><input type="date" value={f.spentOn} onChange={e => setF({ ...f, spentOn: e.target.value })} required /></Field>}<Field label="Shënim" wide><input value={f.note} onChange={e => setF({ ...f, note: e.target.value })} /></Field></Form></Modal>
}
