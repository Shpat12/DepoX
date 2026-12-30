#!/usr/bin/env python3
"""Dy a më shumë veta në të njëjtin çast: çdo veprim që ndryshon diçka niset njëherësh nga disa punëtorë, pastaj një stuhi veprimesh të rastit.
Asnjë 5xx, dhe në fund stoku, borxhet, arkat, faturat dhe historia dalin saktë nga vetë databaza.

    python3 simulimi/gara.py http://localhost:8111 postgresql://…/databaza [sekonda] [fara]"""
import collections, datetime, http.client, json, os, random, sys, threading, time, urllib.parse, uuid
import psycopg
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'security'))
import telefoni

U, DB = urllib.parse.urlparse(sys.argv[1]), sys.argv[2]
SECONDS, SEED = float(sys.argv[3]) if len(sys.argv) > 3 else 40, int(sys.argv[4]) if len(sys.argv) > 4 else 1
rnd, local, bad, codes, broken = random.Random(SEED), threading.local(), [], collections.Counter(), []
new = lambda: str(uuid.uuid4())
today = datetime.date.today().isoformat()


def call(method, path, body=None, token=None):
    if not getattr(local, 'c', None): local.c = http.client.HTTPConnection(U.hostname, U.port, timeout=60)
    try:
        local.c.request(method, '/api' + path, None if body is None else json.dumps(body), {'Content-Type': 'application/json', **({'Authorization': 'Bearer ' + token} if token else {})})
        r = local.c.getresponse(); raw = r.read()
    except (http.client.HTTPException, OSError) as e:
        local.c = None
        broken.append(f'{method} {path}: {e!r}')
        return 599, None
    out = json.loads(raw) if raw[:1] in b'{[' else None
    codes[r.status] += 1
    if r.status >= 500: broken.append(f'{r.status} {method} {path} {json.dumps(body)[:200]} → {raw[:160]}')
    return r.status, out


def ok(*a):
    s, r = call(*a)
    if s != 200: raise SystemExit(f'Përgatitja: {a[:3]} → {s} {r}')
    return r


def together(name, jobs, want=None):
    """Të gjitha në të njëjtin çast. want: sa duhet të kalojnë (numër ose funksion)."""
    gate, out = threading.Barrier(len(jobs)), [None] * len(jobs)
    def one(i):
        call('GET', '/info')  # lidhja hapet para garës
        gate.wait(); out[i] = call(*jobs[i])
    ts = [threading.Thread(target=one, args=(i,)) for i in range(len(jobs))]
    [t.start() for t in ts]; [t.join() for t in ts]
    good = sum(1 for s, _ in out if s == 200)
    if want is not None and not (want(good) if callable(want) else good == want):
        bad.append(f'{name}: kaluan {good} nga {len(jobs)}: ' + '; '.join(f'{s} {(r or {}).get("message", "") if isinstance(r, dict) else ""}' for s, r in out)[:400])
    return out


# ── Marketi: dy pika, pronari dhe një menaxher, dy arkëtarë ──
admin, _ = telefoni.admin(lambda p, b, t: ok('POST', p, b, t))
tag = uuid.uuid4().hex[:6]
ok('POST', '/admin/businesses', dict(name='Gara', ownerName='Pronari', username='g' + tag, password='fillestar-77', trialMonths=2), admin)


def enter(user):
    t = ok('POST', '/auth/login', dict(username=user, password='fillestar-77'))['token']
    ok('POST', '/auth/password', dict(current='fillestar-77', next='dielli-mbi-mal'), t)
    return t


T = enter('g' + tag)
me = ok('GET', '/auth/me', None, T)
B, S1 = me['business']['id'], me['stores'][0]['id']
ok('PUT', '/settings/business', dict(name='Gara', taxNumber='810000000', address='Rr. A', phone='044', vatRegistered=True, defaultVat=18, receiptFooter='', expiryAlertDays=7, stockPolicy='allow'), T)
ok('PUT', '/settings/invoice', dict(legalName='Gara SH.P.K.', vatNumber='330000000', bankName='B', bankAccount='1'), T)
S2 = ok('POST', '/settings/stores', dict(name='Pika 2', active=True), T)['id']
roles = {r['name']: r['id'] for r in ok('GET', '/staff/roles', None, T)}
people = [T]
for i, role in enumerate(['Menaxher', 'Arkëtar', 'Arkëtar']):
    ok('POST', '/staff', dict(fullName=f'P{i}', username=f'p{i}{tag}', password='fillestar-77', active=True, allStores=True, storeIds=[], roleIds=[roles[role]], granted=[], denied=[]), T)
    people.append(enter(f'p{i}{tag}'))
