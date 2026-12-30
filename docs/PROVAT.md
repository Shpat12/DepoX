# Çdo funksion, çdo situatë, dhe prova që e mbulon

Lista është nxjerrë nga vetë kodi: 179 pikat e serverit, 13 faqet dhe butonat e tyre. Kur shtoni një funksion, shtojeni këtu bashkë me provën.

**Si lexohen provat:** `Api` = `backend/…/ApiTest.java`; emrat me `_test` = `app/integration_test/` (klikime në programin e vërtetë) ose `app/test/`; `rrëzimi`, `ngarkesa`, `simulo` = `simulimi/`; `sulmi` = `security/sulmi.py`.

## 1. Funksionet

### Hyrja dhe llogaria
| Funksioni | Prova |
|---|---|
| Adresa e serverit, dy adresat (lokale dhe interneti), certifikata lokale | `core_test`, `tls_test`, `keyboard_test`, `full` |
| Hyrja, dalja, fjalëkalimi i parë, i dobët, i gabuar shumë herë | `Api`, `secure`, `sulmi` |
| Telefoni (kodi i dytë), kodet rezervë, email-i, pajisja e besuar | `Api`, `secure`, `roles` |
| Fjalëkalimi i harruar, me dy mënyra | `Api`, `secure` |
| PIN-i: ndezja, gabimet, ndërrimi i punëtorëve, pa internet | `lock_test`, `roles`, `full` |
| Server i ri me kod instalimi; Super Admin-i pa fjalëkalim | `secure`, `Api` |

### Arka
| Funksioni | Prova |
|---|---|
| Hapja me kusur, zgjedhja e arkës, ndërrimi i saj | `v15`, `full`, `mbetjet` |
| Skaneri, kamera, kërkimi, butonat e shpejtë, peshorja, 3*kod | `camera`, `full`, `v15`, `core_test` |
| Cash me kusur, kartelë (u bë / nuk u bë), borxh me limit | `v15`, `v16`, `full`, `Api` |
| Zbritja (0–100, me presje), çmimi i ndryshuar, stoku që nuk mjafton (paralajmëro, ndalo, lejo) | `mbetjet`, `errors`, `Api` |
| Shporta në pritje, zbrazja, hyrje dhe dalje parash | `full`, `roles` |
| Mbyllja me numërim, diferenca, raporti | `full`, `roles`, `errors`, `Api` |

### Shitjet
| Funksioni | Prova |
|---|---|
| Lista, filtrat (statusi, pagesa, ora, punëtori), faqet, kërkimi me numër | `mbetjet`, `v16`, `Api` |
| Anulimi (vetëm me arkë të hapur), kthimi i tërë, i pjesshëm, pa e futur në stok, në cash, kartelë, borxh | `full`, `sef`, `mbetjet`, `Api` |
| Printimi përsëri, fatura me logo, 58 dhe 80 mm | `print_test`, `v15`, `printeri` |

### Produktet dhe stoku
| Funksioni | Prova |
|---|---|
| Produkti: i ri, ndryshimi, fshirja e disave, barkode, TVSH, kodi i peshores | `errors`, `v15`, `mbetjet`, `supply`, `Api` |
| Kategoritë: e re, riemërtimi, fshirja, kategoria e ATK-së | `mbetjet`, `printeri`, `full` |
| Importi nga çdo tabelë, rregullimi, kthimi mbrapsht | `import`, `gaps`, `mbetjet`, `import_test`, `skedaret_simulim_test` |
| Etiketat e raftit | `core_test`, `full` |
| Gjendja, korrigjimi, dëmtimi, lëvizjet, inventari, transferi | `full`, `errors`, `gaps`, `mbetjet`, `Api` |
| **5 produktet e ditës** | `paraja`, `Api` |
| **Skadencat sipas distributorit, mesazhi, kthimi me një klikim** | `paraja`, `mbetjet`, `Api` |

### Furnizimi
| Funksioni | Prova |
|---|---|
| Pranimi: skadenca, çmimet, pagesa, afati, fatura e përsëritur | `full`, `supply`, `errors`, `gaps`, `mbetjet`, `Api` |
| Leximi i faturës nga PDF ose foto; kush e lexon | `invoice`, `reader`, `gaps`, `invoice_test`, `read_test`, `Api` |
| Porosia: e re, e gatshme, nga propozimi, teksti, anulimi, pranimi i saj | `v16`, `supply`, `mbetjet`, `Api` |
| Distributorët, pagesat, katalogu | `full`, `mbetjet`, `Api` |
| **Kthimi te distributori: nga borxhi, me para, i përzier** | `paraja`, `Api` |
| **Importi i distributorëve me borxh** | `njerezit`, `people_test`, `Api` |

