# Puna në rrjet lokal pa server

**Gjendja, 24 dhjetor 2026: e ndërtuar.** Provuar me disa pajisje brenda një kompjuteri. **Nuk është provuar me Wi-Fi, PC dhe telefona të vërtetë.**

Pajisjet e një marketi i shohin ndryshimet e njëra-tjetrës edhe kur serveri nuk arrihet, për aq kohë sa janë në të njëjtin rrjet. Kur serveri kthehet, çdo veprim regjistrohet vetëm një herë.

## Pa pajisje kryesore

Ideja e parë ishte që pajisjet ta zgjedhin njërën si kryesore dhe ta zëvendësojnë kur fiket. U ndërtua diçka më e thjeshtë: **asnjë nuk është kryesore**. Secila e ruan ditarin e të gjithave dhe i flet secilës. Prandaj:

- kur fiket cilado, të tjerat vazhdojnë pa zgjedhje dhe pa pritje;
- pajisja që vjen më vonë merr gjithçka nga cilado tjetër, edhe punën e atyre që janë fikur;
- kur rrjeti ndahet dhe bashkohet, ditarët plotësohen.

## Kur përdoret çka

Aplikacioni nuk shikon nëse Wi-Fi është i lidhur, por nëse përgjigjet serveri. Kështu mbulohet edhe rasti «Connected, no internet».

```mermaid
flowchart TB
  A{"Serveri në adresën lokale<br/>përgjigjet?"} -- po --> L["Punë normale, pa internet"]
  A -- jo --> B{"Serveri në adresën e internetit<br/>përgjigjet?"}
  B -- po --> I["Punë normale"]
  B -- jo --> C{"Ka pajisje të tjera<br/>të marketit në rrjet?"}
  C -- po --> K["Punë e përbashkët:<br/>«Rrjeti lokal, 3 pajisje»"]
  C -- jo --> V["Pajisja punon vetëm:<br/>«Pa internet»"]
```

## Çka shihet te të gjitha

| Pa server | Te pajisjet e tjera |
|---|---|
| Shitja, kthimi, anulimi, pranimi, korrigjimi, inventari, transferi | Stoku ndryshon për disa sekonda |
| Shitja me borxh, pagesa e borxhit | Borxhi, prandaj edhe limiti |
| Hapja dhe mbyllja e arkës | Arka e hapur ose e mbyllur |
| Çmimi i shitjes, produkti i ri, klienti i ri | Po; mund të shiten menjëherë te arka tjetër |
| Shpenzimet, porositë, pagesat e distributorëve | Jo: mbeten te pajisja që i bëri dhe dërgohen më vonë |
| Punëtorët, rolet, fjalëkalimet, cilësimet, fshirjet, kategoritë, fushat e tjera të produktit | Kërkojnë serverin |

## Si punon

| Pjesa | Ku |
|---|---|
| Ditari, bisedat mes pajisjeve, vendosja e ndryshimeve | `app/lib/core/lan.dart` |
| Çka ndryshon secili veprim, radha, varësitë | `app/lib/core/offline.dart` (`note`, `held`, `finished`) |
| Çelësi, adresat, cilat veprime i ka serveri | `copy/LanController.java`, tabela `lan_keys` |
| Dy adresat e serverit | `core/AddressController.java`, `ways` te `app/lib/core/api.dart` |
| Çmimi dhe produkti me vonesë | `catalog/ProductController.java`, `V8__cmimet_pa_server.sql` |
| Paneli | `_Lan` te `app/lib/pages/settings.dart` |
| Simulimi me fikje të rastit | `app/test/lan_simulim_test.dart`: `FARA=7 RAUNDE=60 flutter test test/lan_simulim_test.dart` |
| Rrjet i keq: humbje, vonesa, i ndarë në dysh | `app/test/lan_keq_test.dart`: `FARA=2 PAJISJE=20 flutter test test/lan_keq_test.dart` |
| Provat | `app/test/lan_test.dart`, `app/integration_test/lan_test.dart`, `app/test/tls_test.dart`, `ApiTest` (`devicesFindEachOther`, `lateProductsAndPrices`) |

