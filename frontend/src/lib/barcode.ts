export type ScaleMode = 'weight' | 'price'

const validEan13 = (code: string) => {
  if (!/^\d{13}$/.test(code)) return false
  const sum = [...code.slice(0, 12)].reduce((a, d, i) => a + Number(d) * (i % 2 ? 3 : 1), 0)
  return (10 - (sum % 10)) % 10 === Number(code[12])
}

/**
 * Etiketat e peshores: 2X PPPPP VVVVV C, ku P është kodi i artikullit dhe V pesha në gramë ose çmimi në cent
 * (sipas konfigurimit të peshores).
 */
export function parseScale(code: string): { scaleCode: string; value: number } | null {
  if (!code.startsWith('2') || !validEan13(code)) return null
  const value = Number(code.slice(7, 12))
  return value > 0 ? { scaleCode: String(Number(code.slice(2, 7))), value } : null
}

/** «3*5449000000439» = tri copë */
export function parseScan(input: string): { qty: number; code: string } {
  const m = /^(\d+(?:[.,]\d+)?)\s*[*x]\s*(.+)$/i.exec(input.trim())
  return m ? { qty: Number(m[1].replace(',', '.')), code: m[2].trim() } : { qty: 1, code: input.trim() }
}
