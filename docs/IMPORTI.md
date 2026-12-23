# Importi i produkteve nga programet e tjera

**Gjendja: i ndërtuar më 23 dhjetor 2026.**

Produktet → Importo. Skedari hapet brenda programit ashtu siç është; përdoruesi tregon rreshtin e parë me produkt dhe çka është secila kolonë. Programi i propozon vetë të dyja.

| Pjesa | Ku |
|---|---|
| Leximi i skedarit | `app/lib/core/table.dart`: `.xlsx`, `.xls` (BIFF5 dhe BIFF8), `.ods`, CSV, TXT, TSV, XML, JSON, DBF, tabela HTML. Lloji njihet nga përmbajtja |
| Kolonat, numrat, krahasimi me produktet | `app/lib/core/import.dart` |
| Faqja | `app/lib/pages/import.dart` |
| Serveri, kthimi mbrapsht | `catalog/ImportController.java`, `V5__importet.sql` |
| Provat | `app/test/import_test.dart` me `app/test/tabela/`, `app/integration_test/import_test.dart`, `ApiTest.importsMatchAndUndo` |

## Rregullat

- **Produkti njihet** nga barkodi; pa barkod, nga emri i njëjtë. I njëjti skedar për herë të dytë nuk shton asgjë.
- **Fusha që nuk zgjidhet nuk ndryshon** te produkti që ekziston.
- **Stoku** hyn vetëm te produktet e reja, përveç kur përdoruesi zgjedh ta zëvendësojë te të gjitha.
- **Rreshtat me gabime** mbeten jashtë ose rregullohen aty; të tjerët hyjnë. Te serveri hyjnë ose të gjithë rreshtat e dërguar, ose asnjë.
- **«1.250»**: vendoset nga numrat e tjerë të skedarit; kur nuk dihet, pyetet.
- **Formati mbahet mend** në pajisje, sipas titujve të kolonave.
- **Kthimi mbrapsht** brenda 7 ditësh. Çka u shit ose u ndryshua pas importit nuk preket.

## Çfarë nuk ka

- PDF, `.xlsb`, dhe kopjet e databazave (`.bak`, `.mdb`).
- Klientët me borxhe dhe distributorët: e njëjta faqe mund t'i marrë më vonë.
- Provë me eksporte të vërteta: skedarët e provës janë bërë me Excel-in e LibreOffice dhe me biblioteka.
