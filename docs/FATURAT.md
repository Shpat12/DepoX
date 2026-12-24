# Leximi i faturave nga PDF dhe foto

**Gjendja, 23 dhjetor 2026: i ndërtuar.** Punon në vetë pajisjen (Windows, Linux, Android, iPhone), pa internet dhe pa server; nga 24 dhjetori edhe me ndihmën e një pajisjeje tjetër ose të serverit. **Nuk është provuar me asnjë faturë të vërtetë**; provat janë me fatura të shpikura.

| Pjesa | Ku |
|---|---|
| PDF me tekst → fjalë | `app/lib/core/pdf.dart` (PDFium, pa model) |
| Foto ose PDF e skanuar → fjalë | `app/lib/core/ocr.dart`, modeli te `app/assets/ocr/` (6 MB) |
| Kush e lexon foton | `app/lib/core/read.dart`; te serveri `supply/ReadController.java`, `supply/Ocr.java` |
| Fjalët → rreshta, matematika, lidhja me produktet | `app/lib/core/invoice.dart` |
| Kontrolli nga njeriu | `app/lib/pages/invoice.dart` |
| Emrat dhe paketimi për secilin distributor | tabela `supplier_names`, `/supply/names` te `SupplyController.java` |
| Fotoja që pret internetin | tabela `files` në pajisje, `keep` te `core/offline.dart` |
| Provat | `app/test/invoice_test.dart`, `app/integration_test/invoice_test.dart`; kur pajisja nuk mundet: `read_test.dart`, `reader_test.dart`; matja: `app/test/fatura_masa.dart` |

**Ndryshimi nga plani:** modeli që fitoi është aq i vogël sa punon edhe në telefon. Prandaj pajisja e lexon vetë, dhe fotoja largohet prej saj vetëm kur ajo nuk mundet.

### Kur pajisja nuk mundet vetë

`app/lib/core/read.dart` e provon me këtë radhë:

1. **Vetë pajisja**, kur ka 500 MB memorie të lirë dhe aplikacioni nuk i është mbyllur më parë gjatë një leximi.
2. **Një pajisje tjetër e marketit** në rrjetin lokal, kompjuterët para telefonave (`Lan.askRead`, i enkriptuar me çelësin e marketit). Punon edhe pa server.
3. **Serveri**: `POST /api/supply/read` (`ReadController`, `Ocr.java`), një lexim njëherësh, vetëm kur ka 600 MB të lira.
4. Përsëri vetë pajisja, nëse memoria mjafton. Përndryshe thuhet arsyeja dhe malli shkruhet me dorë.

Problem quhet: pak memorie, modeli që dështon, ose më shumë se 45 sekonda. Fotoja e turbullt nuk dërgohet, sepse të gjithë kanë të njëjtin model. Askush nuk e ruan foton.

`Ocr.java` dhe `ocr.dart` bëjnë të njëjtat hapa; një ndryshim te njëri bëhet edhe te tjetri. Me 45 foto të shpikura serveri lexoi 988 nga 1.080 rreshta, pajisja 965. Te Docker-i `/tmp` nuk lejon programe, prandaj biblioteka del te `/app/native` (`Dockerfile`).

## Qëllimi

Depoisti nuk i skanon produktet një nga një. Ai hap PDF-në ose fotografon faturën, programi e mbush tabelën e pranimit me produktet, sasitë dhe çmimet, dhe depoisti e kontrollon, ndryshon, shton ose heq rreshta para se malli të hyjë në stok.

### Vendimet e marra

- Puna kryhet pa internet, në një pajisje ose në serverin e marketit. Leximi lokal është opsion që ndizet te Cilësimet, që të mos e ngadalësojë programin kush nuk e përdor.
- Nuk lidhemi me një model të vetëm. Provohen disa dhe zgjidhet **më i lehti që punon mirë**.
- Asgjë nuk hyn në stok pa konfirmimin e një njeriu.

## Rruga e faturës

