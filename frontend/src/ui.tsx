import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react'
import { X } from 'lucide-react'
import { api } from './lib/api'
import { money, qty } from './lib/money'

/* ── Njoftimet ── */
interface Toast { id: number; text: string; bad?: boolean; action?: { label: string; run: () => void } }
let push: (t: Omit<Toast, 'id'>) => void = () => {}
export const toast = (text: string, o: { bad?: boolean; action?: Toast['action'] } = {}) => push({ text, ...o })
export const fail = (e: unknown) => toast(e instanceof Error ? e.message : 'Ndodhi një gabim.', { bad: true })
export function Toasts() {
  const [list, set] = useState<Toast[]>([])
  useEffect(() => {
    let n = 0
    push = t => {
      const id = ++n
      set(l => [...l.slice(-2), { ...t, id }])
      setTimeout(() => set(l => l.filter(x => x.id !== id)), t.action ? 9000 : t.bad ? 6500 : 3500)
    }
  }, [])
  return <div className="toasts" role="status">{list.map(t => <div key={t.id} className={'toast' + (t.bad ? ' bad' : '')}>{t.text}{t.action && <button onClick={() => { t.action!.run(); set(l => l.filter(x => x !== t)) }}>{t.action.label}</button>}</div>)}</div>
}

/* ── Të dhënat ── */
export function useApi<T>(path: string | null) {
  const [state, set] = useState<{ data?: T; error?: string; path?: string }>({})
  const [n, bump] = useState(0)
  useEffect(() => {
    if (!path) return
    let live = true
    api<T>(path).then(data => live && set({ data, path }), e => live && set(s => ({ data: s.path === path ? s.data : undefined, error: e.message, path })))
    return () => { live = false }
  }, [path, n])
  const reload = useCallback(() => bump(x => x + 1), [])
  return { data: state.data, error: state.error, stale: state.path !== path, reload }
}
export function Load({ q, children }: { q: { data?: unknown; error?: string; reload: () => void }; children: ReactNode }) {
  if (q.error && !q.data) return <div className="note bad row">{q.error}<button className="btn sm right" onClick={q.reload}>Provo përsëri</button></div>
  if (!q.data) return <div className="empty">Duke u ngarkuar…</div>
  return <>{children}</>
}

/** Mbron nga klikimi i dyfishtë dhe tregon gabimin */
export function useAction() {
  const [busy, set] = useState(false)
  const lock = useRef(false)
  const run = async (f: () => Promise<unknown>) => {
    if (lock.current) return
    lock.current = true
    set(true)
    try { await f() } catch (e) { fail(e) } finally { lock.current = false; set(false) }
  }
  return { busy, run }
}

/* ── Forma dhe dritare ── */
export function Modal({ title, onClose, wide, children }: { title: string; onClose: () => void; wide?: boolean; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null)
  const close = useRef(onClose)
  close.current = onClose
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null
    if (!ref.current?.contains(document.activeElement)) ref.current?.focus()
    const key = (e: KeyboardEvent) => {
      const all = document.querySelectorAll('.modal')
      if (e.key === 'Escape' && all[all.length - 1] === ref.current) close.current()
    }
    addEventListener('keydown', key)
    return () => { removeEventListener('keydown', key); prev?.focus?.() }
  }, [])
  return <div className="modal-bg" onMouseDown={e => e.target === e.currentTarget && onClose()}>
    <div ref={ref} tabIndex={-1} className={'modal' + (wide ? ' wide' : '')} role="dialog" aria-modal="true" aria-label={title}>
      <header><h2>{title}</h2><button className="btn icon ghost" onClick={onClose} aria-label="Mbyll"><X /></button></header>{children}
    </div>
  </div>
}
export function Field({ label, hint, wide, children }: { label: string; hint?: string; wide?: boolean; children: ReactNode }) {
  return <label className={'field' + (wide ? ' wide' : '')}>{label}{children}{hint && <small>{hint}</small>}</label>
}
export function Form({ onSubmit, children, submit = 'Ruaj', busy, onCancel, extra, two }: { onSubmit: () => void; children: ReactNode; submit?: string; busy?: boolean; onCancel?: () => void; extra?: ReactNode; two?: boolean }) {
  return <form className={'form' + (two ? ' two' : '')} onSubmit={(e: FormEvent) => { e.preventDefault(); onSubmit() }}>{children}
    <div className="actions">{extra}{onCancel && <button type="button" className="btn" onClick={onCancel}>Anulo</button>}<button className="btn primary" disabled={busy}>{busy ? 'Duke ruajtur…' : submit}</button></div></form>
}
export const Num = (p: { value: string; onChange: (v: string) => void; required?: boolean; autoFocus?: boolean; className?: string; placeholder?: string; disabled?: boolean; label?: string }) =>
  <input inputMode="decimal" autoComplete="off" value={p.value} onChange={e => p.onChange(e.target.value)} required={p.required} autoFocus={p.autoFocus} className={p.className} placeholder={p.placeholder} disabled={p.disabled} aria-label={p.label} onFocus={e => e.target.select()} />
