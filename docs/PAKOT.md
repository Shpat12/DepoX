# Pakoja dhe copa, version i ardhshëm

**Gjendja, 26 dhjetor 2026: vetëm plan. Asgjë nuk është ndërtuar.** Vjen pas 1.6.0 ([LEHTESIMI.md](LEHTESIMI.md)), kur ta thotë pronari i projektit.

## Problemi

Një produkt mund të ketë disa barkode, por secili do të thotë 1 copë. Kur skanohet kodi i një pakoje me 6, arka kërkon çmimin e një cope dhe stoku zbritet 1. Dy produkte të ndara nuk e zgjidhin: stoku prishet sa herë që hapet një pako.

## Ideja

**Një produkt, një stok me copa, dy mënyra shitjeje.** Shembull:

| Skanohet | Arka kërkon | Stoku zbritet |
|---|---|---|
| Shishja | 1,70 € | 1 |
| Pakoja me 6 | 9,50 € | 6 |

- Kur hapet një pako për ta shitur me copa, në program nuk bëhet asgjë: 30 copë mbeten 30.
- Produktet pa pako nuk ndryshojnë fare.

## Si duket

- **Te produkti:** «Shto pako»: barkodi, sa copë ka, çmimi. Disa pako lejohen (6, 24). Çmimi bosh = copat × çmimi i copës, dhe ndryshon bashkë me të.
- **Te arka:** kodi i pakos e shton si rresht të vetin, «Coca-Cola 1.5L, pako 6». Plus dhe minus shtojnë pako, jo copa. Kur pakoja nuk ka barkod, zgjidhet me dorë.
- **Te pranimi:** skanohet pakoja dhe shkruhet «10 pako, 8,00 €». Hyjnë 60 copë; blerja për copë del 1,3333 €.
- **Te stoku, inventari dhe transferi:** sasia mbetet me copa; skanimi i pakos shton copat e saj.
- **Te fatura:** «1 pako × 9,50 €».

## Rregullat

- Një barkod i takon vetëm një gjëje: një cope ose një pakoje, në tërë marketin.
- Pakoja ka së paku 2 copë. Ndalohet te malli me peshë.
- Paralajmërim kur çmimi i pakos është nën blerjen, ose më i lartë se copat veç e veç.
- Kur stoku nuk mjafton për pakon, vlen i njëjti paralajmërim si sot, i llogaritur me copa.
- Shitja e ruan sa copë kishte pakoja në atë çast: ndryshimi i mëvonshëm nuk i prek shitjet e vjetra.
- Fitimi llogaritet nga kostoja e copave. Raportet e numërojnë sasinë me copa.
- Kthimi: pakoja e tërë, ose disa copa me pjesën përkatëse të çmimit. Shuma e të gjitha kthimeve nuk kalon kurrë çmimin e paguar.

## Rreziqet që zgjidhen së pari

1. **Çmimi për copë nuk del i plotë** (9,50 / 6). `sale_items.unit_price` ka dy shifra, prandaj rreshti ruan çmimin e pakos dhe numrin e pakove; totali del prej tyre, jo nga çmimi i rrumbullakuar i copës.
2. **Aplikacioni i vjetër i fshin barkodet kur ruan produktin** dhe i shkruan nga lista e vet. Pakot ruhen veç, që një pajisje e papërditësuar të mos i humbë, dhe që kodi i pakos atje të dalë «i panjohur», jo si 1 copë.
3. **Puna pa internet dhe rrjeti lokal:** pakoja, çmimi i saj dhe stoku duhet të dalin njësoj te të gjitha pajisjet.
4. **Kuponi fiskal:** pakoja shkruhet si njësi «pako» me çmimin e saj. Konfirmohet me ATK-në bashkë me pjesën tjetër.

## Si ndërtohet

| Hapi | Skedarët |
|---|---|
| 1. Databaza: tabela e pakove, kolonat te rreshti i shitjes, me ndarjen e marketeve (RLS) | migrim i ri `V10__pakot.sql` |
| 2. Produkti | `catalog/ProductController.java`, `products.dart` |
| 3. Arka, shitja, kthimi | `pos/SaleController.java`, `pos/SaleService.java`, `pos.dart`, `sales.dart` |
| 4. Pranimi dhe porosia; lidhja me faktorin që leximi i faturës e di tashmë (`supplier_names`) | `supply/SupplyController.java`, `supply.dart`, `core/invoice.dart` |
| 5. Pa internet, rrjeti lokal | `core/offline.dart`, `core/lan.dart` |
| 6. Fatura, kuponi fiskal, etiketa e pakos | `core/print.dart`, `core/fiscal.dart` |
| 7. Importi i pakove nga programi i vjetër: vetëm nëse kërkohet | `catalog/ImportController.java` |

Kërkon server të ri: rritet niveli te `InfoController` dhe `api.dart`.

## Si provohet

- Shishja dhe pakoja në të njëjtën shportë; zbritja; shporta në pritje; shitja me borxh.
- Kthimi i pakos, i një cope nga pakoja, dhe i të gjitha copave një nga një: paratë dhe stoku dalin saktë.
- Çmimi ndryshon ndërsa pakoja është në shportë; pakoja fshihet ndërsa është në shportë.
- Pa internet, dy pajisje në rrjet, dhe sinkronizimi pas.
- Aplikacioni 1.6.0 me serverin e ri: ruan një produkt me pako dhe pakoja nuk humbet.
- I njëjti barkod te dy pako, te copa dhe pakoja, te dy markete.
- Të gjitha rolet, sulmi dhe simulimi me shumë markete.
