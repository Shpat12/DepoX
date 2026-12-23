# Plani: puna në rrjet lokal pa server

**Gjendja, 23 dhjetor 2026:** hapi 1 (adresa e dytë) është ndërtuar; të tjerët jo ende.

## Qëllimi

Pajisjet e një marketi i shohin ndryshimet e njëra-tjetrës edhe kur serveri nuk arrihet, për aq kohë sa janë në të njëjtin rrjet. Kur serveri kthehet, çdo veprim regjistrohet vetëm një herë.

### Vendimet e marra

- Nuk ka «PC kryesor» të caktuar me dorë: nuk dihet nëse marketi ka një që rri ndezur. Pajisjet e zgjedhin vetë kryesoren.
- Kur kryesorja fiket, puna vazhdon pa ndërprerje dhe zgjidhet një tjetër.
- Shitjet dhe depoja janë kryesoret dhe bëhen të parat; pastaj bëhen edhe të tjerat.

## Kur përdoret çka

Aplikacioni nuk shikon nëse Wi-Fi është i lidhur, por nëse përgjigjet serveri. Kështu mbulohet edhe rasti «Connected, no internet».

```mermaid
flowchart TB
  A{"Serveri në adresën lokale<br/>përgjigjet?"} -- po --> L["Punë normale, pa internet"]
  A -- jo --> B{"Serveri në adresën e internetit<br/>përgjigjet?"}
  B -- po --> I["Punë normale"]
  B -- jo --> C{"Ka pajisje të tjera<br/>të marketit në rrjet?"}
  C -- po --> K["Punë e përbashkët<br/>përmes kryesores"]
  C -- jo --> V["Pajisja punon vetëm, si sot"]
```

| Serveri | Interneti | Sot | Pas ndërtimit |
|---|---|---|---|
| Në internet | Punon | Normalisht | Njësoj |
| Në internet | Nuk punon | Secila pajisje vetëm | Bashkë, përmes kryesores |
| Në market, adresa lokale | Nuk punon | Normalisht | Njësoj |
| Në market, adresa e internetit (p.sh. Tailscale) | Nuk punon | Secila pajisje vetëm | Kalon vetë te adresa lokale |
| I fikur kudo që është | Punon ose jo | Secila pajisje vetëm | Bashkë, përmes kryesores |

## Çfarë punon pa server

| Hapi | Çka | Rregulli |
|---|---|---|
| 1 | Shitja, kthimi, anulimi, hapja dhe mbyllja e arkës, hyrje/dalje parash, stoku, pranimi i mallit, inventari | Ndryshimi shihet te të gjitha pajisjet |
| 2 | Borxhet, shpenzimet, pagesat e distributorëve, porositë, transferet | Limiti i borxhit llogaritet me veprimet e të gjitha pajisjeve |
| 3 | Çmimet, produktet e reja, klientët e rinj | Vlen ndryshimi i fundit; të dy mbeten te «Historia» |
| Vetëm me server | Punëtorët, rolet, fjalëkalimet, cilësimet, fshirjet, hyrja e parë në një pajisje, Super Admin-i | Për siguri |
| Duan internet | Dërgimi te ATK-ja, email-et | Presin në radhë |

## Si ndërtohet

### 1. Adresa e dytë e serverit (e ndërtuar)

`core/AddressController.java`, `deploy/Caddyfile`, `ways` te `app/lib/core/api.dart`. Provat: `core_test.dart` («dy adresa»), `tls_test.dart` me Caddy të vërtetë.

- `.env` merr `LAN_ADDRESS`; Caddy hap edhe atë adresë, me certifikatë të vetën (`tls internal`).
- Aplikacioni e merr adresën lokale dhe certifikatën **nga serveri, përmes lidhjes që tashmë është e besuar**. Përdoruesi nuk konfirmon asgjë. Te adresa lokale pranohet vetëm ajo certifikatë, prandaj një kompjuter i huaj me të njëjtën IP nuk e merr sesionin.
- Provohet së pari adresa lokale, me kohë pritjeje të shkurtër (rreth 1,5 s), pastaj ajo e internetit. Ndërrimi bëhet edhe gjatë punës.
- Kjo pjesë vlen edhe vetëm: e zgjidh rastin kur serveri është në market dhe bie interneti.

