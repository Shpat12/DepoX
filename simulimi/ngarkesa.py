#!/usr/bin/env python3
"""Sa markete i mban serveri: 30 markete me 3 arka shesin njëkohësisht, gjithnjë e më shpejt, ndërsa pronarët hapin raportet.

    python3 simulimi/ngarkesa.py http://localhost:8110"""
import http.client, json, os, random, sys, threading, time, urllib.parse, uuid
from concurrent.futures import ThreadPoolExecutor

U, MARKETS, TILLS = urllib.parse.urlparse(sys.argv[1]), 30, 3
local = threading.local()


def call(method, path, body=None, token=None):
    if not getattr(local, 'c', None):
        local.c = http.client.HTTPConnection(U.hostname, U.port, timeout=60)
    t = time.time()
    try:
        local.c.request(method, '/api' + path, None if body is None else json.dumps(body), {'Content-Type': 'application/json', **({'Authorization': 'Bearer ' + token} if token else {})})
        r = local.c.getresponse()
        raw = r.read()
    except (http.client.HTTPException, OSError):
        local.c = None
        return 599, None, time.time() - t
    return r.status, json.loads(raw) if raw[:1] in b'{[' else raw, time.time() - t


sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'security'))
import telefoni

admin, _ = telefoni.admin(lambda p, b, t: call('POST', p, b, t)[1])


def market(i):
    u = f'ng{i}{uuid.uuid4().hex[:5]}'
    call('POST', '/admin/businesses', dict(name=u, ownerName=u, username=u, password='fillestar-77', trialMonths=1), admin)
    t = call('POST', '/auth/login', dict(username=u, password='fillestar-77'))[1]['token']
    call('POST', '/auth/password', dict(current='fillestar-77', next='dielli-mbi-mal'), t)
    store = call('GET', '/auth/me', token=t)[1]['stores'][0]['id']
    for k in range(TILLS - 1):
        call('POST', '/settings/registers', dict(storeId=store, name=f'Arka {k + 2}', active=True), t)
    call('POST', '/products/import', dict(storeId=store, rows=[dict(name=f'Produkt {k}', barcode=f'{k:06d}', salePrice=1 + k % 9, costPrice=.8, vatRate=18, stock=100000) for k in range(300)]), t)
    items = [(p['id'], p['salePrice']) for p in call('GET', f'/products?storeId={store}', token=t)[1]]
    tills = []
    for r in call('GET', '/settings/registers', token=t)[1]:
        s = str(uuid.uuid4())
        call('POST', '/shifts/open', dict(id=s, registerId=r['id'], openingFloat=0), t)
        tills.append((r['id'], s))
    return dict(t=t, store=store, items=items, tills=tills, n=0, sum=0, lock=threading.Lock())


# Hyrjet kufizohen për adresë (40 në 10 minuta), prandaj marketet krijohen radhazi.
ms = [market(i) for i in range(MARKETS)]
print(f'{MARKETS} markete, {MARKETS * TILLS} arka gati')


def sell(_):
    m = random.choice(ms)
    r, s = random.choice(m['tills'])
    rows = [dict(productId=p, qty=random.randint(1, 3), unitPrice=x) for p, x in random.sample(m['items'], random.randint(1, 8))]
    total = sum(i['qty'] * i['unitPrice'] for i in rows)
    code, _, t = call('POST', '/sales', dict(id=str(uuid.uuid4()), registerId=r, shiftId=s, items=rows, payments=[dict(method='cash', amount=total)]), m['t'])
    if code == 200:
        with m['lock']:
            m['n'] += 1
            m['sum'] += total
    return code, t


def report(_):
    m = random.choice(ms)
    return call('GET', random.choice(['/dashboard', f"/pos/catalog?storeId={m['store']}", '/reports/finance?from=2026-01-01&to=2026-12-31', '/sales']), token=m['t'])[::2]


for rate in (10, 25, 50, 100, 200):
    late, results, reads = [], [], []
    with ThreadPoolExecutor(150) as ex:
        began, fs, rs = time.time(), [], []
        for k in range(rate * 8):
            wait = began + k / rate - time.time()
            if wait > 0:
                time.sleep(wait)
            fs.append(ex.submit(sell, k))
            if k % 5 == 0:
                rs.append(ex.submit(report, k))
        results, reads = [f.result() for f in fs], [f.result() for f in rs]
        took = time.time() - began
    ts, rt = sorted(t for _, t in results), sorted(t for _, t in reads)
    print(f'{rate:4d} shitje/sek: arriti {len(results) / took:5.0f}/sek, gjysma nën {ts[len(ts) // 2] * 1e3:5.0f} ms, 99% nën {ts[int(len(ts) * .99)] * 1e3:6.0f} ms, leximet 99% nën {rt[int(len(rt) * .99)] * 1e3:6.0f} ms, gabime {sum(c != 200 for c, _ in results + reads)}', flush=True)
bad = 0
for m in ms:
    d = call('GET', '/dashboard', token=m['t'])[1]
    bad += abs(d['today']['revenue'] - m['sum']) > .001 or d['today']['sales'] != m['n']
print('markete me shuma të gabuara pas ngarkesës:', bad)
sys.exit(bool(bad))