### Klientët, paratë, raportet
| Funksioni | Prova |
|---|---|
| Klienti, limiti, pagesa, fletorja | `full`, `errors`, `roles`, `Api` |
| **Biznesi i ri në arkë: NUI i gabuar, i dyfishtë, pa internet, nga dy arka njëherësh** | `fatura`, `core_test`, `Api` |
| **Fatura tatimore: përmbajtja sipas nenit 45, numrat pa vrima, pa kupon, nota e kreditit** | `fatura`, `papers_test`, `Api` |
| **Fatura e muajit, fletëdërgesa, malli pa u marrë** | `fatura`, `Api` |
| **Profatura: ruajtja, çmimi i ofruar, pagesa para mallit** | `fatura`, `Api` |
| **Faturat e papaguara, pagesa e pjesshme, kufiri 300 € me cash** | `fatura`, `Api` |
| **A4, PDF, email-i me PDF (me shërbim të rremë), vetëm te biznesi** | `papers_test`, `fatura`, `bizneset`, `Api` |
| **Njoftimet në kryefaqe: vonesat, faturat që presin, lista e stokut; «Lësho të gjitha»; fshirja e biznesit** | `bizneset` |
| **Paralajmërimet: distributori mbi 300 € dhe rroga me cash** | `bizneset` |
| **Importi i klientëve, kujtesa me WhatsApp, Viber, SMS** | `njerezit`, `people_test`, `Api` |
| Shpenzimet, lloji i ri, fshirja | `errors`, `mbetjet`, `Api` |
| **Shpenzimet që përsëriten, kapërcimi i një muaji, paratë e javës** | `paraja`, `mbetjet`, `Api` (60 kalendarë të rastit) |
| Kryefaqja, «Kërkon vëmendje», kutia «Kërko ose pyet» | `v16`, `paraja`, `ask_test`, `Api` |
| Raporti ditor, i shitjeve, vjetor, malli që nuk lëviz, Excel-i i kontabilistit | `full`, `roles`, `month`, `mbetjet`, `Api` (deri në cent) |
| **Raporti për punëtorët, kursimet, librat e EDI-t (me faturat)** | `paraja`, `fatura`, `Api` |
| **Lista e stokut për një datë, blerjet mbi 500 €** | `fatura`, `Api` |

### Punëtorët, cilësimet, administrimi
| Funksioni | Prova |
|---|---|
| Llogaritë, rolet, të drejtat, çaktivizimi | `drejtat` (çdo rol dhe çdo e drejtë e vetme, në çdo faqe, skedë dhe buton), `full`, `mbetjet`, `roles`, `gaps`, `Api`, `sulmi` |
| **Orët, rrogat, paradhëniet** | `njerezit`, `mbetjet`, `Api` |
| Historia, zinxhiri, kontrolli, versionet | `sef`, `Api` |
| Biznesi, pikat, arkat, logoja, pamja, peshorja | `mbetjet`, `v15`, `Api` |
| Enkriptimi, kopja USB, kopja e marketit, pajisja me çelës të humbur | `errors`, `vault_test`, `spare_test`, `Api` |
| Super Admin-i: marketet, abonimi, rikthimi | `admin`, `errors`, `Api` |
| Përditësimi i programit | `update`, `update_test`; i vërteti te `perditesimi.yml` |

### Kuponi fiskal
| Funksioni | Prova |
|---|---|
| Regjistrimi i arkës, numrat, nënshkrimi, QR | `sef`, `fiscal_test`, `Api` |
| Dërgimi para printimit, «OFFLINE», radha, refuzimi, kuponi i ri | `sef`, `printeri`, `Api` |
| Origjinali dhe kopja, kthimi, anulimi, blloku i letrës | `sef`, `printeri`, `Api` |
| Regjistrimi i refuzuar: arsyeja e ATK-së lexohet, sado e shkruar ndryshe (1.9.1) | `Api` |
| **Ushtrim, pa ATK** (1.9.1): ndizet pa asnjë numër, asgjë nuk del jashtë, letra me «PROVË», anulimi, kthimi, shiriti te arkëtari, dalja nga ushtrimi | `ushtrimi`, `Api` |
| Eksporti CSV dhe PDF | `sef`, `Api` |