who = lambda i: people[i % len(people)]
goods = [ok('POST', '/products', dict(name=f'Malli {i}', barcodes=[f'99{i:06d}'], unit='copë', salePrice=1 + i, costPrice=.5, vatRate=18, minStock=0, quick=False, storeId=S1, initialStock=1000), T)['id'] for i in range(6)]
price = {p: 1.0 + i for i, p in enumerate(goods)}
regs = [r['id'] for r in ok('GET', '/settings/registers', None, T) if r['storeId'] == S1]
while len(regs) < 3: regs.append(ok('POST', '/settings/registers', dict(storeId=S1, name=f'Arka {len(regs) + 1}', active=True), T)['id'])
shift = {}


def opened(r):
    ok('POST', '/shifts/open', dict(id=(i := new()), registerId=r, openingFloat=100), T); shift[r] = i


for r in regs[:2]: opened(r)
debtor = ok('POST', '/customers', dict(name='Borxhliu', openingDebt=50, creditLimit=100000), T)['id']
firm = ok('POST', '/customers', dict(name='Firma', company=True, taxNumber='811234567', address='Rr. B', creditLimit=100000, dueDays=30), T)['id']
supplier = ok('POST', '/supply/suppliers', dict(name='Furnizuesi'), T)['id']


def sale(r=None, method='cash', qty=1, p=None, **more):
    r, p = r or regs[0], p or goods[0]
    return dict(id=new(), registerId=r, shiftId=shift[r], offline=False, items=[dict(productId=p, qty=qty, unitPrice=price[p])], payments=[dict(method=method, amount=round(price[p] * qty, 2))], **more)


def sold(**k):
    s = sale(**k); ok('POST', '/sales', s, T); return s['id'], ok('GET', f'/sales/{s["id"]}', None, T)['items'][0]['id']


def bought(total=10, **k):
    b = dict(id=new(), storeId=S1, supplierId=supplier, invoiceNumber='F' + new()[:8], items=[dict(productId=goods[1], qty=total, unitCost=1)], confirmed=True, **k)
    ok('POST', '/supply/purchases', b, T); return b['id']


