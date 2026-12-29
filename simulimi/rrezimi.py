#!/usr/bin/env python3
"""Serveri rrëzohet ndërsa arkat shesin: vritet në mes të punës, databaza ndalet, disku mbushet. Asnjë shitje nuk humbet dhe asnjë nuk dyfishohet.

    python3 simulimi/rrezimi.py backend/target/marketetos.jar 8090 postgresql://marketetos:marketetos@localhost/rrezimi [dosja-e-vogël]

Databaza duhet të ekzistojë dhe fshihet krejt. Arkat sillen si aplikacioni: pa përgjigje, ose me 5xx, e dërgojnë përsëri të njëjtën shitje.
Me dosjen e vogël (p.sh. një tmpfs prej 120 MB, me të drejtë për përdoruesin postgres) provohet edhe disku plot; atëherë databaza duhet të jetë aty."""
import collections, json, os, random, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request, uuid
import psycopg

JAR, PORT, DB = sys.argv[1], int(sys.argv[2]), sys.argv[3]
SMALL = sys.argv[4] if len(sys.argv) > 4 else None
BASE, home = f'http://127.0.0.1:{PORT}/api', tempfile.mkdtemp()
name = DB.rsplit('/', 1)[1]
admin = psycopg.connect(DB.rsplit('/', 1)[0] + '/' + (os.environ.get('ADMIN_DB') or 'marketetos'), autocommit=True)
proc = None


def start(demo):
    global proc
    where = DB.split('@')[1]
    proc = subprocess.Popen(['java', '-Xmx512m', '-jar', JAR], stdout=open(f'{home}/server.log', 'a'), stderr=subprocess.STDOUT,
                            env={**os.environ, 'DB_URL': f'jdbc:postgresql://{where}', 'PORT': str(PORT), 'APP_DEMO': demo, 'DEMO_PASSWORD': 'demo1234', 'ADMIN_PASSWORD': 'prove-1234', 'LOG_KEY_DIR': f'{home}/k'})


def call(path, body=None, token=None, key=None, limit=8):
    q = urllib.request.Request(BASE + path, None if body is None else json.dumps(body).encode(), {'Content-Type': 'application/json', **({'Authorization': 'Bearer ' + token} if token else {}), **({'Idempotency-Key': key} if key else {})})
    try:
        with urllib.request.urlopen(q, timeout=limit) as r:
            return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors='replace')
    except Exception as e:
        return 0, str(e)


def ready():
    for _ in range(240):
        if call('/info')[0] == 200: return
        time.sleep(.25)
    raise SystemExit('Serveri nuk u nis: ' + open(f'{home}/server.log').read()[-1500:])


with psycopg.connect(DB, autocommit=True) as c: c.execute('drop schema public cascade; create schema public')
start('true'); ready(); time.sleep(4)
token = call('/auth/login', {'username': 'pronari', 'password': 'demo1234'})[1]['token']
me = call('/auth/me', token=token)[1]
store = me['stores'][0]['id']
goods = call(f'/products?storeId={store}', token=token)[1]
cat = call(f'/pos/catalog?storeId={store}', token=token)[1]
reg = [r for r in cat['registers'] if r.get('shiftId')][0]
first = {p['id']: p['qty'] for p in goods}
stop, done, codes, slow = threading.Event(), {}, collections.Counter(), [0]
lock = threading.Lock()


def till(n):
    rnd = random.Random(n)
    while not stop.is_set():
        p, q = rnd.choice(goods), rnd.randint(1, 3)
        total = round(p['salePrice'] * q + 1e-9, 2)
        sale = {'id': str(uuid.uuid4()), 'registerId': reg['id'], 'shiftId': reg['shiftId'], 'offline': False, 'items': [{'productId': p['id'], 'qty': q, 'unitPrice': p['salePrice']}], 'payments': [{'method': 'cash', 'amount': total}]}
        while True:
            s, r = call('/sales', sale, token)
            with lock: codes[s] += 1
            if s == 200: break
            if 400 <= s < 500: return print('REFUZIM', s, r)
            sale['offline'] = True  # si radha e pajisjes
            time.sleep(rnd.uniform(.2, .8))
        with lock: done[sale['id']] = (p['id'], q, total)