```mermaid
flowchart TB
  F["Fatura"] --> T{"PDF me tekst<br/>brenda?"}
  T -- po --> S["Lexohet teksti,<br/>pa model"]
  T -- jo --> Q{"Fotoja është<br/>e qartë?"}
  Q -- jo --> R["Kërkohet foto tjetër"] --> Q
  Q -- po --> O["Modeli lokal<br/>gjen fjalët dhe vendin e tyre"]
  S --> K["Skripti: rreshtat, kolonat,<br/>kontrolli me matematikë"]
  O --> K
  K --> L["Lidhja me produktet<br/>dhe paketimi"]
  L --> D["Depoisti kontrollon"] --> P["Pranimi i mallit,<br/>si sot"]
```

Modeli bën vetëm një punë: jep fjalët dhe vendin e tyre. Çdo gjë tjetër është e përbashkët për PDF dhe foto. Prandaj modeli ndërrohet pa e prekur pjesën tjetër.

## Skripti

Faturat dallojnë, por të gjitha kanë tabelë. Skripti nuk shkruhet për secilin distributor:

1. **Rreshtat:** fjalët bashkohen sipas lartësisë, duke ndjekur pjerrësinë e letrës.
2. **Kolonat nga titujt:** listë me emrat e njohur («Sasia», «Sas.», «Qty», «Çmimi», «Vlera»…).
3. **Kolonat nga matematika:** gjenden kolonat ku `sasia × çmimi = vlera`, edhe me rabat dhe TVSH. Kjo punon edhe kur titujt janë të panjohur.
4. **Jashtë tabelës:** distributori sipas numrit fiskal, numri dhe data e faturës, totali.
5. **Formati mbahet mend** për secilin distributor, pasi depoisti e konfirmon herën e parë.

### Kontrollet

| Kontrolli | Kur nuk del |
|---|---|
| `sasia × çmimi`, me rabat dhe TVSH, jep vlerën | Rreshti bëhet i kuq |
| Shuma e rreshtave jep totalin | Paralajmërim: mungon ose teprohet diçka |
| Mungon vetëm një shifër në rresht | Llogaritet nga të tjerat dhe shënohet si propozim, kurrë si e lexuar |
| Çmimi larg atij të zakonshëm | Paralajmërimi që ekziston sot |
| Fatura e njëjtë dy herë | Ndalesa që ekziston sot (`duplicate_invoice`) |

Matematika nuk e zbulon një **emër** të lexuar gabim. Prandaj emri i lexuar dhe fotoja e atij rreshti shihen pranë produktit të zgjedhur.

## Lidhja me produktet

Radha: barkodi, kodi i distributorit (`supplier_products.supplier_code` ekziston), emri i lidhur më parë për atë distributor, pastaj emri i ngjashëm si propozim. Lidhja konfirmohet një herë dhe mbahet mend.

- **Paketimi:** «2 kartona» mund të jenë 24 copë. Programi pyet një herë sa copë ka pakoja e atij distributori dhe e mban mend. Stoku dhe çmimi i blerjes ruhen për copë.
- **TVSH-ja:** programi i ruan çmimet e blerjes me TVSH; nga fatura pa TVSH llogariten.
- **Malli gratis («10 + 1»):** hyn në stok dhe e ul koston për copë.
- **Produkti i ri:** krijohet nga rreshti, me barkod dhe çmim shitjeje që i jep njeriu. Kërkon të drejtën që kërkohet edhe sot.
- **Fatura nuk është malli:** pranë sasisë së faturës është «erdhi». Ndryshimi shënohet te pranimi.

## Zgjedhja e modelit

### Çfarë doli

30 foto të gjashtë formateve të shpikura (e pastër, e mirë, e rrudhur, 1080 pika, e turbullt me hije), një bërthamë procesori:

| Kandidati | Madhësia | Numra të saktë, foto e mirë | Foto e keqe | Sekonda | RAM |
|---|---|---|---|---|---|
| **PP-OCRv6 tiny** | **6 MB** | **99,3%** | 42% | **5,1** | 676 MB |
| PP-OCRv6 small | 31 MB | 99,5% | 54% | 11,3 | 925 MB |
| tiny për gjetje, small për lexim | 23 MB | 99,5% | 51% | 12,2 | 716 MB |
| PP-OCRv5 | 21 MB | 98,8% | 39% | 23,0 | 902 MB |
| PP-OCRv4 | 16 MB | 99,7%, por pa ë dhe ç | 50% | 24,2 | 894 MB |
| Tesseract me shqip | 6 MB | 66% | 21% | 4,9 | 91 MB |

