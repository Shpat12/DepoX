# MarketetOS

Program për markete: aplikacion Flutter (`app/`) dhe server Java/Spring me PostgreSQL (`backend/`).

- **Ku është çka:** [docs/HARTA.md](docs/HARTA.md). Lexojeni para se të kërkoni në kod, dhe përditësojeni kur shtoni ose zhvendosni një skedar.
- **Pse është bërë kështu dhe rregullat e biznesit:** [docs/PLANI.md](docs/PLANI.md).
- **Instalimi, kopjet, siguria:** [README.md](README.md).

Teksti që sheh përdoruesi, komentet dhe commit-et janë shqip.

Provat para se të dërgohet një ndryshim:

```bash
cd backend && mvn test
```

```bash
cd app && flutter analyze && flutter test
```

Provat me klikime dhe sulmi: shihni «Zhvillimi» te README.
