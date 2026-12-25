#!/usr/bin/env python3
"""Përgatit disa markete te një server demo i sapokrijuar për app/test/gjithcka_test.dart: markete.py <server> <sa markete> <arka për market> <skedari>"""
import json, os, sys, urllib.request, uuid

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'security'))
import telefoni

base, many, tills, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), []


def call(path, body=None, token=None, method=None):
    q = urllib.request.Request(base + '/api' + path, json.dumps(body).encode() if body is not None else None, {'Content-Type': 'application/json', **({'Authorization': 'Bearer ' + token} if token else {})}, method=method)
    r = urllib.request.urlopen(q).read()
    return json.loads(r) if r else None


admin, _ = telefoni.admin(lambda p, b, t: call(p, b, t))
for m in range(many):
    user, first = f'pronar-{m}', 'fillestar-77'
    call('/admin/businesses', dict(name=f'Marketi {m}', ownerName=f'Pronari {m}', username=user, password=first, trialMonths=6), admin)
    t = call('/auth/login', dict(username=user, password=first))['token']
    call('/auth/password', dict(current=first, next=f'dielli-mbi-mal-{m}'), t)
    me = call('/auth/me', None, t)
    store = me['stores'][0]['id']
    call('/settings/business', dict(name=f'Marketi {m}', taxNumber='', address='', phone='', vatRegistered=True, defaultVat=18, receiptFooter='', expiryAlertDays=7, stockPolicy='warn'), t, 'PUT')
    for i in range(tills - 1):
        call('/settings/registers', dict(storeId=store, name=f'Arka {i + 2}', active=True), t)
    regs = []
    for r in call('/settings/registers', None, t):
        shift = str(uuid.uuid4())
        call('/shifts/open', dict(id=shift, registerId=r['id'], openingFloat=0), t)
        regs.append(dict(id=r['id'], shift=shift))
    items = [call('/products', dict(name=f'Produkti {i} i marketit {m}', barcodes=[f'{m}{i:07d}'], unit='copë', salePrice=1 + i, costPrice=.5, vatRate=18, minStock=0, quick=False, storeId=store, initialStock=5000), t)['id'] for i in range(6)]
    debtors = [call('/customers', dict(name=f'Klienti {i} i marketit {m}', openingDebt=0), t)['id'] for i in range(3)]
    out.append(dict(token=t, user=me['id'], business=me['business']['id'], store=store, registers=regs, products=items, customers=debtors))
json.dump(out, open(sys.argv[4], 'w'))