N = 6
all_ = lambda method, path, body: [(method, path, body() if callable(body) else body, who(i)) for i in range(N)]
mine = lambda method, path, body: [(method, path, body() if callable(body) else body, T) for _ in range(N)]
for turn in range(6):
    # ── Arka ──
    one = sale()
    together('e njëjta shitje gjashtë herë', all_('POST', '/sales', one))
    s, item = sold(qty=3)
    together('kthim i tërë nga gjashtë veta', mine('POST', f'/sales/{s}/return', lambda: dict(id=new(), registerId=regs[0], reason='x', method='cash', restock=True, items=[dict(saleItemId=item, qty=3)])), 1)
    s, item = sold(qty=5)
    together('kthime nga 2 copë prej 5', mine('POST', f'/sales/{s}/return', lambda: dict(id=new(), registerId=regs[0], reason='x', method='cash', restock=True, items=[dict(saleItemId=item, qty=2)])), 2)
    s, item = sold(qty=2)
    together('anulim gjashtë herë', mine('POST', f'/sales/{s}/void', dict(reason='x')), lambda n: n >= 1)
    s, item = sold(qty=2)
    out = together('anulim kundër kthimit', [('POST', f'/sales/{s}/void', dict(reason='x'), T), ('POST', f'/sales/{s}/return', dict(id=new(), registerId=regs[0], reason='x', method='cash', restock=True, items=[dict(saleItemId=item, qty=1)]), T)] * 2, lambda n: n >= 1)
    together('hapje e së njëjtës arkë', all_('POST', '/shifts/open', lambda: dict(id=new(), registerId=regs[2], openingFloat=10)), 1)
    shift[regs[2]] = next(r['id'] for r in ok('GET', f'/shifts?storeId={S1}', None, T) if not r.get('closedAt') and r['register'] == next(x['name'] for x in ok('GET', '/settings/registers', None, T) if x['id'] == regs[2]))
    k = shift[regs[2]]
    together('shitje, para dhe mbyllje njëherësh', [('POST', f'/shifts/{k}/close', dict(countedCash=10), T), ('POST', '/sales', sale(r=regs[2]), T), ('POST', '/sales', sale(r=regs[2]), who(2)), ('POST', f'/shifts/{k}/cash', dict(type='out', amount=3, note='x'), T), ('POST', f'/shifts/{k}/close', dict(countedCash=12), who(1))])
    # ── Borxhi ──
    c = ok('POST', '/customers', dict(name='K' + new()[:8], openingDebt=100, creditLimit=1000), T)['id']
    together('borxhi 100 paguhet gjashtë herë', mine('POST', f'/customers/{c}/payments', lambda: dict(id=new(), amount=100, method='bank')), 1)
    c = ok('POST', '/customers', dict(name='L' + new()[:8], openingDebt=0, creditLimit=10), T)['id']
    together('limiti 10, gjashtë shitje nga 4', mine('POST', '/sales', lambda: sale(method='credit', qty=4, customerId=c)), 2)
    c = ok('POST', '/customers', dict(name='D' + new()[:8]), T)['id']
    together('fshirje klienti kundër shitjes me borxh', [('DELETE', f'/customers/{c}', None, T), ('POST', '/sales', sale(method='credit', customerId=c), T)] * 2)
    # ── Furnizimi ──
    b = bought()
    together('fatura e furnizuesit paguhet gjashtë herë', mine('POST', '/supply/payments', lambda: dict(id=new(), supplierId=supplier, purchaseId=b, storeId=S1, amount=10, method='bank')), 1)
    o = ok('POST', '/supply/orders', dict(storeId=S1, supplierId=supplier, items=[dict(productId=goods[1], qty=5, unitCost=1)]), T)['id']
    together('porosia pranohet dy herë dhe anulohet', [('POST', '/supply/purchases', dict(id=new(), storeId=S1, supplierId=supplier, orderId=o, items=[dict(productId=goods[1], qty=5, unitCost=1)], confirmed=True), T) for _ in range(3)] + [('POST', f'/supply/orders/{o}/cancel', {}, T)] * 2, 1)
    d = ok('POST', '/supply/suppliers', dict(name='Fs' + new()[:8]), T)['id']
    together('fshirje furnizuesi kundër pranimit', [('DELETE', f'/supply/suppliers/{d}', None, T), ('POST', '/supply/purchases', dict(id=new(), storeId=S1, supplierId=d, items=[dict(productId=goods[1], qty=1, unitCost=1)], confirmed=True), T)] * 2)
    together('kthim te furnizuesi', mine('POST', '/supply/returns', lambda: dict(id=new(), storeId=S1, supplierId=supplier, items=[dict(productId=goods[1], qty=1, unitCost=1)], reason='x', fromDebt=1)))
    # ── Stoku dhe produktet ──
    p = ok('POST', '/products', dict(name='T' + new()[:8], unit='copë', salePrice=1, costPrice=.5, vatRate=18, quick=False, storeId=S1, initialStock=10), T)['id']
    together('transfer 6 copë prej 10', mine('POST', '/stock/transfer', dict(fromStoreId=S1, toStoreId=S2, items=[dict(productId=p, qty=6)])), 1)
    together('transfere në të dy drejtimet', [('POST', '/stock/transfer', dict(fromStoreId=a, toStoreId=z, items=[dict(productId=g, qty=1) for g in l]), T) for a, z, l in [(S1, S2, goods), (S2, S1, goods[::-1])] * 3])
    together('numërim kundër shitjeve', [('POST', '/stock/inventory', dict(storeId=S1, items=[dict(productId=goods[2], counted=500)]), T)] * 2 + [('POST', '/sales', sale(p=goods[2]), who(i)) for i in range(4)])
    code = new()[:12]
    together('i njëjti barkod', mine('POST', '/products', lambda: dict(name='B' + new()[:8], barcodes=[code], unit='copë', salePrice=1, vatRate=18, quick=False, storeId=S1)), 1)
    together('çmimi ndryshon gjatë shitjes', [('PUT', f'/products/{goods[3]}/price', dict(salePrice=price[goods[3]]), T)] * 2 + [('POST', '/sales', sale(p=goods[3]), who(i)) for i in range(4)])
    together('produkti fshihet kundër shitjes', [('DELETE', f'/products/{p}', None, T)] * 2 + [('POST', '/stock/adjust', dict(storeId=S1, productId=p, type='waste', qty=1, note='x'), T)] * 2)
    # ── Faturat ──
    nui = str(812000000 + rnd.randint(0, 999999))
    out = together('i njëjti biznes nga tri arka', all_('POST', '/pos/buyers', lambda: dict(id=new(), name='Biz', taxNumber=nui, address='Rr. C')))
    ids = {r['id'] for s, r in out if s == 200}
    if len(ids) > 1: bad.append(f'i njëjti NUI: {len(ids)} biznese')
    together('gjashtë fatura njëherësh', all_('POST', '/sales', lambda: sale(method='card', customerId=firm, doc='invoice')), 6)
    for _ in range(3): sold(method='credit', customerId=firm, doc='monthly')
    together('fatura e muajit nga gjashtë veta', mine('POST', '/invoices/monthly', dict(customerId=firm, month=today[:8] + '01')), 1)
    s, item = sold(method='credit', customerId=firm)
    together('shitja bëhet faturë, anulohet, kthehet', [('POST', f'/invoices/sales/{s}', dict(customerId=firm), T)] * 2 + [('POST', f'/sales/{s}/void', dict(reason='x'), T), ('POST', f'/sales/{s}/return', dict(id=new(), registerId=regs[0], reason='x', method='credit', restock=True, items=[dict(saleItemId=item, qty=1)]), T)])
    f = dict(id=new(), storeId=S1, customerId=firm, items=[dict(productId=goods[4], qty=2, unitPrice=price[goods[4]])])
    ok('POST', '/proformas', f, T)
    together('profatura paguhet dhe anulohet', [('POST', f'/proformas/{f["id"]}/paid', dict(saleId=new(), registerId=regs[0], amount=round(2 * price[goods[4]], 2), method='bank'), T) for _ in range(4)] + [('POST', f'/proformas/{f["id"]}/cancel', {}, T)] * 2, lambda n: n in (1, 2))
    # ── Paratë dhe njerëzit ──
    e = dict(id=new(), storeId=S1, category='Rryma', amount=7, method='till', registerId=regs[0], spentOn=today)
    ok('POST', '/expenses', e, T)
    together('shpenzimi fshihet gjashtë herë', mine('DELETE', f'/expenses/{e["id"]}', None), lambda n: n >= 1)
    h = dict(id=new(), storeId=S1, category='Qiraja', amount=9, day=1, every=1, startsOn=today)
    ok('POST', '/expenses/recurring', h, T)
    together('i njëjti muaj i një fature paguhet', mine('POST', '/expenses', lambda: dict(id=new(), storeId=S1, category='Qiraja', amount=9, method='bank', spentOn=today, recurringId=h['id'], forMonth=today[:8] + '01')), 1)
    user = 'u' + new()[:8]
    together('i njëjti përdorues', mine('POST', '/staff', dict(fullName='U', username=user, password='fillestar-77', active=True, allStores=True, storeIds=[], roleIds=[], granted=[], denied=[])), 1)
    together('hyrje në punë gjashtë herë', [('POST', '/staff/clock', {'id': new(), 'in': True, 'storeId': S1}, people[2]) for _ in range(N)])
    together('dalje nga puna gjashtë herë', [('POST', '/staff/clock', {'id': new(), 'in': False, 'storeId': S1}, people[2]) for _ in range(N)])