### 2. Ditari i veprimeve

Baza është radha që ekziston sot (`queue` te `core/local.dart`): çdo veprim ka tashmë id të vetën dhe serveri nuk e kryen dy herë (`core/Once.java`).

Tabelë e re në pajisje, `events`:

| Fusha | Për çka |
|---|---|
| `id` | E njëjta id si te radha |
| `device_id`, `seq` | Pajisja dhe numri rendor i saj; mungesat zbulohen lehtë |
| `store_id`, `user_id`, `user_name` | Ku dhe kush |
| `kind`, `change` | Çfarë ndryshon: sasitë, arka, borxhi |
| `private` | Pjesa e ndjeshme, e mbyllur me çelës tjetër |
| `at` | Koha, e rregulluar sipas kryesores |
| `state` | Pret · u mor nga serveri · u refuzua · u anulua |

- Veprimi, radha dhe ditari shkruhen në **një transaksion**.
- **Shitja nuk pret kurrë rrjetin.** Ajo mbaron në pajisje, pastaj shpërndahet.
- Ditari ruhet te **çdo pajisje** e pikës, jo vetëm te kryesorja. Ngjarjet e marra nga serveri fshihen pas 7 ditësh; ato që presin nuk fshihen kurrë vetë.

### 3. Gjetja e pajisjeve

- mDNS/Bonjour, që punon edhe në iPhone; njoftimi nuk e tregon emrin e marketit.
- Kur rrjeti e ndalon gjetjen: një adresë e shkruar me dorë te Cilësimet.
- Windows: instaluesi e shton rregullin e firewall-it vetëm për rrjetet private. Android: leja për multicast. iPhone: teksti i lejes për rrjetin lokal ekziston; duhet `NSBonjourServices`.

### 4. Zgjedhja e kryesores

- Radha: PC, pastaj Android, pastaj iPhone. iPhone është zgjidhja e fundit, sepse iOS e ndal aplikacionin kur mbyllet ekrani. Mes të barabartave vendos id-ja, që të gjitha të zgjedhin njësoj.
- Kryesorja që punon **nuk ndërrohet** vetëm sepse u ndez një më e mirë.
- Sinjal çdo 2 sekonda; pas 6 sekondash pa sinjal zgjidhet tjetra. Këto vlera caktohen përfundimisht pas provës.
- Kryesorja vetëm mbledh, shpërndan dhe jep orën. **Nuk ka asgjë që e ka vetëm ajo**, prandaj fikja e saj nuk humb të dhëna.
- Dy kryesore njëkohësisht (rrjeti u nda) nuk bëjnë dëm: kur bashkohen, ditarët krahasohen sipas `device_id` dhe `seq` dhe plotësohen.

### 5. Shifrat që shihen

`shifra në ekran = kopja e fundit nga serveri + ngjarjet që serveri ende nuk i ka`

- Kjo është pika më e ndjeshme: ngjarja që hyn në kopjen e re të serverit duhet të hiqet nga ngjarjet lokale në të njëjtin çast, përndryshe stoku zbritet dy herë. Serveri merr një listë id-sh dhe kthen cilat i ka, **në të njëjtin transaksion** me kopjen e stokut.
- Çdo pajisje mund të ketë kopje me orë tjetër, prandaj krahasimi bëhet me id, kurrë me kohë.
- Inventari vendos sasinë; ngjarjet para tij nuk e ndryshojnë, ato pas tij po.

### 6. Dërgimi te serveri