export function Ask({ title, label, submit, danger, onClose, onOk }: { title: string; label?: string; submit: string; danger?: string; onClose: () => void; onOk: (text: string) => Promise<unknown> }) {
  const [t, set] = useState('')
  const { busy, run } = useAction()
  return <Modal title={title} onClose={onClose}><Form submit={submit} busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await onOk(t); onClose() })}>
    {danger && <p className="wide">{danger}</p>}{label && <Field label={label} wide><input value={t} onChange={e => set(e.target.value)} required autoFocus /></Field>}</Form></Modal>
}
export function Tabs<T extends string>({ value, onChange, items }: { value: T; onChange: (v: T) => void; items: [T, string][] }) {
  return <div className="tabs" role="tablist">{items.map(([k, l]) => <button key={k} role="tab" aria-selected={k === value} className={k === value ? 'on' : ''} onClick={() => onChange(k)}>{l}</button>)}</div>
}

/* ── Tabela ── */
export interface Col<T> { h: string; num?: boolean; hideM?: boolean; c: (r: T) => ReactNode }
export function Table<T>({ rows, cols, onRow, empty = 'Nuk ka të dhëna.', cls, id = (r: T) => (r as { id: string }).id }: { rows: T[]; cols: Col<T>[]; onRow?: (r: T) => void; empty?: string; cls?: (r: T) => string; id?: (r: T) => string }) {
  const [n, set] = useState(150)
  if (!rows.length) return <div className="empty">{empty}</div>
  const c = (x: Col<T>) => [x.num && 'num', x.hideM && 'hide-m'].filter(Boolean).join(' ')
  return <div className="scroll"><table><thead><tr>{cols.map(x => <th key={x.h} className={c(x)}>{x.h}</th>)}</tr></thead>
    <tbody>{rows.slice(0, n).map(r => <tr key={id(r)} className={(onRow ? 'click ' : '') + (cls?.(r) ?? '')} onClick={onRow && (() => onRow(r))} tabIndex={onRow ? 0 : undefined}
      onKeyDown={onRow && (e => { if (e.key === 'Enter' && e.target === e.currentTarget) onRow(r) })}>{cols.map(x => <td key={x.h} className={c(x)}>{x.c(r)}</td>)}</tr>)}</tbody></table>
    {rows.length > n && <div className="empty"><button className="btn" onClick={() => set(n + 300)}>Shfaq më shumë ({rows.length - n})</button></div>}</div>
}
export const Stat = ({ label, value, sub, cls = '' }: { label: string; value: ReactNode; sub?: ReactNode; cls?: string }) => <div className="stat"><span>{label}</span><b className={cls}>{value}</b>{sub && <small>{sub}</small>}</div>
export const Diff = ({ v }: { v: number | null | undefined }) => v == null ? <>—</> : <span className={v < 0 ? 'neg' : v > 0 ? 'plus' : ''}>{v > 0 ? '+' : ''}{money(v)}</span>

