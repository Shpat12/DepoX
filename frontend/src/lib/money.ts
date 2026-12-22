/** Llogaritje me numra të plotë (cent dhe mijëshe), që arka dhe serveri të japin gjithmonë të njëjtin total. */
export const cents = (euro: number) => Math.round(euro * 100)
export const milli = (qty: number) => Math.round(qty * 1000)
export const euro = (c: number) => c / 100

/** çmimi × sasia, rrumbullakuar te centi më i afërt (gjysma lart), njësoj si në server */
export const lineGross = (price: number, qty: number) => Math.round((cents(price) * milli(qty)) / 1000)

const nf = new Intl.NumberFormat('de-DE', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const qf = new Intl.NumberFormat('de-DE', { maximumFractionDigits: 3 })
export const money = (v: number | null | undefined) => nf.format(v ?? 0) + ' €'
export const qty = (v: number | null | undefined) => qf.format(v ?? 0)

/** Pranon edhe «1,50» edhe «1.50». Kthen null kur s'është numër. */
export function parseNum(s: string | number | null | undefined): number | null {
  if (typeof s === 'number') return Number.isFinite(s) ? s : null
  let t = (s ?? '').trim().replace(/[€\s]/g, '')
  if (!t) return null
  const c = t.lastIndexOf(','), d = t.lastIndexOf('.')
  if (c > -1 && d > -1) t = c > d ? t.replace(/\./g, '').replace(',', '.') : t.replace(/,/g, '')
  else t = t.replace(',', '.')
  return /^-?\d*\.?\d+$|^-?\d+\.$/.test(t) ? Number(t) : null
}