- **Gjetja:** adresat që mban mend serveri, një thirrje në rrjet (UDP), dhe adresa me dorë te Cilësimet. Portat 47800–47803; kur janë të zëna, cilado e lirë.
- **Ditari:** çdo veprim ka numrin e pajisjes dhe numrin rendor. Dërguesi thotë çka mendon se e ke; nëse gabon (p.sh. ruteri ia dha adresën e njërës tjetrës), ngjarjet nuk merren, që asnjëra të mos kapërcehet.
- **Shifrat në ekran** = kopja e fundit nga serveri + ngjarjet që serveri ende nuk i ka. Para çdo kopjeje të re pajisja pyet cilat i ka serveri, që stoku të mos zbresë dy herë.
- **Te serveri** secila dërgon vetëm punën e vet, me sesionin e vet. Të drejtat i kontrollon serveri.
- **Varësitë:** mbyllja e arkës që hapi një pajisje tjetër, ose shitja e produktit që krijoi ajo, pret derisa serveri ta ketë të parin.
- **Refuzimi:** kur serveri nuk e pranon një veprim, shifra kthehet te të gjitha.
- **Çmimi:** vlen ai që u vendos më vonë, jo ai që arriti më vonë. Të dy shkruhen te «Historia».
- **Numërimi:** çka u shit para tij është përfshirë, edhe kur ajo shitje arrin më vonë; numërimi i vjetër nuk e zëvendëson të riun. E njëjta vlen te serveri (`StockService`).
- **Arka:** hapja e re pret derisa serveri ta ketë mbylljen e mëparshme nga pajisja tjetër.
- **I njëjti barkod në dy pajisje:** të dy produktet ruhen, i dyti pa barkod, dhe «Historia» thotë që ndoshta janë i njëjti.
- **Pajisja e prishur:** te Cilësimet pronari shtyp «Dërgo nga këtu». Shitjet mbajnë emrin e arkëtarit; nëse pajisja kthehet, asgjë nuk dyfishohet.

## Siguria

| Rreziku | Mbrojtja |
|---|---|
| Pajisje e huaj në Wi-Fi | Çelës i marketit që e jep vetëm serveri pas kyçjes. Pa të nuk ka asnjë përgjigje |
| Përgjimi dhe ndryshimi | AES-256-GCM |
| Mesazh i ridërguar | Asgjë nuk regjistrohet dy herë |
| Kosto, para të numëruara, fitim | Nuk dërgohen mes pajisjeve |
| Veprim i rremë nga një pajisje e marketit | Ndryshon vetëm shifrat në ekran; te serveri hyn vetëm me sesionin e atij që e bëri |
| Punëtor i larguar | Çelësi ndërron. I vjetri pranohet edhe 24 orë, që pajisjet e fikura të mos mbeten jashtë |

**Kufiri që mbetet:** derisa marketi është pa server, pajisja e një punëtori të larguar mund t'i shohë ndryshimet, nëse është brenda Wi-Fi-së.

## Kufizimet

- Dy arka mund ta shesin copën e fundit në të njëjtin çast. Shitja pranohet dhe del paralajmërim.
- Shitja e bërë te Arka 1 anulohet te Arka 2 vetëm pasi ta ketë marrë serveri.
- Telefoni merr ndryshimet vetëm kur aplikacioni është i hapur në ekran.
- Wi-Fi-ja e mysafirëve zakonisht i ndan pajisjet. Duhet rrjeti i marketit.
- **Windows:** instalimi për të gjithë përdoruesit e hap vetë firewall-in. Instalimi pa administrator e lë këtë te dritarja e Windows-it: shtypni «Allow» për rrjetet private. Edhe një pajisje e vetme e hapur mjafton: të tjerat flasin përmes saj.
- Rrjeti i Windows-it duhet të jetë «Private», jo «Public».
