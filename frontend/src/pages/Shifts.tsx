import { useState } from 'react'
import { Printer } from 'lucide-react'
import { api, qs } from '../lib/api'
import { money, parseNum, qty } from '../lib/money'
import { printHtml, RECEIPT_CSS } from '../lib/print'
import { METHODS } from '../lib/types'
import { useSession } from '../session'
import { Diff, Field, fmtDate, fmtTime, Form, Load, Modal, Num, PeriodPicker, Stat, Table, Tabs, today, toast, useAction, useApi, type Period } from '../ui'

interface Shift { id: string; register: string; store: string; openedAt: string; closedAt?: string; openedBy: string; closedBy?: string; openingFloat: number; expectedCash?: number; countedCash?: number; difference?: number; sales?: number }
interface Detail extends Shift {
  openedByName: string; closedByName?: string; blind?: boolean; note?: string; movements: { type: string; amount: number; note?: string; createdAt: string; userName: string }[]
  payments?: { method: string; amount: number }[]; totals?: { sales: number; total: number; discount: number; vat: number; voids: number; voided: number; returns: number; returned: number }; cashiers?: { name: string; sales: number; total: number }[]
}
const MOVES: Record<string, string> = { in: 'Depozitë', out: 'Tërheqje', expense: 'Shpenzim', refund: 'Kthim malli', customer_payment: 'Pagesë borxhi', supplier_payment: 'Pagesë distributori' }

export function CloseShift({ shiftId, before, onClose }: { shiftId: string; before?: () => Promise<void>; onClose: (closed: boolean) => void }) {
  const [v, set] = useState(''), [note, setNote] = useState('')
  const [done, setDone] = useState<Detail | null>(null)
  const { busy, run } = useAction()
  if (done) return <Modal title="Arka u mbyll" onClose={() => onClose(true)}><div className="stack"><ShiftReport d={done} /><div className="actions"><button className="btn" onClick={() => printShift(done)}><Printer />Printo raportin</button><button className="btn primary" onClick={() => onClose(true)}>Mbaro</button></div></div></Modal>
  return <Modal title="Mbyll arkën" onClose={() => onClose(false)}><Form submit="Mbyll arkën" busy={busy} onCancel={() => onClose(false)} onSubmit={() => run(async () => { const n = parseNum(v); if (n == null) throw new Error('Shkruani shumën e numëruar.'); await before?.(); setDone(await api<Detail>(`/shifts/${shiftId}/close`, { body: { countedCash: n, note: note || null } })) })}>
    <Field label="Sa para ka realisht në sirtar?" hint="Numëroni të gjitha paratë, edhe kusurin e mëngjesit. Diferenca llogaritet pas mbylljes." wide><Num value={v} onChange={set} className="cash-in" autoFocus required placeholder="0,00" /></Field><Field label="Shënim (opsional)" wide><input value={note} onChange={e => setNote(e.target.value)} /></Field></Form></Modal>
}

