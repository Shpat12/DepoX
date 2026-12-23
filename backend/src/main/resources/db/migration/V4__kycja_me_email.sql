-- Email-i ruhet vetëm pasi të jetë verifikuar me kod. Fjalëkalimi i përkohshëm i pronarit skadon te temp_until.
alter table users add column email text, add column temp_until timestamptz, add column two_step_required boolean not null default false;

-- Një kërkesë e hapur për kod ose rivendosje. Kodi vlen vetëm bashkë me biletën që e ka pajisja që e kërkoi.
create table auth_tickets (
  hash       text primary key,
  user_id    uuid references users (id) on delete cascade, -- bosh: llogaria nuk ekziston ose nuk rivendoset vetë
  purpose    text not null check (purpose in ('reset','code','email')),
  email      text,
  code_hash  text,
  sent_at    timestamptz,
  proved     text[] not null default '{}',
  tries      int not null default 0,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index on auth_tickets (user_id);

-- Pajisjet ku kodi i dytë nuk kërkohet për 30 ditë. mark ndryshon me fjalëkalimin dhe me telefonin, dhe besimi bie vetë.
create table trusted_devices (
  hash       text primary key,
  user_id    uuid not null references users (id) on delete cascade,
  mark       text not null,
  expires_at timestamptz not null
);
create index on trusted_devices (user_id);

-- Shërbimi që dërgon email-et; e vendos Super Admin-i nga aplikacioni.
create table mail_settings (
  id        int primary key default 1 check (id = 1),
  host      text not null,
  port      int not null,
  security  text not null check (security in ('starttls','tls','none')),
  username  text not null default '',
  password  text not null default '',
  sender    text not null
);
