-- Çfarë ndryshoi secili import, që të mund të kthehet mbrapsht.
create table imports (
  id          uuid not null default gen_random_uuid(),
  business_id uuid not null default current_business() references businesses (id),
  store_id    uuid not null,
  user_id     uuid not null references users (id),
  created     int not null default 0,
  updated     int not null default 0,
  created_at  timestamptz not null default now(),
  undone_at   timestamptz,
  primary key (business_id, id),
  foreign key (business_id, store_id) references stores (business_id, id)
);
create table import_rows (
  business_id uuid not null default current_business(),
  import_id   uuid not null,
  product_id  uuid not null,
  before      jsonb, -- bosh: produkti u krijua nga importi
  after       jsonb not null,
  barcodes    text[] not null default '{}', -- barkodet që shtoi importi
  stock_delta numeric(14,3) not null default 0,
  primary key (business_id, import_id, product_id),
  foreign key (business_id, import_id) references imports (business_id, id) on delete cascade,
  foreign key (business_id, product_id) references products (business_id, id)
);
alter table imports enable row level security;
alter table import_rows enable row level security;
create policy tenant on imports to app_tenant using (business_id = current_business()) with check (business_id = current_business());
create policy tenant on import_rows to app_tenant using (business_id = current_business()) with check (business_id = current_business());
grant select, insert on imports, import_rows to app_tenant;
grant update (created, updated, undone_at) on imports to app_tenant;
