# Harta e kodit

Ku gjendet çka. Kur shtoni ose zhvendosni një skedar, ndryshojeni edhe këtu.

## Skica

```mermaid
flowchart TB
  subgraph APP["Aplikacioni · app/lib (Flutter)"]
    MAIN["main.dart<br/>nisja, serveri, hyrja"] --> SHELL["shell.dart<br/>menyja, njoftimet"] --> PAGES["pages/<br/>një skedar për çdo faqe"]
    PAGES --> SESSION["core/session.dart<br/>përdoruesi, të drejtat"]
    PAGES --> OFF["core/offline.dart<br/>radha pa internet"]
    SESSION --> API["core/api.dart<br/>çdo kërkesë te serveri"]
    OFF --> API
    OFF --> LOCAL[("core/local.dart<br/>SQLite e enkriptuar")]
  end
  API -- "HTTPS /api/…" --> CADDY["Caddy<br/>deploy/Caddyfile"]
  subgraph SRV["Serveri · backend (Java, Spring)"]
    AUTH["core/AuthInterceptor<br/>kush lejohet"] --> CTRL["…Controller.java<br/>një për çdo modul"] --> SVC["…Service.java<br/>stoku, shitja, turni"] --> DB["core/Db<br/>SQL"]
    CTRL --> DB
  end
  CADDY --> AUTH
  DB --> PG[("PostgreSQL<br/>db/migration/V1…V10")]
  PG --> BK["deploy/kopje.sh<br/>kopjet rezervë"]
  SRV -.-> ATK["ATK · fiscal/"]
  SRV -.-> MAIL["Email · auth/MailService"]
```

Dosjet: serveri është te `backend/src/main/java/com/marketetos/`, ekranet te `app/lib/pages/`.

## Sipas faqes: ekrani, serveri, tabelat

| Faqja | Ekrani (`app/lib/pages/`) | Serveri (`com/marketetos/`) | Tabelat kryesore |
|---|---|---|---|
| Kryefaqja | `dashboard.dart` | `finance/ReportController.java` (`/dashboard`, `/alerts`) | lexon nga të gjitha |
| Arka | `pos.dart` | `pos/SaleController.java`, `pos/SaleService.java` | `sales`, `sale_items`, `sale_payments` |
| Hapja dhe mbyllja e arkës | `pos.dart`, `shifts.dart` | `pos/ShiftController.java`, `pos/ShiftService.java` | `shifts`, `cash_movements` |
| Shitjet, anulimi, kthimi | `sales.dart` | `pos/SaleController.java`, `pos/SaleService.java` | `sales`, `returns`, `return_items` |
| Produktet | `products.dart` | `catalog/ProductController.java` | `products`, `product_barcodes`, `categories` |
| Importi nga Excel dhe programe të tjera | `import.dart`; skedari te `app/lib/core/table.dart`, kolonat te `app/lib/core/import.dart` | `catalog/ImportController.java` | `imports`, `import_rows` |
| Stoku, inventari, transferi | `stock.dart` | `stock/StockController.java`, `stock/StockService.java` | `stock`, `stock_movements` |
| Furnizimi, porositë, distributorët | `supply.dart` | `supply/SupplyController.java` | `purchases`, `purchase_orders`, `suppliers`, `supplier_payments` |
| Leximi i faturës nga PDF ose foto | `invoice.dart`; `core/pdf.dart`, `core/ocr.dart`, `core/invoice.dart`, `core/read.dart` (kush lexon) | `supply/SupplyController.java` (`/names`), `supply/ReadController.java`, `supply/Ocr.java` | `supplier_names` |
| Klientët dhe borxhet | `customers.dart` | `customers/CustomerController.java` | `customers`, `customer_ledger` |
| Financat, shpenzimet | `finance.dart` | `finance/ExpenseController.java`, `finance/ReportController.java` | `expenses` |
| Raportet, viti, Excel | `reports.dart` | `finance/ReportController.java`, `finance/Xlsx.java` | lexon nga shitjet |
| Punëtorët dhe rolet | `staff.dart` | `staff/StaffController.java` | `users`, `roles`, `user_roles`, `user_stores` |
| Historia | `audit.dart` | `core/Audit.java` shkruan, `core/AuditSealer.java` mbyll dhe kontrollon zinxhirin, `core/LogKey.java` çelësi; `finance/ReportController.java` (`/audit`, `/audit/check`) lexon | `audit_log`, `audit_heads` |
| Cilësimet, pikat, arkat | `settings.dart` | `settings/SettingsController.java` | `businesses`, `stores`, `registers` |
| Kuponi fiskal | `fiscal.dart` (cilësimet, të refuzuarit, blloku i letrës, eksporti), `paper.dart` (kuponi në ekran); nënshkrimi dhe numrat te `app/lib/core/fiscal.dart`, dërgimi dhe printimi te `app/lib/core/coupon.dart`, pamja te `couponLines` në `app/lib/core/print.dart` | `fiscal/FiscalController.java`, `fiscal/FiscalService.java`; dërgimi te ATK-ja `fiscal/FiscalSender.java`, `fiscal/Atk.java` | `fiscal_coupons`, `fiscal_log` |
| Enkriptimi, USB, kopja e marketit | `safety.dart`; kopja te `app/lib/core/spare.dart` | `copy/DeviceController.java`, `copy/CopyController.java`, `copy/MarketCopy.java` | `devices` |
| Super Admin: marketet, abonimet | `admin.dart` | `admin/AdminController.java`, `admin/BusinessSetup.java` | `businesses`, `subscription_payments` |

