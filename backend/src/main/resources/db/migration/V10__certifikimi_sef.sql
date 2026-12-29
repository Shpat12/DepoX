-- Kërkesat e ATK-së për softuerin fiskal (docs/FISKALIZIMI.md).

-- ───────────── Të dhënat që dalin në kupon ─────────────
alter table businesses add column legal_name text, add column vat_number text;
grant update (legal_name, vat_number) on businesses to app_tenant;
alter table categories add column fiscal_code text check (fiscal_code ~ '^[A-Z]{2,3}$');

-- Numri i punëtorit në kupon: i vetëm brenda marketit dhe nuk ndryshon.
alter table users add column staff_no int;
update users u set staff_no = n.no from (select id, row_number() over (partition by business_id order by created_at, id) as no from users where business_id is not null) n where n.id = u.id;
create unique index on users (business_id, staff_no);
create function staff_no() returns trigger language plpgsql as $$
begin
  if new.business_id is not null and new.staff_no is null then
    select coalesce(max(staff_no), 0) + 1 into new.staff_no from users where business_id = new.business_id;
  end if;
  return new;
end $$;
create trigger staff_no before insert on users for each row execute function staff_no();

-- ───────────── Kuponët ─────────────
-- Çdo regjistrim i një arke merr një numër të ri: kuponi është ky numër dhe radha, prandaj dy pajisje nuk japin kurrë të njëjtin.
-- fiscal_since: regjistrimi i parë; prej atëherë çdo shitje duhet të ketë kupon.
alter table registers add column fiscal_serial int, add column fiscal_since timestamptz;
update registers set fiscal_since = fiscal_at;
create unique index on registers (business_id, fiscal_serial);
alter table fiscal_coupons
  add column branch bigint, add column pos bigint,    -- siç ishin kur u lëshua
  add column day_no int,
  add column offline boolean not null default false,  -- u printua pa përgjigjen e ATK-së
  add column printed boolean not null default true,   -- printimi tjetër është kopje
  add column claimed_at timestamptz;                  -- po dërgohet tani
alter table fiscal_coupons drop constraint fiscal_coupons_status_check, add constraint fiscal_coupons_status_check check (status in ('pending','sent','failed','replaced'));
create index on fiscal_coupons (register_id, coupon_no) where status = 'pending';
create index on fiscal_coupons (store_id) where status in ('pending','failed');
create index on fiscal_coupons (store_id, issued_at);

-- Kuponi i shkruar me dorë kur pajisja ishte e prishur.
alter table sales add column paper_no text;
create unique index on sales (business_id, paper_no) where paper_no is not null;

-- Çdo përgjigje dhe çdo ndërprerje e lidhjes me ATK-në.
create table fiscal_log (
  id          bigint generated always as identity primary key,
  business_id uuid not null default current_business() references businesses (id),
  coupon_id   uuid,
  at          timestamptz not null default now(),
  mode        text not null,
  kind        text not null check (kind in ('sent','error','refused','offline','online')),
  detail      text
);
create index on fiscal_log (business_id, at);

-- ───────────── Versionet e programit ─────────────
-- Çdo version i serverit që ka punuar, me shenjën e skedarit: edhe një program i ndryshuar me të njëjtin numër lë gjurmë.
create table program_log (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  version     text not null,
  fingerprint text not null
);
alter table devices add column app_version text;

-- ───────────── Historia e mbrojtur ─────────────
-- Teksti ruhet i enkriptuar dhe çdo rresht mban shenjën e llogaritur nga i mëparshmi; çelësi është jashtë databazës (core/LogKey).
alter table audit_log add column seal text, add column seal_no bigint;
create index on audit_log (business_id) where seal is null;
create unique index on audit_log (business_id, seal_no);
create table audit_heads (
  business_id uuid primary key references businesses (id),
  no          bigint not null default 0,
  seal        text not null default ''
);

do $$
declare t text;
begin
  foreach t in array array['fiscal_log','audit_heads'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy tenant on %I to app_tenant using (business_id = current_business()) with check (business_id = current_business())', t);
    execute format('grant select on %I to app_tenant', t);
  end loop;
end $$;
grant insert on fiscal_log to app_tenant;
