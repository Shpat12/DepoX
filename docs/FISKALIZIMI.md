# Certifikimi te ATK-ja (SEF): çka kërkohet dhe ku jemi

**Gjendja, 28 dhjetor 2026: versioni 1.7.0 i ka të ndërtuara pikat A–D më poshtë, të provuara me një ATK të rreme.** Me shërbimin e vërtetë të ATK-së nuk është provuar ende. Programi nuk është i certifikuar dhe nuk lëshon kupon të vlefshëm.

Burimet: Udhëzimi Administrativ 01/2026 (UA); «Kërkesat specifike, teknike dhe funksionale» nr. 01-06-1967 të 29.05.2026 (KT, shqip) me ndryshim-plotësimin e 22.06.2026; kushtet dhe procedurat e 03.07.2026 (KP); udhëzuesi i testimit i 04.06.2026. KT e qershorit 2025 (anglisht dhe shqip) **nuk vlen më**. KT u referohet edhe «Specifikave të implementimit të SEF»: udhëzuesi i testimit dërgon te GitHub-i `fiskalizimi`.

## Çka nuk kërkohet më (ishte te teksti i 2025-ës)

Moduli i auditimit me çelës fizik; fjalëkalimi me 12 shenja; UUID, MAC dhe numri serik; alarmi dhe njoftimi te ATK-ja për ndërhyrje; numri unik i gjatë me datë; puna në çdo lloj pajisjeje (mjafton një).

## Kërkesat dhe si janë bërë

| Kërkesa | Si |
|---|---|
| Kuponi sipas shtojcës F: i rregullt, me zbritje, kthim, anulim (KT 25.9–11, 25.18) | `couponLines` te `core/print.dart`; letër 58 dhe 80 mm, dhe në ekran me QR |
| Numri i njësisë nga regjistri, numri i TVSH-së, emri i tatimpaguesit | Cilësimet → Kuponi fiskal |
| Numri i punëtorit | Jepet vetë, 1, 2, 3…, dhe nuk ndryshon (`users.staff_no`) |
| Numri rendor | Numri i regjistrimit të arkës dhe radha: 1000000001. Çdo regjistrim i ri merr numër tjetër nga serveri, prandaj dy pajisje nuk përsërisin asnjë numër |
| Numri ditor | Për çdo arkë, nga 1 çdo ditë |
| I njëjti artikull në një rresht | Bashkohet në shportë; çmimi i fundit vlen për tërë sasinë |
| Njësitë dhe kategoritë e ATK-së | `unitCode`, `kindCode`; kategoria ndryshohet te Produktet → Kategoritë |
| Koha e ATK-së (KT 26.5) | Ora e serverit; pa internet, dallimi i fundit i njohur (`Api.now`) |
| Së pari ATK-ja, pastaj printeri (KT 26.5) | Pas shitjes arka thërret `/fiscal/coupons/{id}/send` dhe pret deri 5 sekonda |
| «OFFLINE» në kupon dhe në ekran, dërgimi sipas radhës (KT 26.12) | Pas një heshtjeje arkat e tjera nuk presin; serveri provon vetë çdo 5–60 sekonda |
| I refuzuari (KT 26.5) | Nuk printohet; arsyeja shihet te arka. Serveri e provon vetë përsëri, pas 1, 2, 4… minutash deri në 6 orë, për rreth katër ditë. «Provo përsëri», ose «Kupon i ri» me të dhënat e ndrequra |
| Kuponi në letër (UA 39.1, 39.2; KT 28.2) | Me para në dorë dhe me borxh shitja mbyllet vetëm me printim. Me kartelë edhe në ekran me QR, kur klienti pajtohet. Kur printeri dështon, arka e thotë derisa kuponi të dalë |
| «KOPJE E KUPONIT» | Çdo printim pas të parit |
| Asnjë shitje pa kupon | Te «I vërtetë» pajisja e paregjistruar nuk shet, dhe serveri nuk e pranon. Shitja që ka ndodhur pa internet nuk humbet: del te «Pa kupon fiskal» |
| Blloku i letrës (KT 25.16) | Shitjet → «Kupon nga blloku i letrës» |
| Regjistri i veprimeve me hyrjet, i enkriptuar, me kontroll (KT 25.5.3) | `LogKey`, `AuditSealer`; «Kontrollo historinë» |
| Gjurmët e dërgimit dhe ndërprerjet (KT 25.15, 26.6) | `fiscal_log` |
| Gjurmët e ndryshimeve në vetë SEF-in (KT 26.6) | Çdo version i ri i serverit dhe i çdo aplikacioni shënohet te historia; serveri edhe me shenjën e skedarit, prandaj shihet edhe një program i ndryshuar me të njëjtin numër (`ProgramLog`, `DeviceController`) |
| Eksporti CSV dhe PDF (KT 26.7, plotësimi neni 3) | Cilësimet → Kuponi fiskal → «Nxirr të dhënat» |
| Të dhënat lokale gjithmonë të enkriptuara (KT 26.4) | Te «I vërtetë» enkriptimi nuk fiket |
| Kodi i SEF-it dhe NUI i zhvilluesit (KT 26.15) | `FISCAL_APP_ID` dhe `FISCAL_DEVELOPER` te `.env` i serverit |