## Hyrja dhe siguria

| Çka | Aplikacioni | Serveri |
|---|---|---|
| Dy adresat e serverit (rrjeti lokal, interneti) | `app/lib/core/api.dart` (`ways`) | `core/AddressController.java`, `deploy/Caddyfile` |
| Adresa e serverit, hyrja | `app/lib/main.dart` | `core/InfoController.java`, `auth/AuthController.java` |
| Server i ri (kodi i instalimit) | `app/lib/pages/secure.dart` (`SetupPage`) | `auth/Setup.java`, `auth/SetupController.java` |
| Fjalëkalimi i harruar | `app/lib/pages/secure.dart` (`ForgotForm`) | `auth/ResetController.java` |
| Telefoni, kodet rezervë, email-i | `app/lib/pages/secure.dart` | `auth/Factors.java`, `auth/Totp.java`, `auth/AuthController.java` |
| Dërgimi i email-eve | `app/lib/pages/secure.dart` (`MailForm`) | `auth/MailService.java`, `admin/MailController.java` |
| Super Admin-i pa fjalëkalim | — | `admin/AdminRescue.java` (`rikthe-admin`) |
| Sesionet dhe kush është i kyçur | `app/lib/core/session.dart` | `auth/SessionService.java`, `core/CurrentUser.java`, `core/Ctx.java` |
| Fjalëkalimi përsëri për veprime të ndjeshme | — | `auth/Reauth.java` |
| Bllokimi pas gabimeve | — | `auth/LoginGuard.java` |
| Fjalëkalimet e dobëta | — | `auth/Passwords.java` |
| Lista e të drejtave | `session.can('…')` | `core/Perm.java`; rolet e gatshme te `admin/BusinessSetup.java` |
| Kush hyn te një endpoint | — | `@Access` mbi metodën, kontrolli te `core/AuthInterceptor.java` |
| Ndarja e marketeve | — | `core/TenantTransactionManager.java` dhe RLS te `V1__schema.sql` |
| PIN-i i ekranit | `app/lib/lock.dart` | — |

## Pjesët e përbashkëta

| Çka | Ku |
|---|---|
| Kutia «Kërko ose pyet» | njohja e pyetjeve dhe kërkimi `app/lib/core/ask.dart`; pamja `app/lib/pages/ask.dart`; vendi te shiriti `shell.dart` |
| Menyja dhe grupet e saj | `_nav`, `_groups`, `_more` te `app/lib/shell.dart` |
| Një faqe hapet me një punë të caktuar | `goTo` te `shell.dart`, `Wishes` te `ui.dart` |
| «Kërkon vëmendje» | `_waits` te `dashboard.dart`; te serveri `toOrder`, `late` (`/dashboard`) |
| Porosia e gatshme | `readyOrder` te `app/lib/pages/supply.dart`; `/supply/suggestions`, `/supply/last/{id}` |
| Butonat, fushat, tabelat, dritaret | `app/lib/ui.dart` |
| Ngjyrat | `app/lib/theme.dart` |
| Radha e veprimeve pa internet | `app/lib/core/offline.dart` |
| Pajisjet bashkë, pa server | `app/lib/core/lan.dart`, `copy/LanController.java` |
| Databaza në pajisje dhe çelësi i saj | `app/lib/core/local.dart`, `app/lib/core/vault.dart` |
| Skaneri USB, kamera, barkodi i peshores | `app/lib/pages/pos.dart`, `app/lib/scanner.dart`, `app/lib/core/barcode.dart` |
| Skedarët dhe fotot e faturave | `app/lib/files.dart` |
| Fatura e klientit (pa kupon fiskal): pamja, pozicioni, reklama, printimi | `app/lib/core/print.dart` (`receiptLines`, `placeOn`, `kAdvert`); logoja `core/logo.dart`, te serveri `settings/SettingsController.java` (`/logo`), kolona `businesses.logo` |
| Madhësia e shumës te arka | `sumSize` te `app/lib/pages/pos.dart` |
| Përditësimi i serverit me një komandë | `perditeso.ps1`, `perditeso.bat`; paketa `deploy/paketa/`; `.github/workflows/serveri.yml` |
| Gjurmët e versioneve te historia | `core/ProgramLog.java` (serveri), `copy/DeviceController.java` dhe `saveDevice` te `app/lib/core/session.dart` (aplikacioni); versioni është njësoj te `backend/pom.xml` dhe `app/pubspec.yaml` |
| Përditësimi i aplikacionit | `app/lib/core/update.dart`, `app/lib/pages/update.dart`; Android `MainActivity.kt`, Windows `app/packaging/windows.iss`; publikimi `.github/workflows/publiko.yml`; prova e vërtetë `perditesimi.yml` me `app/packaging/perditesimi/` |
| Datat dhe leximi i JSON | `app/lib/core/dates.dart`, `app/lib/core/json.dart`; në server `core/Range.java`, `core/JsonConfig.java` |
| Printeri dhe kuponi | `app/lib/core/print.dart`; ora e serverit `Api.now` te `core/api.dart` |
| Llogaritja e parave | `app/lib/core/money.dart` dhe `core/Money.java`: duhet të japin të njëjtin rezultat |
| Veprimi i dërguar dy herë | `core/Once.java` |
| Gabimet që sheh përdoruesi | `core/ErrorHandler.java`, `core/ApiException.java` |
| Marketi demo | `admin/Bootstrap.java` |
| Struktura e databazës | `backend/src/main/resources/db/migration/` |
| Cilësimet e serverit | `backend/src/main/resources/application.yml`, `compose.yml`, `.env.example` |