const PL = ({ rows }: { rows: [string, React.ReactNode, string?][] }) => <div className="pl">{rows.map(([a, b, c], i) => <div key={i} className={c}><span>{a}</span><span>{b}</span></div>)}</div>
function ShiftReport({ d }: { d: Detail }) {
  return <><PL rows={[
    ['Hapur', `${fmtTime(d.openedAt)}, ${d.openedByName}`], ...(d.closedAt ? [['Mbyllur', `${fmtTime(d.closedAt)}, ${d.closedByName}`] as [string, string]] : []),
    ...(d.totals ? [[`Shitje (${d.totals.sales})`, money(d.totals.total), 't'] as [string, string, string]] : []), ...(d.payments ?? []).map(p => ['– ' + METHODS[p.method], money(p.amount)] as [string, string]),
    ...(d.totals?.returns ? [[`Kthime (${d.totals.returns})`, money(-d.totals.returned)] as [string, string]] : []), ...(d.totals?.voids ? [[`Anulime (${d.totals.voids})`, money(d.totals.voided)] as [string, string]] : []),
    ['Fillimi i arkës', money(d.openingFloat)], ...d.movements.map(m => [`${MOVES[m.type]}${m.note ? ': ' + m.note : ''}`, <Diff v={m.amount} />] as [string, React.ReactNode]),
    ...(d.blind ? [] : [['Duhet të jetë në arkë', money(d.expectedCash), 't'] as [string, string, string]]),
    ...(d.closedAt ? [['Numëruar', money(d.countedCash), 't'], ['Diferenca', <Diff v={d.difference} />, 'f']] as [string, React.ReactNode, string][] : []),
  ]} />{d.blind && <p className="muted small">Shuma e pritur shfaqet pasi të numëroni paratë dhe të mbyllni arkën.</p>}{d.note && <p className="muted">Shënim: {d.note}</p>}
    {!!d.cashiers?.length && d.cashiers.length > 1 && <PL rows={d.cashiers.map(c => [`${c.name} (${c.sales})`, money(c.total)])} />}</>
}
const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)
const printRows = (title: string, rows: [string, string][]) => printHtml(`<main><h1>${esc(title)}</h1><hr>${rows.map(([a, b]) => `<div class="r"><span>${esc(a)}</span><span>${esc(b)}</span></div>`).join('')}</main>`, RECEIPT_CSS)
function printShift(d: Detail) {
  printRows('Mbyllja e arkës', [[d.register, ''], ['Hapur', fmtTime(d.openedAt)], ['Mbyllur', fmtTime(d.closedAt)], ['Arkëtari', d.openedByName], [`Shitje (${d.totals?.sales})`, money(d.totals?.total)], ...(d.payments ?? []).map(p => [METHODS[p.method], money(p.amount)] as [string, string]), ['Fillimi', money(d.openingFloat)],
    ...d.movements.map(m => [MOVES[m.type], money(m.amount)] as [string, string]), ['Sipas sistemit', money(d.expectedCash)], ['Numëruar', money(d.countedCash)], ['Diferenca', money(d.difference)]])
}

