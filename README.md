# MarketetOS

Platformë për markete, minimarkete dhe dyqane: arka (POS), stoku, furnizimi, borxhet, financat dhe punëtorët. Një sistem i vetëm për Windows, Linux, macOS, Android dhe iOS, i cili punon edhe pa internet.

| Pjesa | Teknologjia |
|---|---|
| Frontend | React, TypeScript, CSS, PWA (`frontend/`) |
| Backend | Java 21, Spring Boot, REST (`backend/`) |
| Databaza | PostgreSQL me Row Level Security |
| Serveri | Docker Compose, Caddy (HTTPS automatik), backup çdo natë |

## Nisja me Docker

```bash
cp .env.example .env
```

Vendosni `DB_PASSWORD` te `.env` (dhe `APP_DEMO=true` nëse doni ta provoni me të dhëna shembull), pastaj:

```bash
docker compose up -d --build
```

Hapeni `https://localhost`. Shfletuesi paralajmëron për certifikatën, sepse në localhost ajo është lokale. Me domen të vërtetë te `DOMAIN`, HTTPS rregullohet vetë.

Me `APP_DEMO=true` ka tri llogari me fjalëkalimin `demo1234`: `pronari`, `arketari`, `depoisti`. **Mos e përdorni në prodhim.**

Super Admin është `admin`. Nëse `ADMIN_PASSWORD` është bosh, fjalëkalimi i përkohshëm shfaqet një herë te `docker compose logs app`.

## Instalimi te klienti

Hapni adresën në shfletues dhe zgjidhni:

- **Windows / Linux:** Chrome ose Edge → «Install MarketetOS». Për printim pa dritare konfirmimi, niseni Chrome me `--kiosk-printing` dhe vendosni printerin 80 mm si të parazgjedhur.
- **Android:** Chrome → «Install app». **iPhone / iPad:** Safari → Share → «Add to Home Screen».

Kyçja e parë dhe hapja e parë e arkës duan internet, që katalogu të ruhet në pajisje.

## Zhvillimi

Duhen Java 21, Maven, Node 22 dhe PostgreSQL me përdoruesin `marketetos` (`CREATEROLE`) dhe databazat `marketetos`, `marketetos_test`.

```bash
cd backend && APP_DEMO=true SECURE_COOKIE=false mvn spring-boot:run
```

```bash
cd frontend && npm install && npm run dev
```

Testet:

```bash
cd backend && mvn test
```

```bash
cd frontend && npm test && npm run build
```

`node e2e/smoke.cjs http://localhost:8080` kalon gjithë rrjedhën në shfletues mbi një server demo të freskët (kërkon Playwright).

## Backup dhe rikthim

Kopjet ruhen te `./backups` (14 të fundit). Kopjojini rregullisht edhe jashtë serverit. Rikthimi, me aplikacionin të ndalur:

```bash
docker compose stop app
```

```bash
docker compose exec -T db pg_restore -U marketetos -d marketetos --clean --if-exists < backups/EMRI.dump
```

```bash
docker compose start app
```

Për server të ri, nisni fillimisht aplikacionin një herë (krijon rolin `app_tenant`), pastaj riktheni.

Arkitektura, rregullat e biznesit dhe hapat e ardhshëm: [docs/PLANI.md](docs/PLANI.md).