Te 1.8.0 u shtuan: vetëm një përgjigje e vërtetë e ATK-së quhet pranim (një faqe interneti me 200 jo); kuponi që nuk doli nga printeri mbetet origjinal, edhe nga një pajisje tjetër; në kompjuter programi hapet vetëm një herë, që dy të hapur të mos japin të njëjtin numër; ora e kthyer mbrapa nuk hyn në kupon.

Nuk preken: kuponi i nënshkruar me çelësin e arkës, protokolli sipas shembullit të ATK-së, NUIKF 16 shenja, shitjet që nuk fshihen.

## Mungon

| Kërkesa | Tani |
|---|---|
| Shumëgjuhësia (KT 25.14, UA 32.2.9): teksti thotë «duhet» | Vetëm shqip. Pa serbishten kërkesa nuk plotësohet sipas shkronjës; vendoset me pronarin ose me përgjigjen e ATK-së |
| Njoftimi për klientët në lokal (UA 40): detyrim i tatimpaguesit | Përmbajtjen e cakton ATK-ja; nuk varet nga programi |
| Kodi burimor i mbrojtur (KT 26.8) | Repoja është publike |
| Puna 24/7 (KT 26.5) | Varet nga serveri: në një kompjuter shtëpie, kur fiket, kuponët dalin «OFFLINE» |
| Shenja «RKS MF» si skedar zyrtar | Nuk u gjet si skedar: as te `pos-csharp` e `pos-golang` në GitHub-in e ATK-së, as te dokumentet e saj. `app/assets/sef/rks.png` është nxjerrë nga faqja e logos te KT (faqja 78). Versioni i 2025-ës shkruante «RKS MFPT»; në fuqi është «RKS MF» |

## Çelësi i historisë
Rri te vëllimi `historia` i Docker-it, jashtë databazës. Kopja e natës e ruan te `backups/historia`, dhe `kopje rikthe` e kthen bashkë me databazën. Pa të, veprimet e vjetra të një kopjeje të rikthyer nuk lexohen dhe kontrolli i tregon si të prishura; shitjet dhe kuponët nuk varen prej tij.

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
- Si dërgohet kuponi nga blloku i letrës: tani shkon si kupon i zakonshëm me kohën e vet.
- A duhet kupon për shitjen me 0,00 €: tani nuk lëshohet.
- Kodi «PM» është dy herë te lista e kategorive (pajisje mjekësore, produkte të miellit).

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

## Rileximi i 29 dhjetorit 2026
KT 2026 (nenet 24–28), plotësimi i 22.06.2026 dhe UA 01/2026 (nenet 7, 32–42) u krahasuan përsëri me kodin, pikë për pikë. U gjetën dy mangësi, të rregulluara te 1.8.1: shitja me cash mund të mbyllej pa e printuar kuponin, dhe i refuzuari provohej vetëm me dorë. Mbeten ato te «Mungon».

## Dërgimi i dyfishtë
Kur ATK-ja nuk përgjigjet, nuk dihet a e mori kuponin. Ridërgimi përdor të njëjtin kupon me të njëjtin numër. Sipas një zhvilluesi, ATK-ja nuk i bashkon dërgimet e dyfishta: çka përgjigjet për një numër që e ka tashmë duhet parë me mjedisin e provës, pastaj njihet te `FiscalSender.one`.

## Çka mbetet
1. **Prova te ATK-ja**, pas emrit dhe kompanisë.
2. Dokumentet e aplikimit (KP 5.5): formulari, dokumenti i aplikuesit, përshkrimi i zgjidhjes me teknologjitë, manuali, deklarata e pajtueshmërisë. Aplikon personi fizik ose kompania; shitja dhe instalimi lejohen vetëm pas certifikimit (UA 35.3), dhe certifikimi nuk e zëvendëson regjistrimin e biznesit (UA 35.7).
3. **Serbishtja**, vetëm nëse kërkohet.
