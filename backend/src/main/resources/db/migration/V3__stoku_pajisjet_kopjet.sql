-- Çfarë bën arka kur sasia e kalon stokun: paralajmëron, e ndalon shitjen, ose e lejon pa pyetur.
alter table businesses add column stock_policy text not null default 'warn' check (stock_policy in ('warn','block','allow'));
grant update (stock_policy) on businesses to app_tenant;

-- Kopja e çelësit me të cilin enkriptohen të dhënat në çdo pajisje: pa të, një pajisje me çelës të humbur do t'i humbte shitjet e padërguara.
create table devices (
  id          uuid not null,
  business_id uuid not null default current_business() references businesses (id),
  name        text not null,
  secret      text not null,
  encrypted   boolean not null default true,
  user_id     uuid not null references users (id),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (business_id, id)
);
alter table devices enable row level security;
create policy tenant on devices to app_tenant using (business_id = current_business()) with check (business_id = current_business());
grant select, insert, update on devices to app_tenant;

-- Gjendja e kopjeve rezervë, e shkruar nga shërbimi i kopjeve. E sheh vetëm Super Admin-i.
create table backup_log (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  kind       text not null,
  ok         boolean not null,
  bytes      bigint not null default 0,
  message    text not null default ''
);
create index on backup_log (kind, at desc);

-- Marketi i kërkesës lexohet një herë për pyetje, jo për çdo rresht: mbrojtja është e njëjta, raportet vjetore disa herë më të shpejta.
do $$
declare p record;
begin
  for p in select tablename, case when tablename = 'businesses' then 'id' else 'business_id' end as col from pg_policies where schemaname = current_schema() and policyname = 'tenant' loop
    execute format('alter policy tenant on %I using (%I = (select current_business())) with check (%I = (select current_business()))', p.tablename, p.col, p.col);
  end loop;
end $$;
