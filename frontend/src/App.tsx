import { useEffect, useState } from 'react'
import { Navigate, NavLink, Route, Routes, useLocation } from 'react-router-dom'
import { BarChart3, Boxes, ClipboardCheck, History, Home, LogOut, Menu, NotebookPen, Package, Receipt, Settings as Gear, ShoppingBasket, Truck, Users, Wallet, WifiOff, type LucideIcon } from 'lucide-react'
import { api } from './lib/api'
import { sync } from './lib/offline'
import { SessionProvider, useOnline, useQueue, useSession } from './session'
import { Ask, Field, Toasts, toast, useAction, fail } from './ui'
import Admin from './pages/Admin'
import Audit from './pages/Audit'
import Customers from './pages/Customers'
import Dashboard from './pages/Dashboard'
import Finance from './pages/Finance'
import Pos from './pages/Pos'
import Products from './pages/Products'
import Reports from './pages/Reports'
import Sales from './pages/Sales'
import Settings, { Password } from './pages/Settings'
import Shifts from './pages/Shifts'
import Staff from './pages/Staff'
import Stock from './pages/Stock'
import Supply from './pages/Supply'

const NAV: { to: string; label: string; icon: LucideIcon; perms: string[]; el: React.ReactNode }[] = [
  { to: '/', label: 'Kryefaqja', icon: Home, perms: [], el: <Dashboard /> },
  { to: '/arka', label: 'Arka', icon: ShoppingBasket, perms: ['pos.sell'], el: <Pos /> },
  { to: '/shitjet', label: 'Shitjet', icon: Receipt, perms: ['sales.view', 'pos.sell'], el: <Sales /> },
  { to: '/mbyllja', label: 'Mbyllja e arkës', icon: ClipboardCheck, perms: ['shifts.manage', 'pos.sell'], el: <Shifts /> },
  { to: '/produktet', label: 'Produktet', icon: Package, perms: ['products.manage', 'products.price'], el: <Products /> },
  { to: '/stoku', label: 'Stoku', icon: Boxes, perms: ['stock.view'], el: <Stock /> },
  { to: '/furnizimi', label: 'Furnizimi', icon: Truck, perms: ['supply.manage', 'supply.pay'], el: <Supply /> },
  { to: '/klientet', label: 'Klientët', icon: NotebookPen, perms: ['customers.manage'], el: <Customers /> },
  { to: '/financat', label: 'Financat', icon: Wallet, perms: ['expenses.manage', 'reports.view'], el: <Finance /> },
  { to: '/raportet', label: 'Raportet', icon: BarChart3, perms: ['reports.view'], el: <Reports /> },
  { to: '/punetoret', label: 'Punëtorët', icon: Users, perms: ['staff.manage'], el: <Staff /> },
  { to: '/historia', label: 'Historia', icon: History, perms: ['audit.view'], el: <Audit /> },
  { to: '/cilesimet', label: 'Cilësimet', icon: Gear, perms: [], el: <Settings /> },
]

export default function App() {
  return <><SessionProvider login={done => <Login done={done} />}><Shell /></SessionProvider><Toasts /></>
}

