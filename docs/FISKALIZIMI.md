# Certifikimi te ATK-ja (SEF): çka kërkohet dhe ku jemi

**Gjendja, 27 dhjetor 2026: krahasim. Asgjë nuk është ndryshuar në kod.** Programi nuk është i certifikuar dhe nuk lëshon kupon të vlefshëm.

Burimet, të lexuara në anglisht: Udhëzimi Administrativ 01/2026 (UA), «Kërkesat specifike teknike dhe funksionale» pjesa II për SEF (KT), kushtet dhe procedurat e aplikimit të 29.05.2026, formulari i aplikimit. KT i referohet udhëzimit të mëparshëm 01/2025: duhet pyetur ATK-ja a ka version më të ri.

## E kemi

- Kuponi në PROTOBUF, i nënshkruar me çelës privat të arkës; QR me të dhëna dhe nënshkrim; certifikata kërkohet nga pajisja (KT 25, 29; UA 32, 34).
- Ruajtja pa lidhje dhe dërgimi i vetvetishëm pas saj; përpjekje të përsëritura (KT 26.6, 26.15).
- Normat A, C, D, E; çmimi në kupon me katër shifra (KT 26.4, 26.12).
- Kthimi dhe anulimi me referencë te kuponi i parë (KT 26.9, 26.11).
- Rolet; historia dhe lëvizjet vetëm-shtim; shitjet nuk fshihen (KT 26.5).
- Kompjuter dhe telefon, letër 58 dhe 80 mm, shqip (KT 26.14, 27).

## Mungon ose ndryshon

### Kuponi dhe dërgimi
| Kërkesa | Tani |
|---|---|
| Të dhënat shkojnë te ATK-ja **para** printimit (KT 27.5) | Printohet menjëherë; serveri dërgon deri 15 s më vonë |
| «OFFLINE» në kupon kur s'ka lidhje (KT 27.6, 29.6) | Nuk shkruhet |
| Numri unik: numri i fiskalizimit + njësia + DDMMYYYYHHMMSS (KT 27.6) | 16 shenja të rastit, sipas shembullit publik. **Për t'u pyetur**: dy arka të së njëjtës njësi në të njëjtën sekondë do të kishin të njëjtin numër |
| Logoja RKS 15×8 deri 20×10 mm, «e-receipt», lloji i kuponit, numri i SEF-it, numri ditor (KT 26.17) | Mungojnë |
| Nr. i TVSH-së, njësia, numri i punëtorit, shkronja e TVSH-së te çdo artikull, totali pa TVSH, numri i artikujve | Mungojnë |
| «COPY OF RECEIPT» te kopja | Mungon |
| Kuponi i kthimit dhe i anulimit i printuar, me arsyen | Krijohet dhe dërgohet, por nuk printohet me këtë formë |
| Për çdo shitje kupon | Arka e paregjistruar vetëm paralajmëron dhe shet |
| Afati 48 orë (UA 44) | Nuk ka lajmërim për afatin |
| Ora sipas ATK-së | Paralajmërim kur ora e pajisjes dallon nga serveri |

### Auditimi dhe siguria
| Kërkesa | Tani |
|---|---|
| **Moduli i auditimit**, vetëm lexim; në kompjuter hapet me çelës fizik (dongle), në telefon me llogari; kërkon emrin, ID-në, institucionin, rastin dhe qëllimin; çdo hapje raportohet te ATK-ja (KT 27.6) | Nuk ekziston |
| Eksport i regjistrave CSV, JSON ose PDF vetëm nga auditori; ruajtje 6 vjet | Nuk ekziston |
| Kontroll me hash i të dhënave, alarm dhe njoftim te ATK-ja | Nuk ekziston |
| Regjistrim i çdo hyrjeje, daljeje dhe dështimi | Pjesërisht: bllokimi dhe ndryshimet e llogarisë |
| Fjalëkalimi së paku 12 shenja | 8 |
| Të dhënat lokale të enkriptuara | Po, por pronari mund ta fikë; databaza e serverit nuk është e enkriptuar në disk |
| UUID, numri serik dhe MAC i pajisjes | Vetëm identifikues i vetin |
| Kodi burimor i mbrojtur pas certifikimit | Repoja është ende publike |

### Përditësimet
Çdo përditësim i SEF-it provohet dhe certifikohet para përdorimit (KT 26.8). Kushtet e aplikimit flasin vetëm për ndryshimet që prekin të dhënat fiskale. Duhet pyetur; në çdo rast pjesa fiskale rri veç dhe me version të vetin.

## Dokumentet e aplikimit
Formulari; letërnjoftimi ose certifikata e biznesit; përshkrimi teknik; përshkrimi i ruajtjes pa lidhje; manuali dhe instalimi; manuali i modulit të auditimit; deklarata e pajtueshmërisë; versioni demo; lista e teknologjive; dokumentimi i kodit; dëshmia e pronësisë; certifikata e së kaluarës penale. Për ta shitur duhet edhe biznesi i regjistruar (UA 35.7).

## Radha
1. Pyetjet te ATK-ja dhe qasja te mjedisi i provës.
2. Kuponi sipas aneksit F dhe dërgimi para printimit.
3. Auditimi, regjistrat, hash-et, fjalëkalimi.
4. Provat me ATK-në, dokumentet, aplikimi. Mangësitë rregullohen brenda 7 ditëve të punës.
