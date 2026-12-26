# Lidhja me terminalin e bankës

**Gjendja, 26 dhjetor 2026: plan për të ardhmen. Asgjë nuk është ndërtuar.** Pret dokumentacionin nga banka.

Tani punëtori e shkruan shumën me dorë te terminali dhe e konfirmon te arka. Butonat më të qartë për këtë janë te plani i 1.6.0 ([LEHTESIMI.md](LEHTESIMI.md)).

## Ideja

```mermaid
sequenceDiagram
  participant A as Arka
  participant T as Terminali i bankës
  A->>T: shuma, numri i shitjes
  T->>T: kartela, PIN-i, banka
  T-->>A: u bë / nuk u bë
  A->>A: u bë: shitja ruhet · nuk u bë: shporta mbetet
```

- Programi jep vetëm shumën dhe merr vetëm përgjigjen. Numrin e kartelës dhe PIN-in nuk i sheh kurrë.
- Paratë shkojnë te llogaria bankare e biznesit; këtë e rregullon banka.
- **Kur nuk vjen përgjigje**, programi nuk hamendëson: e pyet terminalin për pagesën e fundit. Nëse as atëherë nuk përgjigjet, punëtori e shikon ekranin e terminalit dhe zgjedh vetë.
- Mënyra me dorë mbetet gjithmonë.
- Kthimi dhe anulimi me kartelë duhet të kalojnë edhe ata nga terminali.

## Çka dihet

| Banka | Lidhja me arkën, sipas faqes së saj |
|---|---|
| Raiffeisen Kosova | Po («electronic cash register, ECR»). Te një foto shihet Castles; emri i skedarit përmend S1F3. Modeli nuk është konfirmuar |
| TEB, ProCredit | Nuk e përmendin |
| NLB, BKT | Nuk u gjet asgjë |

- Mënyra e lidhjes (rrjet, USB, internet) dhe protokolli **nuk gjenden publikisht**.
- Programi Klikont në Kosovë reklamon lidhje me terminalin e bankës, pra bëhet.
- ZVT është një protokoll i hapur evropian me kod të gatshëm; nuk dihet nëse përdoret në Kosovë.
- RaiPOS e bën terminal telefonin Android me NFC. Nuk dihet nëse hapet nga një aplikacion tjetër.

## Si bëhet jashtë Kosovës

Nga kërkimi i 26 dhjetorit 2026; përmbledhje të rezultateve, dokumentet vetë duhen lexuar para ndërtimit.

| Vendi | Çka ka publike |
|---|---|
| Portugali, SIBS | [MULTIBANCO Connect (ECR)](https://www.docs.pay.sibs.com/portugal/smart-terminals/integrations/smartpos/multibanco-connect-ecr/): arka lidhet me një aplikacion brenda terminalit, çiftohet një herë, pastaj dërgon blerje, kthime dhe mbyllje. Përdor edhe Castles S1000 F2. Kërkon certifikim dhe pilot |
| Greqi, AADE | [Protokoll i shtetit](https://www.aade.gr/sites/default/files/2022-03/ECR-POS-INTEGRATION_v103_GR_20220223.pdf) për lidhjen e arkës me terminalin: përgjigje përfundimtare dhe konfirmim i marrjes, që asnjë pagesë të mos mbetet pezull |
| Çeki, Comgate | [Protokoll TCP](https://www.comgate.cz/files/pos-2-ecr-en-v03-00-rev07.pdf): arka hap lidhjen, terminali dëgjon në një portë |
| Serbi | [Punim i Universitetit të Kragujevcit](https://www.ftn.kg.ac.rs/konferencije/ITOP17/Radovi/Natasa%20Gojgic,%20Marija%20Nikolic,%20Miodrag%20Stanisic.pdf) për lidhjen e terminalit me programin e arkës: USB, RS-232, TCP |
| Shqipëri | [IVA](https://iva.al/udhezime-per-fiskalizimin/pos-shqiperi-iva-pago/) ia dërgon shumën terminalit Pago; [fature.al](https://fature.al/integrimi-pok) pret konfirmimin nga POK para se ta ruajë faturën |

Mënyra është e njëjtë kudo, por mesazhet ndryshojnë nga banka në bankë: këto nuk e zëvendësojnë dokumentacionin e bankës sonë.

Pagesat në internet (dyqan online, link pagese) janë temë tjetër: Raiffeisen Kosova është te [RaiAccept](https://docs.raiaccept.com/), me dokumentacion publik.

## Çka duhet nga banka

1. Modeli i terminalit dhe dokumentacioni i integrimit ECR.
2. Lidhja: Wi-Fi/rrjet apo USB. Rrjeti është më i miri, sepse punon edhe nga telefoni.
3. Terminal për prova, dhe a duhet miratimi i bankës para përdorimit.
4. A mund të hapet RaiPOS nga aplikacioni ynë me shumën e gatshme.
5. Kostoja mujore dhe komisioni.

## Radha kur të vijë dokumentacioni

1. Një bankë dhe një model. Pjesa që flet me terminalin rri veç, që banka tjetër të shtohet pa prekur arkën.
2. Terminal i simuluar për provat: pranim, refuzim, vonesë, ndërprerje pas pagesës, përgjigje e dyfishtë.
3. Prova me terminal dhe kartelë të vërtetë.
