import { money, qty } from './money'
import { METHODS, type Business, type Store } from './types'

const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)

export function printHtml(body: string, css: string) {
  const f = document.createElement('iframe')
  f.style.cssText = 'position:fixed;width:0;height:0;border:0;right:0;bottom:0'
  f.srcdoc = `<!doctype html><meta charset="utf-8"><style>${css}</style>${body}`
  f.onload = () => {
    const w = f.contentWindow!
    w.onafterprint = () => f.remove()
    w.focus()
    w.print()
    setTimeout(() => f.remove(), 120000)
  }
  document.body.append(f)
}

export interface Receipt {
  number?: number; soldAt: string; cashier: string; register?: string; customer?: string; discount: number; total: number; tendered?: number | null
  items: { name: string; qty: number; unit: string; unitPrice: number; discount: number; total: number; vatRate: number }[]
  payments: { method: string; amount: number }[]
}

export function receiptHtml(r: Receipt, b: Business, s?: Store) {
  const vat = new Map<number, number>()
  if (b.vatRegistered) for (const i of r.items) vat.set(i.vatRate, (vat.get(i.vatRate) ?? 0) + (i.total * i.vatRate) / (100 + i.vatRate))
  const row = (a: string, c: string, cls = '') => `<div class="r ${cls}"><span>${esc(a)}</span><span>${esc(c)}</span></div>`
  const change = r.tendered ? r.tendered - (r.payments.find(p => p.method === 'cash')?.amount ?? 0) : 0
  return `<main><h1>${esc(b.name)}</h1><p>${[s && s.name !== b.name ? s.name : '', s?.address || b.address, b.taxNumber ? 'NUI: ' + b.taxNumber : '', s?.phone || b.phone].filter(Boolean).map(esc).join('<br>')}</p><hr>
${row(r.number ? 'Nr. ' + r.number : 'Pa internet', new Date(r.soldAt).toLocaleString('sq'))}${row('Arkëtari', r.cashier)}${r.customer ? row('Klienti', r.customer) : ''}<hr>
${r.items.map(i => `<div>${esc(i.name)}</div>${row(`  ${qty(i.qty)} ${i.unit} × ${money(i.unitPrice)}`, money(i.total + i.discount))}${i.discount ? row('  Zbritje', '-' + money(i.discount)) : ''}`).join('')}<hr>
${row('TOTALI', money(r.total), 'big')}${[...vat].filter(([k]) => k > 0).map(([k, v]) => row(`Prej tyre TVSH ${k}%`, money(v))).join('')}
${r.payments.map(p => row(METHODS[p.method], money(p.amount))).join('')}${change > 0 ? row('Dhënë', money(r.tendered)) + row('Kusuri', money(change)) : ''}<hr>
<p>${esc(b.receiptFooter)}</p><p class="s">Ky dokument nuk është kupon fiskal</p></main>`
}
export const RECEIPT_CSS = `@page{size:80mm auto;margin:0}body{margin:0}main{width:72mm;padding:3mm 4mm 8mm;box-sizing:border-box;font:12px/1.4 ui-monospace,Consolas,monospace;color:#000}
h1{font-size:16px;text-align:center;margin:0}p{text-align:center;margin:4px 0}.s{font-size:10px}hr{border:0;border-top:1px dashed #000;margin:6px 0}.r{display:flex;justify-content:space-between;gap:8px;white-space:pre-wrap}.r span:last-child{white-space:nowrap}.big{font-size:17px;font-weight:700}`
export const printReceipt = (r: Receipt, b: Business, s?: Store) => printHtml(receiptHtml(r, b, s), RECEIPT_CSS)

/** Etiketa rafti 60×40 mm me çmim dhe barkod */
export async function printLabels(list: { name: string; unit: string; salePrice: number; barcodes: string[] }[]) {
  const { default: JsBarcode } = await import('jsbarcode')
  const html = list.map(p => {
    const code = p.barcodes[0]
    let svg = ''
    if (code) {
      const el = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
      try { JsBarcode(el, code, { height: 34, width: 1.5, fontSize: 12, margin: 0 }); svg = el.outerHTML } catch { svg = '' }
    }
    return `<section><b>${esc(p.name)}</b><strong>${esc(money(p.salePrice))}</strong><small>për ${esc(p.unit)}</small>${svg}</section>`
  }).join('')
  printHtml(html, `@page{size:60mm 40mm;margin:0}body{margin:0;font-family:Arial,sans-serif}section{width:60mm;height:40mm;box-sizing:border-box;padding:2.5mm;display:flex;flex-direction:column;align-items:center;justify-content:space-between;page-break-after:always;overflow:hidden}
b{font-size:12px;text-align:center;line-height:1.15}strong{font-size:25px;line-height:1}small{font-size:9px}svg{max-width:52mm;height:12mm}`)
}
