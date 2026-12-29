#!/usr/bin/env python3
"""Sulm prove ndaj një serveri DEMO të MarketetOS. Kurrë mbi një server me të dhëna të vërteta: provat i ndryshojnë ato.

    python3 security/sulmi.py http://localhost:8080 [adresa pas Caddy-t] [url e databazës për psql]

Endpoint-et lexohen nga vetë kodi Java, që asnjë i ri të mos mbetet pa u provuar.
Kodi i daljes është 0 vetëm kur asnjë sulm nuk kaloi."""
import base64, collections, glob, http.client, json, os, random, re, socket, ssl, statistics, subprocess, sys, threading, time, urllib.parse, uuid
from concurrent.futures import ThreadPoolExecutor

import telefoni

BASE = sys.argv[1].rstrip('/')
PROXY = sys.argv[2].rstrip('/') if len(sys.argv) > 2 else ''
DB = sys.argv[3] if len(sys.argv) > 3 else ''
DEMO, ADMIN = os.environ.get('DEMO_PASSWORD', 'demo1234'), os.environ.get('ADMIN_PASSWORD', 'prove-1234')
SRC = os.path.join(os.path.dirname(__file__), '..', 'backend/src/main/java/com/marketetos')
UUID = re.compile(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')
holes, counts = [], collections.Counter()


def raw(base, method, path, body=None, token=None, headers=None, timeout=30):
    u = urllib.parse.urlparse(base)
    c = (http.client.HTTPSConnection(u.hostname, u.port, timeout=timeout, context=ssl._create_unverified_context()) if u.scheme == 'https' else http.client.HTTPConnection(u.hostname, u.port, timeout=timeout))
    h = {**({'Authorization': 'Bearer ' + token} if token else {}), **(headers or {})}
    if body is not None and not isinstance(body, bytes):
        body = json.dumps(body).encode()
    if body is not None:
        h.setdefault('Content-Type', 'application/json')
    t = time.time()
    try:
        c.request(method, path, body, h)
        r = c.getresponse()
        return r.status, r.read(), time.time() - t, dict(r.getheaders())
    finally:
        c.close()


def call(method, path, body=None, token=None, **k):
    s, b, t, h = raw(BASE, method, '/api' + path, body, token, **k)
    try:
        return s, json.loads(b or b'null'), t
    except ValueError:
        return s, b, t


def check(area, ok, text):
    counts[area] += 1
    if not ok:
        holes.append(f'{area}: {text}')
        print('  ✗', area, text[:300], flush=True)


def login(user, password):
    s, r, _ = call('POST', '/auth/login', {'username': user, 'password': password})
    assert s == 200, (user, s, r)
    return r['token']


def endpoints():
    perms = dict(re.findall(r'(\w+)\("([\w.]+)", "', open(f'{SRC}/core/Perm.java').read()))
    out, shared = [], {}
    # Shërbimet lexohen të parat: rreshtat e tyre (p.sh. artikulli i shitjes) i përdorin edhe të tjerët.
    for f in sorted(glob.glob(f'{SRC}/*/*.java'), key=lambda f: 'Service' not in f):
        s = open(f).read()
        prefix = re.search(r'@RequestMapping\("([^"]+)"\)', s)
        records = dict(shared)
        for m in re.finditer(r'record (\w+)\((.*?)\) \{', s, re.S):
            fields = re.sub(r'@\w+(\((?:[^()"]|"(?:[^"\\]|\\.)*")*\))?\s*', '', m[2])
            records[m[1]] = [tuple(x.strip().rsplit(' ', 1)) for x in re.split(r',(?![^<]*>)', fields) if x.strip()]
        if not prefix:
            shared.update(records)
            continue
        for m in re.finditer(r'@Access(?:\((.*?)\))?\s+@(Get|Post|Put|Delete)Mapping(?:\("([^"]*)"\))?\s+public [^\n]*?\w+\(([^{]*)\) (?:throws \w+ )?\{', s):
            access, args = m[1] or '', m[4]
            body = re.search(r'@RequestBody (?:[\w.]*\.)?(\w+) \w+', args)
            out.append(dict(method=m[2].upper(), path=(prefix[1] + (m[3] or '')).removeprefix('/api'), perms=[perms[p] for p in re.findall(r'Perm\.(\w+)', access)], kind=(re.search(r'Kind\.(\w+)', access) or [None, 'TENANT'])[1],
                            params=re.findall(r'@RequestParam(?:\([^)]*\))? (?:@\w+(?:\([^)]*\))? )*(\w+) (\w+)', args), body=body and records.get(body[1], []), records=records))
    return out


SQL = ["'", "' or '1'='1", "'; select pg_sleep(4); --", "' || (select pg_sleep(4))::text || '", "1) or pg_sleep(4) is not null --", "'; drop table sales; --", "\\'; select pg_sleep(4); --", "' union select password_hash from users --",
       "$$; select pg_sleep(4); $$", ":x::int", "%' or pg_sleep(4) is null or name like '%", "null); select pg_sleep(4); --"]
ODD = ['\u0000', 'a\u0000b', '\ud800', '🛒' * 100, 'x' * 300_000, '../../../../etc/passwd', '<script>alert(1)</script>', '=cmd|\' /C calc\'!A0', '${jndi:ldap://127.0.0.1:1/a}', '#{7*7}', '\r\nSet-Cookie: a=b', '']
NUMS = [-1, 0, 1e308, 1e-300, 99999999999999999999, 0.0000001, '1', 'abc', True, [], {}, None, 'NaN', 'Infinity']


def value(type_, name, ids, records, depth=0):
    if type_.startswith('List<') or type_.startswith('Set<'):
        return [value(type_[type_.index('<') + 1:-1], name, ids, records, depth + 1)] if depth < 3 else []
    if type_ == 'UUID':
        key = {'storeId': 'store', 'fromStoreId': 'store', 'toStoreId': 'store2', 'productId': 'product', 'registerId': 'register', 'shiftId': 'shift', 'supplierId': 'supplier', 'customerId': 'customer', 'categoryId': 'category', 'saleItemId': 'saleItem', 'purchaseId': 'purchase', 'soldBy': 'user', 'invoiceId': 'invoice', 'proformaId': 'proforma'}.get(name)
        return str(uuid.uuid4()) if name == 'id' else ids.get(key)
    if type_ in ('BigDecimal', 'Double', 'double'):
        return 1
    if type_ in ('int', 'long', 'Integer', 'Long'):
        return 1
    if type_ in ('boolean', 'Boolean'):
        return False
    if type_ in ('LocalDate',):
        return time.strftime('%Y-%m-%d')
    if type_ == 'Instant':
        return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    if type_ == 'String':
        return {'type': 'adjust', 'method': 'cash', 'payMethod': 'cash', 'status': 'active', 'stockPolicy': 'warn', 'scaleCode': '', 'mode': 'off', 'unit': 'copë', 'paperNo': None, 'doc': None, 'taxNumber': None, 'vatNumber': None, 'email': None}.get(name, f'Prova {uuid.uuid4().hex[:6]}')
    short = type_.split('.')[-1]
    return {n: value(t, n, ids, records, depth + 1) for t, n in records[short]} if short in records else None


def mutations(body, path=()):
    """Çdo fushë, edhe në thellësi, zëvendësohet me çdo vlerë armiqësore."""
    node = body
    for p in path:
        node = node[p]
    if isinstance(node, dict):
        for k in node:
            yield from mutations(body, path + (k,))
    elif isinstance(node, list) and node:
        yield from mutations(body, path + (0,))
    else:
        for bad in SQL + ODD + NUMS:
            c = json.loads(json.dumps(body))
            n = c
            for p in path[:-1]:
                n = n[p]
            n[path[-1]] = bad
            yield path, bad, c


def psql(q):
    return subprocess.run(['psql', DB, '-tAc', q], capture_output=True, text=True).stdout.strip() if DB else ''


def fingerprint(business):
    """Përmbajtja e të gjitha tabelave të një marketi, për të parë nëse dikush tjetër e ndryshoi. Historia dhe vula e saj shtohen vetë në sfond."""
    if not DB:
        return ''
    tables = psql("select string_agg(table_name, ' ') from information_schema.columns where column_name = 'business_id' and table_schema = 'public' and table_name not in ('sessions', 'audit_log', 'audit_heads')").split()
    return {t: psql(f"select md5(coalesce(string_agg(x::text, '' order by x::text), '')) from {t} x where business_id = '{business}'") for t in tables}


def papers(token, store, cat):
    """Një biznes me faturë dhe me profaturë, që edhe ato të provohen."""
    nui = '81%07d' % random.randrange(10 ** 7)
    b = call('GET', '/auth/me', token=token)[1]['business']
    call('PUT', '/settings/business', dict(name=b['name'], taxNumber='810000000', address='Rr. 1', phone=b.get('phone'), vatRegistered=True, defaultVat=18, receiptFooter='', expiryAlertDays=14), token)
    call('PUT', '/settings/invoice', dict(vatNumber='330000000', bankAccount='1'), token)
    s, r, _ = call('POST', '/pos/buyers', dict(id=str(uuid.uuid4()), name='SEKRET-B', taxNumber=nui, address='Rr. 2'), token)
    reg, item = next((x for x in cat['registers'] if x.get('shiftId')), None), (cat['products'] or [None])[0]
    if s != 200 or not reg or not item:
        return {}
    line = [dict(productId=item['id'], qty=1, unitPrice=item['salePrice'])]
    s, sale, _ = call('POST', '/sales', dict(id=str(uuid.uuid4()), registerId=reg['id'], shiftId=reg['shiftId'], customerId=r['id'], items=line, payments=[dict(method='card', amount=item['salePrice'])], doc='invoice'), token)
    assert s == 200, sale
    s, form, _ = call('POST', '/proformas', dict(id=str(uuid.uuid4()), storeId=store, customerId=r['id'], items=line), token)
    assert s == 200, form
    return dict(invoice=sale['invoice']['id'], proforma=form['id'], customer=r['id'])


def ids_of(token):
    me = call('GET', '/auth/me', token=token)[1]
    store = me['stores'][0]['id']
    cat = call('GET', f'/pos/catalog?storeId={store}', token=token)[1]
    get = lambda p: (call('GET', p, token=token)[1] or [{}])
    sale = (call('GET', '/sales?from=2026-01-01', token=token)[1].get('rows') or [{}])[0]
    detail = call('GET', f"/sales/{sale['id']}", token=token)[1] if sale else {}
    first = lambda l: (l[0].get('id') if l else None)
    return {**dict(business=me['business']['id'], user=me['id'], store=store, store2=me['stores'][-1]['id'], product=first(cat['products']), register=first(cat['registers']), shift=next((r['shiftId'] for r in cat['registers'] if r.get('shiftId')), None), category=first(cat['categories']),
                customer=first(get('/customers')), supplier=first(get('/supply/suppliers')), purchase=first(get('/supply/purchases?from=2026-01-01')), sale=sale.get('id'), saleItem=(detail.get('items') or [{}])[0].get('id'),
                staff=next((u['id'] for u in get('/staff') if u['kind'] == 'staff'), None), role=first(get('/staff/roles')), order=first(get('/supply/orders')), expense=first(get('/expenses?from=2026-01-01'))), **papers(token, store, cat)}


def fill(ep, ids):
    kind = {'/sales': 'sale', '/shifts': 'shift', '/customers': 'customer', '/pos/buyers': 'customer', '/invoices': 'invoice', '/invoices/sales': 'sale', '/proformas': 'proforma', '/supply/suppliers': 'supplier', '/supply/purchases': 'purchase', '/supply/orders': 'order', '/products': 'product', '/categories': 'category', '/expenses': 'expense', '/staff/roles': 'role', '/staff': 'staff', '/settings/stores': 'store', '/settings/registers': 'register', '/fiscal/registers': 'register', '/admin/businesses': 'business'}
    pre = ep['path'].split('/{')[0]
    return re.sub(r'\{(\w+)}', lambda m: str(ids.get('product' if m[1] == 'productId' else kind.get(pre)) or uuid.uuid4()), ep['path'])


class Mail:
    """Shërbim email-i që pranon gjithçka; codes[adresa] janë kodet e dërguara."""
    def __init__(self):
        self.codes, self.count = collections.defaultdict(list), 0
        self.s = socket.create_server(('127.0.0.1', 0))
        threading.Thread(target=lambda: [threading.Thread(target=self.talk, args=(self.s.accept()[0],), daemon=True).start() for _ in iter(int, 1)], daemon=True).start()

    def talk(self, c):
        f, say = c.makefile('rb'), lambda x: c.sendall(x + b'\r\n')
        say(b'220 prova')
        to = ''
        for l in f:
            u = l.upper()
            if u.startswith(b'RCPT'):
                to = re.search(rb'<(.*)>', l)[1].decode()
            if u.startswith(b'DATA'):
                say(b'354 fol')
                raw = b''.join(iter(f.readline, b'.\r\n'))
                head, body = raw.split(b'\r\n\r\n', 1)
                body = base64.b64decode(body) if b'base64' in head else body
                self.count += 1
                self.codes[to] += re.findall(r': (\d{6})', body.decode('utf8', 'replace'))
            say(b'221 mirupafshim' if u.startswith(b'QUIT') else b'250 ok')

    def code(self, to, n):
        for _ in range(100):
            if len(self.codes[to]) > n:
                return self.codes[to][-1]
            time.sleep(.05)
        raise AssertionError('kodi nuk erdhi')


def recovery(admin, owner):
    """Rivendosja e fjalëkalimit dhe hapi i dytë: kodet gjenden me forcë, përdoren dy herë, ose kalojnë te një llogari tjetër."""
    print('4b. rivendosja dhe hapi i dytë')
    tag, mail = uuid.uuid4().hex[:8], Mail()
    net = lambda: {'X-Forwarded-For': f'203.{uuid.uuid4().int % 250 + 1}.{uuid.uuid4().int % 250 + 1}.9'}
    post = lambda p, b, t=None, h=None: call('POST', p, b, t, headers=h or net())
    smtp = dict(host='127.0.0.1', port=mail.s.getsockname()[1], security='none', username='', secret='', sender='a@prova.test', password=ADMIN)
    check('rivendosja', call('PUT', '/admin/mail', smtp, owner)[0] == 403 and call('GET', '/admin/mail', None, owner)[0] == 403, 'pronari prek shërbimin e email-it')
    check('rivendosja', call('PUT', '/admin/mail', dict(smtp, host='8.8.8.8'), admin)[0] == 400, 'email pa enkriptim jashtë rrjetit')
    s, r, _ = call('PUT', '/admin/mail', smtp, admin)
    assert s == 200, r
    who = {}
    for u in ('za' + tag, 'zb' + tag):
        assert post('/admin/businesses', dict(name=u, ownerName=u, username=u, password='fillestar-' + tag, trialMonths=1), admin)[0] == 200
        t = login(u, 'fillestar-' + tag)
        post('/auth/password', dict(current='fillestar-' + tag, next='dielli-' + tag), t)
        e = f'{u}@prova.test'
        ticket = post('/auth/email', dict(password='dielli-' + tag, email=e), t)[1]['ticket']
        # Biletat e një llogarie ose të një qëllimi tjetër nuk vlejnë.
        c = mail.code(e, 0)
        check('rivendosja', post('/auth/email/confirm', dict(ticket=ticket, code=c), owner)[0] == 400, 'kodi i email-it u përdor nga një llogari tjetër')
        check('rivendosja', post('/auth/reset/prove', dict(ticket=ticket, way='email', code=c))[0] == 400, 'bileta e email-it vlen për rivendosje')
        s, r, _ = post('/auth/email/confirm', dict(ticket=ticket, code=c), t)
        assert s == 200, r
        secret, spare = telefoni.secure(lambda p, b, k: post(p, b, k)[1], t, 'dielli-' + tag)
        who[u] = dict(token=t, email=e, secret=secret, spare=spare)
    (a, A), (b, B) = who.items()

    def ask(user):
        n = len(mail.codes[who[user]['email']])
        t = post('/auth/reset/start', dict(username=user))[1]['ticket']
        post('/auth/reset/email', dict(ticket=t))
        return t, mail.code(who[user]['email'], n)

    # 200 tentime njëherësh mbi një biletë, pastaj kodi i vërtetë.
    t, c = ask(a)
    with ThreadPoolExecutor(20) as ex:
        got = list(ex.map(lambda i: post('/auth/reset/prove', dict(ticket=t, way='email', code=f'{i:06d}'))[1], [i for i in range(200) if f'{i:06d}' != c]))
    check('rivendosja', sum(r.get('code') == 'bad_code' for r in got) <= 6, 'më shumë se 6 tentime u krahasuan')
    check('rivendosja', post('/auth/reset/prove', dict(ticket=t, way='email', code=c))[0] == 400, 'bileta e bllokuar pranon kodin')
    # Kodi i A-së me biletën e B-së, dhe kodet rezervë të A-së te B.
    (t, c), (t2, c2) = ask(a), ask(b)
    check('rivendosja', c == c2 or post('/auth/reset/prove', dict(ticket=t2, way='email', code=c))[0] == 400, 'kodi i një tjetri u pranua')
    check('rivendosja', post('/auth/reset/prove', dict(ticket=t2, way='spare', code=A['spare'][0]))[0] == 400, 'kodi rezervë i një tjetri u pranua')
    # E njëjta mënyrë njëherësh 20 herë nuk numërohet dy herë, dhe vetëm një mënyrë nuk mjafton.
    with ThreadPoolExecutor(20) as ex:
        got = list(ex.map(lambda _: post('/auth/reset/prove', dict(ticket=t, way='email', code=c)), range(20)))
    check('rivendosja', sum(g[0] == 200 for g in got) == 1 and not any(g[1].get('done') for g in got), f'kodi u përdor {sum(g[0] == 200 for g in got)} herë')
    check('rivendosja', post('/auth/reset/finish', dict(ticket=t, password='hëna-' + tag))[0] == 403, 'fjalëkalimi u ndryshua vetëm me email')
    # Tentimet e tepërta e mbyllën biletën; rivendosja e rregullt fillon nga e para.
    t, c = ask(a)
    check('rivendosja', not post('/auth/reset/prove', dict(ticket=t, way='email', code=c))[1].get('done', True), 'email-i i vetëm mjaftoi')
    check('rivendosja', post('/auth/reset/prove', dict(ticket=t, way='spare', code=A['spare'][1]))[1].get('done'), 'dy mënyra të ndryshme nuk mjaftuan')
    with ThreadPoolExecutor(20) as ex:
        got = list(ex.map(lambda i: post('/auth/reset/finish', dict(ticket=t, password=f'hëna-{tag}-{i}')), range(20)))
    check('rivendosja', sum(g[0] == 200 for g in got) == 1, 'bileta u përdor më shumë se një herë')
    check('rivendosja', call('GET', '/auth/me', token=A['token'])[0] == 401, 'sesioni i vjetër mbeti pas rivendosjes')
    # Një kod rezervë në 20 kyçje njëherësh.
    with ThreadPoolExecutor(20) as ex:
        got = list(ex.map(lambda _: post('/auth/login', dict(username=b, password='dielli-' + tag, code=B['spare'][3], trust=True)), range(20)))
    check('dy hapat', sum(g[0] == 200 for g in got) == 1, f'kodi rezervë hapi {sum(g[0] == 200 for g in got)} sesione')
    device = next(g[1]['device'] for g in got if g[0] == 200)
    check('dy hapat', post('/auth/login', dict(username=b, password='dielli-' + tag, device=device))[0] == 200, 'pajisja e besuar nuk njihet')
    for bad in (device[:-1], device.swapcase(), "' or 1=1 --"):
        check('dy hapat', post('/auth/login', dict(username=b, password='dielli-' + tag, device=bad))[0] == 401, 'shenjë e rreme pajisjeje')
    s = post('/auth/login', dict(username=b, password='gabim', device=device, code=B['spare'][4]))
    check('dy hapat', s[0] == 401 and s[1]['code'] == 'bad_credentials', 'pa fjalëkalim tregohet hapi i dytë')
    # Një sesion i vjedhur, pa fjalëkalim ose pa kod, nuk e ndryshon sigurinë.
    for p in ('/auth/two-step/start', '/auth/two-step/codes', '/auth/two-step/off', '/auth/email'):
        check('dy hapat', post(p, dict(password='dielli-' + tag, email='x@prova.test'), B['token'])[0] == 400, f'{p} pa kod')
        check('dy hapat', post(p, dict(password='gabim', code=B['spare'][5], email='x@prova.test'), B['token'])[0] in (400, 429), f'{p} me fjalëkalim të gabuar')
    # Koha dhe teksti i përgjigjes nuk tregojnë cili përdorues ekziston, dhe asnjë email nuk del për të tjerët.
    n, known, unknown, answers = mail.count, [], [], set()
    for i in range(8):
        for user, times in ((a, known), (f'nuk-ka-{tag}-{i}', unknown)):
            s, r, d = post('/auth/reset/start', dict(username=user))
            s2, r2, d2 = post('/auth/reset/email', dict(ticket=r['ticket']))
            times.append(d + d2)
            answers.add((s, tuple(sorted(r)), s2, json.dumps(r2)))
    x, y = statistics.median(known), statistics.median(unknown)
    check('rivendosja', abs(x - y) < .03 and len(answers) == 1, f'rivendosja tregon cili përdorues ekziston: {x * 1000:.0f} kundrejt {y * 1000:.0f} ms, {answers}')
    time.sleep(1)
    check('rivendosja', mail.count - n == 8, f'{mail.count - n} email për 8 kërkesa të vërteta')
    # Përmbytja me email: nga një vend i vetëm ndalet shpejt.
    h, sent = net(), 0
    while sent < 30 and post('/auth/reset/start', dict(username=b), None, h)[0] == 200:
        sent += 1
    check('rivendosja', sent <= 6, f'{sent} kërkesa nga një vend')
    for bad in ('a@b.test\r\nBcc: x@y.test', 'a@b.test, x@y.test', '<a@b.test>', 'a b@c.test', '"a"@b.test'):
        check('rivendosja', post('/auth/email', dict(password='dielli-' + tag, code=B['spare'][6], email=bad), B['token'])[0] == 400, f'email «{bad!r}» u pranua')
    check('rivendosja', post('/auth/setup', dict(code='aaaa-bbbb-cccc', username='sulmues', password='dielli-' + tag))[0] == 409, 'serveri krijohet përsëri')
    check('rivendosja', call('GET', '/info')[1]['setup'] is False, 'serveri duket i ri')


def main():
    eps = endpoints()
    owner = login('pronari', DEMO)
    fresh = login('admin', ADMIN)
    check('dy hapat', all(call(e['method'], re.sub(r'\{\w+}', str(uuid.uuid4()), e['path']), {} if e['body'] is not None else None, fresh)[0] == 403 for e in eps if e['kind'] == 'SUPER_ADMIN'), 'Super Admin-i punon pa telefon')
    admin, _ = telefoni.admin(lambda p, b, t: call('POST', p, b, t)[1], ADMIN)
    ids = ids_of(owner)
    print(f'{len(eps)} endpoint-e u lexuan nga kodi')

    # ── Viktima: një market i dytë që nuk duhet të preket nga i pari ──
    tag = uuid.uuid4().hex[:8]
    s, r, _ = call('POST', '/admin/businesses', dict(name='Viktima', ownerName='V', username='v' + tag, password='fillestar-' + tag, trialMonths=1), admin)
    assert s == 200, r
    victim = login('v' + tag, 'fillestar-' + tag)
    assert call('POST', '/auth/password', dict(current='fillestar-' + tag, next='dielli-' + tag), victim)[0] == 200
    v = ids_of(victim)
    v['product'] = call('POST', '/products', dict(name='SEKRET-' + tag, unit='copë', salePrice=5, costPrice=1, vatRate=18, quick=False, storeId=v['store'], initialStock=100, barcodes=['99' + tag]), victim)[1]['id']
    v['supplier'] = call('POST', '/supply/suppliers', dict(name='SEKRET-F'), victim)[1]['id']
    v['customer'] = call('POST', '/customers', dict(name='SEKRET-K', openingDebt=50), victim)[1]['id']
    v['shift'] = str(uuid.uuid4())
    assert call('POST', '/shifts/open', dict(id=v['shift'], registerId=v['register'], openingFloat=10), victim)[0] == 200
    v['sale'] = str(uuid.uuid4())
    assert call('POST', '/sales', dict(id=v['sale'], registerId=v['register'], shiftId=v['shift'], items=[dict(productId=v['product'], qty=1, unitPrice=5)], payments=[dict(method='cash', amount=5)]), victim)[0] == 200
    v['purchase'], v['expense'] = str(uuid.uuid4()), str(uuid.uuid4())
    call('POST', '/supply/purchases', dict(id=v['purchase'], storeId=v['store'], supplierId=v['supplier'], items=[dict(productId=v['product'], qty=1, unitCost=1)]), victim)
    call('POST', '/expenses', dict(id=v['expense'], storeId=v['store'], category='SEKRET-S', amount=1, method='bank'), victim)
    v['order'] = call('POST', '/supply/orders', dict(storeId=v['store'], supplierId=v['supplier'], items=[dict(productId=v['product'], qty=1, unitCost=1)]), victim)[1]['id']
    v = {**{k: x for k, x in ids_of(victim).items() if x}, **{k: v[k] for k in ('product', 'supplier', 'customer', 'shift', 'sale', 'purchase', 'expense', 'order')}}
    secret = set(UUID.findall(json.dumps(v)))
    before = fingerprint(v['business'])

    # ── 1. Marketi A përdor çdo id të marketit B ──
    print('1. qasja te marketi tjetër')
    for ep in eps:
        if ep['kind'] != 'TENANT':
            continue
        body = {n: value(t, n, v, ep['records']) for t, n in ep['body']} if ep['body'] else None
        q = '&'.join(f'{n}={v["store"]}' if n == 'storeId' else f'{n}={v["product"]}' if n == 'productId' else '' for _, n in ep['params'])
        path = fill(ep, v) + ('?' + q if q.strip('&') else '')
        s, r, _ = call(ep['method'], path, body, owner)
        foreign = '{' in ep['path'] or 'storeId' in q or body and secret & set(UUID.findall(json.dumps(body)))
        check('marketi tjetër', not (foreign and s == 200 and (ep['method'] != 'GET' or secret & set(UUID.findall(json.dumps(r))) or 'SEKRET' in json.dumps(r))) and s < 500, f'{ep["method"]} {path} → {s} {str(r)[:150]}')
    # Id-ja e huaj futet edhe nën një kërkesë që përndryshe do të ishte e saktë.
    for ep in eps:
        if ep['kind'] != 'TENANT' or not ep['body']:
            continue
        for t, n in ep['body']:
            if t == 'UUID' and n != 'id' and not (n == 'storeId' and ep['path'] == '/products/{id}'):  # ndryshimi i produktit nuk ka pikë
                body = {b: value(a, b, ids, ep['records']) for a, b in ep['body']}
                body[n] = value(t, n, v, ep['records'])
                if n == 'registerId':  # arka lexohet vetëm kur paguhet prej saj
                    body.update({k: 'till' for k in ('method', 'payMethod') if k in body})
                    body.update({k: 0 for k in ('fromDebt',) if k in body})  # përndryshe zbritet krejt nga borxhi dhe arka as nuk shihet
                if body[n]:
                    s, r, _ = call(ep['method'], fill(ep, ids), body, owner)
                    # «orderId», «soldBy» e të ngjashme pa id të huaj nuk kanë çka të rrjedhin.
                    check('marketi tjetër', s >= 400 and s < 500, f'{ep["method"]} {ep["path"]} me {n} të huaj → {s} {str(r)[:120]}')
    after = fingerprint(v['business'])
    check('marketi tjetër', before == after, 'të dhënat e viktimës u ndryshuan: ' + str([k for k in before if before[k] != after[k]] if before else ''))

    # ── 2. SQL injection dhe vlera të prishura në çdo parametër dhe çdo fushë ──
    print('2. SQL injection dhe vlera të prishura')
    jobs = []
    for ep in eps:
        if ep['path'].startswith('/auth/login') or ep['path'] in ('/auth/password', '/auth/logout') or ep['path'].startswith('/auth/two-step') or 'reset-owner' in ep['path'] or ep['path'].endswith('/status') or ep['path'] in ('/devices/keys', '/devices/{id}/encryption'):  # fjalëkalimi: provohet më poshtë
            continue
        token = admin if ep['kind'] == 'SUPER_ADMIN' else owner
        for bad in SQL + ODD[:6]:
            enc = urllib.parse.quote(bad.encode('utf8', 'surrogatepass')[:3000], safe='')
            for _, n in ep['params']:
                jobs.append((ep, ep['method'], fill(ep, ids) + f'?{n}={enc}', None, token, n))
            if '{' in ep['path']:
                jobs.append((ep, ep['method'], re.sub(r'\{\w+}', enc[:1500], ep['path']), {} if ep['body'] is not None else None, token, 'id'))
        if ep['body']:
            good = {n: value(t, n, ids, ep['records']) for t, n in ep['body']}
            for where, _, body in mutations(good):
                jobs.append((ep, ep['method'], re.sub(r'\{\w+}', str(uuid.uuid4()), ep['path']) if ep['method'] == 'DELETE' else fill(ep, ids), body, token, '.'.join(map(str, where))))

    def shoot(j):
        ep, method, path, body, token, where = j
        try:
            s, r, t = call(method, path, body, token)
            return j, s, r, t
        except Exception as e:  # lidhja e prerë nga serveri
            return j, 599, repr(e), 0

    slow = 0
    with ThreadPoolExecutor(8) as ex:
        for (ep, method, path, body, _, where), s, r, t in ex.map(shoot, jobs):
            text = r if isinstance(r, str) else json.dumps(r, ensure_ascii=False) if not isinstance(r, bytes) else str(r)
            check('sql dhe vlera', s < 500 or s == 503 and 'busy' in text, f'{method} {path[:90]} [{where}] → {s} {text[:160]}')
            check('sql dhe vlera', not re.search(r'PSQLException|org\.postgres|SQLState|at com\.marketetos|\$2a\$', text), f'{method} {path[:90]} [{where}] tregon brendësinë: {text[:160]}')
            if t > 3.5:
                # Një vonesë e vetme mund të jetë ngarkesë; injeksioni i vërtetë vonohet çdo herë.
                again = shoot((ep, method, path, body, owner, where))[3]
                check('sql dhe vlera', again < 3.5, f'{method} {path[:90]} [{where}] vonohet {t:.1f}s: pg_sleep u ekzekutua?')
                slow += 1
    print(f'   {len(jobs)} kërkesa, {slow} të ngadalta')
    check('sql dhe vlera', call('GET', '/sales?from=2026-01-01', token=owner)[0] == 200, 'tabela e shitjeve nuk lexohet më')
    check('marketi tjetër', before == fingerprint(v['business']), 'sulmi me vlera e ndryshoi marketin tjetër')

    # ── 3. Të drejtat e secilit rol, endpoint për endpoint ──
    print('3. të drejtat e roleve')
    roles = call('GET', '/staff/roles', token=owner)[1]
    for role in [r for r in roles if r['name'] in ('Menaxher', 'Arkëtar', 'Depoist', 'Financier')]:
        name = 'r' + uuid.uuid4().hex[:8]
        s, r, _ = call('POST', '/staff', dict(username=name, fullName=name, password='fillestar-' + tag, active=True, allStores=True, storeIds=[], roleIds=[role['id']], granted=[], denied=[]), owner)
        if s != 200:
            check('të drejtat', False, f'punëtori nuk u krijua: {r}')
            continue
        t = login(name, 'fillestar-' + tag)
        check('të drejtat', call('GET', '/dashboard', token=t)[0] == 403, f'{role["name"]}: fjalëkalimi fillestar nuk kërkon ndërrim')
        call('POST', '/auth/password', dict(current='fillestar-' + tag, next='mali-i-larte-' + tag), t)
        for ep in eps:
            if ep['kind'] in ('PUBLIC', 'SIGNED_IN'):
                continue
            allowed = ep['kind'] == 'TENANT' and (not ep['perms'] or set(ep['perms']) & set(role['permissions']))
            s, r, _ = call(ep['method'], re.sub(r'\{\w+}', str(uuid.uuid4()), ep['path']), {} if ep['body'] is not None else None, t)
            check('të drejtat', (s != 403) if allowed else (s == 403), f'{role["name"]} {ep["method"]} {ep["path"]} → {s}, {"lejohet" if allowed else "ndalohet"}')
        if 'products.cost' not in role['permissions']:
            for p in ('/products', '/dashboard', '/reports/sales?from=2026-12-01', '/pos/catalog?storeId=' + ids['store'], '/sales?from=2026-01-01', '/stock/movements?storeId=' + ids['store']):
                s, r, _ = call('GET', p, token=t)
                check('të drejtat', s == 403 or not re.search(r'"(costPrice|profit|cost|unitCost)"', json.dumps(r)), f'{role["name"]} sheh koston te {p}')
    # Punëtori nuk e bën dot veten pronar.
    mine = call('GET', '/auth/me', token=t)[1]
    for body in (dict(kind='owner'), dict(granted=['staff.manage']), dict(businessId=v['business'])):
        check('të drejtat', call('PUT', '/staff/' + mine['id'], body, t)[0] in (400, 403), f'ndryshimi i vetes me {body}')

    # ── 4. Sesioni dhe fjalëkalimi ──
    print('4. sesioni dhe fjalëkalimi')
    for bad in ('', 'x', owner[:-1], owner + 'A', owner.swapcase(), 'null', "' or 1=1 --", 'a' * 7000):
        check('sesioni', raw(BASE, 'GET', '/api/auth/me', token=bad)[0] in (400, 401, 431), f'token «{bad[:20]}» u pranua')
    t2 = login('v' + tag, 'dielli-' + tag)
    call('POST', '/auth/logout', token=t2)
    check('sesioni', call('GET', '/auth/me', token=t2)[0] == 401, 'token-i vlen edhe pas daljes')
    t3, t4 = login('v' + tag, 'dielli-' + tag), login('v' + tag, 'dielli-' + tag)
    call('POST', '/auth/password', dict(current='dielli-' + tag, next='deti-' + tag), t3)
    check('sesioni', call('GET', '/auth/me', token=t4)[0] == 401 and call('GET', '/auth/me', token=t3)[0] == 200, 'sesioni i vjetër vlen edhe pas ndërrimit të fjalëkalimit')
    for method in ('TRACE', 'PATCH', 'HEAD'):
        check('sesioni', raw(BASE, method, '/api/customers')[0] in (400, 401, 403, 404, 405, 501), method)
    for p in ('/actuator', '/actuator/env', '/actuator/heapdump', '/actuator/beans', '/api/../actuator/env', '/v3/api-docs', '/swagger-ui.html', '/h2-console', '/.env', '/api/', '/error', '/api//customers', '/api/customers/', '/api/customers;x=1', '/api/%2e%2e/actuator/env', '/API/customers'):
        s, b, _, _ = raw(BASE, 'GET', p)
        check('sesioni', s in (400, 401, 403, 404, 500 if p == '/error' else 404), f'{p} → {s} {b[:80]}')
    known, unknown = [], []
    for i in range(12):
        known.append(call('POST', '/auth/login', dict(username='v' + tag, password=f'gabim-{i}'))[2]) if i < 6 else unknown.append(call('POST', '/auth/login', dict(username=f'nuk-ka-{tag}-{i}', password='gabim'))[2])
    a, b = statistics.median(known), statistics.median(unknown)
    check('sesioni', abs(a - b) < .06, f'koha tregon cili përdorues ekziston: {a * 1000:.0f} kundrejt {b * 1000:.0f} ms')

    recovery(admin, owner)

    # ── 5. Gjetja e fjalëkalimit, edhe duke gënjyer për adresën ──
    print('5. gjetja e fjalëkalimit')
    target = PROXY or BASE
    for spoof in ([False, True] if PROXY else [False]):
        name, tried = f'v{tag}', 0
        for i in range(60):
            h = {'X-Forwarded-For': f'10.{i}.7.{i}', 'X-Real-IP': f'10.9.{i}.1', 'Forwarded': f'for=10.8.{i}.1'} if spoof else {}
            if raw(target, 'POST', '/api/auth/login', dict(username=name, password=f'gjej-{i}'), headers=h)[0] == 429:
                break
            tried += 1
        check('fjalëkalimi', tried <= 40, f'{tried} tentime pa u bllokuar{" me adresa të rreme" if spoof else ""}')

    # Edhe brenda një sesioni të vjedhur fjalëkalimi nuk gjendet dot me tentime.
    tried = 0
    while tried < 30 and call('POST', '/devices/keys', dict(password=f'gjej-{tried}'), t3)[0] != 429:
        tried += 1
    check('fjalëkalimi', tried <= 8, f'{tried} tentime te çelësat e pajisjeve')

    # ── 6. Skedarët dhe kërkesat e tepërta ──
    print('6. skedarë dhe mbingarkesë')
    pid = ids['purchase']
    for ctype, name, data, good in [('application/pdf', 'f.pdf', b'%PDF-1.7', True), ('image/png', 'x.png', b'<html><script>', False), ('text/html', 'x.html', b'<script>', False), ('image/svg+xml', 'x.svg', b'<svg onload=alert(1)>', False), ('application/pdf', '../../etc/passwd', b'%PDF-1', True), ('application/pdf', 'a"\r\nX-Evil: 1.pdf', b'%PDF-1', None)]:
        body = b'--x\r\nContent-Disposition: form-data; name="file"; filename="' + name.encode() + b'"\r\nContent-Type: ' + ctype.encode() + b'\r\n\r\n' + data + b'\r\n--x--\r\n'
        s, b, _, _ = raw(BASE, 'POST', f'/api/supply/purchases/{pid}/file', body, owner, {'Content-Type': 'multipart/form-data; boundary=x'})
        check('skedarët', s < 500 and (good is None or (s == 200) == good), f'{ctype} {name!r} → {s} {b[:100]}')
        s, b, _, h = raw(BASE, 'GET', f'/api/supply/purchases/{pid}/file', token=owner)
        check('skedarët', 'X-Evil' not in h and h.get('Content-Disposition', 'attachment').startswith('attachment') and h.get('X-Content-Type-Options') == 'nosniff', f'header-at e shkarkimit: {h}')
    big = b'{"name":"' + b'a' * 30_000_000 + b'"}'
    try:
        s = raw(BASE, 'POST', '/api/customers', big, owner)[0]
    except OSError:
        s = 413
    check('mbingarkesa', s in (400, 413), f'trup 30 MB → {s}')
    s = raw(BASE, 'POST', '/api/customers', b'[' * 200_000, owner)[0]
    check('mbingarkesa', s == 400, f'JSON me 200.000 kllapa → {s}')
    s = raw(BASE, 'POST', '/api/customers', b'{"name":"x","creditLimit":1' + b'0' * 100_000 + b'}', owner)[0]
    check('mbingarkesa', s == 400, f'numër me 100.000 shifra → {s}')
    s = raw(BASE, 'POST', '/api/customers', b'{"name":"x","creditLimit":1e900000000}', owner, timeout=15)[0]
    check('mbingarkesa', s == 400, f'numër 1e900000000 → {s}')
    # 300 lidhje që e nisin kërkesën dhe nuk e mbarojnë kurrë.
    u, idle = urllib.parse.urlparse(PROXY or BASE), []
    for _ in range(300):
        c = socket.create_connection((u.hostname, u.port or 443), 5)
        c.sendall(b'POST /api/auth/login HTTP/1.1\r\nHost: x\r\nContent-Length: 1000\r\n')
        idle.append(c)
    s, _, t, _ = raw(BASE, 'GET', '/api/dashboard', token=owner)
    check('mbingarkesa', s == 200 and t < 3, f'me 300 lidhje të varura përgjigjja është {s} pas {t:.1f}s')
    for c in idle:
        c.close()
    with ThreadPoolExecutor(40) as ex:
        heavy = [ex.submit(call, 'GET', '/reports/accountant?from=2024-01-01&to=2026-12-31', None, owner) for _ in range(120)]
        time.sleep(.5)
        s, _, t = call('GET', '/auth/me', token=victim if call('GET', '/auth/me', token=victim)[0] == 200 else t3)
        check('mbingarkesa', s == 200 and t < 8, f'gjatë 120 raporteve të rënda: {s} pas {t:.1f}s')
        check('mbingarkesa', all(f.result()[0] in (200, 429, 503) for f in heavy), 'raportet e rënda dhanë gabim')

    print('\n' + ', '.join(f'{k}: {n}' for k, n in counts.items()))
    print(f'{sum(counts.values())} kontrolle, {len(holes)} vrima')
    for h in dict.fromkeys(re.sub(UUID, '…', h) for h in holes):
        print(' -', h[:260])
    sys.exit(bool(holes))


main()
