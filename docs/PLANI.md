# Vendimet dhe plani

## Pse këto teknologji

Propozimi i dokumentit fillestar u mbajt: React + TypeScript, Spring Boot, PostgreSQL, PWA. Arsyet:

- **PWA në vend të programeve të veçanta.** Një kod për Windows, Linux, macOS, Android dhe iOS. Instalohet si program, hapet pa internet dhe përditësohet vetë.
- **SQL i drejtpërdrejtë, jo ORM.** Raportet, stoku dhe arka janë llogaritje; në SQL janë më të shkurtra dhe më të lehta për t'u kontrolluar.
- **Sesione në server, jo JWT.** Kur pronari e çaktivizon një punëtor, ai del menjëherë.

## Rregullat që mbrojnë të dhënat

1. **Ndarja e marketeve** bëhet nga vetë databaza (Row Level Security dhe çelësa të huaj me `business_id`), jo vetëm nga kodi. Një gabim në kod nuk i tregon një marketi të dhënat e tjetrit.
2. **Pa regjistrim të dyfishtë.** Çdo shitje merr id në pajisje; ridërgimi e gjen dhe nuk e shton përsëri.
3. **Shitja pa internet nuk refuzohet** për çmim të vjetër, turn të mbyllur apo stok zero: ajo ka ndodhur. Pranohet dhe shënohet në histori.
4. **Stoku mund të shkojë nën zero.** Minusi tregon se mungon një pranim ose duhet inventar.
5. **Numërim i verbër.** Arkëtari nuk e sheh shumën e pritur para se t'i numërojë paratë.
6. **Anulim** vetëm derisa arka është e hapur; më vonë bëhet **kthim**, sepse paratë dalin nga arka e sotme.
7. **Kosto ruhet në çastin e shitjes** (mesatare e ponderuar), prandaj fitimi i kaluar nuk ndryshon kur ndryshon çmimi i blerjes.
8. **Fitimi llogaritet pa TVSH.** Çmimet e blerjes dhe shitjes shënohen me TVSH.
9. **Askush nuk jep privilegje që s'i ka vetë**, dhe nuk e ndryshon llogarinë e vet.
10. Historia e aktiviteteve, lëvizjet e stokut dhe borxhet janë **vetëm-shtim**: aplikacioni nuk ka të drejtë t'i ndryshojë.

## Çfarë u shtua mbi idenë fillestare

Fletorja e borxheve të klientëve me limit · skadencat · sugjerimet për porosi sipas shitjes · barkodet e peshores · skanimi me kamerë · shporta në pritje · pagesa e ndarë · importi CSV · etiketat e rafteve · transferet mes pikave · malli që nuk lëviz · orët më të ngarkuara · disa arka për pikë · foto e faturës · abonimet me periudhë tolerance (7 ditë, pastaj vetëm-lexim).

## Kufizimet e tanishme

- **Kuponi nuk është fiskal.** Shkruhet edhe në kupon. Shihni hapin 1 më poshtë.
- Pa internet punojnë hapja e arkës dhe shitja. Kthimet, anulimet, mbyllja e arkës, stoku dhe raportet duan internet.
- Në iPhone, të dhënat lokale janë më të sigurta kur aplikacioni është shtuar në ekranin kryesor; në Safari të zakonshëm sistemi mund t'i fshijë pas disa javësh pa përdorim.
- Çmimi i një produkti është i njëjtë në të gjitha pikat e një pronari.
- Terminali i kartelave nuk është i lidhur: arkëtari e konfirmon pagesën me dorë.
- Ndërfaqja është vetëm në shqip dhe monedha është euro.

## Hapat e ardhshëm, sipas rëndësisë

1. **Fiskalizimi**, sipas shtetit ku do të shitet produkti. Duhet vendosur para klientit të parë: ndikon te kuponi, numërimi dhe anulimet, dhe rregullat duhen konfirmuar me autoritetin tatimor ose një kontabilist.
2. **Serveri në cloud**: VPS në BE, domen, kopje rezervë jashtë serverit, monitorim.
3. **Pajisjet e arkës**: printer termik ESC/POS, hapja e sirtarit, terminali i bankës. Këtu duhet një program i vogël desktopi (Tauri) mbi të njëjtin frontend.
4. Aplikacionet në App Store / Google Play (Capacitor) dhe njoftimet push për stok, skadencë dhe diferenca.
5. PIN i shpejtë për ndërrimin e arkëtarëve, verifikim me dy hapa për pronarin.
6. Oferta («2 për 1», çmim me orar), çmime të ndryshme sipas pikës, karta e besnikërisë.
7. Leximi automatik i faturës së furnizimit nga fotoja, eksport për kontabilistin, gjuhë të tjera.
