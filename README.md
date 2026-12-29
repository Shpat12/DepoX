# MarketetOS

Program për markete, minimarkete dhe dyqane: arka (POS), stoku, furnizimi, borxhet, financat dhe punëtorët. Aplikacion i instaluar për Windows, Linux, Android dhe iPhone, me një server të përbashkët. Puna e ditës vazhdon edhe pa internet.

| Pjesa | Teknologjia |
|---|---|
| Aplikacioni | Flutter, me databazë lokale SQLite (`app/`) |
| Serveri | Java 21, Spring Boot, REST (`backend/`) |
| Databaza | PostgreSQL me Row Level Security |
| Vendosja | Docker Compose, Caddy (HTTPS), kopje rezervë çdo 5 minuta |

**Si përdoret, për pronarin e marketit:** [udhëzuesi me pamje (PDF)](docs/udhezuesi-i-pronarit.pdf).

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

### Super Admin-i

Kodi i instalimit shfaqet vetëm te serveri:

```bash
docker compose logs app
```

Hapni aplikacionin dhe shkruani adresën e serverit. Ai kërkon me radhë: kodin e instalimit, përdoruesin dhe fjalëkalimin, shërbimin që dërgon email-et, email-in tuaj me kod, dhe telefonin me një aplikacion kodesh (Google Authenticator, Microsoft Authenticator, Authy). Në fund ruani 10 kodet rezervë. Email-i mund të lihet për më vonë; telefoni jo.

**Shërbimi i email-it:** me Gmail duhet një «App password» (jo fjalëkalimi i zakonshëm), që krijohet te llogaria Google pasi të jetë ndezur verifikimi me dy hapa. Për shumë markete zgjidhni «Tjetër (SMTP)» me domenin tuaj.

Nëse te `.env` vendosni `ADMIN_PASSWORD`, llogaria krijohet vetë me atë fjalëkalim dhe telefoni lidhet në kyçjen e parë.

Kur Super Admin-i ka humbur edhe fjalëkalimin edhe telefonin, serveri i jep një fjalëkalim për 24 orë:

```bash
docker compose exec app java -jar app.jar rikthe-admin
```

Me `APP_DEMO=true` krijohet një market shembull me llogaritë `pronari`, `arketari`, `depoisti` dhe me fjalëkalimin që vendosni te `DEMO_PASSWORD`. Nëse e lini bosh, krijohet një i rastit dhe shfaqet te `docker compose logs app`. **Vetëm për prova, kurrë në prodhim.**

## 2. Aplikacioni

Instaluesit krijohen te GitHub: **Actions → Instaluesit → Run workflow**, dhe shkarkohen në fund të faqes së atij ekzekutimi. Me **Publiko instaluesin** dalin te «Releases», prej nga i marrin aplikacionet e instaluara.

**Kodi privat, instaluesit publikë:** nga 1.5.0 aplikacioni i kërkon versionet te repoja publike `MarketetOS-shkarkime`, pastaj te kjo. Që publikimi të shkojë atje, krijojeni atë repo (publike, me README) dhe vendosni te Secrets të kësaj repoje `SHKARKIME_TOKEN`: një «fine-grained token» që vlen vetëm për `MarketetOS-shkarkime`, me «Contents: Read and write». Kjo repo bëhet private vetëm pasi të gjitha pajisjet të kenë kaluar te 1.5.0 ose më i ri: versionet 1.4 kërkojnë vetëm këtu. Para çdo versioni të ri rritet `version` te `app/pubspec.yaml`, edhe numri pas `+`.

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

### Dy adresa: në market dhe nga interneti

Kur serveri është në market dhe pajisjet lidhen me domen, Tailscale ose tunel, vendosni te `.env` edhe adresën lokale:

```bash
LAN_ADDRESS=192.168.1.10
PUBLIC_ADDRESS=kompjuteri.xxxx.ts.net
```

