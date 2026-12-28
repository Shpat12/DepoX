# Idetë e pranuara për versionet e ardhshme

**Gjendja, 28 dhjetor 2026: vetëm plan. Asgjë nga kjo listë nuk është ndërtuar.** Pronari i projektit vendosi t'i shtojë të gjitha, por tani vetëm të ruhen. Para ndërtimit tregohet plani me pamje «si është / si do të jetë».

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
| 1 | **Paratë e javës** | «Këtë javë duhen 1.240 €: Distributori A 600 €, B 340 €, qiraja 300 €. Në arkë keni 900 €.» | Kryefaqja tregon vetëm faturat që e kanë kaluar afatin (`late` te `/dashboard`) |
| 2 | **Kthimi te distributori** | Malli që skadon ose është dëmtuar kthehet; stoku dhe borxhi zbriten bashkë | Malli vetëm hiqet nga stoku, si humbje |
| 3 | **Kthe para se të skadojë** | Skadencat e afërta të grupuara sipas distributorit, me mesazh gati për WhatsApp ose Viber | Lista e skadencave ekziston, pa distributorin. Mesazhi i porosisë dërgohet tashmë kështu (`supply.dart`) |
| 4 | **Shpenzimet që përsëriten** | Qiraja, rryma, interneti shënohen një herë; çdo muaj pyetet «A u pagua?» | Çdo shpenzim shkruhet me dorë |
| 5 | **Numëro 5 produkte sot** | Programi zgjedh çdo ditë 5 produkte që shiten shumë ose kushtojnë shumë | Inventari pjesor ekziston, por produktet i zgjedh njeriu |
| 6 | **Raporti i kujdesit** | Anulimet, kthimet, zbritjet dhe diferencat e arkës për secilin punëtor | Të dhënat ekzistojnë, të shpërndara |
| 7 | **Kujtesa e borxhit** | Një klikim te klienti hap WhatsApp ose Viber me mesazhin gati | Mungon |
| 8 | **Importi i borxheve dhe i distributorëve** | Bashkë me produktet, nga programi i vjetër ose fletorja | Importohen vetëm produktet |
| 9 | **Skedari për EDI** | Librat e shitjes dhe të blerjes në formën që pranon EDI | Excel për kontabilistin |
| 10 | **Çka kurseve këtë muaj** | Një faqe në program: borxhet e arkëtuara, malli i kthyer para skadimit, mungesat e gjetura | Mungon |
| 11 | **Orët dhe paradhëniet e punëtorëve** | Hyrja, dalja, paratë e marra para rrogës; në fund të muajit sa i takon | Vetëm llogaritë dhe rolet |
| 12 | **Telefoni si arkë rezervë** | Kur prishet kompjuteri, shitja vazhdon nga telefoni | Aplikacioni shet nga telefoni; te SEF-i telefoni duhet regjistruar si arkë më vete, me çelësin e vet. Bëhet bashkë me SEF-in |

«Arka që nuk ndalet»: puna e arkave bashkë pa server ekziston ([RRJETI-LOKAL.md](RRJETI-LOKAL.md)). Me SEF-in shtohen telefoni rezervë dhe kuponat e bllokut.

## Për t'u sqaruar para ndërtimit

- 2, 3: a e pranojnë distributorët kthimin, dhe me çfarë dokumenti. Pyeten pronarët e marketeve.
- 9: formati i saktë i skedarit që pranon EDI.
- 11: çka lejohet të ruhet për punëtorët. Kontributet dhe tatimi mbi pagën nuk llogariten pa kontabilist.
- Radha e pikave ndryshon sipas përgjigjes së pronarëve: «Cila ju mundon më shumë?»

## Nuk ndërtohen

Paralajmërimi kur rritet çmimi i blerjes, etiketat për çmimet e ndryshuara, ofertat, ndryshimi i shumë produkteve njëherësh dhe përmbledhja me email në mbrëmje: u refuzuan më 26 dhjetor 2026. As çdo mënyrë për të shitur pa kupon, për të fshirë shitje ose për të pasur dy lloj raportesh.
