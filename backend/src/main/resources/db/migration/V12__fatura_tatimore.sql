-- Fatura tatimore për biznese (docs/FATURA-TATIMORE.md).

-- company: biznes me NUI; tjerët janë persona me borxh. due_days: sa ditë ka për të paguar.
alter table customers add column company boolean not null default false, add column tax_number text, add column vat_number text, add column address text, add column email text,
  add column due_days int not null default 15 check (due_days between 0 and 180);
create unique index customers_tax_number on customers (business_id, tax_number) where active and company and tax_number is not null;

-- vat_exempt_note: neni i ligjit që shkruhet te malli pa TVSH.
alter table businesses add column bank_name text, add column bank_account text, add column vat_exempt_note text;
grant update (bank_name, bank_account, vat_exempt_note) on businesses to app_tenant;

-- Një numërues për çdo lloj dokumenti dhe vit. Numri merret në transaksionin e dokumentit, prandaj nuk mbeten vrima.
create table doc_counters (
  business_id uuid not null default current_business() references businesses (id),
  kind        text not null check (kind in ('invoice','delivery','proforma')),
  year        int not null,
  last        int not null,
  primary key (business_id, kind, year)
);

-- doc: «invoice» faturë për këtë shitje, «monthly» hyn te fatura e muajit. Kur ka doc, kuponi fiskal nuk lëshohet.
alter table sales add column doc text check (doc in ('invoice','monthly')), add column delivery_no text, add column due_date date,
  add column goods_waiting boolean not null default false, -- e paguar para se të merret malli
  add check (doc is null or customer_id is not null);
create index on sales (business_id, customer_id) where doc is not null;

-- Dokumenti ruhet siç u lëshua (doc): ndryshimi i mëvonshëm i klientit, i çmimit ose i marketit nuk e prek.
create table invoices (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses (id),
  store_id    uuid not null,
  customer_id uuid not null,
  kind        text not null check (kind in ('invoice','credit')),
  year        int not null,
  seq         int not null,
  number      text not null,
  month       date check (extract(day from month) = 1), -- fatura e muajit
  reference   uuid,            -- nota e kreditit: fatura e parë
  sale_id     uuid,            -- nota e kreditit: shitja e kthyer ose e anuluar
  return_id   uuid,
  supplied_on date not null,   -- periudha e TVSH-së: kur u dha malli, ose kur u kthye
  due_date    date,
  total       numeric(12,2) not null,
  vat_total   numeric(12,2) not null,
  doc         jsonb not null,
  user_id     uuid not null,
  issued_at   timestamptz not null default now(),
  unique (business_id, id),
  unique (business_id, year, seq),
  check ((kind = 'credit') = (reference is not null)),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, customer_id) references customers (business_id, id),
  foreign key (business_id, reference) references invoices (business_id, id) deferrable initially deferred,
  foreign key (business_id, sale_id) references sales (business_id, id),
  foreign key (business_id, return_id) references returns (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on invoices (business_id, customer_id);
create index on invoices (business_id, supplied_on);
create index on invoices (sale_id) where sale_id is not null;
create unique index invoices_one_per_return on invoices (return_id) where return_id is not null;

-- Një shitje ka më së shumti një faturë; fatura e muajit ka shumë shitje.
create table invoice_sales (
  business_id uuid not null default current_business(),
  invoice_id  uuid not null,
  sale_id     uuid not null primary key,
  foreign key (business_id, invoice_id) references invoices (business_id, id),
  foreign key (business_id, sale_id) references sales (business_id, id)
);
create index on invoice_sales (invoice_id);

create table proformas (
  id          uuid primary key,
  business_id uuid not null default current_business() references businesses (id),
  store_id    uuid not null,
  customer_id uuid not null,
  number      text not null,
  items       jsonb not null,  -- malli me çmimet e ofruara
  doc         jsonb not null,
  total       numeric(12,2) not null,
  valid_until date not null,
  sale_id     uuid,            -- u bë shitje
  cancelled_at timestamptz,
  user_id     uuid not null,
  created_at  timestamptz not null default now(),
  unique (business_id, id),
  unique (business_id, number),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, customer_id) references customers (business_id, id),
  foreign key (business_id, sale_id) references sales (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on proformas (business_id, customer_id);

-- Pagesa mund të jetë për një faturë të caktuar; pa të, mbyllet borxhi më i vjetër.
alter table customer_ledger add column invoice_id uuid, add foreign key (business_id, invoice_id) references invoices (business_id, id);

do $$
declare t text;
begin
  foreach t in array array['doc_counters','invoices','invoice_sales','proformas'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy tenant on %I to app_tenant using (business_id = (select current_business())) with check (business_id = (select current_business()))', t);
    execute format('grant select, insert on %I to app_tenant', t);
  end loop;
end $$;
-- Faturat vetëm shtohen: korrigjohen me notë krediti, kurrë me ndryshim.
grant update (last) on doc_counters to app_tenant;
grant update (sale_id, cancelled_at) on proformas to app_tenant;
