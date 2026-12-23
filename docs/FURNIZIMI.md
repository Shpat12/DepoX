# Plani: skanimi dhe distributori i ri te «Prano mallin»

**Gjendja: vetëm plan, i shkruar më 23 dhjetor 2026. Asgjë nga ky dokument nuk është ndërtuar.** Të dyja janë ndryshime të vogla vetëm në aplikacion; serveri nuk ndryshon.

## 1. Skanimi me kamerë gjatë pranimit (telefoni)

Rruga: Furnizimi → Pranimet → Prano mall → «Kërko ose skano produktin».

Pranë fushës shfaqet butoni i kamerës, si te arka. Në PC fusha pranon tashmë skanerin USB.

- Kamera mbetet e hapur për disa produkte radhazi. Nën të shihen produktet e fundit, me sasinë dhe butonat − dhe +.
- Kodi i mbajtur para kamerës shtohet një herë (`ScanGate` te `core/barcode.dart`, i njëjti si te arka).
- **I njëjti produkt për herë të dytë e rrit sasinë** e rreshtit që ekziston. Sot, edhe me kërkim, shtohet një rresht i dytë. Për skadencë tjetër ka butonin «Rresht i ri me skadencë tjetër».
- **Kodi i panjohur:** «Krijo produkt me këtë barkod», me barkodin të plotësuar, për atë që ka të drejtën e produkteve. Pas ruajtjes produkti hyn vetë në pranim. Të tjerëve u thuhet vetëm që nuk është në katalog.
- Çmimi i blerjes propozohet si sot, nga blerja e fundit. Sasia dhe çmimi kontrollohen para se të shtypet «Prano».

Fusha e kërkimit (`ProductSearch` te `app/lib/ui.dart`) është e përbashkët. Butoni vendoset aty, prandaj kamera vjen njëkohësisht te **inventari, transferi, porosia e re dhe katalogu i distributorit**.

## 2. Distributor i ri nga lista (telefoni dhe PC)

Rruga: Furnizimi → Pranimet → Prano mall → «Distributori».

- Në krye të listës: **«+ Distributor i ri»**. Hapet e njëjta formë që është te «Distributorët dhe borxhet».
- Pas ruajtjes, distributori **zgjidhet vetë** dhe pranimi vazhdon. Produktet, sasitë dhe fotoja që janë shkruar ndërkohë nuk humbin.
- «Anulo» e kthen zgjedhjen që ishte më parë.
- Kur nuk ka ende asnjë distributor, lista ka vetëm këtë mundësi; sot pranimi duhet mbyllur dhe filluar nga e para.
- Paralajmërimi për emrin e përsëritur mbetet; shtohet edhe për numrin fiskal të përsëritur.
- E njëjta mundësi vihet te **«Porosi e re»**. Kur pranohet një porosi, distributori mbetet i kyçur si sot.
- E sheh vetëm kush ka të drejtën e furnizimit; është e njëjta e drejtë që kërkohet edhe për pranimin.
- **Pa internet** distributori i ri nuk krijohet ende: butoni e thotë këtë qartë. Krijimi pa server është pjesë e [planit të rrjetit lokal](RRJETI-LOKAL.md).

## Ku preket kodi

| Pjesa | Skedarët |
|---|---|
| Butoni i kamerës te kërkimi | `app/lib/ui.dart` (`ProductSearch`), `app/lib/scanner.dart` |
| Rreshti që rritet, produkti i ri nga barkodi | `app/lib/pages/supply.dart` (`receive`), `app/lib/pages/products.dart` (`productForm`) |
| Distributori nga lista | `app/lib/pages/supply.dart` (`supplierForm`, `receive`, `newOrder`) |

`supplierForm` duhet të kthejë id-në e distributorit të ri; serveri e jep tashmë.

## Provat

- Telefon: skanim i disa produkteve, i njëjti dy herë, kodi i panjohur, produkti i ri nga barkodi, artikull me peshë, mbyllja e kamerës në mes.
- Telefon dhe PC: distributor i ri me listë bosh dhe me listë; pranimi i plotësuar deri në gjysmë nuk humb; anulimi; emri i përsëritur; klikimi i dyfishtë; pa internet.
- Rolet: pronari, menaxheri dhe depoisti po; arkëtari dhe financieri nuk e shohin.
- Inventari, transferi dhe porosia: kamera nuk e prish punën e tyre, dhe skaneri USB në PC punon si më parë.
- Kamera e vërtetë provohet nga përdoruesi në telefon.