# ── Stuhia: veprime të rastit mbi të njëjtat gjëra ──
end, sales, lock = time.time() + SECONDS, [], threading.Lock()


def storm(n):
    r = random.Random(SEED * 100 + n)
    while time.time() < end:
        t, reg, g = who(r.randrange(4)), r.choice(regs[:2]), r.choice(goods)
        x = r.random()
        if x < .4:
            m = r.choice(['cash', 'card', 'credit'])
            b = sale(r=reg, method=m, qty=r.randint(1, 4), p=g, **(dict(customerId=r.choice([debtor, firm])) if m == 'credit' else {}))
            if call('POST', '/sales', b, t)[0] == 200:
                with lock: sales.append(b['id'])
        elif x < .6 and sales:
            s = r.choice(sales)
            st, d = call('GET', f'/sales/{s}', None, T)
            if st == 200: call('POST', f'/sales/{s}/return', dict(id=new(), registerId=reg, reason='s', method=r.choice(['cash', 'card', 'credit']), restock=r.random() < .7, items=[dict(saleItemId=d['items'][0]['id'], qty=1)]), T)
        elif x < .68 and sales: call('POST', f'/sales/{r.choice(sales)}/void', dict(reason='s'), T)
        elif x < .73: call('POST', '/stock/adjust', dict(storeId=S1, productId=g, type=r.choice(['adjust', 'waste']), qty=r.randint(1, 5), note='s'), T)
        elif x < .78: call('POST', '/stock/inventory', dict(storeId=S1, items=[dict(productId=q, counted=r.randint(50, 900)) for q in r.sample(goods, 3)]), T)
        elif x < .83: call('POST', '/stock/transfer', dict(fromStoreId=S1, toStoreId=S2, items=[dict(productId=q, qty=1) for q in r.sample(goods, 3)]), T)
        elif x < .87: call('POST', f'/customers/{debtor}/payments', dict(id=new(), amount=r.randint(1, 20), method=r.choice(['till', 'bank']), registerId=reg), T)
        elif x < .91: call('POST', '/supply/purchases', dict(id=new(), storeId=S1, supplierId=supplier, items=[dict(productId=q, qty=r.randint(1, 9), unitCost=.5) for q in r.sample(goods, 2)], paidNow=1, payMethod='till', registerId=reg, confirmed=True), T)
        elif x < .94: call('POST', f'/shifts/{shift[reg]}/cash', dict(type=r.choice(['in', 'out']), amount=2, note='s'), T)
        elif x < .97: call('GET', r.choice(['/dashboard', f'/reports/sales?from={today}&to={today}', f'/products?storeId={S1}', '/audit']), None, T)
        else: call('POST', '/sales', sale(r=reg, method='card', customerId=firm, doc='invoice', p=g), T)


