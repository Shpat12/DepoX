# Fatura tatimore për biznese

**Gjendja, 29 dhjetor 2026: vetëm plan. Asgjë nuk është ndërtuar.** Pronari kërkoi të bëhet vetëm plani; ndërtimi nis kur ta thotë ai. Pamjet: [fatura](skica/fatura-tatimore.png), [hapat](skica/fatura-hapat.png), [biznesi i ri në arkë](skica/fatura-biznes-i-ri.png).

## Çka thotë ligji
| Burimi | Rregulli |
|---|---|
| Ligji 05/L-037 për TVSH-në, neni 45 | Përmbajtja kur blerësi është në TVSH: data, numri rendor, NUI dhe numri i TVSH-së i të dyve, emri dhe adresa e të dyve, malli dhe sasia, data e furnizimit kur ndryshon, çmimi i njësisë pa TVSH, zbritja, baza dhe TVSH-ja për secilën normë, neni i ligjit për mallin e liruar |
| Neni 46 | Kur blerësi nuk është në TVSH: të njëjtat kryesore, pa numrin e tij të TVSH-së |
| Neni 44.4 | Lëshohet deri më 15 të muajit tjetër |
| Neni 44.2 | Një faturë përmbledhëse për disa furnizime të së njëjtës periudhë lejohet |
| Neni 47; UA 03/2015, neni 34 | Kthimi: «Faturë korrigjuese, notë krediti», me numrin e faturës së parë, arsyen dhe vlerat negative; te Libri i Shitjes me minus |
| ATK, pyetjet e shpeshta; UA 01/2026 | Mes bizneseve lëshohet faturë tatimore, pa marrë parasysh mënyrën e pagesës, dhe jo kupon fiskal |
| Ligji 08/L-257, neni 6.9 | Transaksioni mbi 300 € mes bizneseve paguhet vetëm me bankë ose elektronikisht. Gjoba: neni për regjistrimet, 150 € deri 2.000 € sipas qarkullimit |
| Udhëzuesi i Librit të Shitjes | Emri dhe NUI i blerësit janë të detyrueshme; numri i TVSH-së jo |

Ndryshimi i vetëm i ligjit të TVSH-së te Gazeta Zyrtare është 08/L-276 (27.12.2024), për bazën e akteve nënligjore. UA 06/2016 dhe 01/2018 janë skanime; aty nuk u gjet asgjë për faturat.

## Si do të bëhet
1. **Bizneset kanë vendin e tyre** (kërkesë e pronarit): te «Klientët» shtohet skeda «Bizneset», veç nga personat me borxh. Aty krijohen, ndryshohen dhe fshihen, me emrin, NUI-n, numrin e TVSH-së, adresën, telefonin dhe limitin. NUI dhe numri i TVSH-së kontrollohen para ruajtjes.
2. **Cilësimet:** banka dhe llogaria e biznesit, për faturat me transfer.
3. **Arka:** «Faturë për biznes»: blerësi, pastaj cash (deri 300 €), kartelë, ose transfer më vonë (borxh me afat). Për këtë shitje nuk lëshohet kupon fiskal, dhe serveri e pranon pa të.
   - **Biznes i ri po aty** (kërkesë e pronarit): «+ Biznes i ri» brenda së njëjtës dritare, me emrin, NUI-n, numrin e TVSH-së dhe adresën. Butoni është gjithmonë te lista e blerësve, edhe kur kërkimi nuk gjen asgjë; çka u shkrua te kërkimi kalon vetë te emri ose te NUI. Punëtori nuk del nga arka dhe shporta e skanuar nuk preket. Biznesi i ri shihet menjëherë edhe te «Bizneset».
   - Mjafton e drejta për të shitur; e drejta «Menaxhon klientët» nuk duhet. Punëtori shton biznes ose plotëson fushat bosh, por nuk ndryshon ato që janë shkruar.
   - I njëjti NUI nuk krijohet dy herë: hapet biznesi që ekziston.
   - Biznesi i shtuar nga punëtori ka limit borxhi 0, prandaj paguan tani; «Transfer, më vonë» e hap pronari te «Klientët». Kush i menaxhon klientët, e krijon pa këtë kufizim.
   - Punon edhe pa internet: biznesi dhe shitja ruhen në pajisje dhe dërgohen bashkë.
