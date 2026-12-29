# Vendimet dhe plani

## Pse këto teknologji

- **Aplikacion i instaluar me Flutter, jo faqe në shfletues.** Një kod për Windows, Linux, Android dhe iPhone (macOS më vonë), me qasje te printeri, kamera dhe databaza lokale.
- **SQLite në pajisje.** Shitja dhe pastrimi i shportës shkruhen në një transaksion: ndërprerja e rrymës nuk e humb dhe nuk e dyfishon.
- **I njëjti server, lokal ose me qira.** Ndryshon vetëm adresa te `.env`. Në rrjet lokal serveri krijon certifikatë të vetën, të cilën përdoruesi e konfirmon një herë.
- **SQL i drejtpërdrejtë, jo ORM.** Raportet, stoku dhe arka janë llogaritje; në SQL janë më të shkurtra dhe më të lehta për t'u kontrolluar.
- **Sesione në server, jo JWT.** Kur pronari e çaktivizon një punëtor, ai del menjëherë.

## Rregullat që mbrojnë të dhënat

1. **Ndarja e marketeve** bëhet nga vetë databaza (Row Level Security dhe çelësa të huaj me `business_id`), jo vetëm nga kodi. Një gabim në kod nuk i tregon një marketi të dhënat e tjetrit.
2. **Pa regjistrim të dyfishtë.** Çdo shitje merr id në pajisje; ridërgimi e gjen dhe nuk e shton përsëri.
3. **Shitja pa internet nuk refuzohet** për çmim të vjetër, turn të mbyllur apo stok zero: ajo ka ndodhur. Pranohet dhe shënohet në histori.
4. **Stoku mund të shkojë nën zero.** Minusi tregon se mungon një pranim ose duhet inventar. Arka e paralajmëron arkëtarin; pronari mund ta ndalë ose ta lejojë pa pyetur.
5. **Numërim i verbër.** Arkëtari nuk e sheh shumën e pritur para se t'i numërojë paratë.
6. **Anulim** vetëm derisa arka është e hapur; më vonë bëhet **kthim**, sepse paratë dalin nga arka e sotme.
7. **Kosto ruhet në çastin e shitjes** (mesatare e ponderuar), prandaj fitimi i kaluar nuk ndryshon kur ndryshon çmimi i blerjes.
8. **Fitimi llogaritet pa TVSH.** Çmimet e blerjes dhe shitjes shënohen me TVSH.
9. **Askush nuk jep privilegje që s'i ka vetë**, dhe nuk e ndryshon llogarinë e vet.
10. Historia e aktiviteteve, lëvizjet e stokut dhe borxhet janë **vetëm-shtim**: aplikacioni nuk ka të drejtë t'i ndryshojë.
11. **Programi lidhet me databazën pa të drejta administratori**, dhe databaza nuk shihet nga interneti.
12. **Gabimet në kyçje bllokojnë adresën që sulmon**, jo pronarin: përndryshe kushdo do ta nxirrte jashtë me qëllim.
13. **Fatura e lëshuar nuk ndryshon kurrë**: përmbajtja ngrihet, numrat nuk kanë vrima, dhe korrigjimi bëhet me notë krediti ([FATURA-TATIMORE.md](FATURA-TATIMORE.md)).

## Çfarë u shtua mbi idenë fillestare

Fletorja e borxheve të klientëve me limit · skadencat · sugjerimet për porosi sipas shitjes · barkodet e peshores · skanimi me kamerë · shporta në pritje · pagesa e ndarë · importi nga çdo tabelë (Excel, CSV, DBF…) · etiketat e rafteve · transferet mes pikave · malli që nuk lëviz · orët më të ngarkuara · disa arka për pikë · foto e faturës · abonimet me periudhë tolerance (7 ditë, pastaj vetëm-lexim) · kyçja e ekranit me PIN · njoftimi për stokun nga çdo faqe · puna pa internet edhe jashtë arkës · pajisjet punojnë bashkë pa server · leximi i faturës nga PDF dhe foto · PIN për secilin punëtor · kyçja me dy hapa · raporti i vitit me krahasim · skedari Excel për kontabilistin.

## Kufizimet e tanishme

- **Kuponi fiskal nuk është provuar me shërbimin e ATK-së** dhe programi nuk është i certifikuar. Derisa të ndizet gjendja e vërtetë, në kupon shkruhet se nuk është fiskal.
- Në Linux dhe telefon çelësi i databazës lokale ruhet në një skedar të përdoruesit; vetëm në Windows e mbyll sistemi.
- Kopja e një marketi nuk ka fotot e faturave dhe fjalëkalimet.
- Importi nuk është provuar me eksporte të vërteta nga programe të tjera.
- Punëtorët, cilësimet, kategoritë dhe fshirjet duan serverin.
- Çmimi i një produkti është i njëjtë në të gjitha pikat e një pronari.
- Terminali i kartelave nuk është i lidhur: arkëtari e konfirmon pagesën me dorë.
- Ndërfaqja është vetëm në shqip dhe monedha është euro.

## Hapat e ardhshëm, sipas rëndësisë

1. **Certifikimi te ATK-ja (Kosovë)**, me krahasimin e kërkesave te [FISKALIZIMI.md](FISKALIZIMI.md). Që nga 1.7.0 kodi i ndjek kërkesat në fuqi; duhen kompania, prova me shërbimin e ATK-së, dokumentet e aplikimit dhe konfirmimi i formatit të nënshkrimit (tani DER).
2. **Prova me pajisje të vërteta**: printer termik, sirtar, skaner dhe peshore në kompjuterin e një marketi.
3. **Llogaritë e dyqaneve**: Apple Developer dhe Google Play, çelësi i Android-it, certifikata e Windows-it.
4. Zgjedhja e depos me qira për kopjet, njoftimi me email kur një kopje dështon, kontrolli i sigurisë nga një ekspert i pavarur; lidhja me terminalin e bankës ([KARTELA.md](KARTELA.md), pret dokumentacionin nga banka); njoftimet push për stok, skadencë dhe diferenca.
5. Idetë e pranuara më 28 dhjetor 2026 ([IDETE.md](IDETE.md)): paratë e javës, kthimi te distributori, numërimi i përditshëm, borxhet dhe të tjera.
6. Pakoja dhe copa ([PAKOT.md](PAKOT.md)). Më vonë: çmime të ndryshme sipas pikës, karta e besnikërisë.
7. Gjuhë të tjera. Leximi i faturave është ndërtuar ([FATURAT.md](FATURAT.md)), por pret provën me fatura të vërteta.
8. Klienti e mban sistemin në serverin e vet; aplikacioni për macOS.
9. **Prova me pajisje të vërteta në Wi-Fi** e punës pa server ([RRJETI-LOKAL.md](RRJETI-LOKAL.md)).
