-- Paraja, humbjet, lehtësimet dhe punëtorët (docs/IDETE.md).

-- ───────────── Shpenzimet që përsëriten ─────────────
create table recurring_expenses (
  id          uuid primary key,
  business_id uuid not null default current_business() references businesses (id),
  store_id    uuid not null,
  category    text not null,
  note        text,
  amount      numeric(12,2) not null check (amount > 0),
  day         int not null check (day between 1 and 31),       -- muajt e shkurtër: dita e fundit
  every       int not null default 1 check (every in (1, 2, 3, 6, 12)), -- muaj
  starts_on   date not null,
  active      boolean not null default true,
  user_id     uuid not null,
  created_at  timestamptz not null default now(),
  unique (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on recurring_expenses (store_id) where active;
-- Një muaj që nuk paguhet, p.sh. lokali ishte i mbyllur.
create table recurring_skips (
  business_id  uuid not null default current_business(),
  recurring_id uuid not null,
  month        date not null,
  user_id      uuid not null,
  created_at   timestamptz not null default now(),
  primary key (recurring_id, month),
  foreign key (business_id, recurring_id) references recurring_expenses (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
-- recurring_id, for_month: cilën faturë e mbulon ky shpenzim. staff_id: paradhënie ose rrogë e këtij punëtori për muajin for_month.
alter table expenses add column recurring_id uuid, add column for_month date check (extract(day from for_month) = 1),
  add column staff_id uuid, add column staff_kind text check (staff_kind in ('advance', 'wage')),
  add foreign key (business_id, recurring_id) references recurring_expenses (business_id, id),
  add foreign key (business_id, staff_id) references users (business_id, id),
  add check ((recurring_id is null and staff_id is null) or for_month is not null),
  add check ((staff_id is null) = (staff_kind is null));
create unique index expenses_month_once on expenses (recurring_id, for_month) where deleted_at is null and recurring_id is not null;
create index on expenses (staff_id, for_month) where staff_id is not null;

-- ───────────── Kthimi i mallit te distributori ─────────────
alter table stock_movements drop constraint stock_movements_type_check, add constraint stock_movements_type_check
  check (type in ('sale','return','void','purchase','adjust','waste','inventory','transfer_in','transfer_out','initial','supplier_return'));
-- Cila skadencë u hoq ose u kthye: ajo pjesë e pranimit nuk pritet më të skadojë.
alter table stock_movements add column expiry_date date;
create index on stock_movements (store_id, product_id, expiry_date) where expiry_date is not null;
-- «return»: borxhi u ul me mall të kthyer, jo me para.
alter table supplier_payments drop constraint supplier_payments_method_check, add constraint supplier_payments_method_check check (method in ('cash','till','card','bank','return'));
create table supplier_returns (
  id          uuid primary key,
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  supplier_id uuid not null,
  number      bigint not null,
  total       numeric(12,2) not null check (total >= 0),
  from_debt   numeric(12,2) not null default 0 check (from_debt >= 0 and from_debt <= total), -- pjesa tjetër u kthye me para
  method      text check (method in ('cash','till','card','bank')),
  shift_id    uuid,
  reason      text,
  user_id     uuid not null,
  created_at  timestamptz not null default now(),
  unique (business_id, id),
  check (from_debt = total or method is not null),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, supplier_id) references suppliers (business_id, id),
  foreign key (business_id, shift_id) references shifts (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id)
);
create index on supplier_returns (store_id, created_at);
create index on supplier_returns (supplier_id);
create table supplier_return_items (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business(),
  return_id   uuid not null,
  product_id  uuid not null,
  qty         numeric(14,3) not null check (qty > 0),
  unit_cost   numeric(12,4) not null check (unit_cost >= 0),
  total       numeric(12,2) not null,
  vat_rate    numeric(5,2) not null,
  foreign key (business_id, return_id) references supplier_returns (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on supplier_return_items (return_id);

-- ───────────── Importi i klientëve dhe i distributorëve ─────────────
create table people_imports (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses (id),
  kind        text not null check (kind in ('customers','suppliers')),
  user_id     uuid not null references users (id),
  created     int not null default 0,
  debt        numeric(14,2) not null default 0,
  created_at  timestamptz not null default now(),
  undone_at   timestamptz
);
alter table customers add column import_id uuid, add column reminded_at timestamptz; -- kur iu dërgua kujtesa e fundit
alter table suppliers add column import_id uuid, add column vat_number text;
-- Borxhi nga fletorja: rrit borxhin, por nuk është blerje e kësaj periudhe.
alter table purchases add column opening boolean not null default false;

-- ───────────── 5 produktet e ditës ─────────────
create table count_lists (
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  day         date not null,
  products    uuid[] not null,
  primary key (store_id, day),
  foreign key (business_id, store_id) references stores (business_id, id)
);

-- ───────────── Orët dhe rrogat ─────────────
create table work_hours (
  id          uuid primary key,
  business_id uuid not null default current_business(),
  store_id    uuid not null,
  user_id     uuid not null,
  started_at  timestamptz not null,
  ended_at    timestamptz check (ended_at > started_at),
  note        text,
  edited_by   uuid,           -- pronari e shtoi ose e ndryshoi me dorë
  deleted_at  timestamptz,
  created_at  timestamptz not null default now(),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, user_id) references users (business_id, id),
  foreign key (business_id, edited_by) references users (business_id, id)
);
create unique index one_open_work on work_hours (user_id) where ended_at is null and deleted_at is null;
create index on work_hours (business_id, started_at);
create table staff_pay (
  user_id     uuid primary key,
  business_id uuid not null default current_business(),
  kind        text not null check (kind in ('month','hour')),
  amount      numeric(12,2) not null check (amount > 0),
  updated_at  timestamptz not null default now(),
  foreign key (business_id, user_id) references users (business_id, id)
);

do $$
declare t text;
begin
  foreach t in array array['recurring_expenses','recurring_skips','supplier_returns','supplier_return_items','people_imports','count_lists','work_hours','staff_pay'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy tenant on %I to app_tenant using (business_id = (select current_business())) with check (business_id = (select current_business()))', t);
    execute format('grant select, insert on %I to app_tenant', t);
  end loop;
end $$;
-- Kthimet dhe listat e ditës vetëm shtohen; të tjerat ndryshohen, por nuk fshihen.
grant update on recurring_expenses, people_imports, work_hours, staff_pay to app_tenant;
grant delete on staff_pay to app_tenant;
