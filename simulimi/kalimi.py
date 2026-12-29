#!/usr/bin/env python3
"""A humbet diçka kur kalohet nga një version i vjetër? Nis serverin dhe aplikacionin e vjetër, punon me internet dhe pa të,
mbyll gjithçka me forcë, përditëson serverin dhe pastaj aplikacionin, dhe krahason çdo rresht të databazës dhe çdo veprim që priste.

    python3 simulimi/kalimi.py i-vjetri.jar DOSJA-E-APLIKACIONIT-TE-VJETER i-riu.jar app 9130 /tmp/kalimi130

Porta duhet të jetë e lirë bashkë me tri të tjerat pas saj. Kërkon PostgreSQL këtu (sudo -u postgres), xvfb dhe Flutter në PATH. Krijon e fshin databazat kalimi<porta>*."""
import json, os, shutil, signal, subprocess, sys, time, urllib.request
from decimal import Decimal as D

OLD, OLD_APP, NEW, NEW_APP, PORT, WORK = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6]
HERE, DB, DEV = os.path.dirname(os.path.dirname(os.path.abspath(__file__))), f'kalimi{PORT}', WORK + '/pajisja'
bad = []


def psql(db, sql, user=None):
    r = subprocess.run(['sudo', '-u', 'postgres', 'psql', '-qAtX', '-v', 'ON_ERROR_STOP=1', db], input=sql, capture_output=True, text=True, cwd='/')
    if r.returncode:
        raise SystemExit(f'{sql[:200]}\n{r.stderr}')
    return r.stdout.rstrip('\n')


def rows(db, sql): return [json.loads(x) for x in psql(db, f'select row_to_json(x) from ({sql}) x').split('\n') if x]


def check(what, ok, more=''):
    print(('  ✓ ' if ok else '  ✗ ') + what + ('' if ok else f': {more}'), flush=True)
    if not ok:
        bad.append(what)


def server(jar, db, demo):
    env = dict(os.environ, DB_URL=f'jdbc:postgresql://localhost:5432/{db}', PORT=str(PORT), APP_DEMO=str(demo).lower(), DEMO_PASSWORD='demo1234', ADMIN_PASSWORD='prove-1234', LOG_KEY_DIR=WORK + '/celesat',
               FISCAL_TEST_URL='http://127.0.0.1:9', FISCAL_LIVE_URL='http://127.0.0.1:9')
    p = subprocess.Popen(['java', '-Xmx700m', '-jar', jar], env=env, stdout=open(WORK + '/server.log', 'a'), stderr=subprocess.STDOUT)
    for _ in range(240):
        try:
            urllib.request.urlopen(f'http://localhost:{PORT}/api/info', timeout=2)
            time.sleep(4 if demo else 1)
            return p
        except OSError:
            time.sleep(.5)
    raise SystemExit('Serveri nuk u ndez: ' + jar)


def kill(p):
    p.send_signal(signal.SIGKILL)
    p.wait()


def app(folder, test, log):
    run = f'{WORK}/{log}'
    shutil.copytree(folder, run, ignore=shutil.ignore_patterns('build', '.dart_tool', 'ephemeral'), dirs_exist_ok=True)
    shutil.copy(f'{HERE}/app/integration_test/{test}.dart', run + '/integration_test/')
    env = dict(os.environ, XDG_DATA_HOME=DEV, TZ='Europe/Belgrade', LIBGL_ALWAYS_SOFTWARE='1')
    r = subprocess.run(['xvfb-run', '-a', '-s', '-screen 0 1360x850x24', 'flutter', 'test', f'integration_test/{test}.dart', '-d', 'linux', f'--dart-define=SERVER=localhost:{PORT}', f'--dart-define=DOSJA={DEV}',
                        f'--dart-define=PORTA={PORT + 1}', f'--dart-define=SHOTS={WORK}'], cwd=run, env=env, capture_output=True, text=True, timeout=600)
    open(f'{WORK}/{log}.log', 'w').write(r.stdout + r.stderr)
    for x in r.stdout.split('\n'):
        if x.startswith('✓ ') and 'Built' not in x:
            print('    ' + x, flush=True)
    check(f'{log}', r.returncode == 0, [x[:300] for x in r.stdout.split('\n') if x.startswith(('Nuk ', 'Expected', '  Actual')) or 'Error' in x][:4])
    return r.returncode == 0


def dump(db, tables=None):
    """Çdo tabelë: vetëm kolonat që kishte versioni i vjetër, çdo rresht si tekst, sipas radhës."""
    if tables is None:
        tables = {}
        for r in rows(db, "select table_name as t, string_agg(quote_ident(column_name), ', ' order by ordinal_position) as c from information_schema.columns join information_schema.tables using (table_schema, table_name) where table_schema = 'public' and table_type = 'BASE TABLE' and table_name <> 'flyway_schema_history' group by 1"):
            tables[r['t']] = r['c']
    return tables, {t: sorted(psql(db, f'select row_to_json(x)::text from (select {c} from {t}) x').split('\n')) for t, c in tables.items()}


