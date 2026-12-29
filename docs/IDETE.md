# Idetë e pranuara për versionet e ardhshme

**Gjendja, 29 dhjetor 2026: pikat 1 deri 11 janë ndërtuar te 1.8.0.** Pika 12 punon që me 1.7.0: telefoni regjistrohet si arkë më vete. Mbeten pakoja dhe copa, dhe terminali i bankës.

## Radha

1. **SEF-i** ([FISKALIZIMI.md](FISKALIZIMI.md)), sepse pa të programi nuk shitet si arkë.
2. **Paraja:** pikat 1, 2, 3, 4.
3. **Humbjet:** pikat 5, 6.
4. **Lehtësimi i kalimit dhe i punës:** pikat 7, 8, 9, 10.
5. **Punëtorët:** pika 11.
6. Pakoja dhe copa ([PAKOT.md](PAKOT.md)); terminali i bankës ([KARTELA.md](KARTELA.md)), kur të vijë dokumentacioni.

## Idetë

| # | Ideja | Si duket | Sot |
|---|---|---|---|
| 1 ✅ | **Paratë e javës** | «Këtë javë duhen 1.240 €: Distributori A 600 €, B 340 €, qiraja 300 €. Në arkë keni 900 €.» | Kryefaqja tregon vetëm faturat që e kanë kaluar afatin (`late` te `/dashboard`) |
| 2 ✅ | **Kthimi te distributori** | Malli që skadon ose është dëmtuar kthehet; stoku dhe borxhi zbriten bashkë | Malli vetëm hiqet nga stoku, si humbje |
| 3 ✅ | **Kthe para se të skadojë** | Skadencat e afërta të grupuara sipas distributorit, me mesazh gati për WhatsApp ose Viber | Lista e skadencave ekziston, pa distributorin. Mesazhi i porosisë dërgohet tashmë kështu (`supply.dart`) |
| 4 ✅ | **Shpenzimet që përsëriten** | Qiraja, rryma, interneti shënohen një herë; çdo muaj pyetet «A u pagua?» | Çdo shpenzim shkruhet me dorë |
| 5 ✅ | **Numëro 5 produkte sot** | Programi zgjedh çdo ditë 5 produkte që shiten shumë ose kushtojnë shumë | Inventari pjesor ekziston, por produktet i zgjedh njeriu |
| 6 ✅ | **Raporti i kujdesit** | Anulimet, kthimet, zbritjet dhe diferencat e arkës për secilin punëtor | Të dhënat ekzistojnë, të shpërndara |
| 7 ✅ | **Kujtesa e borxhit** | Një klikim te klienti hap WhatsApp ose Viber me mesazhin gati | Mungon |
| 8 ✅ | **Importi i borxheve dhe i distributorëve** | Bashkë me produktet, nga programi i vjetër ose fletorja | Importohen vetëm produktet |
| 9 ✅ | **Skedari për EDI** | Librat e shitjes dhe të blerjes në formën që pranon EDI | Excel për kontabilistin |
| 10 ✅ | **Çka kurseve këtë muaj** | Një faqe në program: borxhet e arkëtuara, malli i kthyer para skadimit, mungesat e gjetura | Mungon |
| 11 ✅ | **Orët dhe paradhëniet e punëtorëve** | Hyrja, dalja, paratë e marra para rrogës; në fund të muajit sa i takon | Vetëm llogaritë dhe rolet |
| 12 | **Telefoni si arkë rezervë** | Kur prishet kompjuteri, shitja vazhdon nga telefoni | Aplikacioni shet nga telefoni; te SEF-i telefoni duhet regjistruar si arkë më vete, me çelësin e vet. Bëhet bashkë me SEF-in |

«Arka që nuk ndalet»: puna e arkave bashkë pa server ekziston ([RRJETI-LOKAL.md](RRJETI-LOKAL.md)). Me SEF-in shtohen telefoni rezervë dhe kuponat e bllokut.

## Si u ndërtuan

- **Kthimi (2, 3):** vlera zbritet nga borxhi, faturat më të vjetra të parat; pjesa tjetër merret me para. Nuk quhet humbje malli. Skadenca që u kthye ose u hoq del nga lista e skadencave.
- **Përsëritjet (4):** çdo muaj paguhet një herë; dy pajisje nuk e shënojnë dy herë. Data 31 është dita e fundit e muajit. Një muaj mund të kapërcehet.
- **5 produktet (5):** më të shtrenjtat dhe më të shiturat që nuk janë numëruar 30 ditët e fundit. Lista mbetet e njëjta gjithë ditën, dhe sasia e sistemit nuk tregohet para numërimit.
- **EDI (9):** mbushet vetë mostra e ATK-së (`backend/src/main/resources/edi/`). Shitjet dalin si qarkullim ditor me kodin 1, pa kthimet. Blerja nga distributori pa numër TVSH-je shkon te kutia 31, pa të drejtë zbritjeje. Malli i kthyer te distributori është notë kreditore e pranuar (16 dhe 18). Shpenzimet me faturë dhe importet nuk janë brenda. Vetëm për deklaruesit e TVSH-së.
- **Kursimet (10):** vetëm shuma të shënuara vërtet, asgjë e hamendësuar.
- **Rrogat (11):** paradhënia dhe rroga hyjnë vetë te shpenzimet si «Pagat». E drejta `staff.pay` u takon vetëm atyre që ua jep pronari. Tatimi dhe pensioni nuk llogariten.

## Për t'u sqaruar

- 2, 3: a e pranojnë distributorët kthimin, dhe me çfarë dokumenti. Pyeten pronarët e marketeve.
- 9: kontabilisti e shikon librin e parë, dhe provohet ngarkimi te EDI: a pranohet data si tekst, dhe a zbriten kthimet nga qarkullimi ditor si këtu.
- 11: çka lejohet të ruhet për punëtorët. Kontributet dhe tatimi mbi pagën nuk llogariten pa kontabilist.
- Radha e pikave ndryshon sipas përgjigjes së pronarëve: «Cila ju mundon më shumë?»

## Nuk ndërtohen

Paralajmërimi kur rritet çmimi i blerjes, etiketat për çmimet e ndryshuara, ofertat, ndryshimi i shumë produkteve njëherësh dhe përmbledhja me email në mbrëmje: u refuzuan më 26 dhjetor 2026. As çdo mënyrë për të shitur pa kupon, për të fshirë shitje ose për të pasur dy lloj raportesh.