## 2. Situatat

### Interneti dhe rrjeti
| Situata | Çka ndodh | Prova |
|---|---|---|
| Interneti mungon para, gjatë ose pas një shitjeje | Shitja ruhet në pajisje dhe dërgohet një herë | `full`, `roles`, `core_test` |
| Wi-Fi i ngadaltë ose që heshtë | Arka pret deri 5 sekonda, pastaj vazhdon | `rrjeti_keq_test` |
| Wi-Fi që kërkon hyrje (faqe në vend të serverit) | Quhet pa internet, shitja ruhet | `situatat_test` |
| Përgjigjja humbet rrugës | I njëjti veprim nuk kryhet dy herë | `Api`, `rrëzimi`, `rrjeti_keq_test` |
| Disa pajisje pa server, rrjet i ndarë, pajisje që fiken | Punojnë bashkë, pastaj bashkohen | `lan`, `lan_test`, `lan_keq_test`, `lan_simulim_test`, `gjithcka_test` |
| Pajisja prishet me shitje të padërguara | Dërgohen nga një tjetër ose nga USB-ja | `gaps`, `errors`, `spare_test` |

### Serveri
| Situata | Çka ndodh | Prova |
|---|---|---|
| Serveri vritet në mes të shitjeve | Asnjë e humbur, asnjë e dyfishtë | `rrëzimi` |
| Databaza ndalet, ose disku i serverit mbushet | Arkat vazhdojnë pa server | `rrëzimi`, `situatat_test` |
| Një shitje e vetme e rrëzon serverin | Të tjerat kalojnë, ajo provohet më vonë | `situatat_test` |
| Serveri pa internet | Kuponët dalin «OFFLINE» dhe presin | `sef`, `Api` |
| 30 markete, 90 arka njëherësh | 200 shitje në sekondë, çdo kupon një herë te ATK-ja | `ngarkesa` |
| Disa veta e bëjnë të njëjtin veprim në të njëjtin çast (kthim, anulim, pagesë, faturë, mbyllje…) | Kryhet një herë; pa bllokime | `gara` |
| Klienti ose distributori fshihet ndërsa një arkë pa internet punon me të | Puna pranohet dhe ai kthehet në listë, që borxhi të shihet | `Api` |
| Shumë punëtorë mbi të njëjtin produkt | Asgjë nuk bllokohet, çdo shumë del | `Api` (240 veprime, 12 njëherësh) |
| Përditësimi nga 1.3.0 e tutje, me punë të padërguar në pajisje | Çdo rresht i njëjtë, çdo veprim arrin një herë, shporta dhe PIN-i mbeten | `kalimi` |
| Aplikacioni i vjetër me serverin e ri | Punon dhe dërgon çka priste | `kalimi`, provat e vetë versionit të vjetër |
| Rikthimi në server tjetër | Çdo rresht i njëjtë | `Api` |

### ATK-ja
| Situata | Çka ndodh | Prova |
|---|---|---|
| Hesht, bie, është e ngadaltë | «OFFLINE» pas 5 sekondash; të tjerët nuk presin | `sef`, `Api` |
| Përgjigjet me faqe interneti, bosh, ridrejtim, 429, 5xx | Nuk quhet kurrë e pranuar; provohet përsëri | `Api` (13 lloje përgjigjesh) |
| Përgjigjja ndalet në mes | Nuk pritet pa fund | `Api` |
| E refuzon | Nuk printohet, tregohet arsyeja; provohet vetë përsëri, gjithnjë e më rrallë | `sef`, `printeri`, `Api` |
| Cash me kupon fiskal | Shitja nuk mbyllet pa printim; me kartelë edhe në ekran, kur klienti pajtohet | `sef`, `printeri` |
| Kthehet pas një ndërprerjeje të gjatë | Radha e numrave ruhet, secili një herë | `Api`, `ngarkesa` |

### Printeri
| Situata | Çka ndodh | Prova |
|---|---|---|
| I fikur, i këputur, i ngrirë | Thuhet; shitja është e ruajtur | `situatat_test`, `v15`, `printeri` |
| Pa letër, kapaku i hapur, gabim | Pyetet para printimit dhe thuhet çka mungon | `situatat_test`, `printeri` |
| Kuponi nuk doli | Tjetri është ende origjinali, edhe nga një pajisje tjetër; pastaj vetëm kopje | `printeri`, `Api` |
| Pa internet dhe pa printer njëherësh | Të dyja ruhen | `printeri` |
| Printeri nuk tregon gjendjen e tij | Printon si më parë | `situatat_test` |

