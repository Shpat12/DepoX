import { Link } from 'react-router-dom'
import { ShoppingBasket } from 'lucide-react'
import { qs } from '../lib/api'
import { money, qty } from '../lib/money'
import { useSession } from '../session'
import { Bars, Diff, fmtDate, fmtTime, HBars, Load, Stat, Table, useApi } from '../ui'

interface T { sales: number; revenue: number; profit?: number }
interface D {
  today?: T; yesterday?: T; month?: T; days?: (T & { day: string })[]; top?: { id: string; name: string; unit: string; qty: number; revenue: number }[]; stores?: (T & { id: string; name: string })[]; mine?: T
  tills?: { id: string; register: string; store: string; openedBy: string; openedAt: string; cash: number }[]; differences?: { id: string; closedAt: string; register: string; closedBy: string; difference: number }[]
  lowStock?: { id: string; name: string; unit: string; minStock: number; store: string; qty: number }[]; expiring?: { productId: string; product: string; unit: string; store: string; expiryDate: string; qty: number }[]
  supplierDebt?: { total: number; overdue: number }; customerDebt?: { total: number }; activity?: { id: number; userName: string; summary: string; createdAt: string }[]
}
const days = (s: string) => Math.round((new Date(s + 'T00:00').getTime() - new Date().setHours(0, 0, 0, 0)) / 864e5)

export default function Dashboard() {
  const { me, storeId, can, stores } = useSession()
  const q = useApi<D>('/dashboard' + qs({ storeId }))
  const d = q.data
  return <div className="stack"><div className="head"><h1>Mirë se erdhe, {me.name.split(' ')[0]}</h1>{can('pos.sell') && <Link className="btn primary" to="/arka"><ShoppingBasket />Hap arkën</Link>}</div>
    <Load q={q}>{d && <>
      <div className="stats">
        {d.today && <Stat label="Shitjet sot" value={money(d.today.revenue)} sub={`${d.today.sales} shitje${d.today.profit != null ? `, fitimi ${money(d.today.profit)}` : ''}`} />}
        {d.yesterday && <Stat label="Dje" value={money(d.yesterday.revenue)} sub={`${d.yesterday.sales} shitje`} />}
        {d.month && <Stat label="Ky muaj" value={money(d.month.revenue)} sub={d.month.profit != null ? `Fitimi bruto ${money(d.month.profit)}` : `${d.month.sales} shitje`} />}
        {d.mine && <Stat label="Shitjet e mia sot" value={money(d.mine.revenue)} sub={`${d.mine.sales} shitje`} />}
        {d.tills && <Stat label="Në arka tani" value={money(d.tills.reduce((a, t) => a + t.cash, 0))} sub={d.tills.length ? `${d.tills.length} arkë e hapur` : 'Asnjë arkë e hapur'} />}
        {d.supplierDebt && <Stat label="Borxhi ndaj distributorëve" value={money(d.supplierDebt.total)} sub={d.supplierDebt.overdue > 0 ? <span className="neg">{money(d.supplierDebt.overdue)} me vonesë</span> : 'Asgjë me vonesë'} />}
        {d.customerDebt && <Stat label="Na kanë borxh" value={money(d.customerDebt.total)} />}
      </div>
      <div className="cols">
        {d.days && <div className="panel"><header><h2>Shitjet, 14 ditët e fundit</h2></header><Bars title="Shitjet sipas ditëve" data={d.days.map(x => ({ label: fmtDate(x.day), short: x.day.slice(8) + '.' + x.day.slice(5, 7), value: x.revenue, note: `${x.sales} shitje` }))} /></div>}
        {d.top && <div className="panel"><header><h2>Më të shiturat, 7 ditë</h2></header><HBars data={d.top.map(t => ({ name: t.name, value: t.revenue, sub: `${qty(t.qty)} ${t.unit}` }))} /></div>}
        {d.stores && <div className="panel"><header><h2>Pikat e shitjes sot</h2></header><HBars data={d.stores.map(s => ({ name: s.name, value: s.revenue, sub: `${s.sales} shitje` }))} /></div>}
        {d.lowStock && <div className="panel"><header><h2>Afër përfundimit</h2>{can('supply.manage') && <Link to="/furnizimi?tab=suggest">Krijo porosi</Link>}</header><Table rows={d.lowStock.slice(0, 8)} id={r => r.id + r.store} empty="Të gjitha produktet janë mbi minimumin." cols={[{ h: 'Produkti', c: r => <>{r.name}{stores.length > 1 && !storeId && <div className="muted small">{r.store}</div>}</> }, { h: 'Stoku', num: true, c: r => <span className={'pill ' + (r.qty <= 0 ? 'bad' : 'warn')}>{qty(r.qty)} {r.unit}</span> }, { h: 'Minimumi', num: true, c: r => qty(r.minStock) }]} /></div>}
        {!!d.expiring?.length && <div className="panel"><header><h2>Afër skadencës</h2></header><Table rows={d.expiring.slice(0, 8)} id={r => r.productId + r.store + r.expiryDate} cols={[{ h: 'Produkti', c: r => r.product }, { h: 'Sasia', num: true, c: r => `${qty(r.qty)} ${r.unit}` }, { h: 'Skadon', num: true, c: r => { const n = days(r.expiryDate); return <span className={'pill ' + (n < 3 ? 'bad' : 'warn')}>{n < 0 ? 'Skaduar' : n === 0 ? 'Sot' : `pas ${n} ditësh`}</span> } }]} /></div>}
        {!!d.tills?.length && <div className="panel"><header><h2>Arkat e hapura</h2><Link to="/mbyllja">Mbylljet</Link></header><Table rows={d.tills} cols={[{ h: 'Arka', c: t => <>{t.register}<div className="muted small">{t.openedBy}, {fmtTime(t.openedAt).slice(11)}</div></> }, { h: 'Cash tani', num: true, c: t => money(t.cash) }]} /></div>}
        {!!d.differences?.length && <div className="panel"><header><h2>Diferencat e fundit në arkë</h2></header><Table rows={d.differences} cols={[{ h: 'Mbyllur', c: x => <>{fmtDate(x.closedAt)}<div className="muted small">{x.register}, {x.closedBy}</div></> }, { h: 'Diferenca', num: true, c: x => <Diff v={x.difference} /> }]} /></div>}
        {d.activity && <div className="panel"><header><h2>Aktivitetet e fundit</h2><Link to="/historia">Të gjitha</Link></header><ul className="list">{d.activity.map(a => <li key={a.id}><span className="grow">{a.summary}<div className="muted small">{a.userName}, {fmtTime(a.createdAt)}</div></span></li>)}</ul></div>}
      </div></>}</Load></div>
}