def main():
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(DEV)
    for x in ('', '_a', '_b'):
        psql('postgres', f'drop database if exists {DB}{x} with (force)')
    psql('postgres', f'create database {DB} owner marketetos')
    print('1. versioni i vjetër punon', flush=True)
    s = server(OLD, DB, True)
    ok = app(OLD_APP, 'kalimi_para_test', 'para')
    kill(s)
    if not ok:
        sys.exit(1)

    print('2. serveri përditësohet', flush=True)
    tables, before = dump(DB)
    s = server(NEW, DB, False)
    time.sleep(8)  # puna në prapavijë mbyll historinë
    _, after = dump(DB, tables)
    total = 0
    for t in sorted(tables):
        a, b = before[t], after[t]
        total += len([x for x in a if x])
        if t == 'audit_log':  # teksti enkriptohet: krahasohet numri, dhe zinxhiri kontrollohet më poshtë
            check(f'historia: {len(a)} rreshta', len(b) >= len(a), len(b))
        elif t == 'sessions':
            check(f'hyrjet: {len(a)}', len(a) == len(b), len(b))
        elif t == 'program_log':  # versioni i ri shkruhet te historia: asgjë e vjetër nuk humb
            check(f'versionet: {len(a)}', set(a) <= set(b), b)
        elif t == 'audit_heads':  # vula ecën bashkë me rreshtin e ri; zinxhiri kontrollohet më poshtë
            check('vula e historisë', all(json.loads(y)['no'] >= json.loads(x)['no'] for x, y in zip([x for x in a if x], [y for y in b if y])), b)
        elif a != b:
            lost, new = [x for x in a if x not in set(b)], [x for x in b if x not in set(a)]
            check(f'tabela {t}', False, f'{len(lost)} rreshta ndryshuan, p.sh. {lost[:1]} → {new[:1]}')
    check(f'{len(tables)} tabela, {total} rreshta: të gjithë të njëjtë', not bad)

    def call(path, body=None, token=None):
        r = urllib.request.Request(f'http://localhost:{PORT}/api{path}', data=json.dumps(body).encode() if body else None, headers={'Content-Type': 'application/json', **({'Authorization': 'Bearer ' + token} if token else {})})
        return json.load(urllib.request.urlopen(r, timeout=30))
    token = call('/auth/login', dict(username='pronari', password='demo1234'))['token']
    check('zinxhiri i historisë', call('/audit/check', None, token).get('broken') in (None, 0, False, []), call('/audit/check', None, token))
    kill(s)

    want = json.load(open(DEV + '/pritet.json'))
    shutil.copytree(DEV, WORK + '/pajisja-ruajtur')
    for x in ('_a', '_b'):
        psql('postgres', f'create database {DB}{x} template {DB} owner marketetos')
    for n, folder, db, name in ((3, NEW_APP, DB + '_a', 'pas-i-riu'), (4, OLD_APP, DB + '_b', 'pas-i-vjetri')):
        print(f'{n}. ' + ('aplikacioni përditësohet dhe dërgon çka priste' if n == 3 else 'aplikacioni mbetet i vjetër dhe dërgon te serveri i ri'), flush=True)
        if n == 4:
            shutil.rmtree(DEV)
            shutil.copytree(WORK + '/pajisja-ruajtur', DEV)
        s = server(NEW, db, False)
        app(folder, 'kalimi_pas_test', name)
        kill(s)
        arrived(want, db)
    print('gabime:', len(bad), bad, flush=True)
    for x in ('', '_a', '_b'):
        psql('postgres', f'drop database if exists {DB}{x} with (force)')
    sys.exit(bool(bad))


def arrived(want, db):
    """Çdo veprim që priste është në server saktësisht një herë, dhe asgjë tjetër nuk ka lëvizur."""
    q = want['queue']
    sales = [x for x in q if x['kind'] == 'sale']
    one = lambda sql, d=db: rows(d, sql)[0]
    ids = ','.join(f"'{x['payload']['id']}'" for x in sales)
    got = one(f"select count(*) as n, coalesce(sum(total), 0) as t from sales where id in ({ids})")
    check(f"{len(sales)} shitjet pa internet, secila një herë", got['n'] == len(sales) and D(str(got['t'])) == sum(D(str(x['total'])) for x in sales), got)
    delta = lambda sql: D(str(one(f'select coalesce({sql[0]}, 0) as v from {sql[1]}')['v'])) - D(str(one(f'select coalesce({sql[0]}, 0) as v from {sql[1]}', DB)['v']))
    check('asnjë shitje tjetër', delta(('count(*)', 'sales')) == len(sales))
    for what, table, n in (('shpenzimi', "expenses where note = 'kalimi pa'", 1), ('dëmtimi', "stock_movements where type = 'waste' and note = 'kalimi pa'", 1), ('pagesa e borxhit', "customer_ledger where type = 'payment'", 1),
                           ('dalja e parave', "cash_movements where note = 'kalimi pa'", 1), ('pranimi', "purchases where invoice_number = 'KAL-pa'", 1), ('kthimi', "returns where reason = 'kalimi pa'", 1)):
        check(f'{what}, një herë', delta(('count(*)', table)) == n, delta(('count(*)', table)))
    back = {r['p']: D(str(r['q'])) for r in rows(db, "select product_id as p, sum(qty) as q from return_items i join returns r on r.id = i.return_id where r.reason = 'kalimi pa' group by 1")}
    move = {want['coca']: D(6), want['milk']: D(-2)}
    for x in sales:
        for i in x['payload']['items']:
            move[i['productId']] = move.get(i['productId'], D(0)) - D(str(i['qty']))
    for name, p in (('coca', want['coca']), ('milk', want['milk'])):
        check(f'stoku i {name}', delta(('sum(qty)', f"stock where product_id = '{p}'")) == move[p] + back.get(p, D(0)), (delta(('sum(qty)', f"stock where product_id = '{p}'")), move[p], back))
    check('inventari', D(str(one(f"select qty from stock where product_id = '{want['oil']}' and store_id = '{want['store']}'")['qty'])) == 44 + (back.get(want['oil'], D(0))), back)
    check('borxhi i klientit', delta(('sum(amount)', f"customer_ledger where customer_id = '{want['customer']}'")) == D('-1.25'))


main()