- **Secila pajisje dërgon vetëm veprimet e veta**, me sesionin e vet. Të drejtat i kontrollon serveri, si sot.
- Veprimi që varet nga një tjetër (p.sh. anulimi i një shitjeje të Arkës 1 nga Arka 2) pret derisa serveri ta ketë të parin. Nuk shënohet si gabim.
- Kur serveri refuzon një veprim, refuzimi u shpërndahet të gjithëve dhe shifra kthehet.
- **Pajisje e prishur:** pronari zgjedh «Dërgo punën e pajisjes…» nga një pajisje tjetër. Shitjet ruajnë arkëtarin e vërtetë (`soldBy` ekziston). Veprimet e tjera shënohen me emrin e atij që i bëri dhe të atij që i dërgoi. Nëse pajisja kthehet, id-ja e njëjtë nuk i dyfishon.

### 7. Çmimet dhe produktet pa server (hapi 3)

- Dërgohet vetëm fusha që ndryshoi, jo tërë produkti. Sot `PUT /products/{id}` i ruan të gjitha fushat dhe refuzon kur dikush tjetër e ndryshoi ndërkohë.
- Vlen ndryshimi me kohën më të vonë (`Happened-At`), për secilën fushë veç. Ndryshimi i mundur shënohet te «Historia».
- Produkti i ri merr id në pajisje. Kur dy pajisje shtojnë të njëjtin barkod, serveri i bashkon në një dhe e kthen id-në e vlefshme, siç bën sot me turnet (`_joined` te `core/offline.dart`). Emrat ose çmimet e ndryshme i shfaqen pronarit.
- Çmimi i ri vlen për shitjet e ardhshme; shporta e hapur nuk ndryshohet pa e parë arkëtari.

## Siguria

| Rreziku | Mbrojtja |
|---|---|
| Pajisje e huaj në Wi-Fi | Çelës i marketit që e jep vetëm serveri, pas hyrjes; pa të nuk ka përgjigje |
| Përgjimi ose ndryshimi i mesazheve | AES-256-GCM (`Vault.seal`), me id të pajisjes, numër rendor dhe kohë brenda pjesës së mbrojtur |
| Ridërgimi i një mesazhi të vjetër | Numri rendor dhe dritarja e kohës |
| Arkëtari sheh çmimin e blerjes | Kostot dhe diferencat e arkës mbyllen me çelës të dytë, që serveri ia jep vetëm atij që ka të drejtën |
| Veprim i rremë nga një pajisje e marketit | Ndryshon vetëm shifrat në ekran; te serveri hyn vetëm me sesionin e pajisjes që e bëri |
| Punëtor ose pajisje e larguar | Serveri krijon çelës të ri; pajisjet kalojnë te ai sapo ta marrin |
| Mbingarkim nga rrjeti | Kufi për madhësinë dhe numrin e mesazheve; porta hapet vetëm kur pajisja është e kyçur |

**Kufiri që mbetet:** largimin e një punëtori e marrin vesh vetëm pajisjet që lidhen me serverin. Derisa marketi është pa server, pajisja e larguar mund të shohë ndryshimet. Pronari duhet ta dijë.

## Çfarë sheh përdoruesi

- Lart, në vend të «Pa internet»: «Rrjeti lokal, 3 pajisje» ose «Pa internet, vetëm kjo pajisje».
- Te Cilësimet: lista e pajisjeve, cila është kryesore, sa veprime presin te secila, adresa me dorë.
- Kur kryesorja ndërrohet nuk del asnjë dritare.
- Dy arka mund ta shesin copën e fundit në të njëjtin çast: shitja pranohet dhe del paralajmërim, sepse malli ka dalë vërtet.
- Kur pronari ka zgjedhur ta ndalë shitjen pa stok, kontrolli bëhet me shifrat e përbashkëta, por nuk garantohet plotësisht pa server.

## Ku preket kodi

