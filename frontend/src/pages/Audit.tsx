import { useState } from 'react'
import { qs } from '../lib/api'
import { fmtTime, Load, PeriodPicker, Table, today, useApi, type Period } from '../ui'

const TYPES: [string, string][] = [['', 'Çdo aktivitet'], ['product', 'Produktet dhe çmimet'], ['sale', 'Shitjet'], ['stock', 'Stoku'], ['shift', 'Arka'], ['cash', 'Lëvizje parash'], ['expense', 'Shpenzimet'], ['purchase', 'Pranimet'], ['supplier', 'Distributorët'], ['customer', 'Klientët'], ['staff', 'Punëtorët'], ['role', 'Rolet']]
export default function Audit() {
  const [p, setP] = useState<Period>({ from: today(-6), to: today() }), [f, setF] = useState({ userId: '', type: '' })
  const names = useApi<{ id: string; name: string }[]>('/staff/names'), q = useApi<{ id: number; userName: string; summary: string; createdAt: string; store?: string }[]>('/audit' + qs({ ...p, ...f }))
  return <div className="stack"><div className="head"><h1>Historia e aktiviteteve</h1></div><PeriodPicker value={p} onChange={setP} /><div className="row"><select style={{ flex: '1 1 170px' }} aria-label="Lloji" value={f.type} onChange={e => setF({ ...f, type: e.target.value })}>{TYPES.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select><select style={{ flex: '1 1 170px' }} aria-label="Punëtori" value={f.userId} onChange={e => setF({ ...f, userId: e.target.value })}><option value="">Çdo punëtor</option>{names.data?.map(n => <option key={n.id} value={n.id}>{n.name}</option>)}</select></div>
    <Load q={q}><div className="panel flush"><Table rows={q.data ?? []} id={a => String(a.id)} empty="Asnjë aktivitet për këto filtra." cols={[{ h: 'Koha', c: a => fmtTime(a.createdAt) }, { h: 'Kush', c: a => a.userName }, { h: 'Çfarë', c: a => a.summary }, { h: 'Pika', hideM: true, c: a => a.store ?? '—' }]} /></div></Load></div>
}
