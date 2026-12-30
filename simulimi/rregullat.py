"""Shifrat që duhet të dalin gjithmonë, të lexuara nga vetë databaza: stoku, arka, borxhet, faturat, numrat.

    python3 simulimi/rregullat.py postgresql://…/databaza"""
import sys
import psycopg

rules = {
    'stoku = shuma e lëvizjeve': "select s.product_id, s.qty, sum(m.qty) from stock s left join stock_movements m on m.product_id = s.product_id and m.store_id = s.store_id where s.business_id = %(b)s group by s.store_id, s.product_id, s.qty having s.qty <> coalesce(sum(m.qty), 0)",
    'numra shitjeje të përsëritur': 'select number from sales where business_id = %(b)s group by number having count(*) > 1',
    'shitja: rreshtat, pagesat dhe totali': "select s.id, s.total from sales s where s.business_id = %(b)s and (s.total <> (select sum(total) from sale_items i where i.sale_id = s.id) or s.total <> (select coalesce(sum(amount), 0) from sale_payments p where p.sale_id = s.id))",
    'u kthye më shumë se u shit': 'select id from sale_items where business_id = %(b)s and (returned_qty > qty or returned_qty < 0)',
    'sasia e kthyer = kthimet': "select i.id from sale_items i where i.business_id = %(b)s and i.returned_qty <> coalesce((select sum(r.qty) from return_items r where r.sale_item_id = i.id), 0)",
    'e anuluar me kthim': "select s.id from sales s where s.business_id = %(b)s and s.status = 'voided' and exists (select from returns r where r.sale_id = s.id)",
    'dy ndërrime të hapura në një arkë': 'select register_id from shifts where business_id = %(b)s and closed_at is null group by register_id having count(*) > 1',
    'arka e mbyllur = lëvizjet e saj': """select s.id, s.expected_cash, c.sum from shifts s cross join lateral (select s.opening_float
          + coalesce((select sum(p.amount) from sale_payments p join sales x on x.id = p.sale_id where x.shift_id = s.id and p.method = 'cash' and x.status <> 'voided'), 0)
          + coalesce((select sum(m.amount) from cash_movements m where m.shift_id = s.id), 0) as sum) c
          where s.business_id = %(b)s and s.closed_at is not null and s.expected_cash <> c.sum""",
    'fatura e furnizuesit e paguar më shumë se totali': 'select id, total, paid from purchases where business_id = %(b)s and (paid > total or paid < 0)',
    'numrat e faturave pa vrima': "select year, count(*), max(seq) from invoices where business_id = %(b)s group by year having count(*) <> max(seq) or count(distinct seq) <> count(*)",
    'shitje në dy fatura': "select v.sale_id from invoice_sales v join invoices i on i.id = v.invoice_id where v.business_id = %(b)s group by v.sale_id having count(*) > 1",
    'profaturë e anuluar me shitje': 'select id from proformas where business_id = %(b)s and sale_id is not null and cancelled_at is not null',
    'barkode të përsëritura': 'select barcode from product_barcodes where business_id = %(b)s group by barcode having count(*) > 1',
    'NUI i përsëritur': 'select tax_number from customers where business_id = %(b)s and active and tax_number is not null group by tax_number having count(*) > 1',
    'dy herë në punë njëherësh': 'select user_id from work_hours where business_id = %(b)s and ended_at is null and deleted_at is null group by user_id having count(*) > 1',
    'klient i fshirë me borxh': 'select c.id from customers c where c.business_id = %(b)s and not c.active and (select coalesce(sum(amount), 0) from customer_ledger l where l.customer_id = c.id) <> 0',
}


def check(db, business):
    out = []
    for name, q in rules.items():
        rows = db.execute(q, dict(b=business)).fetchall()
        if rows: out.append(f'{name}: {len(rows)}, p.sh. {rows[:2]}')
    return out


if __name__ == '__main__':
    n = 0
    with psycopg.connect(sys.argv[1]) as db:
        for b, name in db.execute('select id, name from businesses').fetchall():
            bad = check(db, b)
            n += len(bad)
            print(f'{name}: {len(rules)} rregulla, {len(bad)} gabime', *bad, sep='\n  ✗ ' if bad else '')
    sys.exit(n > 0)