| Pjesa | Skedarët |
|---|---|
| Adresa e dytë | `deploy/Caddyfile`, `compose.yml`, `.env.example`, `app/lib/core/api.dart` |
| Ditari | `app/lib/core/local.dart`, `app/lib/core/offline.dart` |
| Rrjeti dhe kryesorja | të rinj: `app/lib/core/lan.dart`, `app/lib/core/leader.dart` |
| Shifrat | `app/lib/core/session.dart` (`patchStock`, `patchDebt`, `tillChanged`) |
| Çelësat, id-të e marra | i ri: `backend/…/copy/LanController.java`; migrim i ri për çelësat |
| Çmimet dhe produktet | `catalog/ProductController.java`, `customers/CustomerController.java` |
| Pamja | `app/lib/shell.dart`, `app/lib/pages/settings.dart` |
| Instalimi | `app/packaging/windows.iss`, `AndroidManifest.xml`, `Info.plist` |

Aplikacioni i ri kërkon server të ri: rriten `LEVEL` dhe `kLevel`. Pajisjet me version tjetër të protokollit nuk bashkohen dhe tregojnë pse.

## Radha e punës

Secili hap provohet i tëri para tjetrit.

1. **Adresa e dytë.** Gati kur: interneti hiqet gjatë punës dhe pajisjet vazhdojnë me serverin lokal pa prekur asgjë.
2. **Rrjeti, kryesorja dhe ditari, me shitjet dhe stokun.** Gati kur: tri pajisje shesin pa server, kryesorja fiket në mes, dhe stoku del i njëjtë te të gjitha dhe te serveri.
3. **Borxhet, shpenzimet, pagesat, porositë, transferet.** Gati kur: limiti i borxhit respektohet nga dy arka pa server.
4. **Çmimet, produktet, klientët e rinj.** Gati kur: i njëjti barkod dhe i njëjti çmim ndryshohen në dy pajisje dhe bashkohen sipas rregullit.
5. **Pajisja e prishur dhe pamja te Cilësimet.**

## Provat

- **Për secilin rol** (pronar, menaxher, arkëtar, depoist, financier): çfarë sheh, çfarë bën dhe çfarë i refuzohet në rrjetin lokal. Super Admin-i nuk merr pjesë; provohet që nuk merr çelës.
- **Ndërprerjet:** kryesorja fiket gjatë një shitjeje; rrjeti ndahet dhe bashkohet; serveri kthehet vetëm për një pajisje; pajisja fiket para se ta shpërndajë shitjen; ora e gabuar me disa orë.
- **Shifrat:** simulimi (`simulimi/simulo.py`) me disa arka dhe shkëputje të rastit; llogaria e pavarur krahasohet deri në cent.
- **Gabimet njerëzore:** e njëjta shitje anulohet në dy pajisje; e njëjta arkë mbyllet dy herë; copa e fundit shitet dy herë.
- **Sulmi** (`security/sulmi.py`): pajisje pa çelës, çelës i marketit tjetër, çelës i vjetër, mesazh i ndryshuar, i përsëritur dhe tepër i madh; arkëtari kërkon kostot.
- **Me pajisje të vërteta, nga përdoruesi:** Wi-Fi i marketit me PC dhe telefona, firewall-i i Windows-it, ekrani i mbyllur i telefonit.

## Për t'u vendosur para ndërtimit

1. Sa kohë pranohet çelësi i mëparshëm pas ndërrimit: më gjatë është më lehtë për pajisjet që ishin fikur, më shkurt është më e sigurt.
2. A i ruajnë edhe telefonat të gjitha ngjarjet, apo vetëm të pikës ku punojnë. Propozimi: vetëm të pikës.
3. Biblioteka për mDNS: zgjidhet pas një prove të shkurtër në Windows, Linux, Android dhe iPhone.
4. Numrat e kuponëve fiskalë kur puna e një pajisjeje dërgohet nga një tjetër: kontrollohet me rregullat e ATK-së.