4. **Numri:** nga serveri, rendor për gjithë biznesin, pa vrima. Pa internet shitja ruhet, dhe fatura del kur kthehet lidhja (afati ligjor e lejon).
5. **Fatura:** A4 dhe PDF; ruhet siç u lëshua, që ndryshimi i mëvonshëm i klientit ose i produktit të mos e prekë.
6. **Kthimi dhe anulimi:** notë krediti me numër të vetin.
7. **EDI:** faturat dalin nga qarkullimi ditor dhe shkruhen në rreshta të vetë, me emrin, NUI-n dhe numrin e TVSH-së.
8. **Biznesi jo në TVSH:** e njëjta fletë me titullin «Faturë», pa TVSH, me shënimin se shitësi nuk është i regjistruar.

## U gjet gjatë leximit: ligji 08/L-257, neni 6
- **6.9:** edhe pagesa e distributorit mbi 300 € nuk guxon të bëhet me cash. Programi sot e lejon «Cash nga arka» për çdo shumë.
- **6.13:** paga i paguhet punëtorit përmes bankës. Programi sot e lejon rrogën dhe paradhënien me cash.

Propozohet paralajmërim te të dyja.

## Për kontabilistin
A shënohen kthimet e faturave me minus në të njëjtën kolonë; cili nen shkruhet për produktet me 0%; a mjafton numri «2026-00012».

## Ndërtimi, me radhë
| Hapi | Çka | Ku |
|---|---|---|
| 1 | Databaza V12: NUI, TVSH dhe adresa te klienti; banka te biznesi; tabela `invoices`, që vetëm shtohet dhe nuk ndryshohet | `db/migration` |
| 2 | Serveri: lëshimi bashkë me shitjen, numri pa vrima, nota e kreditit te kthimi dhe anulimi, biznesi i ri nga arka | `pos/` |
| 3 | Libri i Shitjes për EDI: faturat veç nga qarkullimi ditor, me të njëjtën shumë gjithsej | `finance/Edi.java` |
| 4 | Aplikacioni: klienti, cilësimet, dritarja në arkë, «Shitjet», fleta A4 dhe PDF, printeri A4 | `app/lib/pages`, `core` |
| 5 | Paralajmërimet: distributori mbi 300 € me cash, rroga me cash | `supply.dart`, `hours.dart` |
| 6 | Provat: çdo rol, gabimet njerëzore, pa internet, kthimi, EDI, përditësimi nga 1.8.0 pa humbje, sulmi | si te [PROVAT.md](PROVAT.md) |

Versioni do të jetë 1.9.0 dhe kërkon që serveri të përditësohet i pari. Brenda hyn edhe 1.8.1 (kuponi me cash gjithmonë në letër). Aplikacionet e vjetra vazhdojnë të punojnë, pa faturën tatimore.

## Raste që duhen vendosur
| Rasti | Propozimi |
|---|---|
| Biznesi e kërkon faturën pas shitjes | «Lësho faturë tatimore» te «Shitjet», deri më 15 të muajit tjetër |
| Shitja ka marrë tashmë kupon fiskal | Nuk lëshohet edhe faturë: bëhet kthimi dhe shitet përsëri me faturë |
| Biznesi kthen mall mbi 300 € | Paratë kthehen në kartelë ose zbriten nga borxhi, jo me cash |
| Klienti ndryshon emrin ose adresën më vonë | Faturat e lëshuara mbeten siç ishin |

## Çka mund të shtohet (pa u vendosur)
| | Çka | Pse |
|---|---|---|
| 1 | **Fatura përmbledhëse mujore** (neni 44.2): mallrat e marra gjatë muajit në një faturë | Kafeneja që merr mall çdo ditë do një faturë, jo tridhjetë |
| 2 | **Faturat e papaguara:** cilat presin, afati, sa ditë vonesë, dhe kujtesa me WhatsApp ose Viber | Paratë nuk harrohen; kujtesa e borxhit ekziston tashmë |
| 3 | **Dërgimi i faturës si PDF** me WhatsApp ose email | Kontabilisti i blerësit e do në telefon ose kompjuter |
| 4 | **Kartela e biznesit:** të gjitha faturat, sa ka blerë, sa ka borxh | Shihet cili biznes vlen më shumë |
| 5 | **Përsërite blerjen e fundit** në arkë | Bizneset shpesh marrin të njëjtin mall |
| 6 | **Profatura:** çmimi para blerjes, kthehet në faturë me një klikim | Disa biznese e kërkojnë para pagesës |
| 7 | Zbritje e dakorduar për një biznes, p.sh. 5% | Vetëm nëse marketi ua jep |

Propozimi: 1, 2 dhe 3 bashkë me faturën; 4 është pothuajse falas, sepse vendi i bizneseve bëhet gjithsesi; 5, 6 dhe 7 më vonë, kur ta kërkojë një market. Dërgimi elektronik i faturës lejohet kur blerësi pajtohet (neni 50); a duhet nënshkrim elektronik, e thotë kontabilisti ose ATK-ja.