### Pajisja
| Situata | Çka ndodh | Prova |
|---|---|---|
| Rryma ndërpritet gjatë shitjes | Ose e tëra, ose asgjë | `core_test` |
| Ora kthehet mbrapa (bateria e kompjuterit) | Vazhdon koha e fundit e njohur, me njoftim | `situatat_test` |
| Disku plot | Thuhet qartë, asgjë përgjysmë | `situatat_test` |
| Databaza e prishur, çelësi i humbur | Vihet mënjanë, hapet me çelësin nga serveri | `vault_test` |
| Programi i hapur dy herë | I dyti nuk hapet | `situatat_test` |
| Memorie e pakët | Fatura lexohet nga serveri | `reader`, `read_test` |

### Njeriu
| Situata | Prova |
|---|---|
| Shifra të gabuara, zero, minus, shkronja, dhjetë herë më shumë | `errors`, `numbers_test`, `paraja`, `njerezit` |
| Klikimi i dyfishtë, i njëjti veprim nga dy pajisje | `errors`, `v16`, `Api` |
| Punëtori pa të drejtë, ose nga një market tjetër | `Api` (çdo pikë e serverit), `sulmi`, `gaps`, `roles` |
| Dy klikime shumë të shpejta mbi një buton që mbyll dritaren | `dritaret_test`, `majmuni` |
| Dritarja mbyllet para se serveri të përgjigjet | `dritaret_test`, `majmuni` |
| Klikime, fjalë dhe skanime të rastit nga secili rol, me rrjet të keq | `majmuni` |
| Telefon i vogël me shkronja të mëdha (deri 160%) | `majmuni`, `dritaret_test` |
| Skedarë të prishur ose të rremë | `import_test`, `skedaret_simulim_test`, `Api`, `sulmi` |

## 3. Rezultati i fundit, 1.9.0, 29 dhjetor 2026

| Prova | Rezultati |
|---|---|
| Serveri (`Api`) | 83 nga 83 |
| Aplikacioni pa ekran | 134, asnjë gabim |
| Me klikime, në kompjuter dhe në madhësi telefoni | 23 prova, të gjitha kaluan në të dyja madhësitë, përveç kamerës (telefon) dhe përditësimit (kompjuter) |
| Të drejtat (`drejtat`) | 26 përdorues, 91 faqe, 273 klikime: asnjë veprim që shihet por ndalohet |
| 40 ditë, 5 markete (`simulo`), me faturat, notat e kreditit dhe faturat e muajit, edhe mbi vitin e ri | 12.618 shitje, 51.975 shifra të krahasuara, 0 gabime |
| Sulmi | 41.191 kontrolle, 0 vrima |
| Përditësimi nga 1.8.0 dhe 1.6.0 (`kalimi`) | mbi 2.300 rreshta të njëjtë; çdo veprim i padërguar arriti një herë; 0 humbje |
| Aplikacioni 1.8.0 me serverin 1.9.0 | prova e plotë, rolet pa internet, gabimet njerëzore dhe kuponët fiskalë kaluan |
| Serveri i vrarë 3 herë dhe databaza e ndalur 2 herë gjatë shitjeve (`rrëzimi`) | 818 shitje, asnjë e humbur, asnjë e dyfishtë |
| 3 markete, 27 arka, 9 Wi-Fi të këqija (`gjithcka_test`) | 1.094 shitje, 249 shifra të krahasuara, asnjë gabim |
| Ngarkesa me kuponë (`ngarkesa`) | 3.080 kuponë, secili një herë; 194 shitje në sekondë pa gabim |
| Instaluesi i Windows-it, i instaluar dhe i klikuar në Windows (ndërtimi 52610865573) | në rregull |
| APK-ja, dhe prova e plotë në emulator Android (ndërtimi 52610868856) | në rregull |
| Paketa e serverit në Docker, dhe përditësimi në Windows (ndërtimi 52610862384) | në rregull |

Me 1.9.2, 30 dhjetor 2026:

