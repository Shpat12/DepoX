import { useState } from 'react'
import { Plus } from 'lucide-react'
import { api } from '../lib/api'
import { groupBy } from '../lib/group'
import { useSession } from '../session'
import { Ask, Field, fmtTime, Form, Load, Modal, Table, Tabs, toast, useAction, useApi } from '../ui'

interface U { id: string; kind: string; fullName: string; username: string; phone?: string; active: boolean; allStores: boolean; granted: string[]; denied: string[]; lastLoginAt?: string; roleIds: string[]; storeIds: string[] }
interface Role { id: string; name: string; permissions: string[]; users: number }
interface P { key: string; group: string; label: string }

export default function Staff() {
  const { me } = useSession()
  const [tab, setTab] = useState<'u' | 'r'>('u'), [edit, setEdit] = useState<U | 'new' | null>(null), [role, setRole] = useState<Role | 'new' | null>(null)
  const q = useApi<U[]>('/staff'), roles = useApi<Role[]>('/staff/roles'), perms = useApi<P[]>('/staff/permissions')
  const reload = () => { setEdit(null); setRole(null); q.reload(); roles.reload() }
  return <div className="stack"><div className="head"><h1>Punëtorët</h1><button className="btn primary" onClick={() => tab === 'u' ? setEdit('new') : setRole('new')}><Plus />{tab === 'u' ? 'Punëtor i ri' : 'Rol i ri'}</button></div><Tabs value={tab} onChange={setTab} items={[['u', 'Llogaritë'], ['r', 'Rolet']]} />
    {tab === 'u' ? <Load q={q}><div className="panel flush"><Table rows={q.data ?? []} onRow={u => u.kind === 'owner' || u.id === me.id ? toast('Kjo llogari nuk ndryshohet këtu.') : setEdit(u)} cols={[{ h: 'Emri', c: u => <>{u.fullName}<div className="muted small">{u.username}</div></> }, { h: 'Rolet', c: u => u.kind === 'owner' ? 'Pronar' : [...u.roleIds.map(r => roles.data?.find(x => x.id === r)?.name), u.granted.length || u.denied.length ? 'privilegje të veçanta' : ''].filter(Boolean).join(', ') || '—' }, { h: 'Kyçja e fundit', hideM: true, c: u => fmtTime(u.lastLoginAt) }, { h: 'Statusi', c: u => <span className={'pill ' + (u.active ? 'good' : 'bad')}>{u.active ? 'Aktiv' : 'Joaktiv'}</span> }]} /></div></Load>
      : <Load q={roles}><div className="panel flush"><Table rows={roles.data ?? []} onRow={setRole} cols={[{ h: 'Roli', c: r => r.name }, { h: 'Privilegje', num: true, c: r => r.permissions.length }, { h: 'Punëtorë', num: true, c: r => r.users }]} /></div></Load>}
    {edit && perms.data && roles.data && <UserForm u={edit === 'new' ? undefined : edit} roles={roles.data} perms={perms.data} onClose={() => setEdit(null)} onDone={reload} />}{role && perms.data && <RoleForm r={role === 'new' ? undefined : role} perms={perms.data} onClose={() => setRole(null)} onDone={reload} />}</div>
}
function PermList({ perms, has, onToggle, mark }: { perms: P[]; has: (k: string) => boolean; onToggle: (k: string, on: boolean) => void; mark?: (k: string) => string }) {
  const { me } = useSession()
  return <div className="cols wide" style={{ gridTemplateColumns: 'repeat(auto-fit,minmax(min(100%,250px),1fr))' }}>{[...groupBy(perms, p => p.group)].map(([g, l]) => <fieldset key={g} style={{ border: 0, padding: 0, margin: 0 }}><legend style={{ fontWeight: 650, padding: 0 }}>{g}</legend>{l.map(p => <label key={p.key} className="check"><input type="checkbox" checked={has(p.key)} disabled={!me.permissions.includes(p.key)} onChange={e => onToggle(p.key, e.target.checked)} /><span>{p.label}{mark?.(p.key) && <span className="pill warn" style={{ marginLeft: 6 }}>{mark(p.key)}</span>}</span></label>)}</fieldset>)}</div>
}
function UserForm({ u, roles, perms, onClose, onDone }: { u?: U; roles: Role[]; perms: P[]; onClose: () => void; onDone: () => void }) {
  const { stores } = useSession()
  const [f, setF] = useState({ fullName: u?.fullName ?? '', username: u?.username ?? '', phone: u?.phone ?? '', password: '', active: u?.active ?? true, allStores: u?.allStores ?? stores.length === 1, storeIds: u?.storeIds ?? [], roleIds: u?.roleIds ?? [], granted: u?.granted ?? [], denied: u?.denied ?? [] }), { busy, run } = useAction()
  const base = new Set(roles.filter(r => f.roleIds.includes(r.id)).flatMap(r => r.permissions))
  const has = (k: string) => (base.has(k) || f.granted.includes(k)) && !f.denied.includes(k)
  const tog = (l: string[], k: string, on: boolean) => on ? [...new Set([...l, k])] : l.filter(x => x !== k)
  return <Modal title={u ? u.fullName : 'Punëtor i ri'} onClose={onClose} wide><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/staff' + (u ? '/' + u.id : ''), { method: u ? 'PUT' : 'POST', body: { ...f, phone: f.phone || null, password: f.password || null, granted: f.granted.filter(k => !base.has(k)), denied: f.denied.filter(k => base.has(k)) } }); toast('U ruajt.'); onDone() })}>
    <Field label="Emri dhe mbiemri"><input value={f.fullName} onChange={e => setF({ ...f, fullName: e.target.value })} required /></Field><Field label="Telefoni"><input type="tel" value={f.phone} onChange={e => setF({ ...f, phone: e.target.value })} /></Field><Field label="Përdoruesi" hint="Me këtë kyçet"><input value={f.username} onChange={e => setF({ ...f, username: e.target.value })} required pattern="[A-Za-z0-9._@\-]{3,60}" autoCapitalize="none" autoComplete="off" /></Field>
    <Field label={u ? 'Fjalëkalim i ri' : 'Fjalëkalimi fillestar'} hint={u ? 'Bosh = mbetet i njëjti' : 'Së paku 8 shenja. Punëtori e ndryshon në kyçjen e parë.'}><input type="text" value={f.password} onChange={e => setF({ ...f, password: e.target.value })} required={!u} minLength={8} autoComplete="off" /></Field>
    <div className="wide"><h3>Rolet</h3><div className="row">{roles.map(r => <label key={r.id} className="check"><input type="checkbox" checked={f.roleIds.includes(r.id)} onChange={e => setF({ ...f, roleIds: tog(f.roleIds, r.id, e.target.checked) })} />{r.name}</label>)}</div></div>
    {stores.length > 1 && <div className="wide"><h3>Pikat e shitjes</h3><div className="row"><label className="check"><input type="checkbox" checked={f.allStores} onChange={e => setF({ ...f, allStores: e.target.checked })} />Të gjitha</label>{!f.allStores && stores.map(s => <label key={s.id} className="check"><input type="checkbox" checked={f.storeIds.includes(s.id)} onChange={e => setF({ ...f, storeIds: tog(f.storeIds, s.id, e.target.checked) })} />{s.name}</label>)}</div></div>}
    <div className="wide"><h3>Privilegjet</h3><p className="muted small">Rolet i plotësojnë vetë. Këtu mund të shtoni ose hiqni secilin për këtë punëtor.</p></div><PermList perms={perms} has={has} mark={k => f.denied.includes(k) && base.has(k) ? 'hequr' : f.granted.includes(k) && !base.has(k) ? 'shtuar' : ''} onToggle={(k, on) => setF({ ...f, granted: tog(f.granted, k, on && !base.has(k)), denied: tog(f.denied, k, !on && base.has(k)) })} />
    <label className="check wide"><input type="checkbox" checked={f.active} onChange={e => setF({ ...f, active: e.target.checked })} />Llogaria është aktive</label></Form></Modal>
}
function RoleForm({ r, perms, onClose, onDone }: { r?: Role; perms: P[]; onClose: () => void; onDone: () => void }) {
  const [name, setName] = useState(r?.name ?? ''), [list, setList] = useState(r?.permissions ?? []), [del, setDel] = useState(false), { busy, run } = useAction()
  return <Modal title={r ? 'Roli ' + r.name : 'Rol i ri'} onClose={onClose} wide><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api('/staff/roles' + (r ? '/' + r.id : ''), { method: r ? 'PUT' : 'POST', body: { name, permissions: list } }); toast('Roli u ruajt.'); onDone() })} extra={r && <button type="button" className="btn danger" style={{ marginRight: 'auto' }} onClick={() => setDel(true)}>Fshi rolin</button>}><Field label="Emri i rolit" wide><input value={name} onChange={e => setName(e.target.value)} required /></Field><PermList perms={perms} has={k => list.includes(k)} onToggle={(k, on) => setList(on ? [...list, k] : list.filter(x => x !== k))} /></Form>
    {del && r && <Ask title={`Fshi rolin ${r.name}`} danger="Roli fshihet vetëm nëse nuk e përdor askush." submit="Fshi" onClose={() => setDel(false)} onOk={async () => { await api('/staff/roles/' + r.id, { method: 'DELETE' }); onDone() }} />}</Modal>
}
