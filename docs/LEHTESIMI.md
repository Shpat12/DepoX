# Përdorimi më i lehtë, versioni 1.6.0

**Gjendja, 26 dhjetor 2026: e ndërtuar.** Skicat janë nga plani; pamja e vërtetë ka ndryshime të vogla.

Qëllimi: më pak kërkim dhe më pak klikime. Asnjë numër dhe asnjë faqe nuk hiqet nga programi.

Skicat më poshtë janë vizatime me të dhëna shembull. Butoni ☰, dalja, njoftimet e verdha dhe butonat poshtë në telefon mbetën, edhe pse nuk shihen te të gjitha.

## 1. «Kërkon vëmendje» te kryefaqja

![Kryefaqja, para dhe pas](skica/kryefaqja.png)

- Një listë sipër numrave, me një rresht për secilën punë dhe butonin ngjitur. Kur s'ka asgjë, lista nuk shfaqet.
- Edhe kur mbarojnë 100 produkte, del një rresht me numrin, jo 100 rreshta.

| Rreshti | Kur del | Butoni | E drejta |
|---|---|---|---|
| Produkte afër fundit | stoku nën minimum dhe ende i paporositur | Porosit | `stock.view`; butoni me `supply.manage` |
| Afër skadencës | sipas ditëve te Cilësimet | Shiko | `stock.view` |
| Borxh me vonesë te distributori | afati ka kaluar | Paguaj | `supply.pay` |

- Panelet «Afër përfundimit» dhe «Afër skadencës» zëvendësohen nga kjo listë. Lista e plotë mbetet te Stoku.
- «Shitjet gjithsej» kalon te Raportet, që gjashtë numrat të rrinë në një rresht.
- Mbeten: Sot, Dje, Ky muaj, Në arka, dy borxhet, grafiku, më të shiturat, pikat, arkat e hapura, diferencat, aktivitetet.

## 2. Porosia e gatshme

![Kutia dhe porosia në telefon](skica/porosia.png)

- **Porosit → Ruaj dhe dërgo**: dy klikime. Sot janë pesë.
- Sasitë i propozon programi nga shitjet e 28 ditëve, si te «Çfarë duhet porositur». Përdoruesi i ndryshon para se t'i ruajë.
- Kur produktet janë nga disa distributorë, del një porosi për secilin. Produktet pa distributor kërkojnë që ai të zgjidhet.
- Në telefon hapet dritarja e ndarjes (WhatsApp, Viber…); në kompjuter teksti kopjohet.
- «Vetëm ruaj» për atë që dërgon më vonë.
- Programi nuk e di nëse mesazhi u dërgua vërtet, prandaj shkruan «Porosia u ruajt», jo «U dërgua».
- Kur ka disa pika dhe është zgjedhur «Të gjitha pikat», së pari zgjidhet pika.
- Skeda «Çfarë duhet porositur» te Furnizimi mbetet.

## 3. Kutia «Kërko ose pyet»

![Kutia nga cilado faqe](skica/kutia.png)

**Ku:** lart në mes, te shiriti me emrin e marketit, në çdo faqe. Në telefon është lupë që hapet në tërë ekranin.

![Lupa te Arka](skica/arka.png)

**Te Arka është vetëm lupë**, edhe në kompjuter. Fusha e skanimit e mban fokusin; pas mbylljes së kutisë fokusi kthehet aty. Skaneri nuk guxon të shkruajë kurrë te kutia pa e hapur njeriu.

**Çka gjen:**

- **Produktin**, me emër ose barkod: çmimi, stoku dhe butonat *Ndrysho çmimin*, *Korrigjo stokun*, *Porosit*.
- **Klientin dhe distributorin**: borxhi dhe hapja e kartelës.
- **Faqen**: «cilësimet», «punëtorët».
- **Nga kush u ble së fundi produkti dhe me sa**, vetëm për kë sheh blerjen.
- **Veprimin:** «prano mall», «porosi e re», «produkt i ri», «shpenzim», «klient i ri», «distributor i ri», «inventar» e hapin dritaren drejt.
- **Shitjen me numër:** «#1234», për kthime.
- **Barkodin e panjohur:** ofron ta krijojë produktin me atë barkod.
- **Kur është bosh:** kërkimet e fundit të përdoruesit dhe disa shembuj.
- **Gabimet e shkrimit falen:** «koka kola», «kafja», «qumsht».
- **Pyetjen e njohur**, me fjalë të ndryshme, me ose pa «ë» dhe «ç»:

| Pyetja | Burimi | E drejta |
|---|---|---|
| Sa shita sot, dje, këtë javë, këtë muaj | `/reports/sales` | `reports.view` |
| Sa fitova sot, dje, këtë muaj | `/reports/sales` | `reports.view` dhe `products.cost` |
| Cilat shiten më shumë | `/reports/sales` | `reports.view` |
| Sa para ka në arkë | `/dashboard` | `shifts.manage` |
| Çka po mbaron | `/dashboard` | `stock.view` |
| Çka skadon | `/dashboard` | `stock.view` |
| Kush më ka borxh | `/customers` | `customers.manage` |
| Sa u kam borxh distributorëve | `/supply/suppliers` | `supply.manage` ose `supply.pay` |
| Kush shiti më shumë | `/reports/sales` | `reports.view` |
| A ka mungesa në arkë | `/dashboard` | `shifts.manage` |
| Sa shpenzova | `/expenses` | `expenses.manage` |
| Çka nuk shitet | `/reports/dead-stock` | `reports.view` |

