// Kalim i plotë në shfletues mbi serverin demo (APP_DEMO=true). Përdorimi: node e2e/smoke.cjs [url] [dosja e fotove]
const { chromium } = require('playwright')
const assert = require('node:assert/strict')
const url = process.argv[2] || 'http://localhost:8080', dir = process.argv[3]
const step = async (name, f) => { await f(); console.log('✓', name) }

;(async () => {
  const browser = await chromium.launch()
  const ctx = await browser.newContext({ viewport: { width: 1360, height: 850 }, locale: 'sq' })
  await ctx.addInitScript(() => { window.print = () => {} })
  ctx.setDefaultTimeout(8000)
  const page = await ctx.newPage(), errors = (globalThis.errs = [])
  page.on('pageerror', e => errors.push(e.message))
  page.on('console', m => { if (m.type() === 'error' && !/Failed to load resource|ERR_INTERNET/.test(m.text())) errors.push(m.text()) })
  const shot = async (n, p = page) => { if (dir) await p.screenshot({ path: `${dir}/${n}.png` }) }
  const api = p => page.evaluate(p => fetch('/api' + p).then(r => r.json()), p)
  const count = async () => (await api('/sales')).totals.count
  const login = async (p, u) => { await p.goto(url); await p.getByLabel('Përdoruesi').fill(u); await p.getByLabel('Fjalëkalimi', { exact: true }).fill('demo1234'); await p.getByRole('button', { name: 'Kyçu' }).click(); await p.getByText('Mirë se erdhe').waitFor() }
  const scan = async c => { await page.getByLabel('Skano ose kërko produkt').fill(c); await page.keyboard.press('Enter') }

  await page.goto(url); await page.getByLabel('Përdoruesi').waitFor(); await shot('login')
  await step('kyçja dhe paneli', async () => { await login(page, 'pronari'); await page.getByText('Shitjet sot').waitFor(); await shot('dashboard') })
  for (const [path, text] of [['shitjet', 'Historia e shitjeve'], ['mbyllja', 'Barazimi i arkave'], ['produktet', 'Marzha'], ['stoku', 'Vlera e stokut'], ['furnizimi', 'Distributori Qendror'], ['furnizimi?tab=suggest', 'Krijo porosi'], ['klientet', 'Agim Berisha'], ['financat', 'Fitimi neto'], ['raportet', 'Orët më të ngarkuara'], ['punetoret', 'Arta Krasniqi'], ['historia', 'Çfarë'], ['cilesimet', 'Kjo pajisje']])
    await step('faqja ' + path, async () => { await page.goto(url + '/' + path); await page.getByText(text).first().waitFor({ timeout: 6000 }); await shot(path.replace(/\W/g, '-')) })

  await page.goto(url + '/arka'); await page.getByText('Skanoni produktin e parë').waitFor()
  const before = await count()
  await step('shitje me skanim, sasi dhe peshore', async () => {
    await scan('5449000000439'); await scan('2*3830001000011'); await scan('2000101012504')
    await page.locator('.total').getByText('12,71 €').waitFor()  // 1,70 + 2×1,19 + 1,25 kg × 6,90
    await shot('pos')
    await page.getByRole('button', { name: 'Cash', exact: true }).click(); await page.getByLabel('Klienti dha').fill('20'); await page.getByText('7,29 €').waitFor(); await shot('pay')
    await page.keyboard.press('Enter'); await page.getByText(/Shitja #\d+ u regjistrua · Kusuri 7,29/).waitFor()
    assert.equal(await count(), before + 1)
  })
  await step('pa internet: faqja hapet, shitja ruhet, pastaj dërgohet një herë', async () => {
    await page.evaluate(() => navigator.serviceWorker.ready); await page.reload(); await page.getByText('Skanoni produktin e parë').waitFor()
    await ctx.setOffline(true); await page.reload(); await page.getByText('Skanoni produktin e parë').waitFor()
    for (let i = 0; i < 2; i++) { await scan('3830001000028'); await page.keyboard.press('F8'); await page.getByLabel('Klienti dha').waitFor(); await page.keyboard.press('Enter'); await page.getByText('U ruajt në pajisje').first().waitFor(); await page.locator('.total').getByText('0,00 €', { exact: true }).waitFor() }
    await page.getByText('2 pa dërguar').waitFor(); await shot('offline')
    await ctx.setOffline(false); await page.getByText('2 pa dërguar').waitFor({ state: 'detached', timeout: 20000 })
    assert.equal(await count(), before + 3)
  })
  await step('mbyllja e arkës me diferencë', async () => {
    await page.getByRole('button', { name: 'Mbyll arkën' }).click(); await page.getByLabel(/Sa para ka/).fill('100'); await page.getByRole('dialog').getByRole('button', { name: 'Mbyll arkën' }).click()
    await page.getByRole('dialog', { name: 'Arka u mbyll' }).waitFor(); await shot('close'); await page.getByRole('button', { name: 'Mbaro' }).click(); await page.getByText('Paratë në sirtar në fillim').waitFor()
  })
  await step('pranimi i mallit rrit stokun', async () => {
    const stock = async () => (await api('/products')).find(p => p.name === 'Oriz 1kg').qty
    const s0 = await stock()
    await page.goto(url + '/furnizimi'); await page.getByRole('button', { name: 'Prano mall' }).click(); await page.getByRole('dialog').getByLabel('Distributori').selectOption({ label: 'Distributori Qendror' })
    await page.getByLabel('Kërko produktin').fill('oriz'); await page.keyboard.press('Enter'); await page.getByLabel('Sasia: Oriz 1kg').fill('12'); await shot('receive')
    await page.getByRole('button', { name: /^Prano, / }).click(); await page.getByText('Malli u fut në stok').waitFor(); assert.equal(await stock(), s0 + 12)
  })

  const phone = await browser.newContext({ ...require('playwright').devices['iPhone 13'], defaultBrowserType: undefined })
  const m = await phone.newPage(); m.on('pageerror', e => errors.push('telefon: ' + e.message))
  await step('arkëtari në telefon sheh vetëm të vetat', async () => {
    await login(m, 'arketari'); await shot('m-home', m)
    await m.getByRole('button', { name: 'Menyja' }).click(); assert.equal(await m.getByRole('link', { name: 'Financat' }).count(), 0); await shot('m-menu', m)
    await m.goto(url + '/arka'); await m.getByLabel('Paratë në sirtar').fill('50'); await m.getByRole('button', { name: 'Hap arkën' }).click()
    await m.getByRole('button', { name: /Bukë e bardhë/ }).click(); await shot('m-pos', m); await m.getByRole('button', { name: /^Shporta \(/ }).click(); await shot('m-cart', m)
  })
  const wide = []
  await login(m, 'pronari').catch(async () => { await phone.clearCookies(); await m.evaluate(() => localStorage.clear()); await login(m, 'pronari') })
  for (const p of ['', 'shitjet', 'mbyllja', 'produktet', 'stoku', 'furnizimi', 'klientet', 'financat', 'raportet', 'punetoret', 'historia', 'cilesimet']) {
    await m.goto(url + '/' + p); await m.waitForTimeout(350); if (['', 'financat', 'produktet'].includes(p)) await shot('m-' + (p || 'dash'), m)
    if (await m.evaluate(() => { const e = document.querySelector('.page'); return e.scrollWidth > e.clientWidth + 1 || document.documentElement.scrollWidth > innerWidth + 1 })) wide.push(p || '/')
  }
  assert.deepEqual(wide, [], 'faqe që dalin nga ekrani i telefonit')
  assert.deepEqual(errors, [])
  console.log('Të gjitha hapat kaluan.')
  await browser.close()
})().catch(e => { console.error('✗', e.message, globalThis.errs ?? ''); process.exit(1) })