`PUBLIC_ADDRESS` duhet vetëm kur adresa nga interneti nuk është `DOMAIN`. Pas `docker compose up -d --build` çdo aplikacion i mëson vetë të dyja, brenda disa minutash pasi të hapet me internet. Në rrjetin e marketit punon me adresën lokale edhe kur bie interneti; jashtë tij kalon te tjetra. Te Cilësimet shihet «(rrjeti lokal)». Porta 443 e serverit duhet të jetë e hapur për rrjetin privat.

### Përditësimi

Serveri i ri punon edhe me aplikacionin e vjetër, por aplikacioni i ri kërkon serverin e ri: **përditësoni së pari serverin**. Në Windows, te dosja e serverit:

```bash
.\perditeso.bat
```

Ai shikon për version të ri, bën dhe provon kopjen rezervë, shkarkon paketën e gatshme (SHA-256), e vendos dhe kontrollon që serveri u ndez; përndryshe e kthen vetë të vjetrin. `.env`, `compose.override.yml` dhe të dhënat nuk preken. Paketa krijohet te GitHub me **Serveri → Run workflow**.

Me dorë (Linux, ose nga kodi): kodin e ri e vendosni mbi të vjetrin, duke ruajtur `.env` dhe `backups`, pastaj:

```bash
docker compose up -d --build
```

Të dhënat mbeten; databaza përditësohet vetë. Dosja duhet të ketë të njëjtin emër si më parë, ose te `.env` të jetë i njëjti `COMPOSE_PROJECT_NAME`, përndryshe Docker nis një databazë të re bosh.

**Aplikacioni** (nga 1.4.0, Windows dhe Android) e gjen vetë versionin e ri një herë në ditë dhe instalohet me «Përditëso», ose te Cilësimet → «Shiko për version të ri». Të dhënat në pajisje mbeten. Nuk fillon me arkë të hapur, me punë pa dërguar, ose kur serveri është më i vjetër se ç'duhet. Instaluesit merren nga «Releases» e repos publike dhe kontrollohen me SHA-256; prandaj mbroni llogarinë GitHub me dy hapa. iPhone përditësohet vetëm nga App Store ose TestFlight.

Kur serveri ndërron adresë, prekni «Pa internet» lart ose «Dil», pastaj **Ndërro adresën**. Shitjet e padërguara mbeten në pajisje dhe dërgohen pas kyçjes.

### Kutia «Kërko ose pyet»

