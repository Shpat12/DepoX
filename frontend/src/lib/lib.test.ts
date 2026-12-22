import { expect, test } from 'vitest'
import { lineGross, parseNum } from './money'
import { parseScale, parseScan } from './barcode'

test('rrumbullakimi i linjës është gjysma-lart, si në server', () => {
  expect(lineGross(1.99, 3)).toBe(597)
  expect(lineGross(6.9, 0.345)).toBe(238) // 2.3805
  expect(lineGross(0.5, 0.25)).toBe(13) // 0.125 → 0.13
  expect(lineGross(1.15, 1)).toBe(115)
})
test('numrat me presje dhe pikë', () => {
  expect(parseNum('1,50')).toBe(1.5)
  expect(parseNum('1.234,56 €')).toBe(1234.56)
  expect(parseNum('1,234.56')).toBe(1234.56)
  expect(parseNum('')).toBeNull()
  expect(parseNum('12abc')).toBeNull()
})
test('barkodi i peshores', () => {
  expect(parseScale('2000101012504')).toEqual({ scaleCode: '101', value: 1250 })
  expect(parseScale('2000101012503')).toBeNull()
  expect(parseScale('5449000000439')).toBeNull()
})
test('shumëzimi gjatë skanimit', () => {
  expect(parseScan('3*5449000000439')).toEqual({ qty: 3, code: '5449000000439' })
  expect(parseScan('kos')).toEqual({ qty: 1, code: 'kos' })
})