Fitoi **PP-OCRv6 tiny**: më i lehti që i kalon kufijtë. PaddleOCR-VL, docTR, EasyOCR dhe lexuesi i vetë telefonit nuk u provuan: modelet e tyre nuk shkarkohen nga rrjeti ku u bë prova, dhe nuk ishin më të nevojshme.

I ndërtuar në aplikacion, me skriptin dhe kontrollin, mbi tri formate që skripti **nuk i kishte parë** (15 foto, 360 rreshta):

| Lloji | Rreshta të saktë | Të kuq ose që mungojnë | Shifra gabim pa u vërejtur |
|---|---|---|---|
| E pastër, e mirë, e rrudhur, e vogël | 287 nga 288 | 1 | 0 |
| E turbullt me hije | 32 nga 72 | 40 | 0 |

3–6 sekonda për faturë, rreth 670 MB gjithsej me vetë aplikacionin e provës. Fotoja shumë e keqe refuzohet dhe kërkohet një tjetër.

### Kandidatët

| Kandidati | Pse provohet |
|---|---|
| PP-OCRv6, madhësitë më të vogla dhe më të mëdha | Rezultati i parë i mirë |
| PP-OCRv5 me modelin latin | Bërë për gjuhët latine; shqipja përmendet nga një burim i tretë |
| Tesseract me shqip | Shumë i lehtë dhe i njohur |
| Njohja e tekstit e vetë telefonit (Android, iPhone) | Asnjë model për t'u shkarkuar |
| docTR, EasyOCR ose të ngjashëm | Krahasim |
| PaddleOCR-VL | E kupton tabelën; shumë më i rëndë (rreth 1,9 GB), prandaj vetëm nëse të lehtët dështojnë |

Lista rishikohet para provës, sepse dalin modele të reja. Për secilin kontrollohet licenca për përdorim tregtar.

### Si provohen

- **20–30 fatura të vërteta** nga distributorë të ndryshëm: PDF, foto të mira dhe të këqija, letër e rrudhur, vulë mbi tekst, disa faqe.
- Përgjigjja e saktë shkruhet me dorë. Një pjesë e faturave nuk shihet gjatë rregullimit të skriptit dhe përdoret vetëm në fund.
- Të gjithë kandidatët marrin të njëjtat fatura, të njëjtin skript dhe të njëjtin kompjuter. Një nga kompjuterët është i dobët, si ata që kanë marketet.
- Maten: rreshtat e saktë, **gabimet që nuk u vërejtën**, emrat, sekondat, RAM-i, madhësia.

### Rregulli i zgjedhjes

Fitues është **më i lehti** që i kalon të gjitha këto kufij. Vlerat janë propozim dhe caktohen para provës, jo pas saj:

| Kufiri | Propozimi |
|---|---|
| Rreshta me shifra të sakta, foto e mirë | së paku 95% |
| Shifra gabim pa u vërejtur | asnjë në tërë provën |
| Koha në kompjuterin e dobët | deri 20 sekonda për faqe |
| RAM | deri 1,5 GB, i liruar pas leximit |
| Madhësia e shkarkimit | deri 150 MB |

Nëse askush nuk i kalon, fillohet vetëm me PDF me tekst dhe vendoset përsëri për fotot.

## Ku punon

1. **Serveri**, kur arrihet: edhe telefoni i dobët vetëm e dërgon foton.
2. **Një PC i marketit**, kur serveri nuk arrihet. Telefonat ia dërgojnë foton përmes rrjetit lokal; kjo pret [planin e rrjetit lokal](RRJETI-LOKAL.md).
3. **Asnjëri:** fotoja ruhet e enkriptuar në pajisje dhe lexohet më vonë. Sot fotoja e bërë pa internet humbet; kjo rregullohet në hapin e parë.

Që të mos ngadalësohet programi:

- Opsioni është i fikur në fillim; modeli shkarkohet veç, kur ndizet, dhe kontrollohet me shumën e tij (SHA-256).
- Punon në një proces të ndarë, me përparësi të ulët, një faturë në një kohë. Arka ka gjithmonë përparësi.
- Mbyllet pas leximit dhe e liron memorien.