| Prova | Rezultati |
|---|---|
| Testet e serverit dhe të aplikacionit | 87 dhe 137, të gjitha kaluan |
| Çdo provë me klikime, në kompjuter dhe telefon | kaluan; `full`, `errors`, `roles`, `supply`, `paraja`, `njerezit`, `bizneset`, `fatura` dhe `v16` edhe një herë pas ndryshimeve të fundit |
| `majmuni`: 5 role, 9 fara, rrjet i ngadaltë, i këputur, i heshtur, me përgjigje të humbura; 1360×850, 1024×600, 430×900, 360×640; shkronja deri 200% | 6.969 klikime, 0 probleme, 16 rregulla të databazës të sakta pas çdo fare |
| `gara`: të njëjtat veprime në të njëjtin çast, 4 fara | 22.398 shitje, 0 gabime, 0 bllokime |
| Rrjeti lokal: pajisje që hyjnë, dalin dhe fiken (`lan_simulim_test`), 16 fara | 4.231 veprime, 0 gabime |
| 40 ditë, 5 markete, mbi vitin e ri (`simulo`), pastaj shumat në ekran (`month`) | 12.250 shitje, 51.928 shifra, 0 gabime |
| Serveri i vrarë dhe databaza e ndalur (`rrëzimi`) | 1.162 shitje, asnjë e humbur, asnjë e dyfishtë |
| 3 markete, 27 arka, 9 Wi-Fi të këqija (`gjithcka_test`) | 1.693 shitje, 0 gabime |
| Ngarkesa me kuponë, i vjetri kundër të riut | rreth 190 shitje në sekondë te të dy; 3.080 kuponë, secili një herë |
| Sulmi | 41.191 kontrolle, 0 vrima |
| Përditësimi nga 1.9.1 (`kalimi`) | 2.320 rreshta të njëjtë, 0 gabime |
| Instaluesi i Windows-it (52735516904), APK-ja në emulator (52735519949), serveri në Docker dhe Windows (52739660565) | në rregull, të publikuar më 30 dhjetor |

Me 1.9.1, 30 dhjetor 2026:

| Prova | Rezultati |
|---|---|
| Testet e serverit | 86, të gjitha kaluan |
| `ushtrimi` dhe `sef`, në kompjuter dhe telefon; `roles`, `full`, `printeri`, `bizneset` në kompjuter; `errors` në telefon | të gjitha kaluan |
| Aplikacioni 1.9.0 me serverin 1.9.1: prova e plotë dhe kuponët fiskalë | kaluan |
| Përditësimi nga 1.9.0 (`kalimi`) | 2.320 rreshta të njëjtë, 0 gabime |
| Sulmi | 41.191 kontrolle, 0 vrima |
| Çdo rol, çdo faqe (`drejtat`) | 26 përdorues, 91 faqe, 273 klikime, pa probleme |
| Testet e aplikacionit | kaluan; `lan_keq_test` binte herë pas here nga një gabim i vetë provës, që u ndreq me 1.9.2 |
| Instaluesi i Windows-it (52635135853), APK-ja në emulator (52635138815), serveri në Docker dhe Windows (52637422827) | në rregull, të publikuar |

Nga 1.8.0:

| Prova | Rezultati |
|---|---|
| Aplikacionet 1.3.0, 1.4.0, 1.4.1, 1.5.0 dhe 1.6.0 me serverin 1.8.0 | secili kaloi provën e plotë, rolet pa internet dhe gabimet njerëzore; kuponi fiskal kërkon aplikacionin e ri |
| Përditësimi nga secili prej tyre (`kalimi`) | mbi 2.300 rreshta të njëjtë, 11 veprime të padërguara arritën secili një herë; 0 humbje |

Gabimet që u gjetën dhe u rregulluan gjatë këtyre provave janë te historia e kodit (commit-et e 29 dhjetorit).

## 4. Çka nuk është provuar

- ATK-ja e vërtetë, dhe ngarkimi i librave te EDI i vërtetë.
- Printer termik, skaner, peshore dhe kamerë e vërtetë.
- Telefon i vërtetë: provat bëhen në madhësi telefoni, në kompjuter.
- iPhone: nuk ka instalues.
- Disku plot i serverit me 1.9.x (kaloi te 1.8.0).
- Klikimet e rastit si Super Admin (faqet e tij i provojnë `admin` dhe `secure`).
- Printer A4 i vërtetë, dhe dërgimi i PDF-së me WhatsApp ose Viber nga një telefon i vërtetë.
- Përditësimi nga 1.6.0 brenda programit me instaluesin e vërtetë të 1.8.0: provohet kur të publikohet.

## 5. Si niset gjithçka

```bash
cd backend && mvn test
```

```bash
cd app && flutter analyze && flutter test
```

Provat me klikime, sulmi dhe simulimet: «Zhvillimi» te [README](../README.md).
