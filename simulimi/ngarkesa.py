#!/usr/bin/env python3
"""Sa markete i mban serveri: 30 markete me 3 arka shesin njëkohësisht, gjithnjë e më shpejt, ndërsa pronarët hapin raportet.

    python3 simulimi/ngarkesa.py http://localhost:8110 [kupon]

Me «kupon» çdo shitje nënshkruan kuponin fiskal dhe pret ATK-në, që këtu është e rreme: serveri niset me FISCAL_TEST_URL=http://127.0.0.1:18090."""
import base64, collections, datetime, http.client, json, os, random, sys, threading, time, urllib.parse, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from concurrent.futures import ThreadPoolExecutor

U, MARKETS, TILLS = urllib.parse.urlparse(sys.argv[1]), 30, 3
TAX = sys.argv[2:] == ['kupon']
local = threading.local()
got, prints = collections.Counter(), []


class Atk(BaseHTTPRequestHandler):
    """ATK-ja e rreme përgjigjet pas 80 ms dhe mban mend sa herë i erdhi secili kupon."""
    protocol_version = 'HTTP/1.1'

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        got[base64.b64decode(body['details'])] += 1
        time.sleep(.08)
        out = b'{"transaction_id":1}'
        self.send_response(200)
        self.send_header('Content-Length', str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *a): pass


if TAX:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    ThreadingHTTPServer.request_queue_size = 512
    threading.Thread(target=ThreadingHTTPServer(('127.0.0.1', 18090), Atk).serve_forever, daemon=True).start()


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
    tills, keys = [], {}
    if TAX:
        call('PUT', '/settings/business', dict(name=u, taxNumber='810000000', vatRegistered=True, defaultVat=18, receiptFooter='', expiryAlertDays=7), t)
        call('PUT', '/fiscal/settings', dict(mode='test', appId=1, stores=[dict(id=store, branch=5130484, city='X')]), t)
    for r in call('GET', '/settings/registers', token=t)[1]:
        s = str(uuid.uuid4())
        call('POST', '/shifts/open', dict(id=s, registerId=r['id'], openingFloat=0), t)
        tills.append((r['id'], s))
        if TAX:
            key = ec.generate_private_key(ec.SECP256R1())
            pem = key.public_key().public_bytes(serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo).decode()
            serial = call('PUT', f"/fiscal/registers/{r['id']}", dict(pos=len(tills), serials=True, mode='test', publicKey=pem), t)[1]['serial']
            keys[r['id']] = dict(key=key, no=serial * 10 ** 9, lock=threading.Lock())
    return dict(keys=keys, t=t, store=store, items=items, tills=tills, n=0, sum=0, lock=threading.Lock())


# Hyrjet kufizohen për adresë (40 në 10 minuta), prandaj marketet krijohen radhazi.
ms = [market(i) for i in range(MARKETS)]
print(f'{MARKETS} markete, {MARKETS * TILLS} arka gati')


def coupon(m, r, total):
    k = m['keys'][r]
    with k['lock']:
        k['no'] += 1
        no = k['no']
    details = base64.b64encode(f"{r} {no}".encode()).decode()
    sig = base64.b64encode(k['key'].sign(details.encode(), ec.ECDSA(hashes.SHA256()))).decode()
    return dict(id=str(uuid.uuid4()), registerId=r, no=no, reference=0, verificationNo='V', total=total, vat=0, mode='test', issuedAt=datetime.datetime.now(datetime.timezone.utc).isoformat(), details=details, signature=sig, qr='q', dayNo=1, branch=5130484, pos=1, printed=True)


def sell(_):
    m = random.choice(ms)
    r, s = random.choice(m['tills'])
    rows = [dict(productId=p, qty=random.randint(1, 3), unitPrice=x) for p, x in random.sample(m['items'], random.randint(1, 8))]
    total = sum(i['qty'] * i['unitPrice'] for i in rows)
    tax = coupon(m, r, total) if TAX else None
    code, _, t = call('POST', '/sales', dict(id=str(uuid.uuid4()), registerId=r, shiftId=s, items=rows, payments=[dict(method='cash', amount=total)], fiscal=tax), m['t'])
    if TAX and code == 200:
        _, d, w = call('POST', f"/fiscal/coupons/{tax['id']}/send", {}, m['t'])
        prints.append((d.get('status'), t + w))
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
if TAX:
    end = time.time() + 60
    while time.time() < end and any(call('GET', f"/fiscal/waiting?storeId={m['store']}", token=m['t'])[1]['waiting'] for m in ms):
        time.sleep(1)
    w, sold = sorted(t for _, t in prints), sum(m['n'] for m in ms)
    print(f"kuponi në letër: gjysma nën {w[len(w) // 2] * 1e3:.0f} ms, 99% nën {w[int(len(w) * .99)] * 1e3:.0f} ms;", dict(collections.Counter(s for s, _ in prints)), f'; te ATK-ja {len(got)} nga {sold}, dy herë {sum(n > 1 for n in got.values())}')
    bad += len(got) != sold or max(got.values()) > 1
sys.exit(bool(bad))