Kohët: sot, dje, pardje, kjo javë, java e kaluar, ky muaj, muaji i kaluar, ky vit, viti i kaluar. Arkëtari pyet vetëm për shitjet e veta.

**Rregullat:**

- **Pa AI.** Pyetjet i njeh programi me rregulla, në pajisje. Shuma vjen nga serveri, si te faqja përkatëse, prandaj del e njëjta.
- Kur pyetja nuk njihet, kutia e thotë dhe tregon pyetjet që i di. Nuk hamendëson.
- Kush nuk e ka të drejtën, nuk e sheh as pyetjen, as butonin. Kontrollin e vërtetë e bën serveri.
- Pa internet përgjigjet nga të dhënat e ruajtura në pajisje dhe tregon nga cila kohë janë.
- **Kutia nuk ndryshon asgjë nga teksti.** Për çmimin ose stokun hap dritaren, dhe njeriu e konfirmon.
- Ctrl + K e hap nga tastiera, përveç kur është hapur një dritare tjetër.
- AI mbetet mundësi për më vonë, vetëm për pyetjet e panjohura. Do internet, paguhet dhe pyetja del jashtë serverit, prandaj kërkon vendim të veçantë.

## 4. Menyja e ndarë

![Menyja, para dhe pas](skica/menyja.png)

- **Lart:** Kryefaqja, Arka
- **Shitja:** Shitjet, Mbyllja e arkës, Klientët
- **Malli:** Produktet, Stoku, Furnizimi
- **Paratë:** Financat, Raportet
- **Më shumë** (në fund, mbyllet e hapet): Punëtorët, Historia, Cilësimet

Rregullat:

- «Më shumë» rri i hapur kur faqja e hapur është brenda tij, edhe kur aty çon një njoftim.
- Kur përdoruesi sheh vetëm njërën nga të tria, ajo del drejtpërdrejt, pa «Më shumë».
- Grupi pa asnjë faqe të lejuar nuk e shfaq titullin.
- Butonat poshtë në telefon nuk ndryshojnë.

## 5. Butonat te pagesa me kartelë

Terminali i bankës nuk është i lidhur me programin: punëtori e shkruan shumën atje dhe pastaj e konfirmon te arka. Ndryshojnë vetëm emrat e butonave, që ai të shtypë atë që sheh te pajisja.

| Tani | Do të jetë | Çka bën |
|---|---|---|
| Anulo | **Pagesa nuk u bë** | Dritarja mbyllet, asgjë nuk regjistrohet, shporta mbetet |
| Përfundo | **U pagua** | Shitja regjistrohet, pa faturë |
| Përfundo + fatura | **U pagua + fatura** | Shitja regjistrohet dhe fatura printohet |

- Teksti te dritarja: «Çka tregoi pajisja e bankës?», me shumën sipër.
- Enter mbetet «U pagua + fatura», si tani.
- Vetëm te kartela; dritaret e cash-it dhe borxhit nuk ndryshojnë.

## Si ndërtohet

| Hapi | Skedarët |
|---|---|
| 1. Serveri: produktet e porositura nuk dalin më «afër fundit» si të paporositura; numri i plotë, jo vetëm 50 të parët | `finance/ReportController.java` (`/dashboard`, `/alerts`), `ApiTest.java` |
| 2. Menyja | `app/lib/shell.dart` |
| 3. Kryefaqja | `app/lib/pages/dashboard.dart`, `reports.dart` |
| 4. Porosia e gatshme | `app/lib/pages/supply.dart` |
| 5. Kutia: njohja e pyetjeve veç nga pamja, që të provohet vetëm | `app/lib/core/ask.dart` dhe `app/lib/pages/ask.dart` (të rinj), `shell.dart` |
| 6. Butonat te kartela | `app/lib/pages/pos.dart` (`card`), `app/lib/ui.dart` (`FormBox`: emri i butonit «Anulo») |
| 7. Harta, README, versioni 1.6.0 | `docs/HARTA.md`, `README.md`, `app/pubspec.yaml` |

Përfshin edhe 1.5.1 (arsyeja e lirë te stoku), që nuk u publikua veç. Kërkon serverin e ri (niveli 7), prandaj përditësimi është një: **serveri i pari, pastaj aplikacionet.**

## Si provohet

- Çdo rol, në kompjuter dhe telefon: çka sheh te menyja, te lista dhe te kutia. Arkëtari nuk guxon të shohë fitimin, borxhet ose porosinë.
- Skaneri te Arka: skanim para, gjatë dhe pas hapjes së kutisë; shitja nuk humb asnjë kod.
- Çdo pyetje me disa shkrime dhe gabime; shuma krahasohet me faqen përkatëse.
- Porosia: klikimi i dyfishtë, sasi zero dhe negative, disa distributorë, pa distributor, pa internet, disa pika.
- Porosia e ruajtur e heq rreshtin «afër fundit»; anulimi e kthen.
- Kartela: «Pagesa nuk u bë» e lë shportën të paprekur dhe nuk shënon shitje; pastaj e njëjta shportë paguhet me cash.
- Menyja në ekran të ulët (1366×680) dhe me «Më shumë» të hapur.
- Të gjitha provat e tjera si zakonisht: serveri, klikimet, sulmi, aplikacioni i vjetër me serverin e ri.
