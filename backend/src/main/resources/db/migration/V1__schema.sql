-- MarketetOS: skema fillestare.
--
-- Izolimi i marketeve (multi-tenant) bëhet në tri shtresa:
--  1. çdo transaksion i një përdoruesi kalon në rolin app_tenant dhe vendos app.business_id;
--  2. Row Level Security lejon vetëm rreshtat e atij biznesi (pa business_id nuk shihet asgjë);
--  3. çelësat e huaj përfshijnë business_id, prandaj një rresht s'mund të lidhet me të dhëna të huaja.

do $$ begin
  if not exists (select from pg_roles where rolname = 'app_tenant') then
    create role app_tenant nologin;
  end if;
end $$;
grant app_tenant to current_user;
grant usage on schema public to app_tenant;

create function current_business() returns uuid language sql stable as
$$ select nullif(current_setting('app.business_id', true), '')::uuid $$;

-- ───────────── Platforma ─────────────
create table businesses (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  tax_number    text,
  address       text,
  phone         text,
  timezone      text not null default 'Europe/Belgrade',
  currency      text not null default 'EUR',
  vat_registered boolean not null default true,
  default_vat   numeric(5,2) not null default 18,
  receipt_footer text not null default 'Faleminderit për blerjen!',
  expiry_alert_days int not null default 14,
  status        text not null default 'active' check (status in ('active','suspended')),
  plan          text not null default 'standard',
  paid_until    date,
  created_at    timestamptz not null default now()
);

create table users (
  id            uuid primary key default gen_random_uuid(),
  business_id   uuid references businesses(id) default current_business(),
  kind          text not null check (kind in ('super_admin','owner','staff')),
  username      text not null,
  full_name     text not null,
  phone         text,
  password_hash text not null,
  must_change_password boolean not null default false,
  active        boolean not null default true,
  all_stores    boolean not null default false,
  granted       text[] not null default '{}',
  denied        text[] not null default '{}',
  failed_logins int not null default 0,
  locked_until  timestamptz,
  last_login_at timestamptz,
  created_at    timestamptz not null default now(),
  unique (business_id, id),
  check ((kind = 'super_admin') = (business_id is null))
);
create unique index users_username on users (lower(username));

create table sessions (
  token_hash  text primary key,
  user_id     uuid not null references users(id) on delete cascade,
  business_id uuid references businesses(id),
  user_agent  text,
  created_at  timestamptz not null default now(),
  last_seen   timestamptz not null default now(),
  expires_at  timestamptz not null
);
create index on sessions (user_id);

create table subscription_payments (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  months      int not null check (months > 0),
  amount      numeric(12,2) not null check (amount >= 0),
  note        text,
  paid_until  date not null,
  created_by  uuid not null references users(id),
  created_at  timestamptz not null default now()
);

-- ───────────── Pikat e shitjes dhe rolet ─────────────
create table stores (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses(id),
  name        text not null,
  address     text,
  phone       text,
  active      boolean not null default true,
  last_sale_no bigint not null default 0,
  last_doc_no  bigint not null default 0,
  created_at  timestamptz not null default now(),
  unique (business_id, id)
);

create table registers (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  name        text not null,
  active      boolean not null default true,
  unique (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id)
);

create table roles (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses(id),
  name        text not null,
  permissions text[] not null default '{}',
  unique (business_id, id),
  unique (business_id, name)
);

create table user_roles (
  business_id uuid not null default current_business(),
  user_id uuid not null,
  role_id uuid not null,
  primary key (user_id, role_id),
  foreign key (business_id, user_id) references users (business_id, id),
  foreign key (business_id, role_id) references roles (business_id, id)
);

create table user_stores (
  business_id uuid not null default current_business(),
  user_id  uuid not null,
  store_id uuid not null,
  primary key (user_id, store_id),
  foreign key (business_id, user_id) references users (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id)
);

-- ───────────── Katalogu dhe stoku ─────────────
create table categories (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses(id),
  name        text not null,
  unique (business_id, id)
);
create unique index categories_name on categories (business_id, lower(name));

