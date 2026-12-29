#!/usr/bin/env python3
"""Pesë markete punojnë 40 ditë me orë të përshpejtuar. Çdo mbrëmje një llogari e pavarur, e mbajtur këtu, krahasohet
me atë që thotë programi: paratë në arkë, stoku, kostoja, borxhet, TVSH-ja dhe fitimi, deri në cent.

    python3 simulimi/simulo.py http://localhost:8100 /tmp/simclock [ditë] [fara]

Serveri dhe databaza duhet të punojnë me libfaketime dhe të lexojnë zhvendosjen nga skedari i dhënë. Vetëm mbi një server prove."""
import collections, http.client, io, json, os, random, re, sys, threading, time, traceback, urllib.parse, uuid, zipfile
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal as D
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'security'))
import telefoni

BASE, CLOCK = urllib.parse.urlparse(sys.argv[1]), sys.argv[2]
DAYS, SEED = int(sys.argv[3]) if len(sys.argv) > 3 else 40, int(sys.argv[4]) if len(sys.argv) > 4 else 1
TZ, START, C2, C4 = ZoneInfo('Europe/Belgrade'), date(2026, 12, 15), D('0.01'), D('0.0001')
local, counts, problems, lock = threading.local(), collections.Counter(), [], threading.Lock()


def r2(x): return D(x).quantize(C2, ROUND_HALF_UP)
def vat_in(gross, rate): return r2(gross * rate / (100 + rate))
def uid(): return str(uuid.uuid4())
def num(x): return D(str(x)) if x is not None else None


def http_(method, path, body=None, token=None, key=None, at=None):
    h = {'Content-Type': 'application/json', **({'Authorization': 'Bearer ' + token} if token else {}), **({'Idempotency-Key': key} if key else {}), **({'Happened-At': at} if at else {})}
    data = None if body is None else json.dumps(body, default=float).encode()
    for attempt in (0, 1):
        try:
            if not getattr(local, 'c', None):
                local.c = http.client.HTTPConnection(BASE.hostname, BASE.port, timeout=60)
            local.c.request(method, '/api' + path, data, h)
            r = local.c.getresponse()
            raw = r.read()
            with lock:
                counts['kërkesa'] += 1
            return r.status, raw
        except (http.client.HTTPException, OSError):
            local.c = None
            if attempt:
                raise


class Clock:
    now = None

    def set(self, t):
        self.now = t
        for _ in range(3):
            open(CLOCK, 'w').write('%+d' % round(t.timestamp() - time.time()))
            for _ in range(40):
                time.sleep(.2)
                try:
                    c = http.client.HTTPConnection(BASE.hostname, BASE.port, timeout=10)
                    c.request('GET', '/api/info')
                    r = c.getresponse()
                    r.read()
                except (http.client.HTTPException, OSError):
                    continue  # kur ora kërcen, serveri e mbyll lidhjen si të vjetër
                seen = datetime.strptime(r.getheader('Date'), '%a, %d %b %Y %H:%M:%S GMT').replace(tzinfo=timezone.utc)
                if abs((seen - t).total_seconds()) < 20:
                    time.sleep(1.2)  # edhe databaza ta lexojë
                    return
        raise SystemExit('Ora nuk u vendos')


CL = Clock()
VOICES = 'Bukë,Qumësht,Kos,Djathë,Vezë,Domate,Mollë,Banane,Patate,Cola,Ujë,Lëng,Kafe,Vaj,Sheqer,Oriz,Makarona,Miell,Çokollatë,Biskota,Detergjent,Letër,Shampo,Sapun,Kripë,Çaj,Mjaltë,Mish,Sallam,Peshk'.split(',')
CATS = ['Rryma', 'Uji', 'Qiraja', 'Pagat', 'Transporti']