## Provat dhe ndërtimi

| Çka | Ku |
|---|---|
| Testet e serverit | `backend/src/test/java/com/marketetos/ApiTest.java` |
| Testet e vogla të aplikacionit | `app/test/`; pyetjet e kutisë `ask_test.dart` |
| Provat me klikime | `app/integration_test/`: `full_test.dart` pronari, `roles_test.dart` rolet pa internet, `errors_test.dart` gabimet, `admin_test.dart` Super Admin-i, `secure_test.dart` hyrja, `camera_test.dart` dhe `supply_test.dart` skanimi me kamerë (kamerë e rreme), `import_test.dart` importi, `invoice_test.dart` faturat, `lan_test.dart` rrjeti lokal, `sef_test.dart` kuponi fiskal me ATK dhe printer të rremë, `gaps_test.dart` rolet dhe butonat e rrallë te pjesët e reja, `v15_test.dart` ndryshimet e 1.5.0, `v16_test.dart` ndryshimet e 1.6.0, `drive.dart` mjetet |
| Sulmi | `security/sulmi.py` |
| Simulimi dhe ngarkesa | `simulimi/simulo.py`, `simulimi/ngarkesa.py` |
| Simulimet e aplikacionit | `app/test/lan_simulim_test.dart` rrjeti, `app/test/skedaret_simulim_test.dart` faturat dhe importi të rastit, `app/test/rrjeti_keq_test.dart` (me `SERVER=`) dhe `app/test/lan_keq_test.dart` rrjeti i ngadaltë, i prerë dhe i ndarë; `app/test/gjithcka_test.dart` disa markete me disa Wi-Fi të këqija njëherësh (përgatitja: `simulimi/markete.py`) |
| Instaluesit | `.github/workflows/instaluesit.yml`, `app/packaging/` |
| Publikimi i një instaluesi të gatshëm | `.github/workflows/publiko.yml` |
| Ndryshimet e 1.6.0: kutia, porosia e gatshme, menyja, butonat e kartelës | `docs/LEHTESIMI.md`, skicat te `docs/skica/` |
| Plani i pakos dhe copës (i pandërtuar) | `docs/PAKOT.md` |
| Idetë e pranuara për më vonë (të pandërtuara) | `docs/IDETE.md` |
| Certifikimi te ATK-ja (1.7.0): kërkesat, si janë bërë dhe çka mungon | `docs/FISKALIZIMI.md` |
| Plani për lidhjen me terminalin e bankës (i pandërtuar) | `docs/KARTELA.md` |
| Dokumentet e aplikimit te ATK-ja: përshkrimi dhe manuali (DOCX, PDF), dhe si ndërtohen | `docs/aplikimi/` (`nderto.sh`); pamjet i bëjnë `app/integration_test/manuali_test.dart` dhe `app/test/kuponet_test.dart` |
| Udhëzuesi për pronarin (PDF) | `docs/udhezuesi-i-pronarit.pdf` |
| Kopjet rezervë | `deploy/kopje.sh`, `deploy/backup.Dockerfile` |

## Kur doni të ndryshoni diçka

- **Një fushë e re te një faqe:** skedar i ri `V11__….sql` te migrimet, pastaj `…Controller.java`, pastaj ekrani te `pages/`. Migrimet e vjetra nuk ndryshohen kurrë.
- **Një e drejtë e re:** `core/Perm.java`, `@Access` te endpoint-i, `session.can` te ekrani.
- **Një faqe e re:** skedar te `pages/` dhe një rresht te lista `_nav` në `app/lib/shell.dart`, dhe vendi i saj te `_groups` ose `_more`.
- **Një veprim që punon pa internet:** `session.act(...)` te ekrani dhe `once.run(...)` te serveri.
- **Stoku** ndryshohet vetëm përmes `stock/StockService.java`.
- **Kur aplikacioni i ri kërkon server të ri:** rritni `LEVEL` te `core/InfoController.java` dhe `kLevel` te `app/lib/core/api.dart`.

## Rregullat e pjesëve të reja

- [IMPORTI.md](IMPORTI.md), [FURNIZIMI.md](FURNIZIMI.md), [FATURAT.md](FATURAT.md), [RRJETI-LOKAL.md](RRJETI-LOKAL.md)