**Cloud-i** (p.sh. Claude, Gemini) nuk është pjesë e ndërtimit të parë. Mund të shtohet më vonë si opsion i fikur, për faturat që nuk lexohen dot, me kufi mujor dhe me pëlqimin e pronarit, sepse fatura del nga marketi.

## Siguria

| Rreziku | Mbrojtja |
|---|---|
| PDF ose foto e dëmshme | Kufi për madhësinë, faqet dhe kohën; lexohet në proces të ndarë pa qasje te databaza |
| Faturë e rreme | Njeriu konfirmon; distributori i panjohur ose numri fiskal tjetër tregohet qartë |
| Tekst në faturë që ngjan me urdhër | Trajtohet gjithmonë vetëm si tekst |
| Çmimet e blerjes i sheh kush nuk duhet | Të njëjtat të drejta si te pranimi i sotëm |
| Një market sheh faturat e tjetrit | Ndarja nga databaza (RLS), si te tabelat e tjera |

Fotoja ruhet te pranimi si faturë, siç bëhet sot. «Historia» shënon që pranimi erdhi nga leximi dhe çfarë ndryshoi njeriu.

## Ku preket kodi

| Pjesa | Skedarët |
|---|---|
| Tabela e konfirmimit | `app/lib/pages/supply.dart` (`receive`) |
| Kamera, hapja e PDF-së | `app/lib/files.dart` |
| Fotoja në pritje pa internet | `app/lib/core/local.dart`, `app/lib/core/offline.dart` |
| Leximi i PDF-së, skripti, modeli | të rinj te `backend/…/supply/` |
| Emrat, paketimi, formatet e mbajtura mend | migrim i ri |
| Opsioni | `app/lib/pages/settings.dart`, `settings/SettingsController.java` |

Skripti duhet të punojë edhe në server, edhe në PC pa server. Gjuha dhe vendi i tij vendosen në hapin 2, që të mos shkruhet dy herë.

## Radha e punës

1. **Mbledhja e faturave dhe prova e modeleve.** Gati kur: tabela e krahasimit është plotësuar dhe modeli është zgjedhur sipas rregullit.
2. **PDF me tekst:** skripti, kontrollet, tabela e konfirmimit, lidhja e emrave, paketimi. Gati kur: një PDF pranohet pa shkruar asnjë shifër me dorë, dhe herën e dytë emrat njihen vetë.
3. **Fotot me modelin e zgjedhur, në server.** Bashkë me kontrollin e qartësisë dhe foton në pritje.
4. **Leximi në PC pa server,** pas rrjetit lokal.
5. **Më vonë, sipas nevojës:** faturat që vijnë vetë me email në një adresë të marketit, propozimi i çmimit të shitjes kur rritet blerja, cloud-i.

## Provat

- **Rolet:** kush pranon mall sot e përdor edhe leximin; arkëtari dhe financieri jo. Kush nuk e ka të drejtën e çmimeve nuk i ndryshon ato.
- **Gabimet njerëzore:** foto e një letre tjetër, fatura dy herë, faqja e dytë para së parës, lidhja me produktin e gabuar, paketimi i gabuar, konfirmimi me rreshta të kuq.
- **Shifrat:** stoku, kostoja mesatare dhe borxhi pas pranimit janë të njëjta si kur pranimi shkruhet me dorë.
- **Shpejtësia:** arka shet pa u ngadalësuar gjatë leximit.
- **Sulmi:** PDF e prishur, tepër e madhe ose me shumë faqe; fotoja e marketit tjetër.
- **Nga përdoruesi:** telefoni i vërtetë në depo, me dritën që ka depoja.

## Mbetet

1. **Prova me 20–30 fatura të vërteta.** Pa to nuk dihet sa mirë punon me letrën, printerët dhe formatet e Kosovës.
2. Faturat e shkruara me dorë nuk mbulohen.
3. Depoisti i sheh çmimet e blerjes te fatura, sepse i sheh edhe në letër. Nëse nuk duhet, vendoset nga pronari.
4. Sa kohë ruhen fotot e faturave: tani pa kufi.