export default function Shifts() {
  const { can } = useSession()
  const manage = can('shifts.manage')
  const [tab, setTab] = useState<'day' | 'list'>(manage ? 'day' : 'list')
  return <div className="stack"><div className="head"><h1>Mbyllja e arkës</h1></div>{manage && <Tabs value={tab} onChange={setTab} items={[['day', 'Raporti ditor'], ['list', 'Turnet e arkës']]} />}{tab === 'day' ? <Day /> : <List />}</div>
}
function List() {
  const { storeId, stores } = useSession()
  const [p, setP] = useState<Period>({ from: today(-6), to: today() })
  const [id, setId] = useState(''), [close, setClose] = useState('')
  const q = useApi<Shift[]>('/shifts' + qs({ storeId, ...p }))
  const d = useApi<Detail>(id ? '/shifts/' + id : null)
  return <><PeriodPicker value={p} onChange={setP} /><Load q={q}><div className="panel flush"><Table rows={q.data ?? []} onRow={s => setId(s.id)} empty="Asnjë turn në këtë periudhë." cols={[
    { h: 'Hapur', c: s => fmtTime(s.openedAt) }, { h: 'Arka', c: s => s.register + (stores.length > 1 ? ' · ' + s.store : '') }, { h: 'Arkëtari', c: s => s.openedBy }, { h: 'Shitje', num: true, hideM: true, c: s => s.sales == null ? '—' : money(s.sales) },
    { h: 'Sistemi', num: true, hideM: true, c: s => s.expectedCash == null ? '—' : money(s.expectedCash) }, { h: 'Reale', num: true, hideM: true, c: s => s.countedCash == null ? '—' : money(s.countedCash) }, { h: 'Diferenca', num: true, c: s => s.closedAt ? <Diff v={s.difference} /> : <span className="pill good">E hapur</span> }]} /></div></Load>
    {id && <Modal title={d.data ? `${d.data.register}, ${fmtDate(d.data.openedAt)}` : 'Turni'} onClose={() => setId('')}><Load q={d}>{d.data && <div className="stack"><ShiftReport d={d.data} /><div className="actions">{d.data.closedAt ? <button className="btn" onClick={() => printShift(d.data!)}><Printer />Printo</button> : <button className="btn primary" onClick={() => { setClose(id); setId('') }}>Mbyll arkën</button>}</div></div>}</Load></Modal>}
    {close && <CloseShift shiftId={close} onClose={ok => { setClose(''); if (ok) { q.reload(); toast('Arka u mbyll.') } }} />}</>
}
interface DayReport { date: string; totals: { sales: number; total: number; discount: number; vat: number; voids: number; voided: number; items: number }; payments: { method: string; amount: number }[]; cashiers: { name: string; sales: number; total: number }[]; returns: { method: string; count: number; total: number }[]; expenses: { category: string; method: string; amount: number }[]; shifts: Shift[] }
function Day() {
  const { store, stores, storeId } = useSession()
  const [date, setDate] = useState(today())
  const q = useApi<DayReport>('/reports/day' + qs({ storeId: store.id, date }))
  const r = q.data
  const sum = (m: string) => r?.payments.find(p => p.method === m)?.amount ?? 0
  const returned = r?.returns.reduce((a, x) => a + x.total, 0) ?? 0, spent = r?.expenses.reduce((a, x) => a + x.amount, 0) ?? 0, diff = r?.shifts.reduce((a, x) => a + (x.difference ?? 0), 0) ?? 0
  return <><div className="row"><button className="btn" onClick={() => setDate(today(-1))}>Dje</button><button className="btn" onClick={() => setDate(today())}>Sot</button><input type="date" style={{ width: 170 }} value={date} max={today()} aria-label="Data" onChange={e => e.target.value && setDate(e.target.value)} />{stores.length > 1 && !storeId && <span className="muted">{store.name}</span>}
    <button className="btn right" disabled={!r} onClick={() => r && printRows('Raporti ditor', [['Data', fmtDate(r.date)], ['Pika', store.name], ['Shitje', String(r.totals.sales)], ['Totali', money(r.totals.total)], ...r.payments.map(p => [METHODS[p.method], money(p.amount)] as [string, string]), ['Zbritje', money(r.totals.discount)], ['TVSH', money(r.totals.vat)], ['Kthime', money(returned)], ['Anulime', money(r.totals.voided)], ['Shpenzime', money(spent)], ...r.cashiers.map(c => [c.name, money(c.total)] as [string, string]), ...r.shifts.filter(s => s.closedAt).flatMap(s => [[s.register + ' sistemi', money(s.expectedCash)], [s.register + ' reale', money(s.countedCash)], ['Diferenca', money(s.difference)]] as [string, string][])])}><Printer />Printo</button></div>
    <Load q={q}>{r && <><div className="stats"><Stat label="Shitjet" value={money(r.totals.total)} sub={`${r.totals.sales} shitje, ${qty(r.totals.items)} njësi`} /><Stat label="Cash" value={money(sum('cash'))} /><Stat label="Kartelë" value={money(sum('card'))} /><Stat label="Me borxh" value={money(sum('credit'))} /><Stat label="Kthime dhe anulime" value={money(returned)} sub={r.totals.voids ? `${r.totals.voids} anulime, ${money(r.totals.voided)}` : 'Asnjë anulim'} /><Stat label="Shpenzime" value={money(spent)} /><Stat label="Diferenca në arkë" value={<Diff v={diff} />} /></div>
      <div className="cols"><div className="panel"><header><h2>Sipas punëtorëve</h2></header><Table id={c => c.name} rows={r.cashiers} empty="Asnjë shitje." cols={[{ h: 'Punëtori', c: c => c.name }, { h: 'Shitje', num: true, c: c => c.sales }, { h: 'Vlera', num: true, c: c => money(c.total) }]} /></div>
        <div className="panel"><header><h2>Barazimi i arkave</h2></header><Table rows={r.shifts} empty="Asnjë arkë e hapur këtë ditë." cols={[{ h: 'Arka', c: s => s.register }, { h: 'Sistemi', num: true, c: s => s.expectedCash == null ? 'E hapur' : money(s.expectedCash) }, { h: 'Reale', num: true, c: s => s.countedCash == null ? '—' : money(s.countedCash) }, { h: 'Diferenca', num: true, c: s => <Diff v={s.difference} /> }]} /></div></div></>}</Load></>
}
