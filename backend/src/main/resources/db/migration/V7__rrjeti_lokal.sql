-- Çelësi me të cilin pajisjet e një marketi flasin mes vete kur serveri nuk arrihet. Ndërron kur largohet një punëtor;
-- i mëparshmi pranohet edhe 24 orë, që pajisjet që ishin fikur të mos mbeten jashtë.
create table lan_keys (
  business_id uuid primary key default current_business() references businesses (id),
  key         text not null,
  previous    text,
  rotated_at  timestamptz not null default now()
);
alter table lan_keys enable row level security;
create policy tenant on lan_keys to app_tenant using (business_id = current_business()) with check (business_id = current_business());
grant select, insert, update on lan_keys to app_tenant;

-- Ku gjendet pajisja në rrjetin e marketit, që të tjerat ta gjejnë edhe kur rrjeti nuk lejon kërkimin.
alter table devices add column lan_addresses text[] not null default '{}', add column lan_port int, add column seen_at timestamptz;