function Shell() {
  const { me, can, stores, storeId, setStore, logout, refresh } = useSession()
  const online = useOnline(), pending = useQueue().filter(i => i.businessId === me.business?.id)
  const [menu, setMenu] = useState(false), [leave, setLeave] = useState(false)
  const at = useLocation().pathname
  useEffect(() => setMenu(false), [at])
  const out = () => pending.length ? setLeave(true) : logout().catch(fail)
  if (me.mustChangePassword) return <div className="page"><div style={{ maxWidth: 440, margin: '6vh auto' }}><Password onDone={refresh} /></div></div>
  const brand = <div className="brand"><img src="/icon.svg" alt="" />MarketetOS</div>
  if (me.kind === 'super_admin') return <div className="main"><header className="top"><b>MarketetOS</b><span className="right muted">{me.name}</span><button className="btn sm" onClick={out}><LogOut />Dil</button></header><main className="page"><Admin /></main></div>
  const nav = NAV.filter(n => !n.perms.length || can(...n.perms)), tabs = nav.slice(0, 4)
  const failed = pending.filter(i => i.error).length
  return <div className="shell">
    <nav className={'side' + (menu ? ' open' : '')} aria-label="Menyja">{brand}{nav.map(n => <NavLink key={n.to} to={n.to} end={n.to === '/'}><n.icon aria-hidden />{n.label}</NavLink>)}</nav>
    <div className="main"><header className="top">{stores.length > 1 ? <select aria-label="Pika e shitjes" value={storeId} onChange={e => setStore(e.target.value)}><option value="">Të gjitha pikat</option>{stores.map(s => <option key={s.id} value={s.id}>{s.name}</option>)}</select> : <b>{stores[0]?.name}</b>}<span className="right" />
      {!online && <span className="pill warn"><WifiOff size={13} /> Pa internet</span>}{pending.length > 0 && <button className={'pill ' + (failed ? 'bad' : 'warn')} style={{ border: 0, cursor: 'pointer' }} onClick={() => sync(me.business!.id, true)}>{pending.length} pa dërguar</button>}<span className="who muted">{me.name}</span><button className="btn icon ghost" aria-label="Dil" title="Dil" onClick={out}><LogOut /></button></header>
      {me.subscriptionExpired && <div className="note bad" style={{ borderRadius: 0 }}>Abonimi ka skaduar. Të dhënat i shihni, por nuk mund të regjistroni shitje. Kontaktoni administratorin.</div>}
      {!stores.length ? <div className="empty">Nuk keni qasje në asnjë pikë shitjeje. Kontaktoni pronarin.</div> : <Routes>{nav.map(n => <Route key={n.to} path={n.to} element={n.to === '/arka' ? n.el : <main className="page">{n.el}</main>} />)}<Route path="*" element={<Navigate to="/" replace />} /></Routes>}</div>
    <nav className="tabbar" aria-label="Menyja e shkurtër">{tabs.map(n => <NavLink key={n.to} to={n.to} end={n.to === '/'}><n.icon aria-hidden />{n.label.split(' ')[0]}</NavLink>)}<button onClick={() => setMenu(!menu)} aria-expanded={menu} className={menu ? 'active' : ''}><Menu aria-hidden />Menyja</button></nav>
    {leave && <Ask title="Ka shitje të padërguara" danger={`${pending.length} veprime janë ruajtur vetëm në këtë pajisje. Ato mbeten këtu dhe dërgohen kur të kyçet përsëri dikush nga ky market.`} submit="Dil gjithsesi" onClose={() => setLeave(false)} onOk={logout} />}
  </div>
}

function Login({ done }: { done: () => Promise<void> }) {
  const [u, setU] = useState(''), [p, setP] = useState(''), { busy, run } = useAction()
  return <div className="login"><div className="art"><div className="brand" style={{ padding: 0 }}><img src="/icon.svg" alt="" />MarketetOS</div><h1>Marketi juaj, i gjithi në një vend.</h1><div className="shelf" aria-hidden><span>Bukë e bardhë<b>0,60 €</b></span><span>Qumësht 1L<b>1,19 €</b></span><span>Domate, kg<b>1,49 €</b></span></div></div>
    <form onSubmit={e => { e.preventDefault(); run(async () => { await api('/auth/login', { body: { username: u, password: p } }); await done() }) }}><h2 style={{ fontSize: 22 }}>Kyçuni</h2><Field label="Përdoruesi"><input value={u} onChange={e => setU(e.target.value)} autoComplete="username" autoCapitalize="none" required autoFocus /></Field><Field label="Fjalëkalimi"><input type="password" value={p} onChange={e => setP(e.target.value)} autoComplete="current-password" required /></Field><button className="btn primary" disabled={busy}>{busy ? 'Duke u kyçur…' : 'Kyçu'}</button><button type="button" className="btn ghost" onClick={() => toast('Kërkojini pronarit të marketit t\'ju vendosë fjalëkalim të ri te «Punëtorët».')}>Kam harruar fjalëkalimin</button></form></div>
}