create table products (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses(id),
  name        text not null,
  category_id uuid,
  unit        text not null default 'copë',
  sale_price  numeric(12,2) not null check (sale_price >= 0),
  cost_price  numeric(12,4) not null default 0 check (cost_price >= 0),
  vat_rate    numeric(5,2) not null default 18 check (vat_rate between 0 and 100),
  min_stock   numeric(14,3) not null default 0,
  scale_code  text,
  quick       boolean not null default false,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (business_id, id),
  foreign key (business_id, category_id) references categories (business_id, id)
);
create index on products (business_id, active);
create unique index products_scale_code on products (business_id, scale_code) where active and scale_code is not null;

create table product_barcodes (
  business_id uuid not null default current_business(),
  barcode     text not null,
  product_id  uuid not null,
  primary key (business_id, barcode),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on product_barcodes (product_id);

create table stock (
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  product_id  uuid not null,
  qty         numeric(14,3) not null default 0,
  primary key (store_id, product_id),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);

-- Libri i lëvizjeve: çdo ndryshim i stokut lë gjurmë këtu, kurrë nuk ndryshohet.
create table stock_movements (
  id          bigint generated always as identity primary key,
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  product_id  uuid not null,
  type        text not null check (type in ('sale','return','void','purchase','adjust','waste','inventory','transfer_in','transfer_out','initial')),
  qty         numeric(14,3) not null,
  qty_after   numeric(14,3) not null,
  unit_cost   numeric(12,4) not null default 0,
  ref_id      uuid,
  note        text,
  user_id     uuid not null,
  created_at  timestamptz not null default now(),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on stock_movements (business_id, created_at);
create index on stock_movements (store_id, product_id, created_at);

-- ───────────── Klientët (shitje me borxh) ─────────────
create table customers (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses(id),
  name        text not null,
  phone       text,
  note        text,
  credit_limit numeric(12,2),
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  unique (business_id, id)
);

-- ───────────── Arka ─────────────
create table shifts (
  id            uuid primary key,
  business_id   uuid not null default current_business(),
  store_id      uuid not null,
  register_id   uuid not null,
  opened_by     uuid not null,
  opened_at     timestamptz not null default now(),
  opening_float numeric(12,2) not null default 0 check (opening_float >= 0),
  closed_by     uuid,
  closed_at     timestamptz,
  expected_cash numeric(12,2),
  counted_cash  numeric(12,2),
  difference    numeric(12,2) generated always as (counted_cash - expected_cash) stored,
  note          text,
  unique (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, register_id) references registers (business_id, id),
  foreign key (business_id, opened_by) references users (business_id, id),
  foreign key (business_id, closed_by) references users (business_id, id)
);
create unique index one_open_shift on shifts (register_id) where closed_at is null;
create index on shifts (store_id, opened_at);

-- Çdo lëvizje cash në arkë përveç shitjeve (depozitë, tërheqje, shpenzim, kthim, pagesë borxhi...)
create table cash_movements (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  shift_id    uuid not null,
  type        text not null check (type in ('in','out','expense','refund','customer_payment','supplier_payment')),
  amount      numeric(12,2) not null,
  note        text,
  ref_id      uuid,
  user_id     uuid not null,
  created_at  timestamptz not null default now(),
  foreign key (business_id, shift_id) references shifts (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on cash_movements (shift_id);

create table sales (
  id          uuid primary key,             -- krijohet nga pajisja: ruan nga regjistrimi i dyfishtë
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  register_id uuid not null,
  shift_id    uuid not null,
  user_id     uuid not null,
  customer_id uuid,
  number      bigint not null,
  sold_at     timestamptz not null,
  synced_at   timestamptz not null default now(),
  offline     boolean not null default false,
  subtotal    numeric(12,2) not null,
  discount    numeric(12,2) not null default 0,
  total       numeric(12,2) not null,
  vat_total   numeric(12,2) not null default 0,
  tendered    numeric(12,2),
  status      text not null default 'completed' check (status in ('completed','voided')),
  voided_by   uuid,
  voided_at   timestamptz,
  void_reason text,
  unique (business_id, id),
  unique (store_id, number),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, register_id) references registers (business_id, id),
  foreign key (business_id, shift_id) references shifts (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id),
  foreign key (business_id, voided_by) references users (business_id, id),
  foreign key (business_id, customer_id) references customers (business_id, id)
);
create index on sales (store_id, sold_at);
create index on sales (business_id, sold_at);
create index on sales (shift_id);

create table sale_items (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  sale_id     uuid not null,
  product_id  uuid not null,
  name        text not null,
  unit        text not null,
  qty         numeric(14,3) not null check (qty > 0),
  unit_price  numeric(12,2) not null check (unit_price >= 0),
  discount    numeric(12,2) not null default 0 check (discount >= 0),
  total       numeric(12,2) not null check (total >= 0),
  vat_rate    numeric(5,2) not null,
  unit_cost   numeric(12,4) not null,       -- kosto në çastin e shitjes, që fitimi të mos ndryshojë më vonë
  returned_qty numeric(14,3) not null default 0,
  unique (business_id, id),
  check (returned_qty <= qty),
  foreign key (business_id, sale_id) references sales (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on sale_items (sale_id);
create index on sale_items (product_id);

create table sale_payments (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  sale_id     uuid not null,
  method      text not null check (method in ('cash','card','credit')),
  amount      numeric(12,2) not null check (amount > 0),
  foreign key (business_id, sale_id) references sales (business_id, id)
);
create index on sale_payments (sale_id);

create table returns (
  id          uuid primary key,
  business_id uuid not null default current_business(),
  sale_id     uuid not null,
  store_id    uuid not null,
  shift_id    uuid,
  user_id     uuid not null,
  method      text not null check (method in ('cash','card','credit')),
  total       numeric(12,2) not null,
  restock     boolean not null default true,
  reason      text not null,
  created_at  timestamptz not null default now(),
  unique (business_id, id),
  foreign key (business_id, sale_id) references sales (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, shift_id) references shifts (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on returns (store_id, created_at);
create index on returns (sale_id);

create table return_items (
  id           uuid primary key default gen_random_uuid(),
  business_id  uuid not null default current_business(),
  return_id    uuid not null,
  sale_item_id uuid not null,
  product_id   uuid not null,
  qty          numeric(14,3) not null check (qty > 0),
  total        numeric(12,2) not null,
  vat_rate     numeric(5,2) not null,
  unit_cost    numeric(12,4) not null,
  foreign key (business_id, return_id) references returns (business_id, id),
  foreign key (business_id, sale_item_id) references sale_items (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on return_items (return_id);

-- Fletorja e borxheve: + rrit borxhin, - e zvogëlon. Bilanci = shuma.
create table customer_ledger (
  id          bigint generated always as identity primary key,
  business_id uuid not null default current_business(),
  customer_id uuid not null,
  type        text not null check (type in ('sale','void','return','payment','opening')),
  amount      numeric(12,2) not null,
  method      text,
  note        text,
  ref_id      uuid,
  user_id     uuid not null,
  created_at  timestamptz not null default now(),
  foreign key (business_id, customer_id) references customers (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on customer_ledger (customer_id, created_at);

-- ───────────── Furnizimi ─────────────
create table suppliers (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses(id),
  name        text not null,
  contact     text,
  phone       text,
  email       text,
  tax_number  text,
  address     text,
  note        text,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  unique (business_id, id)
);

create table supplier_products (
  business_id uuid not null default current_business(),
  supplier_id uuid not null,
  product_id  uuid not null,
  price       numeric(12,4) not null check (price >= 0),
  supplier_code text,
  updated_at  timestamptz not null default now(),
  primary key (supplier_id, product_id),
  foreign key (business_id, supplier_id) references suppliers (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);

create table purchase_orders (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  supplier_id uuid not null,
  number      bigint not null,
  status      text not null default 'ordered' check (status in ('ordered','received','cancelled')),
  note        text,
  created_by  uuid not null,
  created_at  timestamptz not null default now(),
  unique (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, supplier_id) references suppliers (business_id, id),
  foreign key (business_id, created_by) references users (business_id, id)
);

create table purchase_order_items (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  order_id    uuid not null,
  product_id  uuid not null,
  qty         numeric(14,3) not null check (qty > 0),
  unit_cost   numeric(12,4) not null check (unit_cost >= 0),
  foreign key (business_id, order_id) references purchase_orders (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on purchase_order_items (order_id);

create table purchases (
  id          uuid primary key,
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  supplier_id uuid not null,
  order_id    uuid,
  number      bigint not null,
  invoice_number text,
  invoice_date date not null,
  due_date    date,
  total       numeric(12,2) not null check (total >= 0),
  paid        numeric(12,2) not null default 0,
  note        text,
  created_by  uuid not null,
  created_at  timestamptz not null default now(),
  unique (business_id, id),
  check (paid >= 0 and paid <= total),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, supplier_id) references suppliers (business_id, id),
  foreign key (business_id, order_id) references purchase_orders (business_id, id),
  foreign key (business_id, created_by) references users (business_id, id)
);
create index on purchases (supplier_id);
create index on purchases (store_id, invoice_date);

create table purchase_items (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  purchase_id uuid not null,
  product_id  uuid not null,
  qty         numeric(14,3) not null check (qty > 0),
  unit_cost   numeric(12,4) not null check (unit_cost >= 0),
  expiry_date date,
  foreign key (business_id, purchase_id) references purchases (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on purchase_items (purchase_id);
create index on purchase_items (product_id);

create table purchase_files (
  purchase_id uuid primary key,
  business_id uuid not null default current_business(),
  filename    text not null,
  content_type text not null,
  data        bytea not null,
  created_at  timestamptz not null default now(),
  foreign key (business_id, purchase_id) references purchases (business_id, id)
);

create table supplier_payments (
  id          uuid primary key,
  business_id uuid not null default current_business(),
  supplier_id uuid not null,
  store_id    uuid not null,
  amount      numeric(12,2) not null check (amount > 0),
  method      text not null check (method in ('cash','till','card','bank')),
  shift_id    uuid,
  note        text,
  user_id     uuid not null,
  paid_at     timestamptz not null default now(),
  foreign key (business_id, supplier_id) references suppliers (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, shift_id) references shifts (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on supplier_payments (supplier_id, paid_at);

-- ───────────── Shpenzimet ─────────────
create table expenses (
  id          uuid primary key,
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  category    text not null,
  amount      numeric(12,2) not null check (amount > 0),
  method      text not null check (method in ('cash','till','card','bank')),
  shift_id    uuid,
  spent_on    date not null,
  note        text,
  user_id     uuid not null,
  deleted_at  timestamptz,
  created_at  timestamptz not null default now(),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, shift_id) references shifts (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on expenses (store_id, spent_on);

-- ───────────── Historia e aktiviteteve ─────────────
create table audit_log (
  id          bigint generated always as identity primary key,
  business_id uuid not null default current_business() references businesses(id),
  store_id    uuid,
  user_id     uuid not null,
  user_name   text not null,
  action      text not null,
  entity_id   uuid,
  summary     text not null,
  created_at  timestamptz not null default now()
);
create index on audit_log (business_id, created_at desc);

-- ───────────── Row Level Security ─────────────
do $$
declare t text;
begin
  foreach t in array array['users','sessions','stores','registers','roles','user_roles','user_stores','categories',
    'products','product_barcodes','stock','stock_movements','customers','shifts','cash_movements','sales','sale_items',
    'sale_payments','returns','return_items','customer_ledger','suppliers','supplier_products','purchase_orders',
    'purchase_order_items','purchases','purchase_items','purchase_files','supplier_payments','expenses','audit_log']
  loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy tenant on %I to app_tenant using (business_id = current_business()) with check (business_id = current_business())', t);
    execute format('grant select, insert, update, delete on %I to app_tenant', t);
  end loop;
end $$;
alter table businesses enable row level security;
create policy tenant on businesses to app_tenant using (id = current_business()) with check (id = current_business());
grant select on businesses to app_tenant;
-- Marketi ndryshon vetëm cilësimet e veta, kurrë statusin apo abonimin.
grant update (name, tax_number, address, phone, vat_registered, default_vat, receipt_footer, expiry_alert_days) on businesses to app_tenant;
-- Regjistrat historikë janë vetëm-shtim.
revoke update, delete on audit_log, stock_movements, customer_ledger, sale_payments, return_items from app_tenant;
revoke delete on sales, sale_items, returns, shifts, purchases, supplier_payments, expenses from app_tenant;
grant usage on all sequences in schema public to app_tenant;