ts = [threading.Thread(target=storm, args=(n,)) for n in range(10)]
[x.start() for x in ts]; [x.join() for x in ts]

# ── A del gjithçka? Nga vetë databaza, jo nga përgjigjet ──
import rregullat
with psycopg.connect(DB) as db:
    bad += rregullat.check(db, B)
    debts = dict(db.execute('select customer_id::text, sum(amount)::float from customer_ledger where business_id = %s group by 1', (B,)).fetchall())
    count = db.execute('select count(*) from sales where business_id = %s', (B,)).fetchone()[0]
for c in ok('GET', '/customers', None, T):
    if abs(c['balance'] - debts.get(c['id'], 0)) > .001: bad.append(f'borxhi i {c["name"]}: {c["balance"]} ndryshe nga libri {debts.get(c["id"], 0)}')
check = ok('GET', '/audit/check', None, T)
if json.dumps(check).find('false') >= 0 or check.get('broken'): bad.append(f'historia: {check}')
print(f'{count} shitje, përgjigjet {dict(codes)}, historia {check}; {len(bad)} gabime, {len(broken)} përgjigje 5xx')
for x, n in collections.Counter(bad).most_common(30): print(' ✗', x[:500], f'({n}×)' if n > 1 else '')
for x in broken[:12]: print(' ‼', x[:420])
sys.exit(bool(bad or broken))
