-- ───────────── TVSH dhe kosto për rresht, në cent të plotë ─────────────
-- Më parë raportet i llogaritnin vetë nga përqindja dhe rrumbullakimi binte ndryshe në çdo raport (1 cent diferencë).
-- Tani shuma ruhet një herë, kur bëhet shitja, dhe të gjitha raportet mbledhin të njëjtat numra.
alter table sale_items add column vat numeric(12,2), add column cost numeric(12,2);
alter table return_items add column vat numeric(12,2), add column cost numeric(12,2);

-- TVSH-ja e kuponit rrumbullakohet për secilën normë, si në kuponin e printuar; rreshtat e ndajnë pa mbetje.
with g as (select id, vat_rate, sum(total) over w as upto, sum(total) over w - total as before
           from sale_items window w as (partition by sale_id, vat_rate order by id rows unbounded preceding))
update sale_items i set vat = round(g.upto * g.vat_rate / (100 + g.vat_rate), 2) - round(g.before * g.vat_rate / (100 + g.vat_rate), 2),
                        cost = round(i.qty * i.unit_cost * 100 / (100 + i.vat_rate), 2) from g where g.id = i.id;
update sales s set vat_total = x.vat from (select sale_id, sum(vat) as vat from sale_items group by sale_id) x where x.sale_id = s.id and s.vat_total <> x.vat;

with g as (select ri.id, sum(ri.qty) over w as upto, sum(ri.qty) over w - ri.qty as before
           from return_items ri join returns r on r.id = ri.return_id window w as (partition by ri.sale_item_id order by r.created_at, ri.id rows unbounded preceding))
update return_items ri set vat = round(i.vat * g.upto / i.qty, 2) - round(i.vat * g.before / i.qty, 2), cost = round(i.cost * g.upto / i.qty, 2) - round(i.cost * g.before / i.qty, 2)
from g, sale_items i where g.id = ri.id and i.id = ri.sale_item_id;

alter table sale_items alter column vat set not null, alter column cost set not null;
alter table return_items alter column vat set not null, alter column cost set not null;

-- ───────────── Veprimet e përsëritura ─────────────
-- Kur përgjigjja humbet rrugës, pajisja e dërgon veprimin përsëri me të njëjtin çelës dhe merr të njëjtën përgjigje.
create table idempotency (
  business_id uuid default current_business() references businesses(id) on delete cascade,
  key         uuid not null,
  path        text not null,
  response    text,
  created_at  timestamptz not null default now(),
  unique nulls not distinct (business_id, key)
);
create index on idempotency (created_at);

-- ───────────── Kyçja me dy hapa ─────────────
alter table users add column totp_secret text, add column totp_pending text, add column totp_step bigint not null default 0,
  add column totp_codes text[] not null default '{}';

-- ───────────── Fiskalizimi (Kosovë, ATK) ─────────────
alter table businesses add column fiscal_mode text not null default 'off' check (fiscal_mode in ('off','test','live')),
  add column fiscal_no text, add column fiscal_app_id bigint;
alter table stores add column fiscal_branch bigint, add column city text;
-- Çelësi privat rri vetëm në pajisjen e arkës; këtu ruhet çelësi publik, me të cilin serveri e verifikon çdo kupon.
alter table registers add column fiscal_pos bigint, add column fiscal_key text, add column fiscal_mode text, add column fiscal_at timestamptz;
create unique index on stores (business_id, fiscal_branch) where fiscal_branch is not null;
create unique index on registers (store_id, fiscal_pos) where fiscal_pos is not null;
create table fiscal_coupons (
  id            uuid primary key,
  business_id   uuid not null default current_business(),
  store_id      uuid not null,
  register_id   uuid not null,
  sale_id       uuid not null,
  return_id     uuid,
  type          int not null check (type in (1, 2, 3)),
  coupon_no     bigint not null check (coupon_no > 0),
  reference_no  bigint not null default 0,
  verification_no text not null,
  total         numeric(12,2) not null,
  vat           numeric(12,2) not null,
  details       text not null,
  signature     text not null,
  qr            text not null,
  mode          text not null check (mode in ('test','live')),
  issued_at     timestamptz not null,
  status        text not null default 'pending' check (status in ('pending','sent','failed')),
  transaction_no text,
  error         text,
  attempts      int not null default 0,
  next_try      timestamptz not null default now(),
  sent_at       timestamptz,
  created_at    timestamptz not null default now(),
  unique (business_id, mode, coupon_no),
  foreign key (business_id, store_id) references stores (business_id, id),
  foreign key (business_id, register_id) references registers (business_id, id),
  foreign key (business_id, sale_id) references sales (business_id, id),
  foreign key (business_id, return_id) references returns (business_id, id)
);
create index on fiscal_coupons (next_try) where status = 'pending';
create index on fiscal_coupons (sale_id);
create index on fiscal_coupons (business_id, issued_at);

do $$
declare t text;
begin
  foreach t in array array['idempotency','fiscal_coupons'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy tenant on %I to app_tenant using (business_id = current_business()) with check (business_id = current_business())', t);
    execute format('grant select, insert, update on %I to app_tenant', t);
  end loop;
end $$;
grant update (fiscal_mode, fiscal_no, fiscal_app_id) on businesses to app_tenant;
