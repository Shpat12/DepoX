# MarketetOS

Program për markete, minimarkete dhe dyqane: arka (POS), stoku, furnizimi, borxhet, financat dhe punëtorët. Aplikacion i instaluar për Windows, Linux, Android dhe iPhone, me një server të përbashkët. Arka shet edhe pa internet.

| Pjesa | Teknologjia |
|---|---|
| Aplikacioni | Flutter, me databazë lokale SQLite (`app/`) |
| Serveri | Java 21, Spring Boot, REST (`backend/`) |
| Databaza | PostgreSQL me Row Level Security |
| Vendosja | Docker Compose, Caddy (HTTPS), kopje rezervë çdo natë |

## 1. Serveri

Duhet një kompjuter ose server me Docker.

```bash
cp .env.example .env
```

Te `.env` vendosni `DB_PASSWORD` (fjalëkalim i gjatë i rastit, p.sh. `openssl rand -hex 24`) dhe `DOMAIN`:

- **Server me qira:** domeni që tregon te serveri, p.sh. `market.shembull.com`. HTTPS aktivizohet vetë; portat 80 dhe 443 duhet të jenë të hapura.
- **Server lokal:** IP-ja e kompjuterit në rrjet, p.sh. `192.168.1.10`. Jepini kompjuterit IP të pandryshueshme te ruteri.

```bash
docker compose up -d --build
```

Super Admin është `admin`. Nëse `ADMIN_PASSWORD` është bosh, fjalëkalimi i përkohshëm shfaqet një herë te `docker compose logs app`.

Me `APP_DEMO=true` krijohet një market shembull me llogaritë `pronari`, `arketari`, `depoisti` dhe fjalëkalimin `demo1234`. **Vetëm për prova, kurrë në prodhim.**

## 2. Aplikacioni

Instaluesit krijohen te GitHub: **Actions → Instaluesit → Run workflow**, dhe shkarkohen në fund të faqes së atij ekzekutimi.

| Pajisja | Skedari |
|---|---|
| Windows 10/11 | `MarketetOS-…-windows.exe` |
| Ubuntu, Debian, Mint | `MarketetOS-…-linux.deb` |
| Linux tjetër | `MarketetOS-…-linux.tar.gz` (hapeni `marketetos` brenda dosjes) |
| Android | `MarketetOS-…-android.apk` |
| iPhone | Kërkon llogari Apple Developer, shihni më poshtë |

Herën e parë aplikacioni kërkon **adresën e serverit**, të njëjtën që është te `DOMAIN`. Me server lokal ai tregon edhe kodin e certifikatës; krahasojeni me kodin që del në server:

```bash
docker compose exec proxy sha256sum /data/caddy/pki/authorities/local/root.crt
```

Kur serveri ndërron adresë, prekni «Pa internet» lart ose «Dil», pastaj **Ndërro adresën**. Shitjet e padërguara mbeten në pajisje dhe dërgohen pas kyçjes.

Kyçja e parë dhe zgjedhja e arkës duan lidhje me serverin. Pastaj shitja vazhdon edhe pa të, dhe dërgohet vetë kur kthehet lidhja.

**Printeri:** te Cilësimet zgjidhni printerin e pajisjes (USB, Bluetooth) ose një printer termik në rrjet me IP (ESC/POS, porta 9100), i cili hap edhe sirtarin e parave.

### Nënshkrimi

- **Android:** pa çelës, APK-ja është vetëm për provë dhe nuk përditësohet dot me një version tjetër. Krijoni një çelës me alias `marketetos`, **ruajeni në dy vende**, dhe vendosni te GitHub Secrets `ANDROID_KEYSTORE_BASE64` dhe `ANDROID_KEYSTORE_PASSWORD`.
- **iPhone:** duhet llogari Apple Developer. Pa të, skedari i ndërtuar nuk instalohet dot në telefon.
- **Windows:** pa certifikatë nënshkrimi, Windows paralajmëron në instalim: «More info → Run anyway».

## Kopjet rezervë

Ruhen te `./backups` (14 të fundit). Kopjojini rregullisht edhe jashtë serverit. Rikthimi, me serverin të ndalur:

```bash
docker compose stop app
```

```bash
docker compose exec -T db pg_restore -U marketetos -d marketetos --clean --if-exists < backups/EMRI.dump
```

```bash
docker compose start app
```

Për server të ri, nisni fillimisht serverin një herë (krijon rolin `app_tenant`), pastaj riktheni.

Kopja përmban të dhënat e të gjitha marketeve. Kur e nxirrni jashtë serverit, ruajeni të enkriptuar, p.sh.:

```bash
gpg --symmetric --cipher-algo AES256 backups/EMRI.dump
```

## Siguria

- **Lidhja:** vetëm HTTPS. Aplikacioni refuzon çdo adresë pa të, përveç vetë kompjuterit të serverit.
- **Kyçja:** 8 gabime për llogari nga e njëjta adresë, ose 40 nga një adresë për çdo llogari, e ndalin për 10 minuta. Bllokimi shënohet te «Historia». Fjalëkalimet që gjenden lehtë refuzohen.
- **Ndarja e marketeve:** e bën vetë databaza (Row Level Security), jo vetëm programi. Serveri lidhet me përdorues pa të drejta administratori.
- **Pajisja:** te Cilësimet ndizet kyçja e ekranit me PIN. Telefon i humbur: ndryshoni fjalëkalimin e llogarisë, sesioni i tij mbyllet menjëherë.
- **Bibliotekat:** CI kontrollon në çdo ndryshim për dobësi të njohura.

Çfarë mbetet te ju: përditësoni sistemin e serverit, lini të hapura vetëm portat 80 dhe 443, dhe ndizni enkriptimin e diskut (BitLocker, LUKS) në kompjuterët e marketit.

## Zhvillimi

Serveri kërkon Java 21, Maven dhe PostgreSQL me përdoruesin `marketetos` (`CREATEROLE`) dhe databazat `marketetos`, `marketetos_test`. Aplikacioni kërkon Flutter 3.50.4.

```bash
cd backend && APP_DEMO=true mvn spring-boot:run
```

```bash
cd app && flutter run -d linux
```

Testet:

```bash
cd backend && mvn test
```

```bash
cd app && flutter analyze && flutter test
```

Prova e plotë hap aplikacionin e vërtetë mbi një server demo të freskët dhe kalon nëpër të gjitha modulet:

```bash
cd app && flutter test integration_test/full_test.dart -d linux --dart-define=SERVER=localhost:8080
```

Arkitektura, rregullat e biznesit dhe hapat e ardhshëm: [docs/PLANI.md](docs/PLANI.md).