threads = [threading.Thread(target=till, args=(n,)) for n in range(8)]
[t.start() for t in threads]
bad = []
def mark(what):
    with lock: n = len(done)
    print(f'{time.strftime("%X")} {what}: {n} shitje të konfirmuara, përgjigjet {dict(codes)}', flush=True)


def gone(what, back):
    """Gjatë ndërprerjes serveri duhet ta thotë 503 ose të heshtë; kurrë 4xx për një shitje të rregullt."""
    mark(what)
    s = call('/dashboard', token=token)[0]
    if s not in (0, 503): bad.append(f'{what}: /dashboard u përgjigj {s}')
    back()
    n = len(done)
    for _ in range(80):
        if len(done) > n + 20: return
        time.sleep(.25)
    bad.append(f'{what}: arkat nuk vazhduan')


time.sleep(3)
for i in range(3):
    proc.kill(); proc.wait()
    def again(): start('false'); ready()
    gone(f'serveri u vra ({i + 1})', again)
    time.sleep(1.5)
for i in range(2):
    admin.execute(f'alter database "{name}" allow_connections false')
    admin.execute('select pg_terminate_backend(pid) from pg_stat_activity where datname = %s', (name,))
    time.sleep(4)
    gone(f'databaza u ndal ({i + 1})', lambda: admin.execute(f'alter database "{name}" allow_connections true'))
if SMALL:
    left = os.statvfs(SMALL); fat = f'{SMALL}/mbushja'
    with open(fat, 'wb') as f:
        try:
            while True: f.write(b'0' * 65536); f.flush()
        except OSError: pass
    time.sleep(6)
    mark('disku plot')
    print('   shkrimet gjatë diskut plot:', call('/customers', {'name': 'x' * 100}, token)[0])
    os.remove(fat)
    time.sleep(3)
stop.set(); [t.join(60) for t in threads]
mark('fundi')

with psycopg.connect(DB) as c:
    rows = dict(c.execute("select id::text, total::float from sales where id = any(%s)", (list(map(uuid.UUID, done)),)).fetchall())
    if len(rows) != len(done): bad.append(f'{len(done) - len(rows)} shitje të konfirmuara mungojnë')
    if any(abs(rows[k] - v[2]) > .001 for k, v in done.items() if k in rows): bad.append('shuma e ndryshme')
    numbers = c.execute('select count(*), count(distinct number) from sales').fetchone()
    if numbers[0] != numbers[1]: bad.append('numra të përsëritur')
    extra = c.execute("select count(*) from sales where sold_at > now() - interval '10 minutes' and synced_at > now() - interval '10 minutes' and not id = any(%s) and number > 1", (list(map(uuid.UUID, done)),)).fetchone()[0]
    for p, q in first.items():
        sold = sum(v[1] for v in done.values() if v[0] == p)
        now, moved = c.execute("select qty::float, (select sum(m.qty)::float from stock_movements m where m.product_id = s.product_id) from stock s where product_id = %s", (p,)).fetchone()
        if abs(now - (q - sold)) > .001: bad.append(f'stoku: pritej {q - sold}, del {now}')
        if abs(now - moved) > .001: bad.append('stoku nuk është shuma e lëvizjeve')
print(f'{len(done)} shitje, {codes[0]} pa përgjigje, {sum(v for k, v in codes.items() if k >= 500)} «i zënë»; {len(bad)} gabime')
[print(' ✗', b) for b in bad]
proc.kill(); proc.wait()
if codes[500]: print('   500 në regjistër:', [l for l in open(f'{home}/server.log') if 'Gabim i papritur' in l][:3]); os.system(f"grep -A3 'Gabim i papritur' {home}/server.log | head -12")
sys.exit(bool(bad))
