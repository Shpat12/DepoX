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
