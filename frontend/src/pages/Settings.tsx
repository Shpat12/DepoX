import { useState } from 'react'
import { Plus } from 'lucide-react'
import { api } from '../lib/api'
import { parseNum } from '../lib/money'
import { queue, sync } from '../lib/offline'
import { useQueue, useSession } from '../session'
import { Field, fmtDate, fmtTime, Form, Load, Modal, Num, Table, toast, useAction, useApi } from '../ui'
import { money } from '../lib/money'

interface S { id: string; name: string; address?: string; phone?: string; active: boolean }
interface R { id: string; storeId: string; name: string; active: boolean; store: string }

export default function Settings() {
  const { can } = useSession()
  return <div className="stack"><div className="head"><h1>Cilësimet</h1></div><div className="cols"><Device />{can('settings.manage') && <><Biz /><Places /></>}<Password /></div></div>
}
function Device() {
  const { me, store } = useSession()
  const q = useQueue().filter(i => i.businessId === me.business!.id)
  const [auto, setAuto] = useState(localStorage.getItem('autoPrint') === '1'), [scale, setScale] = useState(localStorage.getItem('scaleMode') ?? 'weight'), { busy, run } = useAction()
  return <div className="panel stack"><h2>Kjo pajisje</h2><label className="check"><input type="checkbox" checked={auto} onChange={e => { setAuto(e.target.checked); localStorage.setItem('autoPrint', e.target.checked ? '1' : '0') }} />Printo kuponin automatikisht pas çdo shitjeje</label>
    <Field label="Etiketat e peshores përmbajnë"><select value={scale} onChange={e => { setScale(e.target.value); localStorage.setItem('scaleMode', e.target.value) }}><option value="weight">Peshën (gram)</option><option value="price">Çmimin (cent)</option></select></Field>
    <button className="btn" onClick={() => { localStorage.removeItem('register:' + store.id); toast('Arka zgjidhet përsëri kur ta hapni faqen «Arka».') }}>Ndërro arkën e kësaj pajisjeje</button>
    <div><h3>Shitje të padërguara: {q.length}</h3>{q.length > 0 && <><ul className="list">{q.map(i => <li key={i.id}><span className="grow">{i.kind === 'shift' ? 'Hapje arke' : money(i.total)}, {fmtTime(i.createdAt)}, {i.userName}{i.error && <div className="neg small">{i.error}</div>}</span></li>)}</ul><button className="btn" disabled={busy} onClick={() => run(async () => { await sync(me.business!.id, true); const left = queue.get().length; toast(left ? `${left} ende të padërguara.` : 'Të gjitha u dërguan.', { bad: left > 0 }) })}>Dërgo tani</button></>}</div></div>
}
function Biz() {
  const { me, refresh } = useSession()
  const b = me.business!
  const [f, setF] = useState({ name: b.name, taxNumber: b.taxNumber ?? '', address: b.address ?? '', phone: b.phone ?? '', vatRegistered: b.vatRegistered, vat: String(b.defaultVat), receiptFooter: b.receiptFooter, exp: String(b.expiryAlertDays) }), { busy, run } = useAction()
  return <div className="panel stack"><h2>Biznesi</h2><Form busy={busy} onSubmit={() => run(async () => { await api('/settings/business', { method: 'PUT', body: { ...f, defaultVat: parseNum(f.vat), expiryAlertDays: parseNum(f.exp) } }); await refresh(); toast('Cilësimet u ruajtën.') })}>
    <Field label="Emri" wide><input value={f.name} onChange={e => setF({ ...f, name: e.target.value })} required /></Field><Field label="Nr. fiskal (NUI)"><input value={f.taxNumber} onChange={e => setF({ ...f, taxNumber: e.target.value })} /></Field><Field label="Telefoni"><input value={f.phone} onChange={e => setF({ ...f, phone: e.target.value })} /></Field><Field label="Adresa" wide><input value={f.address} onChange={e => setF({ ...f, address: e.target.value })} /></Field>
    <label className="check wide"><input type="checkbox" checked={f.vatRegistered} onChange={e => setF({ ...f, vatRegistered: e.target.checked })} />Biznesi është deklarues i TVSH-së</label><Field label="TVSH e parazgjedhur %"><Num value={f.vat} onChange={vat => setF({ ...f, vat })} required /></Field><Field label="Lajmëro skadencën (ditë para)"><Num value={f.exp} onChange={exp => setF({ ...f, exp })} required /></Field><Field label="Teksti në fund të kuponit" wide><input value={f.receiptFooter} onChange={e => setF({ ...f, receiptFooter: e.target.value })} /></Field></Form>{b.paidUntil && <p className="muted small">Abonimi vlen deri më {fmtDate(b.paidUntil)}.</p>}</div>
}
function Places() {
  const { me, refresh } = useSession()
  const s = useApi<S[]>('/settings/stores'), r = useApi<R[]>('/settings/registers')
  const [store, setStore] = useState<S | 'new' | null>(null), [reg, setReg] = useState<R | 'new' | null>(null)
  const done = async () => { setStore(null); setReg(null); s.reload(); r.reload(); await refresh() }
  return <div className="panel stack"><header className="row"><h2 className="grow">Pikat e shitjes</h2>{me.kind === 'owner' && <button className="btn sm" onClick={() => setStore('new')}><Plus />Pikë e re</button>}</header><Load q={s}><Table rows={s.data ?? []} onRow={setStore} cols={[{ h: 'Pika', c: x => <>{x.name}<div className="muted small">{x.address}</div></> }, { h: 'Statusi', c: x => <span className={'pill ' + (x.active ? 'good' : 'bad')}>{x.active ? 'Aktive' : 'E mbyllur'}</span> }]} /></Load>
    <header className="row"><h2 className="grow">Arkat</h2><button className="btn sm" onClick={() => setReg('new')}><Plus />Arkë e re</button></header><Load q={r}><Table rows={r.data ?? []} onRow={setReg} cols={[{ h: 'Arka', c: x => x.name }, { h: 'Pika', c: x => x.store }, { h: 'Statusi', c: x => x.active ? 'Aktive' : 'Joaktive' }]} /></Load>
    {store && <StoreForm s={store === 'new' ? undefined : store} onClose={() => setStore(null)} onDone={done} />}{reg && <RegForm r={reg === 'new' ? undefined : reg} stores={s.data ?? []} onClose={() => setReg(null)} onDone={done} />}</div>
}
function StoreForm({ s, onClose, onDone }: { s?: S; onClose: () => void; onDone: () => Promise<void> }) {
  const [f, setF] = useState({ name: s?.name ?? '', address: s?.address ?? '', phone: s?.phone ?? '', active: s?.active ?? true }), { busy, run } = useAction()
  return <Modal title={s ? s.name : 'Pikë e re shitjeje'} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/settings/stores' + (s ? '/' + s.id : ''), { method: s ? 'PUT' : 'POST', body: f }); await onDone() })}><Field label="Emri" wide><input value={f.name} onChange={e => setF({ ...f, name: e.target.value })} required /></Field><Field label="Adresa"><input value={f.address} onChange={e => setF({ ...f, address: e.target.value })} /></Field><Field label="Telefoni"><input value={f.phone} onChange={e => setF({ ...f, phone: e.target.value })} /></Field>{s && <label className="check wide"><input type="checkbox" checked={f.active} onChange={e => setF({ ...f, active: e.target.checked })} />Pika është aktive</label>}</Form></Modal>
}
function RegForm({ r, stores, onClose, onDone }: { r?: R; stores: S[]; onClose: () => void; onDone: () => Promise<void> }) {
  const [f, setF] = useState({ name: r?.name ?? '', storeId: r?.storeId ?? stores[0]?.id ?? '', active: r?.active ?? true }), { busy, run } = useAction()
  return <Modal title={r ? r.name : 'Arkë e re'} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/settings/registers' + (r ? '/' + r.id : ''), { method: r ? 'PUT' : 'POST', body: f }); await onDone() })}><Field label="Emri"><input value={f.name} onChange={e => setF({ ...f, name: e.target.value })} required placeholder="Arka 2" /></Field><Field label="Pika"><select value={f.storeId} disabled={!!r} onChange={e => setF({ ...f, storeId: e.target.value })}>{stores.filter(s => s.active).map(s => <option key={s.id} value={s.id}>{s.name}</option>)}</select></Field>{r && <label className="check wide"><input type="checkbox" checked={f.active} onChange={e => setF({ ...f, active: e.target.checked })} />Arka është aktive</label>}</Form></Modal>
}
export function Password({ onDone }: { onDone?: () => void }) {
  const [f, setF] = useState({ current: '', next: '', again: '' }), { busy, run } = useAction()
  const inp = (k: keyof typeof f, label: string, auto: string) => <Field label={label} wide><input type="password" autoComplete={auto} value={f[k]} onChange={e => setF({ ...f, [k]: e.target.value })} required minLength={k === 'current' ? 1 : 8} /></Field>
  return <div className="panel stack"><h2>{onDone ? 'Zgjidhni fjalëkalimin tuaj' : 'Fjalëkalimi im'}</h2><Form submit="Ndrysho fjalëkalimin" busy={busy} onSubmit={() => run(async () => { if (f.next !== f.again) throw new Error('Fjalëkalimet e reja nuk përputhen.'); await api('/auth/password', { body: { current: f.current, next: f.next } }); setF({ current: '', next: '', again: '' }); toast('Fjalëkalimi u ndryshua.'); onDone?.() })}>{inp('current', 'Fjalëkalimi aktual', 'current-password')}{inp('next', 'Fjalëkalimi i ri', 'new-password')}{inp('again', 'Përsërite', 'new-password')}</Form></div>
}