Lart në çdo faqe (Ctrl + K); te arka dhe në telefon është lupë. Gjen produktin me emër ose barkod, klientin, distributorin, faqen dhe shitjen me numër («#1234»), hap punët («prano mall», «shpenzim») dhe u përgjigjet pyetjeve si «sa shita dje» ose «kush më ka borxh». Pa AI: pyetjet njihen me rregulla brenda aplikacionit, dhe shumat vijnë nga të njëjtat faqe. Hollësitë: [docs/LEHTESIMI.md](docs/LEHTESIMI.md).

### Pa internet

Vetëm **kyçja e parë** në një pajisje do lidhje. Menjëherë pas saj aplikacioni i shkarkon vetë produktet, arkat dhe faqet; lëreni të hapur rreth një minutë. Pastaj, pa internet:

- punojnë arka (hapja, shitja, hyrje/dalje parash, mbyllja), kthimi dhe anulimi, pranimi i mallit, korrigjimi i stokut, inventari, shpenzimet dhe pagesat;
- lexohen faqet siç ishin herën e fundit, me orën e ruajtjes sipër tyre;
- çdo veprim ruhet në pajisje dhe dërgohet vetë, një herë të vetme, kur kthehet lidhja. Ajo që pret shihet te Cilësimet.

Kur ka pajisje të tjera të marketit në të njëjtin rrjet, ato punojnë bashkë: stoku, borxhet, arkat, çmimet dhe produktet e reja shihen te të gjitha, dhe lart del «Rrjeti lokal, 3 pajisje». Hollësitë: [docs/RRJETI-LOKAL.md](docs/RRJETI-LOKAL.md).

Duan serverin: punëtorët, cilësimet, kategoritë, fshirjet, raportet për periudha që nuk janë hapur më parë.

### Disa punëtorë në një arkë

Secili kyçet një herë me fjalëkalim dhe vendos PIN-in e vet te Cilësimet. Pastaj me «Kyç ekranin» zgjidhet emri dhe shkruhet PIN-i, edhe pa internet.

### Kuponi fiskal (Kosovë)

Te **Cilësimet → Kuponi fiskal** ka katër gjendje: i fikur, ushtrim pa ATK (kuponët dalin me «PROVË» dhe nuk i dërgohen askujt), provë me serverin e ATK-së, dhe i vërtetë. Kuponi, dërgimi dhe regjistrat janë bërë sipas kërkesave të ATK-së ([docs/FISKALIZIMI.md](docs/FISKALIZIMI.md)), por **nuk janë provuar me shërbimin e saj dhe programi nuk është i certifikuar**. Para përdorimit të vërtetë duhen:

1. certifikimi i programit te ATK-ja; kodi që jep ajo dhe NUI i zhvilluesit shkruhen te `.env` i serverit (`FISCAL_APP_ID`, `FISCAL_DEVELOPER`) dhe vlejnë për të gjitha marketet;
2. te çdo market: emri i tatimpaguesit, numri i TVSH-së, numri i fiskalizimit nga EDI, numri i njësisë nga regjistri;
3. regjistrimi i çdo arke nga kompjuteri ku punon.

Kuponi shkon te ATK-ja para se të printohet. Kur ajo nuk përgjigjet, del me «OFFLINE» dhe dërgohet vetë më vonë; kur e refuzon, nuk printohet dhe arsyeja shihet te arka. Me gjendjen «I vërtetë», një pajisje e paregjistruar nuk shet.

Çelësi me të cilin nënshkruhen kuponët krijohet në pajisjen e arkës dhe nuk del prej saj. Kur ndërrohet kompjuteri i arkës, ose numri i njësisë, arka regjistrohet përsëri.

**Printeri:** te Cilësimet zgjidhni printerin e pajisjes (USB, Bluetooth) ose një printer termik në rrjet me IP (ESC/POS, porta 9100), i cili hap edhe sirtarin e parave.

### Nënshkrimi

- **Android:** pa çelës, APK-ja është vetëm për provë dhe nuk përditësohet dot me një version tjetër. Krijoni një çelës me alias `marketetos` (fjalëkalimi vetëm me shkronja dhe numra), **ruajeni në dy vende jashtë kësaj dosjeje**, dhe vendosni te GitHub Secrets `ANDROID_KEYSTORE_BASE64` dhe `ANDROID_KEYSTORE_PASSWORD`. Pa këtë çelës «Publiko instaluesin» e refuzon APK-në.

```bash
docker run --rm -it -v "${PWD}:/k" eclipse-temurin:21-jre keytool -genkeypair -v -keystore /k/marketetos.jks -alias marketetos -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=MarketetOS"
```

- **iPhone:** duhet llogari Apple Developer. Pa të, skedari i ndërtuar nuk instalohet dot në telefon.
- **Windows:** pa certifikatë nënshkrimi, Windows paralajmëron në instalim: «More info → Run anyway».

## Kopjet rezervë

Shërbimi `backup` punon vetë:

| Çka | Sa shpesh | Sa mbahen |
|---|---|---|
| Databaza e plotë; çdo kopje rikthehet në provë para se të quhet e mirë | çdo natë | 7 ditore, 4 javore, 12 mujore |
| Ndryshimet, që të kthehemi në një çast të caktuar | çdo 5 minuta | 1 deri 2 javë |
| Fotot e faturave | secila një herë | të gjitha |

Ruhen te `./backups`. Gjendjen e tyre e sheh Super Admin-i në aplikacion.

### 1. Çelësat, që kopjet të jenë të enkriptuara

Bëhet **një herë**, menjëherë pas instalimit:

```bash
docker compose exec backup kopje celesat
```

Shfaqen dy çelësa. Ruajini në letër, në dy vende larg serverit. **Mjafton njëri; pa asnjërin, kur prishet serveri, kopjet nuk hapen më nga askush.** Kopjet kanë të dhënat e të gjitha marketeve, prandaj çelësat i mban vetëm ai që e drejton serverin.

### 2. Kopja jashtë serverit

Pa të, zjarri ose vjedhja e merr edhe serverin edhe kopjet. Te `.env` zgjidhni njërën:

- `BACKUP_DISK=E:/kopje`: disk tjetër ose dosje rrjeti.
- `BACKUP_REMOTE=jashte:emri-i-depos/marketetos` me `BACKUP_REMOTE_ENDPOINT`, `BACKUP_REMOTE_KEY` dhe `BACKUP_REMOTE_SECRET`: depo S3 me qira. Jepini çelësit **vetëm të drejtë leximi dhe shkrimi, jo fshirjeje**, që as një virus në server të mos i fshijë; fshirjen e të vjetrave bëjeni me rregull të vetë depos (p.sh. `ditore/` pas 30 ditësh).

Pastaj `docker compose up -d`. Jashtë dërgohen vetëm kopje të enkriptuara.

### 3. Rikthimi

Lista e kopjeve:

```bash
docker compose exec backup kopje lista
```

Për t'u kthyer në një çast, p.sh. para një fshirjeje të gabuar, krijoni fillimisht kopjen e atij çasti:

```bash
docker compose exec backup kopje ne-kohe "2026-12-22 14:35"
```

Rikthimi i një kopjeje, me emrin nga lista:

```bash
docker compose stop app
```

```bash
docker compose exec backup kopje rikthe EMRI
```

```bash
docker compose start app
```

Gjendja e mëparshme ruhet vetë para rikthimit (`para-rikthimit-…`). Në një **server të ri**: nisni serverin një herë, kopjoni dosjen e kopjeve te `./backups` dhe riktheni njësoj; kërkohet njëri nga çelësat në letër.

### Kopja e një marketi

Pronari, te Cilësimet → Siguria e të dhënave, krijon kodin e vet dhe ruan tërë marketin e tij në një skedar të enkriptuar. Super Admin-i e kthen me «Rikthe nga kopja», në një server ku ai market nuk ekziston. Punëtorët kthehen pa fjalëkalime dhe pa fotot e faturave.

## Siguria

- **Lidhja:** vetëm HTTPS. Aplikacioni refuzon çdo adresë pa të, përveç vetë kompjuterit të serverit.
- **Kyçja:** 8 gabime për llogari nga e njëjta adresë, ose 40 nga një adresë për çdo llogari, e ndalin për 10 minuta. Bllokimi shënohet te «Historia». Fjalëkalimet që gjenden lehtë refuzohen.
- **Ndarja e marketeve:** e bën vetë databaza (Row Level Security), jo vetëm programi. Serveri lidhet me përdorues pa të drejta administratori.
- **Dy hapa:** pas fjalëkalimit kërkohet kodi i aplikacionit në telefon, një kod rezervë, ose një kod me email. I detyrueshëm për Super Admin-in; pronari e ndez vetë dhe mund ta bëjë të detyrueshëm për një punëtor, p.sh. menaxherin.
- **Fjalëkalimi i harruar:** pronari dhe Super Admin-i e rivendosin vetë. Me dy hapat e ndezur duhen **dy mënyra të ndryshme** nga tri: email, aplikacion, kod rezervë. Kush ka vetëm email-in ose vetëm telefonin nuk e merr llogarinë. Punëtorëve ua rivendos pronari.
- **Rivendosja nga Super Admin-i:** fjalëkalim i përkohshëm për 3 ditë. Telefononi ju pronarin në numrin e regjistruar para se ta jepni. Pronarit i vjen njoftim me email, dhe ndryshimi shënohet te «Historia».
- **Të dhënat në pajisje:** databaza lokale është e enkriptuar. Në Windows çelësin e mbyll vetë sistemi, prandaj **Windows-i duhet të ketë fjalëkalim**; në Linux ruhet në një skedar të përdoruesit, prandaj ndizni edhe enkriptimin e diskut. Një kopje e çelësit ruhet te serveri: nëse humb, pronari e hap përsëri te Cilësimet. Pronari mund ta fikë enkriptimin, me fjalëkalim; kjo shënohet te «Historia».
- **Shitjet pa internet:** gjenden vetëm në atë pajisje derisa të dërgohen. Te Cilësimet ndizet kopja e tyre në USB ose në një dosje të përbashkët të një arke tjetër. Pas 1 ore del paralajmërim.
- **Telefon ose kompjuter i humbur:** ndryshoni fjalëkalimin e llogarisë, sesioni i tij mbyllet menjëherë.
- **Mes pajisjeve:** kur serveri nuk arrihet, ato flasin vetëm me çelësin e marketit, që e jep serveri pas kyçjes. Bisedat janë të enkriptuara dhe nuk përmbajnë kosto.
- **Prova e sulmit:** `security/sulmi.py` lexon çdo endpoint nga kodi dhe provon SQL injection, qasjen te marketi tjetër, të drejtat e secilit rol, sesionet, gjetjen e fjalëkalimit, skedarët dhe mbingarkesën. Ekzekutohet në çdo ndryshim, vetëm mbi një server prove. Nuk e zëvendëson kontrollin nga një ekspert i pavarur.
- **Bibliotekat:** CI kontrollon në çdo ndryshim për dobësi të njohura.

Çfarë mbetet te ju: përditësoni sistemin e serverit, lini të hapura vetëm portat 80 dhe 443, dhe ndizni enkriptimin e diskut (BitLocker, LUKS). Kush e administron serverin mund t'i lexojë të dhënat e marketeve; shkruajeni këtë në kontratë.

## Zhvillimi

Serveri kërkon Java 21, Maven dhe PostgreSQL me përdoruesin `marketetos` (`CREATEROLE`) dhe databazat `marketetos`, `marketetos_test`. Aplikacioni kërkon Flutter 3.50.4.

```bash
cd backend && APP_DEMO=true DEMO_PASSWORD=demo1234 mvn spring-boot:run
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

Provat e plota hapin aplikacionin e vërtetë, secila mbi një server demo të freskët: `full_test` (pronari, të gjitha modulet), `roles_test` (arkëtari, depoisti, pronari me internet që shkëputet), `errors_test` (gabimet njerëzore, siguria e të dhënave, menaxheri, financieri) `admin_test` (Super Admin-i) `camera_test`, `supply_test`, `import_test`, `invoice_test`, `lan_test` (pjesët me të njëjtin emër) dhe `secure_test` (krijimi i serverit, email-i, dy hapat dhe rivendosja për secilin rol; kërkon një server pa Super Admin dhe `--dart-define=SETUP=<kodi i instalimit>`):

```bash
cd app && flutter test integration_test/full_test.dart -d linux --dart-define=SERVER=localhost:8080
```

Simulimi: pesë markete punojnë 42 ditë me orë të përshpejtuar (libfaketime) dhe çdo mbrëmje një llogari e pavarur krahasohet me programin deri në cent. `ngarkesa.py` mat sa shitje në sekondë përballon serveri. Vetëm mbi një server prove:

```bash
python3 simulimi/simulo.py http://localhost:8100 /tmp/simclock 42
```

Serveri që rrëzohet ndërsa arkat shesin (vritet, databaza ndalet, disku mbushet); databaza fshihet krejt:

```bash
python3 simulimi/rrezimi.py backend/target/marketetos.jar 8090 postgresql://marketetos:marketetos@localhost/rrezimi
```

Çdo funksion dhe çdo situatë, me provën që e mbulon: [docs/PROVAT.md](docs/PROVAT.md).

Ku gjendet çka në kod, me skicë: [docs/HARTA.md](docs/HARTA.md).

Arkitektura, rregullat e biznesit dhe hapat e ardhshëm: [docs/PLANI.md](docs/PLANI.md).
