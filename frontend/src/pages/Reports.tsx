import { useState } from 'react'
import { qs } from '../lib/api'
import { money, qty } from '../lib/money'
import { METHODS } from '../lib/types'
import { useSession } from '../session'
import { Bars, fmtDate, HBars, Load, PeriodPicker, Stat, Table, Tabs, today, useApi, type Period } from '../ui'

interface R { totals: { sales: number; revenue: number; profit?: number }; series: { day: string; sales: number; revenue: number }[]; top: { id: string; name: string; unit: string; qty: number; revenue: number; profit?: number }[]; categories: { name: string; revenue: number }[]; cashiers: { id: string; name: string; sales: number; revenue: number }[]; hours: { hour: number; sales: number; revenue: number }[]; payments: { method: string; amount: number }[] }
export default function Reports() {
  const { storeId, can } = useSession()
  const [tab, setTab] = useState<'sales' | 'dead'>('sales'), [p, setP] = useState<Period>({ from: today(-29), to: today() }), [group, setGroup] = useState('day'), [days, setDays] = useState(30)
  const q = useApi<R>(tab === 'sales' ? '/reports/sales' + qs({ storeId, ...p, group }) : null)
  const dead = useApi<{ id: string; name: string; unit: string; store: string; qty: number; value?: number; lastSale?: string }[]>(tab === 'dead' ? '/reports/dead-stock' + qs({ storeId, days }) : null)
  const r = q.data, costs = can('products.cost')
  const label = (d: string) => group === 'month' ? d.slice(5, 7) + '.' + d.slice(0, 4) : group === 'week' ? 'Java nga ' + fmtDate(d) : fmtDate(d)
  return <div className="stack"><div className="head"><h1>Raportet</h1></div><Tabs value={tab} onChange={setTab} items={[['sales', 'Shitjet'], ['dead', 'Malli që nuk lëviz']]} />
    {tab === 'sales' && <><div className="row"><PeriodPicker value={p} onChange={setP} /><select style={{ width: 150 }} aria-label="Grupimi" value={group} onChange={e => setGroup(e.target.value)}><option value="day">Sipas ditëve</option><option value="week">Sipas javëve</option><option value="month">Sipas muajve</option></select></div>
      <Load q={q}>{r && <><div className="stats"><Stat label="Shitjet" value={money(r.totals.revenue)} sub={`${r.totals.sales} shitje`} /><Stat label="Mesatarja për shitje" value={money(r.totals.sales ? r.totals.revenue / r.totals.sales : 0)} />{r.totals.profit != null && <Stat label="Fitimi bruto" value={money(r.totals.profit)} />}{r.payments.map(x => <Stat key={x.method} label={METHODS[x.method]} value={money(x.amount)} />)}</div>
        <div className="panel"><header><h2>Shitjet në kohë</h2></header><Bars title="Shitjet në kohë" data={r.series.map(s => ({ label: label(s.day), short: group === 'month' ? s.day.slice(5, 7) : s.day.slice(8) + '.' + s.day.slice(5, 7), value: s.revenue, note: `${s.sales} shitje` }))} /></div>
        <div className="cols"><div className="panel"><header><h2>Orët më të ngarkuara</h2></header><Bars title="Shitjet sipas orës" data={r.hours.filter(h => h.hour >= 5).map(h => ({ label: `${h.hour}:00–${h.hour + 1}:00`, short: String(h.hour), value: h.revenue, note: `${h.sales} shitje` }))} /></div><div className="panel"><header><h2>Sipas kategorive</h2></header><HBars data={r.categories.slice(0, 10).map(c => ({ name: c.name, value: c.revenue }))} /></div><div className="panel"><header><h2>Sipas punëtorëve</h2></header><HBars data={r.cashiers.map(c => ({ name: c.name, value: c.revenue, sub: `${c.sales} shitje` }))} /></div></div>
        <div className="panel flush"><header><h2>Produktet më të shitura</h2></header><Table rows={r.top} cols={[{ h: 'Produkti', c: t => t.name }, { h: 'Sasia', num: true, c: t => `${qty(t.qty)} ${t.unit}` }, { h: 'Shitjet', num: true, c: t => money(t.revenue) }, ...(costs ? [{ h: 'Fitimi', num: true, hideM: true, c: (t: R['top'][0]) => money(t.profit) }] : [])]} /></div></>}</Load></>}
    {tab === 'dead' && <><div className="row"><span>Pa asnjë shitje prej</span><select style={{ width: 130 }} aria-label="Ditët" value={days} onChange={e => setDays(+e.target.value)}>{[14, 30, 60, 90, 180].map(d => <option key={d} value={d}>{d} ditësh</option>)}</select></div><Load q={dead}><div className="panel flush"><Table rows={dead.data ?? []} id={x => x.id + x.store} empty="Gjithë malli është në lëvizje." cols={[{ h: 'Produkti', c: x => x.name }, { h: 'Pika', hideM: true, c: x => x.store }, { h: 'Shitja e fundit', c: x => fmtDate(x.lastSale) }, { h: 'Stoku', num: true, c: x => `${qty(x.qty)} ${x.unit}` }, ...(costs ? [{ h: 'Vlera', num: true, c: (x: { value?: number }) => money(x.value) }] : [])]} /></div></Load></>}</div>
}
