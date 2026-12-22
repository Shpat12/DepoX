import { useState } from 'react'
import { Plus } from 'lucide-react'
import { api } from '../lib/api'
import { money, parseNum } from '../lib/money'
import { useSession } from '../session'
import { Ask, Diff, Field, fmtDate, fmtTime, Form, Load, Modal, Num, Stat, Table, toast, useAction, useApi } from '../ui'
import { TillSelect, useTills } from './Sales'

interface C { id: string; name: string; phone?: string; note?: string; creditLimit?: number | null; balance: number; lastPayment?: string }
const T: Record<string, string> = { sale: 'Shitje me borxh', void: 'Anulim', return: 'Kthim malli', payment: 'Pagesë', opening: 'Borxh i mëparshëm' }

export default function Customers() {
  const q = useApi<C[]>('/customers')
  const [text, setText] = useState(''), [edit, setEdit] = useState<C | 'new' | null>(null), [id, setId] = useState('')
  const rows = (q.data ?? []).filter(c => !text || c.name.toLowerCase().includes(text.toLowerCase()) || c.phone?.includes(text))
  return <div className="stack"><div className="head"><h1>Klientët dhe borxhet</h1><button className="btn primary" onClick={() => setEdit('new')}><Plus />Klient i ri</button></div>
    <div className="stats"><Stat label="Na kanë borxh" value={money((q.data ?? []).reduce((a, c) => a + c.balance, 0))} /><Stat label="Klientë me borxh" value={(q.data ?? []).filter(c => c.balance > 0).length} /></div><input placeholder="Emri ose telefoni" aria-label="Kërko klient" value={text} onChange={e => setText(e.target.value)} />
    <Load q={q}><div className="panel flush"><Table rows={rows} onRow={c => setId(c.id)} empty="Asnjë klient. Shtoni klientët që blejnë me borxh." cols={[{ h: 'Klienti', c: c => <>{c.name}<div className="muted small">{c.phone}</div></> }, { h: 'Pagesa e fundit', hideM: true, c: c => fmtDate(c.lastPayment) }, { h: 'Limiti', num: true, hideM: true, c: c => c.creditLimit == null ? 'Pa limit' : money(c.creditLimit) }, { h: 'Borxhi', num: true, c: c => <b className={c.creditLimit != null && c.balance > c.creditLimit ? 'neg' : ''}>{money(c.balance)}</b> }]} /></div></Load>
    {edit && <Edit c={edit === 'new' ? undefined : edit} onClose={() => setEdit(null)} onDone={() => { setEdit(null); q.reload() }} />}{id && <Detail id={id} onEdit={() => { setEdit(q.data!.find(c => c.id === id)!); setId('') }} onClose={() => { setId(''); q.reload() }} />}</div>
}
function Edit({ c, onClose, onDone }: { c?: C; onClose: () => void; onDone: () => void }) {
  const [f, setF] = useState({ name: c?.name ?? '', phone: c?.phone ?? '', note: c?.note ?? '', limit: c?.creditLimit == null ? '' : String(c.creditLimit), debt: '' }), [del, setDel] = useState(false), { busy, run } = useAction()
  return <Modal title={c ? c.name : 'Klient i ri'} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/customers' + (c ? '/' + c.id : ''), { method: c ? 'PUT' : 'POST', body: { name: f.name, phone: f.phone || null, note: f.note || null, creditLimit: parseNum(f.limit), openingDebt: c ? null : parseNum(f.debt) } }); toast('U ruajt.'); onDone() })} extra={c && <button type="button" className="btn danger" style={{ marginRight: 'auto' }} onClick={() => setDel(true)}>Fshi</button>}>
    <Field label="Emri" wide><input value={f.name} onChange={e => setF({ ...f, name: e.target.value })} required autoFocus /></Field><Field label="Telefoni"><input type="tel" value={f.phone} onChange={e => setF({ ...f, phone: e.target.value })} /></Field><Field label="Limiti i borxhit" hint="Bosh = pa limit"><Num value={f.limit} onChange={limit => setF({ ...f, limit })} /></Field>{!c && <Field label="Borxhi nga fletorja e vjetër" hint="Nëse ka" wide><Num value={f.debt} onChange={debt => setF({ ...f, debt })} placeholder="0,00" /></Field>}<Field label="Shënim" wide><input value={f.note} onChange={e => setF({ ...f, note: e.target.value })} /></Field></Form>
    {del && c && <Ask title={`Fshi «${c.name}»`} danger="Klienti hiqet nga lista, historia ruhet." submit="Fshi" onClose={() => setDel(false)} onOk={async () => { await api('/customers/' + c.id, { method: 'DELETE' }); onDone() }} />}</Modal>
}
function Detail({ id, onClose, onEdit }: { id: string; onClose: () => void; onEdit: () => void }) {
  const { store } = useSession()
  const q = useApi<C & { ledger: { id: number; type: string; amount: number; method?: string; note?: string; createdAt: string; userName: string }[] }>('/customers/' + id)
  const [pay, setPay] = useState(false)
  const c = q.data
  return <Modal title={c?.name ?? 'Klienti'} onClose={onClose} wide><Load q={q}>{c && <div className="stack"><div className="row"><span>Borxhi <b style={{ fontSize: 22 }}>{money(c.balance)}</b></span><span className="right" /><button className="btn" onClick={onEdit}>Ndrysho</button>{c.balance > 0 && <button className="btn primary" onClick={() => setPay(true)}>Prano pagesë</button>}</div>
    <Table rows={c.ledger} id={l => String(l.id)} empty="Asnjë veprim." cols={[{ h: 'Koha', c: l => fmtTime(l.createdAt) }, { h: 'Veprimi', c: l => <>{T[l.type]}<div className="muted small">{l.note}</div></> }, { h: 'Kush', hideM: true, c: l => l.userName }, { h: 'Shuma', num: true, c: l => <Diff v={l.amount} /> }]} />{pay && <Pay c={c} storeId={store.id} onClose={() => setPay(false)} onDone={() => { setPay(false); q.reload() }} />}</div>}</Load></Modal>
}
function Pay({ c, storeId, onClose, onDone }: { c: C; storeId: string; onClose: () => void; onDone: () => void }) {
  const [id] = useState(() => crypto.randomUUID()), [f, setF] = useState({ amount: String(c.balance).replace('.', ','), method: 'till', reg: '' }), tills = useTills(storeId), { busy, run } = useAction()
  return <Modal title={`Pagesë nga ${c.name}`} onClose={onClose}><Form submit="Regjistro pagesën" busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api(`/customers/${c.id}/payments`, { body: { id, amount: parseNum(f.amount), method: f.method, registerId: f.method === 'till' ? f.reg : null } }); toast('Pagesa u regjistrua.'); onDone() })}><Field label="Shuma"><Num value={f.amount} onChange={amount => setF({ ...f, amount })} required autoFocus /></Field><Field label="Mënyra"><select value={f.method} onChange={e => setF({ ...f, method: e.target.value })}><option value="till">Cash në arkë</option><option value="card">Kartelë</option><option value="bank">Bankë</option></select></Field>{f.method === 'till' && <TillSelect tills={tills} value={f.reg} onChange={reg => setF(x => ({ ...x, reg }))} />}</Form></Modal>
}
