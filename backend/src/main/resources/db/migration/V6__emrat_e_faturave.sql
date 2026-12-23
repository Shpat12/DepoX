-- Si e quan një distributor produktin në faturë, dhe sa copë ka pakoja e tij. Mësohet kur punëtori e lidh rreshtin herën e parë.
create table supplier_names (
  business_id uuid not null default current_business(),
  supplier_id uuid not null,
  name        text not null,
  product_id  uuid not null,
  factor      numeric(12,3) not null default 1 check (factor > 0),
  updated_at  timestamptz not null default now(),
  primary key (business_id, supplier_id, name),
  foreign key (business_id, supplier_id) references suppliers (business_id, id),
  foreign key (business_id, product_id) references products (business_id, id)
);
create index on supplier_names (product_id);
alter table supplier_names enable row level security;
create policy tenant on supplier_names to app_tenant using (business_id = current_business()) with check (business_id = current_business());
grant select, insert, update, delete on supplier_names to app_tenant;