class Market:
    """Pasqyra e pavarur e një marketi. Asnjë shumë këtu nuk merret nga përgjigjet e serverit."""

    def __init__(self, n, name, staff, tills, stores=1, vat=True, offline=False, clumsy=False, night=False, trial=3, per_block=12):
        self.n, self.name, self.rnd = n, f'{name} M{n}Q', random.Random(SEED * 100 + n)
        self.vat, self.offline, self.clumsy, self.night, self.trial, self.per = vat, offline, clumsy, night, trial, per_block
        self.staff, self.want_tills, self.want_stores = staff, tills, stores
        self.tok, self.ids = {}, {}
        self.products, self.stock = {}, collections.defaultdict(D)
        self.tills, self.sales, self.customers, self.suppliers = {}, [], {}, {}
        self.invoices = []
        self.day = collections.defaultdict(lambda: collections.defaultdict(D))  # (data, pika) -> shumat
        self.shut, self.queue, self.net, self.log = {}, [], True, collections.Counter()
        self.weeks = []
        self.sent, self.pay, self.worked, self.inside = collections.defaultdict(D), collections.defaultdict(D), collections.defaultdict(float), {}
        self.rent = START.replace(day=31)
        # Bizneset: sa dokumente janë lëshuar në vit, dhe sa kalon nga një muaj te tjetri në librin e ATK-së.
        self.firms, self.docs, self.moved = [], collections.Counter(), collections.defaultdict(D)

    # ── lidhja ──
    def call(self, who, method, path, body=None, ok=True, key=None, at=None):
        s, raw = http_(method, path, body, self.tok[who], key, at)
        # Skedari Excel hapet para kontrollit: në bajtët e ngjeshur tri shkronja dalin edhe rastësisht.
        z = zipfile.ZipFile(io.BytesIO(raw)) if raw[:2] == b'PK' else None
        seen = b''.join(z.read(x) for x in z.namelist()) if z else raw
        for other in range(1, 6):
            if other != self.n and f'M{other}Q'.encode() in seen:
                self.bad(f'{path} tregon të dhënat e marketit {other}')
        r = json.loads(raw) if raw[:1] in b'{["' and raw else raw
        if ok is True and s != 200:
            raise AssertionError(f'{who} {method} {path} → {s} {raw[:300]} {json.dumps(body, default=str)[:300]}')
        if ok is not True and ok is not None:
            with lock:
                counts['gabime njerëzore të provuara'] += 1
            if s not in (ok if isinstance(ok, tuple) else (ok,)):
                self.bad(f'gabimi u pranua: {who} {method} {path} → {s} {raw[:200]} {json.dumps(body, default=str)[:250]}')
        return r

    def post(self, who, path, body, ok=True, at=None, key=None):
        """Çdo i njëzeti veprim dërgohet dy herë, si kur përgjigjja humbet rrugës."""
        key = key or uid()
        r = self.call(who, 'POST', path, body, ok, key, at)
        if ok is True and self.rnd.random() < .05:
            again = self.call(who, 'POST', path, body, True, key, at)
            with lock:
                counts['ridërgime'] += 1
            if isinstance(r, dict) and 'id' in r and r['id'] != again.get('id'):
                self.bad(f'ridërgimi i {path} dha përgjigje tjetër')
        return r

    def bad(self, text):
        with lock:
            problems.append(f'{CL.now:%d.%m.%Y %H:%M} {self.name}: {text}')
            print('  ✗', problems[-1][:400], flush=True)

    def same(self, what, mine, theirs):
        with lock:
            counts['shifra të krahasuara'] += 1
        if num(theirs) is None or D(mine) != num(theirs):
            self.bad(f'{what}: llogaria e pavarur {mine}, programi {theirs}')

    def role(self, *names): return next((n for n in names if n in self.tok), 'pronari')
    def today(self): return CL.now.astimezone(TZ).date()

    # ── ngritja ──
    def create(self, admin):
        user = f'pronar{self.n}'
        s, raw = http_('POST', '/admin/businesses', dict(name=self.name, ownerName=f'Pronari M{self.n}Q', username=user, password='fillestar-77', trialMonths=self.trial), admin)
        assert s == 200, raw
        self.ids['business'] = json.loads(raw)['id']
        self.enter('pronari', user)
        me = self.call('pronari', 'GET', '/auth/me')
        self.call('pronari', 'PUT', '/settings/business', dict(name=self.name, taxNumber=f'81000000{self.n}', address='Rr. 1', phone='', vatRegistered=self.vat, defaultVat=18, receiptFooter='', expiryAlertDays=7, stockPolicy='warn'))
        self.call('pronari', 'PUT', '/settings/invoice', dict(legalName=f'{self.name} SH.P.K.', vatNumber=f'33000000{self.n}' if self.vat else ''))
        for i in range(1, self.want_stores):
            self.post('pronari', '/settings/stores', dict(name=f'Pika {i + 1} M{self.n}Q', active=True))
        self.stores = [x['id'] for x in self.call('pronari', 'GET', '/auth/me')['stores']]
        for i in range(self.want_tills - self.want_stores):
            self.post('pronari', '/settings/registers', dict(storeId=self.stores[0], name=f'Arka {i + 2}', active=True))
        for r in self.call('pronari', 'GET', '/settings/registers'):
            self.tills[r['id']] = dict(store=r['storeId'], shift=None, cash=D(0), who=None)
        roles = {r['name']: r['id'] for r in self.call('pronari', 'GET', '/staff/roles')}
        for role, times in self.staff.items():
            for i in range(times):
                who = role.lower() + (str(i + 1) if times > 1 else '')
                user = f'{who}{self.n}'.replace('ë', 'e')
                self.call('pronari', 'POST', '/staff', dict(fullName=f'{who} M{self.n}Q', username=user, password='fillestar-77', active=True, allStores=True, storeIds=[], roleIds=[roles[role]], granted=[], denied=[]))
                self.enter(who, user)
        self.cashiers = [w for w in self.tok if w.startswith('arkëtar')] or ['pronari']
        for i, v in enumerate(VOICES):
            kg, rate = i in (3, 5, 6, 7, 8, 27, 28, 29), [8, 18, 18, 0][i % 4] if self.vat else 18
            cost, price = r2(D(self.rnd.randint(20, 900)) / 100), None
            price = r2(cost * D(self.rnd.randint(115, 160)) / 100)
            first = D(self.rnd.randint(40, 200))
            pid = self.post(self.role('pronari'), '/products', dict(name=f'{v} M{self.n}Q', barcodes=[f'{self.n}{i:07d}'], unit='kg' if kg else 'copë', salePrice=price, costPrice=cost, vatRate=rate, minStock=10, quick=False, storeId=self.stores[0], initialStock=first))['id']
            self.products[pid] = dict(name=v, price=price, cost=cost, rate=D(rate) if self.vat else D(0), kg=kg)
            self.stock[self.stores[0], pid] = first
        for i in range(3):
            sid = self.post('pronari', '/supply/suppliers', dict(name=f'Furnitori {i} M{self.n}Q'))['id']
            self.suppliers[sid] = D(0)
        for i in range(6):
            debt, limit = D(self.rnd.randint(0, 4000)) / 100, None if i % 2 else D(150)
            cid = self.post('pronari', '/customers', dict(name=f'Klienti {i} M{self.n}Q', openingDebt=debt, creditLimit=limit))['id']
            self.customers[cid] = dict(debt=debt, limit=limit)
        for i in range(2):
            c = self.post('pronari', '/pos/buyers', dict(id=uid(), name=f'Biznesi {i} M{self.n}Q', taxNumber=f'8120{self.n}000{i}', address='Rr. 2'))['id']
            self.customers[c] = dict(debt=D(0), limit=None)
            self.firms.append(c)

    def agree(self):
        self.post('pronari', '/expenses/recurring', dict(id=uid(), storeId=self.stores[0], category='Qiraja', amount=D(150), day=31, every=1, startsOn=str(START)))
        if 'menaxher' in self.tok:
            self.call('pronari', 'PUT', f"/staff/{self.ids['u:menaxher']}/pay", dict(kind='month', amount=500))

    def enter(self, who, user):
        s, raw = http_('POST', '/auth/login', dict(username=user, password='fillestar-77'))
        assert s == 200, raw
        self.tok[who] = json.loads(raw)['token']
        self.call(who, 'POST', '/auth/password', dict(current='fillestar-77', next=f'dielli-mbi-mal-{self.n}'))

    # ── arka ──
    def open_till(self, rid):
        t = self.tills[rid]
        t.update(shift=uid(), cash=D(self.rnd.randint(20, 80)), who=self.rnd.choice(self.cashiers), free=False)
        t['float'] = t['cash']
        self.post(t['who'], '/shifts/open', dict(id=t['shift'], registerId=rid, openingFloat=t['cash']))

    def close_till(self, rid):
        t = self.tills[rid]
        diff = self.rnd.choice([D(0)] * 5 + [D('-1.50'), D('0.20'), D('-0.01'), D(5)])
        counted = max(D(0), t['cash'] + diff)
        r = self.post(t['who'], f"/shifts/{t['shift']}/close", dict(countedCash=counted))
        self.same('paratë e pritura në arkë', t['cash'], r['expectedCash']) if 'expectedCash' in r else self.bad('mbyllja pa shumë të pritur')
        self.same('diferenca e arkës', counted - t['cash'], r['difference'])
        self.shut[t['shift']] = (t['cash'], counted)
        t.update(shift=None, cash=D(0))
        self.log['mbyllje arke'] += 1

    def sale(self, rid, at=None, late=False):
        t, rnd = self.tills[rid], self.rnd
        rows, store = [], t['store']
        for pid in rnd.sample(list(self.products), rnd.randint(1, 6)):
            p = self.products[pid]
            q = D(rnd.randint(120, 2500)) / 1000 if p['kg'] else D(rnd.randint(1, 4))
            rows.append([pid, q, p['price'], D(0)])
        who = t['who']
        if who in ('pronari', 'menaxher') and rnd.random() < .1:
            pct = rnd.choice([5, 10, 20])
            for row in rows:
                row[3] = r2(r2(row[1] * row[2]) * pct / 100)
        total = sum(r2(q * pr) - d for _, q, pr, d in rows)
        k, pays, customer = rnd.random(), [], None
        if k < .06:
            free = [c for c, x in self.customers.items() if x['limit'] is None or x['debt'] + total <= x['limit']]
            if free and total > 0:
                customer = rnd.choice(free)
                cash = r2(total / 3) if rnd.random() < .5 else D(0)
                pays = [('credit', total - cash)] + ([('cash', cash)] if cash else [])
        if not pays:
            pays = [('card' if k > .75 else 'cash', total)]
        doc = None
        if total > 0 and rnd.random() < .12:
            doc, customer = rnd.choice(['invoice', 'monthly']), rnd.choice(self.firms)
            pays = [('credit', total)] if doc == 'monthly' or rnd.random() < .5 else [('card' if total > 300 or rnd.random() < .5 else 'cash', total)]
        pays = [(m, a) for m, a in pays if a > 0]
        s = dict(doc=doc, issued=False, id=uid(), rows=rows, pays=pays, total=total, customer=customer, store=store, till=rid, shift=t['shift'], who=who, at=at or CL.now)
        body = dict(id=s['id'], registerId=rid, shiftId=t['shift'], customerId=customer, soldAt=s['at'].astimezone(timezone.utc).isoformat().replace('+00:00', 'Z'), soldBy=self.ids['u:' + who], offline=late,
                    items=[dict(productId=p, qty=q, unitPrice=pr, discount=d) for p, q, pr, d in rows], payments=[dict(method=m, amount=a) for m, a in pays], doc=doc)
        if late:
            # Paratë dhe malli lëvizin menjëherë në dyqan; serveri i merr vesh më vonë.
            self.queue.append(('sale', s, body))
            for m, a in pays:
                if m == 'cash':
                    t['cash'] += a
            if customer and pays[0][0] == 'credit':
                self.customers[customer]['debt'] += pays[0][1]
            return s
        r = self.post(who, '/sales', body)
        self.same('totali i shitjes', total, r['total'])
        for m, a in pays:
            if m == 'cash':
                t['cash'] += a
        if customer and pays[0][0] == 'credit':
            self.customers[customer]['debt'] += pays[0][1]
        self.numbered(s, r)
        self.booked(s)
        return s

    def numbered(self, s, r):
        """Fatura menjëherë, me numrin e radhës; e muajit vetëm fletëdërgesë."""
        if s['doc'] == 'invoice':
            s['issued'] = True
            self.same_text('numri i faturës', self.next_doc(), (r.get('invoice') or {}).get('number'))
            self.log['fatura'] += 1
        elif s['doc'] and not (r.get('deliveryNo') or '').startswith('D-'):
            self.bad('fletëdërgesa pa numër')

    def next_doc(self):
        y = self.today().year
        self.docs[y] += 1
        return f'{y}-{self.docs[y]:05d}'

    def same_text(self, what, mine, theirs):
        with lock:
            counts['shifra të krahasuara'] += 1
        if mine != theirs:
            self.bad(f'{what}: pritej {mine}, erdhi {theirs}')

    def corrected(self, s, net):
        """Kthimi ose anulimi: pas faturës del notë krediti te muaji i kthimit; para saj zvogëlohet vetë fatura."""
        sold, now = s['at'].astimezone(TZ).date().replace(day=1), self.today().replace(day=1)
        if s['doc'] and s['issued']:
            self.next_doc()
        return sold, now, net

    def waiting(self, c, month):
        return [s for s in self.sales if s['doc'] and not s['issued'] and s['state'] == 'ok' and s['customer'] == c and s['at'].astimezone(TZ).date().replace(day=1) == month]

    def bills(self):
        """Nga data 1 deri 14 lëshohen faturat e muajit që shkoi."""
        day = self.today()
        if day.day > 14:
            return
        month = (day.replace(day=1) - timedelta(1)).replace(day=1)
        for c in self.firms:
            mine = self.waiting(c, month)
            total = sum((l['total'] - r2(l['total'] * l['back'] / l['q']) for s in mine for l in s['lines']), D(0))
            if not total or day.day < 14 and self.rnd.random() < .6:
                continue
            r = self.post(self.role('menaxher', 'financier'), '/invoices/monthly', dict(customerId=c, month=str(month)))
            self.same('fatura e muajit', total, r['total'])
            self.same_text('numri i faturës së muajit', self.next_doc(), r['number'])
            for s in mine:
                s['issued'] = True
            self.log['fatura muaji'] += 1

    def booked(self, s):
        """Regjistron shitjen në llogarinë e pavarur: TVSH-ja për secilën normë bashkë, kostoja mesatare e këtij çasti."""
        d, by = self.day[s['at'].astimezone(TZ).date(), s['store']], collections.defaultdict(D)
        s['lines'] = []
        for pid, q, pr, disc in s['rows']:
            p = self.products[pid]
            net = r2(q * pr) - disc
            v = vat_in(by[p['rate']] + net, p['rate']) - vat_in(by[p['rate']], p['rate'])
            by[p['rate']] += net
            c = r2(q * p['cost'] * 100 / (100 + p['rate']))
            s['lines'].append(dict(pid=pid, q=q, back=D(0), total=net, vat=v, cost=c))
            self.stock[s['store'], pid] -= q
        s.update(vat=sum(l['vat'] for l in s['lines']), cost=sum(l['cost'] for l in s['lines']), state='ok')
        self.count(s, 1)
        self.sales.append(s)
        self.log['shitje'] += 1

    def count(self, s, sign):
        d = self.day[s['at'].astimezone(TZ).date(), s['store']]
        d['n'] += sign
        d['sold'] += sign * s['total']
        d['vat'] += sign * s['vat']
        d['cost'] += sign * s['cost']
        for m, a in s['pays']:
            d['pay:' + m] += sign * a

    def void(self, rid):
        t = self.tills[rid]
        mine = [s for s in self.sales[-40:] if s['shift'] == t['shift'] and s['state'] == 'ok' and not any(l['back'] for l in s['lines'])]
        if not mine:
            return
        s = self.rnd.choice(mine)
        self.post(self.role('menaxher'), f"/sales/{s['id']}/void", dict(reason='Gabim'))
        self.count(s, -1)
        s['state'] = 'void'
        sold, now, net = self.corrected(s, s['total'] - s['vat'])
        if s['issued'] and sold != now:  # fatura mbetet te muaji i vet, nota te ky
            self.moved[sold] += net
            self.moved[now] -= net
        for l in s['lines']:
            self.stock[s['store'], l['pid']] += l['q']
        for m, a in s['pays']:
            if m == 'cash':
                t['cash'] -= a
            if m == 'credit':
                self.customers[s['customer']]['debt'] -= a
        self.log['anulime'] += 1

    def give_back(self, rid):
        t, rnd = self.tills[rid], self.rnd
        old = [s for s in self.sales[-400:] if s['state'] == 'ok' and s['store'] == t['store'] and any(l['back'] < l['q'] for l in s['lines'])]
        if not old:
            return
        s = rnd.choice(old)
        detail = self.call(self.role('menaxher'), 'GET', f"/sales/{s['id']}")
        items = {}
        for i in detail['items']:
            items[i['productId']] = i['id']
        take, total, vat, cost = [], D(0), D(0), D(0)
        for l in rnd.sample([l for l in s['lines'] if l['back'] < l['q']], 1):
            left = l['q'] - l['back']
            q = left if rnd.random() < .5 or left <= 1 else D(1)
            upto = lambda k, x: r2(l[k] * x / l['q'])
            total += upto('total', l['back'] + q) - upto('total', l['back'])
            vat += upto('vat', l['back'] + q) - upto('vat', l['back'])
            cost += upto('cost', l['back'] + q) - upto('cost', l['back'])
            take.append((l, q))
        method, restock = 'cash', rnd.random() < .7
        if s['customer'] and self.customers[s['customer']]['debt'] >= total:
            method = 'credit'
        r = self.post(self.role('menaxher'), f"/sales/{s['id']}/return", dict(id=uid(), registerId=rid, reason='Prishur', method=method, restock=restock, items=[dict(saleItemId=items[l['pid']], qty=q) for l, q in take]))
        self.same('shuma e kthimit', total, r['total'])
        d = self.day[self.today(), s['store']]
        d['back'] += total
        d['backvat'] += vat
        d['backcost'] += cost if restock else 0
        sold, now, net = self.corrected(s, total - vat)
        if s['doc'] and not s['issued'] and sold != now:
            self.moved[sold] -= net
            self.moved[now] += net
        for l, q in take:
            l['back'] += q
            if restock:
                self.stock[s['store'], l['pid']] += q
        if method == 'cash':
            t['cash'] -= total
        else:
            self.customers[s['customer']]['debt'] -= total
        self.log['kthime'] += 1

    def move_cash(self, rid):
        t, a = self.tills[rid], D(self.rnd.randint(100, 3000)) / 100
        kind = 'out' if t['cash'] > a + 20 else 'in'
        self.post(t['who'], f"/shifts/{t['shift']}/cash", dict(type=kind, amount=a, note='Prova'))
        t['cash'] += a if kind == 'in' else -a

    # ── depoja, furnizimi, paratë ──
    def receive(self):
        rnd, store, sid = self.rnd, self.rnd.choice(self.stores), self.rnd.choice(list(self.suppliers))
        items, total = [], D(0)
        for pid in rnd.sample(list(self.products), rnd.randint(3, 9)):
            p = self.products[pid]
            q = D(rnd.randint(5000, 60000)) / 1000 if p['kg'] else D(rnd.randint(10, 90))
            c = (p['cost'] * D(rnd.randint(92, 108)) / 100).quantize(C4, ROUND_HALF_UP)
            items.append(dict(productId=pid, qty=q, unitCost=c, expiryDate=str(self.today() + timedelta(days=rnd.randint(5, 60))) if rnd.random() < .4 else None))
        for i in items:
            pid, q, c = i['productId'], i['qty'], i['unitCost']
            have = sum(max(self.stock[s, pid], D(0)) for s in self.stores)
            p = self.products[pid]
            p['cost'] = ((have * p['cost'] + q * c) / (have + q)).quantize(C4, ROUND_HALF_UP)
            self.stock[store, pid] += q
            total += r2(q * c)
        pid = uid()
        inv = f'F-{self.n}-{len(self.invoices)}'
        body = dict(id=pid, storeId=store, supplierId=sid, invoiceNumber=inv, invoiceDate=str(self.today()), dueDate=str(self.today() + timedelta(days=rnd.choice([3, 10, 30]))), items=items)
        r = self.post(self.role('depoist', 'menaxher'), '/supply/purchases', body)
        self.same('totali i pranimit', total, r['total'])
        self.invoices.append(dict(id=pid, supplier=sid, store=store, total=total, paid=D(0), day=self.today(), due=self.today() + timedelta(days=0), seq=len(self.invoices), no=inv, body=body))
        self.invoices[-1]['due'] = date.fromisoformat(body['dueDate'])
        self.suppliers[sid] += total
        self.log['pranime'] += 1

    def pay_supplier(self):
        open_ = [i for i in self.invoices if i['paid'] < i['total']]
        if not open_:
            return
        i = min(open_, key=lambda i: i['due'])
        a = min(i['total'] - i['paid'], D(self.rnd.randint(2000, 40000)) / 100)
        rid = next((r for r, t in self.tills.items() if t['shift'] and t['store'] == i['store'] and t['cash'] > a + 30), None) if self.net else None
        till = rid is not None and self.rnd.random() < .4
        self.post(self.role('financier', 'menaxher'), '/supply/payments', dict(id=uid(), supplierId=i['supplier'], purchaseId=i['id'], storeId=i['store'], amount=a, method='till' if till else 'bank', registerId=rid if till else None))
        if till:
            self.tills[rid]['cash'] -= a
        i['paid'] += a
        self.suppliers[i['supplier']] -= a
        self.log['pagesa furnitorësh'] += 1

    def send_back(self):
        """Malli i kthehet distributorit: nga borxhi, faturat më të vjetra të parat, dhe pjesa tjetër me para."""
        rnd, i = self.rnd, self.rnd.choice(self.invoices) if self.invoices else None
        if not i:
            return
        store, sid, items, total = i['store'], i['supplier'], [], D(0)
        for x in rnd.sample(i['body']['items'], min(2, len(i['body']['items']))):
            q = min(D(rnd.randint(1, 6)), x['qty'].to_integral_value(ROUND_HALF_UP))
            items.append(dict(productId=x['productId'], qty=q, unitCost=x['unitCost'], expiryDate=x['expiryDate']))
            total += r2(q * x['unitCost'])
        debt = min(total, self.suppliers[sid]) if rnd.random() < .8 else D(0)
        rid = next((r for r, t in self.tills.items() if t['shift'] and t['store'] == store), None) if self.net else None
        back = total - debt
        method = None if not back else 'till' if rid and rnd.random() < .6 else 'bank'
        r = self.post(self.role('depoist', 'menaxher'), '/supply/returns', dict(id=uid(), storeId=store, supplierId=sid, items=items, reason='Afër skadimit', fromDebt=debt, method=method, registerId=rid if method == 'till' else None))
        self.same('vlera e kthimit te distributori', total, r['total'])
        for x in items:
            self.stock[store, x['productId']] -= x['qty']
        left = debt
        for o in sorted((o for o in self.invoices if o['supplier'] == sid and o['paid'] < o['total']), key=lambda o: (o['due'], o['seq'])):
            part = min(left, o['total'] - o['paid'])
            o['paid'] += part
            left -= part
        self.suppliers[sid] -= debt
        if method == 'till':
            self.tills[rid]['cash'] += back
        self.sent[self.today().replace(day=1)] += total
        self.log['kthime te distributori'] += 1

    def wages(self):
        """Paradhënie ose rrogë: hyn vetë te shpenzimet dhe zbritet nga sa i takon punëtorit."""
        people = [w for w in self.tok if w != 'pronari']
        if not people:
            return
        who, a, month, store = self.rnd.choice(people), D(self.rnd.randint(500, 6000)) / 100, self.today().replace(day=1), self.rnd.choice(self.stores)
        rid = next((r for r, t in self.tills.items() if t['shift'] and t['store'] == store and t['cash'] > a + 30), None) if self.net else None
        kind = self.rnd.choice(['advance', 'wage'])
        self.post('pronari', '/expenses', dict(id=uid(), storeId=store, category='x', amount=a, method='till' if rid else 'bank', registerId=rid, spentOn=str(self.today()), staffId=self.ids['u:' + who], staffKind=kind, forMonth=str(month)))
        self.day[self.today(), store]['spent'] += a
        if rid:
            self.tills[rid]['cash'] -= a
        self.pay[month, who, kind] += a
        self.log['pagesa punëtorësh'] += 1

    def rules(self):
        """Qiraja paguhet kur i vjen dita: një herë për çdo muaj."""
        for r in self.call('pronari', 'GET', '/expenses/recurring'):
            due = date.fromisoformat(r['due'])
            self.same('dita e qirasë', self.rent.toordinal(), due.toordinal())
            if due <= self.today():
                body = dict(storeId=r['storeId'], category=r['category'], amount=num(r['amount']), method='bank', spentOn=str(self.today()), recurringId=r['id'], forMonth=r['month'])
                self.post('pronari', '/expenses', dict(id=uid(), **body))
                self.post('pronari', '/expenses', dict(id=uid(), **body), ok=409)
                self.day[self.today(), r['storeId']]['spent'] += num(r['amount'])
                after = (due.replace(day=1) + timedelta(32)).replace(day=1)
                self.rent = (after + timedelta(32)).replace(day=1) - timedelta(1)
                self.log['qira'] += 1

    def five(self):
        """Pesë produktet e ditës: të njëjtat gjithë ditën, dhe asnjë i numëruar dje."""
        store, who = self.rnd.choice(self.stores), self.role('depoist', 'menaxher')
        a, b = (self.call(who, 'GET', f'/stock/today?storeId={store}') for _ in (0, 1))
        if [x['id'] for x in a] != [x['id'] for x in b] or len(a) > 5:
            self.bad('lista e ditës ndryshoi')
        items = [dict(productId=x['id'], counted=max(D(0), self.stock[store, x['id']] + self.rnd.choice([D(0), D(0), D(-1), D(1)]))) for x in a if self.rnd.random() < .7]
        if items:
            self.post(who, '/stock/inventory', dict(storeId=store, items=items))
            for i in items:
                self.loss(store, i['productId'], i['counted'] - self.stock[store, i['productId']])
        self.log['numërime ditore'] += 1

    def clock(self, inside):
        for who in self.tok:
            if who != 'pronari' and (inside or who in self.inside):
                self.post(who, '/staff/clock', {'id': uid(), 'storeId': self.stores[0], 'in': inside})
                if inside:
                    self.inside[who] = CL.now
                else:
                    came = self.inside.pop(who)
                    self.worked[came.astimezone(TZ).date().replace(day=1), who] += (CL.now - came).total_seconds()

    def month_end(self, last):
        """Rrogat, kthimet dhe libri i shitjes për EDI, muaj për muaj."""
        months = sorted({START.replace(day=1), last.replace(day=1)})
        for month in months:
            end = min((month + timedelta(32)).replace(day=1) - timedelta(1), last)
            for x in self.call('pronari', 'GET', f'/staff/pay?month={month}'):
                who = next(w for w in self.tok if self.ids['u:' + w] == x['id'])
                self.same(f'paradhëniet {who}', self.pay[month, who, 'advance'], x['advance'])
                self.same(f'rrogat {who}', self.pay[month, who, 'wage'], x['wage'])
                if who not in self.inside and abs(self.worked[month, who] / 60 - x['minutes']) > 5:
                    self.bad(f"orët e {who}: {self.worked[month, who] / 60:.0f} dhe {x['minutes']}")
                if who == 'menaxher':
                    self.same('sa i mbetet menaxherit', D(500) - self.pay[month, who, 'advance'] - self.pay[month, who, 'wage'], x['left'])
            r = self.call('pronari', 'GET', f'/reports/saved?from={month}&to={end}')
            self.same('kthyer te distributorët', self.sent[month], r['returned']['total'])
            if self.vat:
                z = zipfile.ZipFile(io.BytesIO(self.call('pronari', 'GET', f'/reports/edi?month={month}&book=sales')))
                net = sum((D(v) for v in re.findall(r'<c r="[GMS](?:[4-9]|\d\d+)"[^>]*><v>([-\d.]+)</v>', z.read('xl/worksheets/sheet1.xml').decode())), D(0))
                m = self.total(month, end)
                self.same(f'libri i shitjes {month}', m['revenue'] - m['tax'] + self.moved[month], net)

    def spend(self):
        store, a, cat = self.rnd.choice(self.stores), D(self.rnd.randint(100, 9000)) / 100, self.rnd.choice(CATS)
        rid = next((r for r, t in self.tills.items() if t['shift'] and t['store'] == store and t['cash'] > a + 30), None) if self.net else None
        till, eid = rid is not None and self.rnd.random() < .5, uid()
        self.post(self.role('financier', 'menaxher'), '/expenses', dict(id=eid, storeId=store, category=cat, amount=a, method='till' if till else 'cash', registerId=rid if till else None, spentOn=str(self.today())))
        d = self.day[self.today(), store]
        d['spent'] += a
        if till:
            self.tills[rid]['cash'] -= a
        if self.rnd.random() < .15:  # u shënua gabim dhe fshihet
            self.call(self.role('financier', 'menaxher'), 'DELETE', f'/expenses/{eid}')
            d['spent'] -= a
            if till:
                self.tills[rid]['cash'] += a
        self.log['shpenzime'] += 1

    def waiting_any(self, c): return any(s['doc'] and not s['issued'] and s['state'] == 'ok' and s['customer'] == c for s in self.sales)
    def plain(self, c): return sum((s['total'] for s in self.sales if not s['doc'] and s['customer'] == c and s['state'] == 'ok'), D(0))

    def customer_pays(self, rid):
        owing = [c for c, x in self.customers.items() if x['debt'] > 1]
        if not owing:
            return
        c = self.rnd.choice(owing)
        a = min(self.customers[c]['debt'], D(self.rnd.randint(100, 5000)) / 100)
        firm = c in self.firms  # bizneset me bankë: një faturë e vetme mund të jetë mbi 300 €
        self.post(self.role('menaxher', 'financier'), f'/customers/{c}/payments', dict(id=uid(), amount=a, method='bank' if firm else 'till', registerId=None if firm else rid))
        self.customers[c]['debt'] -= a
        self.tills[rid]['cash'] += 0 if firm else a
        self.log['pagesa klientësh'] += 1

    def loss(self, store, pid, delta):
        p = self.products[pid]
        self.day[self.today(), store]['loss'] += r2(-delta * p['cost'] * 100 / (100 + p['rate']))
        self.stock[store, pid] += delta

    def waste(self):
        store, pid = self.rnd.choice(self.stores), self.rnd.choice(list(self.products))
        q = D(self.rnd.randint(1, 5))
        self.post(self.role('depoist', 'menaxher'), '/stock/adjust', dict(storeId=store, productId=pid, type='waste', qty=q, note='Skaduar'))
        self.loss(store, pid, -q)
        self.log['dëmtime'] += 1

    def inventory(self):
        store = self.rnd.choice(self.stores)
        items = []
        for pid in self.rnd.sample(list(self.products), 8):
            real = max(D(0), self.stock[store, pid] + self.rnd.choice([D(0), D(0), D(-1), D(2), D(-3)]))
            items.append(dict(productId=pid, counted=real))
        self.post(self.role('depoist', 'menaxher'), '/stock/inventory', dict(storeId=store, items=items))
        for i in items:
            self.loss(store, i['productId'], i['counted'] - self.stock[store, i['productId']])
        self.log['inventarë'] += 1

    def transfer(self):
        a, b = self.rnd.sample(self.stores, 2)
        rows = [(p, D(self.rnd.randint(1, 12))) for p in self.rnd.sample(list(self.products), 4) if self.stock[a, p] >= 12]
        if rows:
            self.post(self.role('menaxher', 'depoist'), '/stock/transfer', dict(fromStoreId=a, toStoreId=b, items=[dict(productId=p, qty=q) for p, q in rows]))
            for p, q in rows:
                self.stock[a, p] -= q
                self.stock[b, p] += q
            self.log['transferta'] += 1

    def reprice(self):
        pid = self.rnd.choice(list(self.products))
        p = self.products[pid]
        old, p['price'] = p['price'], max(r2(p['cost'] * D(self.rnd.randint(112, 165)) / 100), D('0.05'))
        self.call(self.role('menaxher'), 'PUT', f'/products/{pid}/price', dict(salePrice=p['price']))
        if old != p['price'] and self.cashiers[0] != 'pronari':
            t = next((t for t in self.tills.values() if t['shift'] and t['who'] != 'pronari'), None)
            if t and self.net:  # arka me çmimin e vjetër refuzohet dhe e merr të riun
                rid = next(r for r, x in self.tills.items() if x is t)
                tot = r2(old)
                self.post(t['who'], '/sales', dict(id=uid(), registerId=rid, shiftId=t['shift'], items=[dict(productId=pid, qty=1, unitPrice=old)], payments=[dict(method='cash', amount=tot)] if tot else []), ok=409)
        self.log['ndryshime çmimi'] += 1

    # ── pa internet ──
    def replay(self):
        for kind, s, body in self.queue:
            r = self.post(s['who'], '/sales', body)
            self.same('totali i shitjes pa internet', s['total'], r['total'])
            self.numbered(s, r)
            self.booked(s)
            self.log['shitje pa internet'] += 1
        self.queue = []
        self.net = True

    # ── gabimet ──
    def mistakes(self, rid):
        t, rnd = self.tills[rid], self.rnd
        pid = rnd.choice(list(self.products))
        p = self.products[pid]
        base = lambda **k: {**dict(id=uid(), registerId=rid, shiftId=t['shift'], items=[dict(productId=pid, qty=1, unitPrice=p['price'])], payments=[dict(method='cash', amount=p['price'])]), **k}
        c = next(c for c, x in self.customers.items() if x['limit'] is not None)
        big = D(400) // p['price'] + 1
        done = [s for s in self.sales[-300:] if s['state'] == 'ok']
        closed = next((s for s in self.sales if s['shift'] in self.shut and s['state'] == 'ok'), None)
        depot, cash = self.role('depoist'), t['who']
        tries = [
            (cash, '/sales', base(payments=[dict(method='cash', amount=p['price'] + 1)]), 400),
            (cash, '/sales', base(items=[dict(productId=pid, qty=-1, unitPrice=p['price'])]), 400),
            (cash, '/sales', base(items=[dict(productId=pid, qty=0, unitPrice=p['price'])]), 400),
            (cash, '/sales', base(items=[dict(productId=pid, qty=1, unitPrice=p['price'], discount=p['price'] + 5)]), (400, 403)),
            (cash, '/sales', base(customerId=c, items=[dict(productId=pid, qty=big, unitPrice=p['price'])], payments=[dict(method='credit', amount=r2(big * p['price']))]), 409),
            (cash, '/sales', base(payments=[dict(method='credit', amount=p['price'])]), 400),
            (cash, '/sales', base(shiftId=uid()), 409),
            (cash, '/sales', base(doc='invoice'), 400),
            (cash, '/sales', base(doc='monthly', customerId=self.firms[0]), 400),
            (cash, '/sales', base(doc='invoice', customerId=self.firms[0], items=[dict(productId=pid, qty=big, unitPrice=p['price'])], payments=[dict(method='cash', amount=r2(big * p['price']))]), 409),
            (cash, '/sales', base(doc='invoice', customerId=c), 409),  # personi nuk ka NUI
            (cash, '/pos/buyers', dict(id=uid(), name='X', taxNumber='12', address='y'), 400),
            (cash, '/invoices/monthly', dict(customerId=self.firms[0], month=str(self.today())), 403),
            (cash, f"/shifts/{t['shift']}/cash", dict(type='out', amount=-5, note='x'), 400),
            (cash, '/shifts/open', dict(id=uid(), registerId=rid, openingFloat=5), 409),
            (depot, '/stock/adjust', dict(storeId=self.stores[0], productId=pid, type='adjust', qty=0, note='x'), 400),
            (self.role('menaxher'), f'/customers/{c}/payments', dict(id=uid(), amount=self.customers[c]['debt'] + 1, method='till', registerId=rid), 400),
            (self.role('financier'), '/expenses', dict(id=uid(), storeId=self.stores[0], category='X', amount=0, method='cash'), 400),
        ]
        if self.invoices:
            i = self.invoices[-1]
            tries += [(depot, '/supply/purchases', {**i['body'], 'id': uid()}, 409), (self.role('financier'), '/supply/payments', dict(id=uid(), supplierId=i['supplier'], purchaseId=i['id'], storeId=i['store'], amount=i['total'] - i['paid'] + 1, method='bank'), 400)]
        if closed:
            tries.append((self.role('menaxher'), f"/sales/{closed['id']}/void", dict(reason='vonë'), 409))
        for who, path, body, want in rnd.sample(tries, 7):
            self.post(who, path, body, ok=want)
        if done:
            s = rnd.choice(done)
            d = self.call('pronari', 'GET', f"/sales/{s['id']}")
            i = d['items'][0]
            self.post(self.role('menaxher'), f"/sales/{s['id']}/return", dict(id=uid(), registerId=rid, reason='x', method='cash', restock=True, items=[dict(saleItemId=i['id'], qty=num(i['qty']) + 1)]), ok=400)
        if cash != 'pronari':
            for path in ('/reports/finance?from=2026-12-15&to=2026-12-31', '/staff', '/supply/suppliers', '/audit'):
                self.call(cash, 'GET', path, ok=403)

    # ── kontrolli ──
    def total(self, first, last, store=None):
        out = collections.defaultdict(D)
        for (d, s), row in self.day.items():
            if first <= d <= last and store in (None, s):
                for k, v in row.items():
                    out[k] += v
        out['revenue'] = out['sold'] - out['back']
        out['tax'] = out['vat'] - out['backvat']
        out['goods'] = out['cost'] - out['backcost']
        out['profit'] = out['revenue'] - out['tax'] - out['goods']
        out['net'] = out['profit'] - out['spent'] - out['loss']
        return out

    def finance(self, first, last, store=None, who='pronari'):
        q = f'/reports/finance?from={first}&to={last}' + (f'&storeId={store}' if store else '')
        r, m = self.call(who, 'GET', q), self.total(first, last, store)
        for key, mine in (('sales', 'n'), ('revenue', 'revenue'), ('vat', 'tax'), ('cost', 'goods'), ('profit', 'profit'), ('expensesTotal', 'spent'), ('losses', 'loss'), ('netProfit', 'net')):
            self.same(f'Financat {first}…{last} {key}', m[mine], r[key])
        self.same('blerjet', sum((i['total'] for i in self.invoices if first <= i['day'] <= last and store in (None, i['store'])), D(0)), r['purchases']['total'])
        return r

    def evening(self, day):
        for s in self.stores:
            seen = {p['id']: p for p in self.call('pronari', 'GET', f'/products?storeId={s}')}
            for pid, p in self.products.items():
                self.same(f"stoku i «{p['name']}»", self.stock[s, pid], seen[pid]['qty'])
                self.same(f"kostoja e «{p['name']}»", p['cost'], seen[pid]['costPrice'])
            m, r = self.total(day, day, s), self.call('pronari', 'GET', f'/reports/day?storeId={s}&date={day}')
            self.same('raporti ditor, shitjet', m['sold'], r['totals']['total'])
            self.same('raporti ditor, numri', m['n'], r['totals']['sales'])
            self.same('raporti ditor, TVSH', m['vat'], r['totals']['vat'])
            pays = {x['method']: x['amount'] for x in r['payments']}
            for k in ('cash', 'card', 'credit'):
                self.same(f'raporti ditor, {k}', m['pay:' + k], pays.get(k, 0))
            self.same('raporti ditor, kthimet', m['back'], sum((num(x['total']) for x in r['returns']), D(0)))
        owed = {c['id']: c['balance'] for c in self.call('pronari', 'GET', '/customers')}
        for c, x in self.customers.items():
            self.same('borxhi i klientit', x['debt'], owed[c])
        count = 0
        for c in self.firms:
            r = self.call('pronari', 'GET', f'/customers/{c}')
            count += len(r['invoices'])
            issued = [s for s in self.sales if s['doc'] and s['issued'] and s['customer'] == c]
            self.same('faturat minus notat e kreditit', sum((s['total'] - sum(r2(l['total'] * l['back'] / l['q']) for l in s['lines']) for s in issued if s['state'] == 'ok'), D(0)), sum((num(i['total']) for i in r['invoices']), D(0)))
            rest = self.customers[c]['debt'] - sum((num(i['open']) for i in r['invoices']), D(0))
            if rest < 0 or not self.waiting_any(c) and self.plain(c) == 0 and rest != 0:
                self.bad(f'faturat e hapura nuk japin borxhin e biznesit: mbeten {rest}')
        if count < 500 * len(self.firms):
            self.same('sa dokumente, pa vrima', sum(self.docs.values()), count)
        today = self.today()
        for s in self.call('pronari', 'GET', '/supply/suppliers'):
            self.same('borxhi ndaj furnitorit', self.suppliers[s['id']], s['debt'])
            self.same('borxhi me vonesë', sum((i['total'] - i['paid'] for i in self.invoices if i['supplier'] == s['id'] and i['due'] < today), D(0)), s['overdue'])
        self.finance(day, day)
        first = day.replace(day=1)
        r = self.finance(max(first, date(2026, 12, 1)), day, who=self.role('financier'))
        self.same('borxhet e klientëve gjithsej', sum(x['debt'] for x in self.customers.values()), r['customerDebt'])
        self.same('borxhet te furnitorët gjithsej', sum(self.suppliers.values()), r['supplierDebt'])
        value = r2(sum(max(self.stock[s, p], D(0)) * x['cost'] for s in self.stores for p, x in self.products.items()))
        self.same('vlera e stokut', value, r['stockValue']['cost'])
        if today == day:
            d = self.call('pronari', 'GET', '/dashboard')
            for key, a, b in (('today', day, day), ('yesterday', day - timedelta(1), day - timedelta(1)), ('month', first, day)):
                m = self.total(a, b)
                self.same(f'kryefaqja {key}', m['revenue'], d[key]['revenue'])
                self.same(f'kryefaqja {key} fitimi', m['profit'], d[key]['profit'])
            self.same('kryefaqja gjithsej', self.total(START, day)['revenue'], d['allTime']['revenue'])

    def periods(self, last):
        """Javët, muajt, vitet dhe skedari i kontabilistit."""
        for group in ('day', 'week', 'month', 'year'):
            r = self.call('pronari', 'GET', f'/reports/sales?from={START}&to={last}&group={group}')
            mine = collections.defaultdict(D)
            d = START
            while d <= last:
                k = {'day': d, 'week': d - timedelta(d.weekday()), 'month': d.replace(day=1), 'year': d.replace(month=1, day=1)}[group]
                m = self.total(d, d)
                mine[str(k)] += m['revenue']
                mine[str(k) + 'p'] += m['profit']
                d += timedelta(1)
            self.same(f'raporti sipas {group}: sa periudha', len(mine) // 2, len(r['series']))
            for x in r['series']:
                self.same(f"raporti sipas {group} {x['day']}", mine[x['day']], x['revenue'])
                self.same(f"fitimi sipas {group} {x['day']}", mine[x['day'] + 'p'], x['profit'])
        m = self.total(START, last)
        for part in ('categories', 'hours'):
            self.same(f'raporti, shuma e {part}', m['revenue'] if part == 'categories' else m['sold'], sum((num(x['revenue']) for x in r[part]), D(0)))
        self.same('raporti, shuma e arkëtarëve', m['revenue'], sum((num(x['revenue']) for x in r['cashiers']), D(0)))
        for year in sorted({START.year, last.year}):
            r = self.call('pronari', 'GET', f'/reports/year?year={year}')
            for x in r['months']:
                a = date(year, x['month'], 1)
                b = (a + timedelta(32)).replace(day=1) - timedelta(1)
                m, before = self.total(a, b), self.total(a.replace(year=year - 1), b.replace(year=year - 1, day=28 if b.month == 2 else b.day))
                for key, k in (('revenue', 'revenue'), ('vat', 'tax'), ('cost', 'goods'), ('expenses', 'spent'), ('losses', 'loss'), ('netProfit', 'net'), ('sales', 'n')):
                    self.same(f"viti {year}/{x['month']} {key}", m[k], x[key])
                self.same(f"viti {year}/{x['month']} krahasimi", before['revenue'], x['lastRevenue'])
                self.same(f"viti {year}/{x['month']} krahasimi i fitimit", before['net'], x['lastNetProfit'])
        self.finance(START, last)
        for s in self.stores:
            self.finance(START, last, s)
        z = zipfile.ZipFile(io.BytesIO(self.call(self.role('financier'), 'GET', f'/reports/accountant?from={START}&to={last}')))
        cells = {}
        for row in re.findall(r'<row .*?</row>', z.read('xl/worksheets/sheet1.xml').decode()):
            t, v = re.search(r'<t [^>]*>(.*?)</t>', row), re.search(r'<v>(.*?)</v>', row)
            if t and v:
                cells[t[1]] = v[1]
        m = self.total(START, last)
        for label, k in (('Shitjet me TVSH (pa kthimet)', 'revenue'), ('TVSH gjithsej', 'tax'), ('Fitimi bruto', 'profit'), ('Shpenzimet', 'spent'), ('Fitimi neto (para tatimit)', 'net')):
            self.same(f'skedari i kontabilistit, {label}', m[k], cells.get(label))
        self.month_end(last)
        shifts = self.call('pronari', 'GET', f'/shifts?from={START}&to={last}')
        known = {s['id']: s for s in shifts}
        if len(shifts) < 500:
            for sid, (exp, cnt) in self.shut.items():
                self.same('turni i ruajtur', exp, known[sid]['expectedCash'])
                self.same('diferenca e ruajtur', cnt - exp, known[sid]['difference'])

    # ── një pjesë e ditës ──
    def block(self, part, day):
        rnd = self.rnd
        try:
            if part == 'hapja':
                for rid in self.tills:
                    if not self.tills[rid]['shift']:
                        self.open_till(rid)
                self.clock(True)
                self.rules()
                return
            open_ = [r for r, t in self.tills.items() if t['shift']]
            if self.offline and self.net and part != 'mbyllja' and rnd.random() < .35:
                self.net = False
                self.log['ndërprerje interneti'] += 1
            if not self.net:
                for i in range(self.per):
                    self.sale(rnd.choice(open_), at=CL.now + timedelta(seconds=20 * i - 1800), late=True)
                if part == 'mbyllja' or rnd.random() < .6:
                    self.replay()
                if part != 'mbyllja':
                    return
            for i in range(self.per if day.weekday() != 6 else self.per // 2):
                self.sale(rnd.choice(open_))
                if rnd.random() < .03:
                    self.void(rnd.choice(open_))
                if rnd.random() < .05:
                    self.give_back(rnd.choice(open_))
            for f, chance in ((self.receive, .35), (self.pay_supplier, .4), (self.spend, .4), (self.waste, .25), (self.send_back, .2), (self.wages, .1), (self.five, .15), (self.inventory, .08), (self.reprice, .25)):
                if rnd.random() < chance:
                    f()
            for f, chance in ((self.customer_pays, .4), (self.move_cash, .3)):
                if rnd.random() < chance:
                    f(rnd.choice(open_))
            if len(self.stores) > 1 and rnd.random() < .5:
                self.transfer()
            if part == 'mëngjesi':
                self.bills()
            if self.clumsy:
                self.mistakes(rnd.choice(open_))
            if part == ('nata' if self.night else 'mbyllja'):
                for rid in open_:
                    self.close_till(rid)
                self.clock(False)
        except Exception as e:
            self.bad(f'{part}: {type(e).__name__} {e}'[:900])
            traceback.print_exc()


def main():
    markets = [
        Market(1, 'I vogël', {}, 1, trial=1, per_block=8),
        Market(2, 'Mesatar', {'Menaxher': 1, 'Arkëtar': 3, 'Depoist': 1, 'Financier': 1}, 3, night=True, per_block=25),
        Market(3, 'Dy pika', {'Menaxher': 1, 'Arkëtar': 2, 'Depoist': 1}, 3, stores=2, per_block=18),
        Market(4, 'Rrjet i dobët', {'Menaxher': 1, 'Arkëtar': 2}, 1, offline=True, per_block=12),
        Market(5, 'Me gabime', {'Menaxher': 1, 'Arkëtar': 2, 'Depoist': 1, 'Financier': 1}, 2, vat=False, clumsy=True, per_block=14),
    ]
    at = lambda d, h, m=0: datetime(d.year, d.month, d.day, h, m, tzinfo=TZ)
    CL.set(at(START, 6))
    global SPARE
    admin, SPARE = telefoni.admin(lambda p, b, t: json.loads(http_('POST', p, b, t)[1]), now=at(START, 6).timestamp())
    for m in markets:
        m.create(admin)
        for who in m.tok:
            m.ids['u:' + who] = m.call(who, 'GET', '/auth/me')['id']
        m.agree()
    print(f'{len(markets)} markete, {sum(len(m.tok) for m in markets)} përdorues', flush=True)
    began = time.time()
    with ThreadPoolExecutor(5) as ex:
        for i in range(DAYS):
            day = START + timedelta(i)
            for part, h in (('hapja', 7), ('mëngjesi', 10), ('dreka', 13), ('pasdite', 17), ('mbyllja', 21)):
                CL.set(at(day, h))
                if part == 'hapja':
                    guard(markets[0], lambda: expiry(markets[0]))
                list(ex.map(lambda m: m.block(part, day), markets))
            nights = [m for m in markets if m.night]
            list(ex.map(lambda m: guard(m, m.evening, day), [m for m in markets if not m.night]))
            # Marketi i natës shet edhe pas mesnatës: ajo shitje i takon ditës tjetër, por i njëjti turn mbyllet.
            CL.set(at(day + timedelta(1), 0, 20))
            list(ex.map(lambda m: m.block('nata', day + timedelta(1)), nights))
            list(ex.map(lambda m: guard(m, m.evening, day), nights))
            if (i + 1) % 7 == 0 or i == DAYS - 1:
                last = day + timedelta(1)
                list(ex.map(lambda m: guard(m, m.periods, last), markets))
            print(f'dita {i + 1:2d}  {day:%d.%m.%Y}  shitje {sum(m.log["shitje"] for m in markets):6d}  shifra {counts["shifra të krahasuara"]:7d}  gabime {len(problems)}  ({time.time() - began:.0f} s)', flush=True)
            if len(problems) > 60:
                break
    print()
    last = START + timedelta(DAYS)
    for m in markets:
        t = m.total(START, last)
        print(f'{m.name:22s} shitje {int(t["n"]):5d}  qarkullimi {t["revenue"]:>10}  TVSH {t["tax"]:>9}  fitimi neto {t["net"]:>10}  | ' + ', '.join(f'{k} {v}' for k, v in m.log.items() if k != 'shitje'))
    print(', '.join(f'{k}: {v}' for k, v in counts.items()), '| gabime:', len(problems))
    json.dump({m.n: dict(name=m.name, user=f'pronar{m.n}', password=f'dielli-mbi-mal-{m.n}', **{k: str(v) for k, v in m.total(START, last).items()}) for m in markets}, open('/tmp/simrezultati.json', 'w'))
    sys.exit(bool(problems))


def guard(m, f, *a):
    try:
        f(*a)
    except Exception as e:
        m.bad(f'kontrolli: {type(e).__name__} {e}'[:600])


def expiry(m):
    """Marketi 1 ka paguar një muaj: pas 7 ditësh tolerancë mund të lexojë, por jo të shesë, derisa të paguajë."""
    paid = date(2027, 1, 15)
    if m.today() == paid + timedelta(8):
        m.post('pronari', '/expenses', dict(id=uid(), storeId=m.stores[0], category='X', amount=1, method='cash'), ok=402)
        m.call('pronari', 'GET', '/dashboard')
        # Super Admin-i nuk është kyçur prej 39 ditësh: hyrja e vjetër nuk vlen më.
        admin = json.loads(http_('POST', '/auth/login', dict(username='admin', password='prove-1234', code=SPARE.pop()))[1])['token']
        s, raw = http_('POST', f"/admin/businesses/{m.ids['business']}/payments", dict(months=1, amount=20), admin)
        assert s == 200, raw
        m.log['abonimi u skadua dhe u pagua'] += 1


main()
