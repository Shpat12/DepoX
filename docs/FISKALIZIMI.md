# Certifikimi te ATK-ja (SEF): çka kërkohet dhe ku jemi

**Gjendja, 28 dhjetor 2026: krahasim me dokumentet në fuqi. Asgjë nuk është ndryshuar në kod.** Programi nuk është i certifikuar dhe nuk lëshon kupon të vlefshëm.

Burimet: Udhëzimi Administrativ 01/2026 (UA); «Kërkesat specifike, teknike dhe funksionale» nr. 01-06-1967 të 29.05.2026 (KT, shqip) me ndryshim-plotësimin e 22.06.2026; kushtet dhe procedurat e 03.07.2026 (KP); udhëzuesi i testimit i 04.06.2026. KT e qershorit 2025 (anglisht dhe shqip) **nuk vlen më**. KT u referohet edhe «Specifikave të implementimit të SEF»: udhëzuesi i testimit dërgon te GitHub-i `fiskalizimi`.

## Çka nuk kërkohet më (ishte te teksti i 2025-ës)

Moduli i auditimit me çelës fizik; fjalëkalimi me 12 shenja; UUID, MAC dhe numri serik; alarmi dhe njoftimi te ATK-ja për ndërhyrje; numri unik i gjatë me datë; puna në çdo lloj pajisjeje (mjafton një).

## E kemi

- Kuponi i nënshkruar me çelësin e arkës, QR, protokolli sipas shembullit të ATK-së; NUIKF deri 16 shenja (KT 26.10).
- Ruajtja pa lidhje dhe dërgimi i vetvetishëm (KT 25.6, 26.4).
- Normat A, C, D, E; çmimi me katër shifra në kuponin digjital (KT 25.4, 25.12).
- Kthimi, ndërrimi (kthim dhe shitje e re) dhe anulimi me referencë (KT 25.9–11).
- Shitjet nuk fshihen, historia vetëm-shtim (KT 25.5). Letër 58 dhe 80 mm (KT 26.13).

## Mungon ose ndryshon

| # | Kërkesa | Tani |
|---|---|---|
| 1 | Kuponi si shtojca F: tatimpaguesi, njësia, vendi, NUI, nr. i TVSH-së, punëtori me numrin e tij, shkronja e TVSH-së te artikulli, totali pa TVSH, numri i artikujve, numri rendor dhe ditor, nr. i SEF-it (njësia–NUI–PosId), NUIKF, logoja RKS, «e-kupon» (KT 25.18) | Vetëm një pjesë |
| 2 | Kuponi i kthimit dhe i anulimit i printuar, me kuponin e parë dhe arsyen | Dërgohet, por nuk printohet kështu |
| 3 | Të dhënat shkojnë te ATK-ja para printimit; gabimi i shfaqet përdoruesit (KT 26.5) | Dërgohet pas printimit, deri 15 s |
| 4 | «OFFLINE» në kupon, njoftim në ekran, radha e numrave (KT 26.12) | Nuk shkruhet |
| 5 | «KOPJE E KUPONIT» dhe pamja në ekran me QR (KT 25.18) | Mungojnë |
| 6 | I njëjti artikull në një rresht (KT 25.18) | Bashkohet vetëm me çmim të njëjtë; artikujt me peshë duhen kontrolluar |
| 7 | Regjistrimi i kuponave nga blloku i letrës kur pajisja prishet (KT 25.16, UA 45) | Mungon |
| 8 | Regjistri i veprimeve: hyrjet, shitjet, anulimet, ndryshimet; i enkriptuar dhe me kontroll integriteti (KT 25.5.3) | Pjesërisht |
| 9 | Eksporti i regjistrave dhe i kuponave të padërguar, CSV ose PDF, me kërkesë të ATK-së (KT 26.7, plotësimi neni 3) | Mungon |
| 10 | Asnjë shitje pa kupon | Arka e paregjistruar vetëm paralajmëron |
| 11 | Shumëgjuhësia sipas ligjit për gjuhët zyrtare (KT 25.14): shqip dhe serbisht | Vetëm shqip |
| 12 | Njësitë matëse sipas listës (KT, fundi) | Duhen krahasuar |
| 13 | Kodi i SEF-it dhe NUI i zhvilluesit në program (KT 26.15) | Vendi ekziston vetëm për kodin e aplikacionit |
| 14 | Kodi burimor i mbrojtur (KT 26.8) | Repoja është publike |
| 15 | Numri i njësisë nga regjistri, p.sh. 5130484 (KT 25.18, shtojca F) | Pranohet vetëm 1 deri në 99, dhe numri i kuponit ndërtohet mbi këtë kufi (`Fiscal.number`): duhet formulë e re dhe kalim i të dhënave |
| 16 | Numri i TVSH-së, i ndarë nga NUI (KT 25.18) | Nuk ka fushë |
| 17 | Hyrjet e punëtorëve te regjistri i veprimeve (KT 25.5.3) | Shënohen vetëm bllokimet, jo hyrjet |
| 18 | Ora e kuponit e njëjtë me atë të ATK-së (KT 26.5) | Merret ora e pajisjes; programi vetëm paralajmëron kur dallon mbi 5 minuta |
| 19 | Të dhënat lokale të enkriptuara (KT 26.4) | Po, por pronari mund ta fikë enkriptimin |

