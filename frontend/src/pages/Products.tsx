import { useMemo, useState } from 'react'
import { Camera, Plus, Tag, Upload } from 'lucide-react'
import { lazy, Suspense } from 'react'
import { api, qs } from '../lib/api'
import { money, parseNum, qty } from '../lib/money'
import { printLabels } from '../lib/print'
import type { Category, Product } from '../lib/types'
import { useSession } from '../session'
import { Ask, Field, Form, Load, Modal, Num, Table, toast, useAction, useApi } from '../ui'

const Scanner = lazy(() => import('../Scanner'))
const UNITS = ['copë', 'kg', 'l', 'pako', 'm', 'arkë']
const str = (n?: number | null) => n == null ? '' : String(n).replace('.', ',')

export default function Products() {
  const { storeId, can } = useSession()
  const q = useApi<Product[]>('/products' + qs({ storeId }))
  const cats = useApi<Category[]>('/categories')
  const [text, setText] = useState(''), [cat, setCat] = useState('')
  const [edit, setEdit] = useState<Product | 'new' | null>(null)
  const [dialog, setDialog] = useState<'' | 'import' | 'cats' | 'labels'>('')
  const costs = can('products.cost'), manage = can('products.manage')
  const rows = useMemo(() => { const s = text.trim().toLowerCase(); return (q.data ?? []).filter(p => (!cat || p.categoryId === cat) && (!s || p.name.toLowerCase().includes(s) || p.barcodes.some(b => b.includes(s)))) }, [q.data, text, cat])
  return <div className="stack"><div className="head"><h1>Produktet</h1><button className="btn" disabled={!rows.length} onClick={() => rows.length > 60 ? setDialog('labels') : printLabels(rows)}><Tag />Etiketa ({rows.length})</button>{manage && <><button className="btn" onClick={() => setDialog('cats')}>Kategoritë</button>{can('products.price') && <button className="btn" onClick={() => setDialog('import')}><Upload />Importo CSV</button>}<button className="btn primary" onClick={() => setEdit('new')}><Plus />Produkt i ri</button></>}</div>
    <div className="row"><input style={{ flex: '2 1 220px' }} placeholder="Emri ose barkodi" aria-label="Kërko produkt" value={text} onChange={e => setText(e.target.value)} /><select style={{ flex: '1 1 160px' }} aria-label="Kategoria" value={cat} onChange={e => setCat(e.target.value)}><option value="">Çdo kategori</option>{cats.data?.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}</select></div>
    <Load q={q}><div className="panel flush"><Table rows={rows} onRow={manage || can('products.price') ? p => setEdit(p) : undefined} empty={q.data?.length ? 'Asnjë produkt për këtë kërkim.' : 'Nuk keni ende produkte. Shtoni të parin ose importoni listën nga Excel (CSV).'} cols={[
      { h: 'Produkti', c: p => <>{p.name}<div className="muted small">{p.barcodes[0] ?? (p.scaleCode ? 'Peshore ' + p.scaleCode : 'Pa barkod')}</div></> }, { h: 'Kategoria', hideM: true, c: p => p.category ?? '—' }, ...(costs ? [{ h: 'Blerja', num: true, hideM: true, c: (p: Product) => money(p.costPrice) }] : []), { h: 'Shitja', num: true, c: p => <b>{money(p.salePrice)}</b> },
      ...(costs ? [{ h: 'Marzha', num: true, hideM: true, c: (p: Product) => p.salePrice ? <span className={p.costPrice! >= p.salePrice ? 'neg' : ''}>{Math.round((1 - p.costPrice! / p.salePrice) * 100)}%</span> : '—' }] : []), { h: 'Stoku', num: true, c: p => <span className={p.qty <= 0 ? 'neg' : ''}>{qty(p.qty)} {p.unit}</span> }]} /></div></Load>
    {edit && (manage ? <ProductForm p={edit === 'new' ? undefined : edit} cats={cats.data ?? []} onClose={() => setEdit(null)} onDone={() => { setEdit(null); q.reload(); cats.reload() }} /> : <PriceForm p={edit as Product} onClose={() => setEdit(null)} onDone={() => { setEdit(null); q.reload() }} />)}
    {dialog === 'import' && <ImportCsv onClose={() => setDialog('')} onDone={() => { setDialog(''); q.reload(); cats.reload() }} />}
    {dialog === 'cats' && <Categories list={cats.data ?? []} reload={cats.reload} onClose={() => { setDialog(''); q.reload() }} />}
    {dialog === 'labels' && <Ask title="Printo etiketat" danger={`Do të printohen ${rows.length} etiketa. Filtroni listën nëse ju duhen më pak.`} submit="Printo" onClose={() => setDialog('')} onOk={() => printLabels(rows)} />}</div>
}
function PriceForm({ p, onClose, onDone }: { p: Product; onClose: () => void; onDone: () => void }) {
  const [v, set] = useState(str(p.salePrice))
  const { busy, run } = useAction()
  return <Modal title={p.name} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={() => run(async () => { await api(`/products/${p.id}/price`, { method: 'PUT', body: { salePrice: parseNum(v) } }); toast('Çmimi u ndryshua.'); onDone() })}><Field label="Çmimi i shitjes" wide><Num value={v} onChange={set} className="cash-in" autoFocus required /></Field></Form></Modal>
}
export function ProductForm({ p, cats, onClose, onDone, barcode }: { p?: Product; cats: Category[]; onClose: () => void; onDone: () => void; barcode?: string }) {
  const { me, store, can } = useSession()
  const [f, setF] = useState({ name: p?.name ?? '', codes: p?.barcodes.join(', ') ?? barcode ?? '', categoryId: p?.categoryId ?? '', newCat: '', unit: p?.unit ?? 'copë', sale: str(p?.salePrice), cost: str(p?.costPrice), vat: str(p?.vatRate ?? me.business!.defaultVat), min: str(p?.minStock ?? 0), scale: p?.scaleCode ?? '', quick: p?.quick ?? false, stock: '' })
  const [scan, setScan] = useState(false), [del, setDel] = useState(false)
  const { busy, run } = useAction()
  const set = (k: keyof typeof f) => (v: string) => setF(x => ({ ...x, [k]: v }))
  const sale = parseNum(f.sale), cost = parseNum(f.cost)
  const save = () => run(async () => {
    if (sale == null) throw new Error('Çmimi i shitjes nuk është i vlefshëm.')
    const categoryId = f.categoryId === '+' ? (await api<{ id: string }>('/categories', { body: { name: f.newCat } })).id : f.categoryId || null
    const body = { name: f.name, barcodes: f.codes.split(/[\s,;]+/).filter(Boolean), categoryId, unit: f.unit, salePrice: sale, costPrice: cost, vatRate: parseNum(f.vat) ?? 0, minStock: parseNum(f.min) ?? 0, scaleCode: f.scale || null, quick: f.quick, storeId: store.id, initialStock: p ? null : parseNum(f.stock) }
    await api(p ? '/products/' + p.id : '/products', { method: p ? 'PUT' : 'POST', body })
    toast(p ? 'Produkti u ruajt.' : 'Produkti u shtua.')
    onDone()
  })
  return <Modal title={p ? p.name : 'Produkt i ri'} onClose={onClose}><Form busy={busy} onCancel={onClose} onSubmit={save} two extra={p && <button type="button" className="btn danger" style={{ marginRight: 'auto' }} onClick={() => setDel(true)}>Fshi</button>}>
    <Field label="Emri" wide><input value={f.name} onChange={e => set('name')(e.target.value)} required autoFocus={!p} maxLength={160} /></Field>
    <Field label="Barkodi" wide hint="Disa barkode ndahen me presje"><div className="row" style={{ flexWrap: 'nowrap' }}><input value={f.codes} onChange={e => set('codes')(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') e.preventDefault() }} /><button type="button" className="btn icon" aria-label="Skano" onClick={() => setScan(!scan)}><Camera /></button></div></Field>
    {scan && <div className="wide"><Suspense fallback="…"><Scanner onCode={c => { setF(x => ({ ...x, codes: x.codes.includes(c) ? x.codes : [x.codes, c].filter(Boolean).join(', ') })); setScan(false) }} /></Suspense></div>}
    <Field label="Kategoria"><select value={f.categoryId} onChange={e => set('categoryId')(e.target.value)}><option value="">Pa kategori</option>{cats.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}<option value="+">+ Kategori e re</option></select></Field>
    {f.categoryId === '+' ? <Field label="Emri i kategorisë"><input value={f.newCat} onChange={e => set('newCat')(e.target.value)} required /></Field> : null}
    <Field label="Njësia"><select value={f.unit} onChange={e => set('unit')(e.target.value)}>{[...new Set([...UNITS, f.unit])].map(u => <option key={u}>{u}</option>)}</select></Field>
    {can('products.cost') && <Field label="Çmimi i blerjes" hint="Me TVSH"><Num value={f.cost} onChange={set('cost')} placeholder="0,00" /></Field>}
    <Field label="Çmimi i shitjes" hint={sale && cost ? `Marzha ${Math.round((1 - cost / sale) * 100)}%` : 'Me TVSH'}><Num value={f.sale} onChange={set('sale')} required placeholder="0,00" disabled={!!p && !can('products.price')} /></Field>
    <Field label="TVSH %"><Num value={f.vat} onChange={set('vat')} required /></Field><Field label="Stoku minimal" hint="Njoftohesh nën këtë sasi"><Num value={f.min} onChange={set('min')} /></Field>
    {!p && can('stock.adjust') && <Field label="Stoku fillestar" hint={store.name}><Num value={f.stock} onChange={set('stock')} placeholder="0" /></Field>}<Field label="Kodi i peshores" hint="Vetëm për mallra me peshë"><input inputMode="numeric" value={f.scale} onChange={e => set('scale')(e.target.value)} maxLength={5} /></Field>
    <label className="check wide"><input type="checkbox" checked={f.quick} onChange={e => setF({ ...f, quick: e.target.checked })} />Shfaqe te butonat e shpejtë në arkë (për bukë, perime etj.)</label></Form>
    {del && p && <Ask title={`Fshi «${p.name}»`} danger="Produkti hiqet nga arka dhe katalogu. Shitjet e kaluara ruhen." submit="Fshi produktin" onClose={() => setDel(false)} onOk={async () => { await api('/products/' + p.id, { method: 'DELETE' }); toast('Produkti u fshi.'); onDone() }} />}</Modal>
}
function Categories({ list, reload, onClose }: { list: Category[]; reload: () => void; onClose: () => void }) {
  const [name, setName] = useState(''), [edit, setEdit] = useState<Category | null>(null), [del, setDel] = useState<Category | null>(null)
  const { busy, run } = useAction()
  return <Modal title="Kategoritë" onClose={onClose}><div className="stack"><Form submit={edit ? 'Riemërto' : 'Shto'} busy={busy} onCancel={edit ? () => { setEdit(null); setName('') } : undefined} onSubmit={() => run(async () => { await api('/categories' + (edit ? '/' + edit.id : ''), { method: edit ? 'PUT' : 'POST', body: { name } }); setName(''); setEdit(null); reload() })}><Field label={edit ? `Emri i ri për «${edit.name}»` : 'Kategori e re'} wide><input value={name} onChange={e => setName(e.target.value)} required /></Field></Form>
    <ul className="list">{list.map(c => <li key={c.id}><span className="grow">{c.name}</span><button className="btn sm" onClick={() => { setEdit(c); setName(c.name) }}>Riemërto</button><button className="btn sm danger" onClick={() => setDel(c)}>Fshi</button></li>)}</ul></div>
    {del && <Ask title={`Fshi «${del.name}»`} danger="Produktet e saj mbeten pa kategori." submit="Fshi" onClose={() => setDel(null)} onOk={async () => { await api('/categories/' + del.id, { method: 'DELETE' }); reload() }} />}</Modal>
}

/* ── Importi CSV ── */
const HEADS: Record<string, string[]> = { name: ['emri', 'produkti', 'name', 'emertimi', 'artikulli'], barcode: ['barkodi', 'barcode', 'kodi', 'ean'], category: ['kategoria', 'category', 'grupi'], unit: ['njesia', 'unit', 'njm'], salePrice: ['cmimi shitjes', 'cmimi i shitjes', 'shitja', 'cmimi', 'price'], costPrice: ['cmimi blerjes', 'cmimi i blerjes', 'blerja', 'kosto', 'cost'], vatRate: ['tvsh', 'vat'], minStock: ['minimumi', 'stoku minimal', 'min'], stock: ['stoku', 'sasia', 'stock', 'gjendja'] }
const plain = (s: string) => s.trim().toLowerCase().replace(/ë/g, 'e').replace(/ç/g, 'c').replace(/[%_]/g, ' ').trim()
function parseCsv(text: string): string[][] {
  const first = text.split('\n')[0]
  const sep = [';', '\t', ','].sort((a, b) => first.split(b).length - first.split(a).length)[0]
  const rows: string[][] = [[]]
  let cell = '', quoted = false
  for (let i = 0; i < text.length; i++) {
    const c = text[i]
    if (quoted) { if (c === '"') { if (text[i + 1] === '"') { cell += '"'; i++ } else quoted = false } else cell += c }
    else if (c === '"') quoted = true
    else if (c === sep) { rows.at(-1)!.push(cell); cell = '' }
    else if (c === '\n') { rows.at(-1)!.push(cell); cell = ''; rows.push([]) }
    else if (c !== '\r') cell += c
  }
  rows.at(-1)!.push(cell)
  return rows.filter(r => r.some(x => x.trim()))
}
function ImportCsv({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const { store } = useSession()
  const [rows, setRows] = useState<Record<string, string | number | null>[]>([]), [err, setErr] = useState('')
  const { busy, run } = useAction()
  const read = async (file?: File) => {
    if (!file) return
    setErr(''); setRows([])
    const buf = await file.arrayBuffer()
    let text: string
    try { text = new TextDecoder('utf-8', { fatal: true }).decode(buf) } catch { text = new TextDecoder('windows-1252').decode(buf) }
    const [head, ...body] = parseCsv(text)
    const map = (head ?? []).map(h => Object.keys(HEADS).find(k => HEADS[k].includes(plain(h))))
    if (!map.includes('name') || !map.includes('salePrice')) { setErr('Rreshti i parë duhet të ketë së paku kolonat «Emri» dhe «Çmimi i shitjes».'); return }
    const out: Record<string, string | number | null>[] = []
    for (const [n, r] of body.entries()) {
      const o: Record<string, string | number | null> = {}
      for (const [i, k] of map.entries()) if (k) {
        const v = (r[i] ?? '').trim()
        if (['name', 'barcode', 'category', 'unit'].includes(k)) o[k] = v
        else { const x = parseNum(v); if (v && x == null) { setErr(`Rreshti ${n + 2}: «${v}» nuk është numër.`); return } o[k] = x }
      }
      // Excel i kthen barkodet e gjata në 5.449E+12 dhe i humb shifrat.
      if (/e\+/i.test(String(o.barcode ?? ''))) { setErr(`Rreshti ${n + 2}: barkodi «${o.barcode}» është prishur nga Excel. Vendoseni kolonën si «Text» dhe ruajeni përsëri.`); return }
      out.push(o)
    }
    setRows(out)
  }
  const template = () => { const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['\ufeffEmri;Barkodi;Kategoria;Njësia;Çmimi i shitjes;Çmimi i blerjes;TVSH;Stoku minimal;Stoku\nQumësht 1L;3830001000011;Bulmet;copë;1,19;0,92;8;24;60\n'], { type: 'text/csv' })); a.download = 'produktet-shembull.csv'; a.click(); URL.revokeObjectURL(a.href) }
  return <Modal title="Importo produktet" onClose={onClose} wide><div className="stack"><p>Ruajeni listën nga Excel si CSV dhe zgjidheni këtu. Produktet me barkod ekzistues përditësohen, të tjerat shtohen. Stoku hyn te «{store.name}».</p><div className="row"><input type="file" accept=".csv,.txt,text/csv" aria-label="Skedari CSV" onChange={e => read(e.target.files?.[0])} /><button className="btn sm" onClick={template}>Shkarko shembullin</button></div>
    {err && <div className="note bad">{err}</div>}{rows.length > 0 && <><Table rows={rows.slice(0, 6)} id={r => String(r.name) + r.barcode} cols={[{ h: 'Emri', c: r => r.name }, { h: 'Barkodi', c: r => r.barcode || '—' }, { h: 'Kategoria', c: r => r.category || '—' }, { h: 'Shitja', num: true, c: r => money(r.salePrice as number) }, { h: 'Stoku', num: true, c: r => r.stock == null ? '—' : qty(r.stock as number) }]} /><div className="actions"><span className="muted" style={{ marginRight: 'auto' }}>{rows.length} produkte gati</span><button className="btn" onClick={onClose}>Anulo</button><button className="btn primary" disabled={busy} onClick={() => run(async () => { const r = await api<{ created: number; updated: number }>('/products/import', { body: { storeId: store.id, rows } }); toast(`${r.created} të reja, ${r.updated} të përditësuara.`); onDone() })}>{busy ? 'Duke importuar…' : 'Importo'}</button></div></>}</div></Modal>
}