/* ── Grafikët: një seri, një ngjyrë; vlera e saktë shfaqet me kalim ose fokus ── */
export function Bars({ data, title }: { data: { label: string; short: string; value: number; note?: string }[]; title: string }) {
  const [at, set] = useState<number | null>(null)
  const max = Math.max(...data.map(d => d.value), 0.01)
  const every = Math.ceil(data.length / 8)
  const d = at == null ? null : data[at]
  return <div className="chart" onMouseLeave={() => set(null)}>
    <div className="tip">{d ? <>{d.label}: <b>{money(d.value)}</b>{d.note && ' · ' + d.note}</> : <>Më e larta: <b>{money(max)}</b></>}</div>
    <div className="bars" role="group" aria-label={title}>{data.map((x, i) => <button type="button" key={i} className="bar" onMouseEnter={() => set(i)} onFocus={() => set(i)} onClick={() => set(i)} aria-label={`${x.label}: ${money(x.value)}`}><i style={{ height: `${Math.max(0, x.value / max) * 100}%` }} /></button>)}</div>
    <div className="bar-x" aria-hidden>{data.map((x, i) => <span key={i}>{(data.length - 1 - i) % every ? '' : x.short}</span>)}</div>
  </div>
}
export function HBars({ data }: { data: { name: string; value: number; sub?: string }[] }) {
  const max = Math.max(...data.map(d => d.value), 0.01)
  if (!data.length) return <div className="empty">Nuk ka të dhëna.</div>
  return <div>{data.map(d => <div key={d.name} className="hbar"><span>{d.name} {d.sub && <span className="muted small">{d.sub}</span>}</span><span className="num">{money(d.value)}</span><div><i style={{ width: `${Math.max(0, d.value / max) * 100}%` }} /></div></div>)}</div>
}

/* ── Datat ── */
const pad = (n: number) => String(n).padStart(2, '0')
export const isoDate = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
export const today = (offset = 0) => { const d = new Date(); d.setDate(d.getDate() + offset); return isoDate(d) }
export const fmtDate = (s?: string | null) => { if (!s) return '—'; const d = s.length === 10 ? new Date(s + 'T00:00') : new Date(s); return `${pad(d.getDate())}.${pad(d.getMonth() + 1)}.${d.getFullYear()}` }
export const fmtTime = (s?: string | null) => { if (!s) return '—'; const d = new Date(s); return `${pad(d.getDate())}.${pad(d.getMonth() + 1)}.${d.getFullYear()} ${pad(d.getHours())}:${pad(d.getMinutes())}` }
export interface Period { from: string; to: string }
export function PeriodPicker({ value, onChange }: { value: Period; onChange: (p: Period) => void }) {
  const month = today().slice(0, 8) + '01'
  const prev = new Date(); prev.setDate(0)
  const presets: [string, Period][] = [['Sot', { from: today(), to: today() }], ['Dje', { from: today(-1), to: today(-1) }], ['7 ditë', { from: today(-6), to: today() }], ['Ky muaj', { from: month, to: today() }], ['Muaji i kaluar', { from: isoDate(prev).slice(0, 8) + '01', to: isoDate(prev) }]]
  return <div className="row"><div className="chips">{presets.map(([l, p]) => <button key={l} className={'chip' + (p.from === value.from && p.to === value.to ? ' on' : '')} onClick={() => onChange(p)}>{l}</button>)}</div>
    <div className="row" style={{ flexWrap: 'nowrap' }}><input type="date" aria-label="Nga data" value={value.from} max={value.to} onChange={e => e.target.value && onChange({ ...value, from: e.target.value })} /><input type="date" aria-label="Deri më" value={value.to} min={value.from} onChange={e => e.target.value && onChange({ ...value, to: e.target.value })} /></div></div>
}

/* ── Zgjedhja e produktit ── */
export function ProductSearch<T extends { id: string; name: string; barcodes: string[]; unit: string; qty: number }>({ products, onPick, autoFocus }: { products: T[]; onPick: (p: T) => void; autoFocus?: boolean }) {
  const [t, set] = useState('')
  const s = t.trim().toLowerCase()
  const hits = s ? products.filter(p => p.name.toLowerCase().includes(s) || p.barcodes.some(b => b.startsWith(s))).slice(0, 8) : []
  const pick = (p: T) => { onPick(p); set('') }
  return <div style={{ position: 'relative' }}><input value={t} autoFocus={autoFocus} placeholder="Kërko ose skano produktin…" aria-label="Kërko produktin" onChange={e => set(e.target.value)}
    onKeyDown={e => { if (e.key !== 'Enter') return; e.preventDefault(); const x = products.find(p => p.barcodes.includes(t.trim())) ?? hits[0]; if (x) pick(x); else if (s) toast('Produkti nuk u gjet.', { bad: true }) }} />
    {hits.length > 0 && <div className="panel flush" style={{ position: 'absolute', zIndex: 5, inset: '100% 0 auto', boxShadow: '0 8px 24px #0003' }}>{hits.map(p => <button type="button" key={p.id} className="btn ghost" style={{ width: '100%', justifyContent: 'space-between', borderRadius: 0 }} onClick={() => pick(p)}><span>{p.name}</span><span className="muted small">{qty(p.qty)} {p.unit}</span></button>)}</div>}</div>
}