## Përditësimet
KP 7.4: ATK-ja njoftohet paraprakisht vetëm për ndryshimet që prekin krijimin, ruajtjen ose dërgimin e të dhënave fiskale. KT 25.8: prova dhe certifikimi i përditësimit bëhen sipas kërkesave të komisionit.

## Rruga
1. **Prova:** te `apps.atk-ks.org/sefaplikimi`, «Testo para Aplikimit». Aplikon biznesi (NUI) ose personi fizik (numri personal). ApplicationID dhe Fiscalization No vijnë menjëherë dhe me email.
2. **Aplikimi:** formulari; letërnjoftimi ose certifikata e biznesit; përshkrimi i zgjidhjes me teknologjitë; manuali; deklarata e pajtueshmërisë. Deri 5 skedarë, deri 5 MB secili (PDF, DOCX, XLSX). ATK-ja mund të kërkojë edhe të tjera (KP 5.9).
3. **Vendimi** brenda 15 ditëve të punës; mangësitë rregullohen brenda 7 ditëve të punës; pas refuzimit pritet 30 ditë. Të dhëna të gabuara disa herë e bllokojnë aplikimin.

## Për t'u sqaruar me provë ose me ATK-në
- Totali i artikullit në cent: një zhvillues shkruan se portali i provës tregon mospërputhje.
- A mjafton vetëm shqipja.
- A mund të kalojë certifikata nga personi te kompania.

## Gjobat (ligji 08/L-257, Gazeta Zyrtare 12.01.2024; te portali ka edhe version të 31.03.2026, i palexuar)
| Qarkullimi i vitit të kaluar | Mos-lëshim i kuponit (101.2, 101.6) | Pa pajisje fiskale (106.1) |
|---|---|---|
| deri 30.000 € | 150 € | 250 € |
| deri 200.000 € | 250 € | 500 € |
| deri 500.000 € | 500 € | 1.000 € |
| deri 5.000.000 € | 1.000 € | 2.000 € |
| mbi 5.000.000 € | 2.000 € | 3.000 € |

- Tri ndëshkime në data të ndryshme brenda vitit kalendarik: 7 ditë mbyllje; katër: 15 ditë (101.7).
- Kur prishet pajisja, rryma ose softueri lëshohen kuponë me dorë, të miratuar nga ATK-ja (101.6).
- **Mirëmbajtësi (107):** 150 € kur nuk ndërhyn brenda 48 orësh, dhe përsëri për çdo 48 orë vonesë; 150 € kur gjendet pajisje e instaluar që nuk i plotëson kërkesat. Neni flet për operatorët e arkave fiskale; UA 49.2 thotë se vlen përshtatshmërisht edhe për SEF. A vlen për zhvilluesin e SEF-it, e thotë avokati ose ATK-ja.
- **Manipulimi (106.3):** ndjekje penale për personin që përpiqet të regjistrojë të dhëna të pasakta.

## Dërgimi para printimit (propozim, i pandërtuar)
Arka nënshkruan, dërgon dhe pret pak sekonda. Pranuar: kupon i zakonshëm. Pa përgjigje: kupon «OFFLINE», dërgohet më vonë me radhë. I refuzuar: gabimi shfaqet. Koha e pritjes caktohet pas matjes me mjedisin e provës. Ridërgimi përdor të njëjtin kupon; sipas një zhvilluesi, ATK-ja nuk i bashkon dërgimet e dyfishta, prandaj duhet provuar.

## Radha e ndërtimit (propozim, i pandërtuar)
1. **Numrat dhe të dhënat** (15, 16, 18, 12, 13, 6): numri i njësisë, numri rendor dhe ditor për arkë, TVSH-ja, ora nga serveri.
2. **Kuponët** (1, 2, 4, 5): i zakonshëm, me zbritje, kthim, anulim, OFFLINE, kopje; në letër dhe në ekran.
3. **Dërgimi para printimit** (3, 10): tri përgjigjet, dhe asnjë shitje pa kupon kur kuponi fiskal është i ndezur.
4. **Kontrolli** (7, 8, 9, 17, 19): blloku i letrës, regjistri i veprimeve me zinxhir kontrolli, eksporti CSV dhe PDF.
5. **Serbishtja** (11), vetëm nëse ATK-ja e kërkon.
6. **Prova te ATK-ja**, pastaj dokumentet e aplikimit: përshkrimi, manuali, deklarata.
