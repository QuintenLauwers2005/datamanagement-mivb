# MIVB reisinfo-databank

Een Oracle-databank op basis van de echte GTFS-dienstregeling van de MIVB (Brussel).
De databank beantwoordt de kernvraag van een reisinfo-app: *welke vertrekken zijn er
aan deze halte, op deze dag, vanaf dit uur?* Daarnaast kunnen reizigers favoriete
haltes bewaren (met een teller per halte die een trigger bijhoudt) en kunnen
beheerders storingen melden.

Project voor het vak Data Management (EhB, 3de jaar).

## Toegepaste concepten

De kolom *Leerstof* duidt de concepten uit de les aan. De andere rijen zijn de
stappen die nodig zijn om de data in het model te krijgen.

| Concept | Leerstof | Script | Test |
|---|---|---|---|
| Indexen, met meting van het effect | ✔ | [05_indexen.sql](sql/05_indexen.sql) | [04_performantie_indexen.sql](tests/04_performantie_indexen.sql) |
| Views, alleen-lezen (`WITH READ ONLY`), en een materialized view voor de actieve diensten, met meting van het effect | ✔ | [06_views.sql](sql/06_views.sql), verversen in [04_transformatie.sql](sql/04_transformatie.sql) | [05_controle_views.sql](tests/05_controle_views.sql), [10_performantie_mv.sql](tests/10_performantie_mv.sql) |
| Triggers: de eindtijd als uitgebreide check samen met `ck_storing_eind` (status en eindtijd), en de teller van favorieten met meting van het effect | ✔ | [07_triggers.sql](sql/07_triggers.sql) | [06_controle_triggers.sql](tests/06_controle_triggers.sql), [09_performantie_teller.sql](tests/09_performantie_teller.sql) |
| Security: rollen, gebruikers, least privilege, kolomrechten, rechten op views met `WITH READ ONLY` | ✔ | [08_rollen_en_gebruikers.sql](sql/08_rollen_en_gebruikers.sql), [09_grants.sql](sql/09_grants.sql) | [07_controle_security.sql](tests/07_controle_security.sql) |
| Import via staging (SQL*Loader) | | [01_staging_tabellen.sql](sql/01_staging_tabellen.sql), [laden.ps1](load/laden.ps1) | [01_controle_staging.sql](tests/01_controle_staging.sql) |
| Transformatie naar de juiste datatypes | | [04_transformatie.sql](sql/04_transformatie.sql) | [03_controle_transformatie.sql](tests/03_controle_transformatie.sql) |

De data dictionary (`USER_TABLES`, `USER_CONSTRAINTS`, `USER_TAB_IDENTITY_COLS`, ...) komt
enkel als hulpmiddel: [02_controle_model.sql](tests/02_controle_model.sql) controleert er de
structuur mee.

## Dataset

GTFS-feed van de MIVB (`mdb-1088`) via de Mobility Database, de versie van
17/03/2026, met een dienstregeling van 16/03/2026 tot 12/04/2026:

https://files.mobilitydatabase.org/mdb-1088/mdb-1088-202603170054/mdb-1088-202603170054.zip

Gebruik precies deze versie. Op de Mobility Database staat standaard de nieuwste
feed, en daarmee kloppen de aantallen in de tests niet meer (1.559.649 doortochten,
2.752 haltes). De tests gebruiken woensdag 18 maart 2026 als testdag, en die datum
valt niet in elke versie van de feed.

De GTFS-bestanden staan niet in de repository (`data/raw/` staat in `.gitignore`).
Pak de zip uit in `data/raw/`. In de ingediende zip van het werkstuk staan ze al in
`data/raw/`; dan is deze stap niet nodig. Gebruikt worden: `routes.txt`, `stops.txt`,
`calendar.txt`, `calendar_dates.txt`, `trips.txt`, `stop_times.txt` en `translations.txt`.

Licentie: CC BY 4.0. *Source: STIB-MIVB – Open Data – 16 maart 2026. Contains data
originally published by STIB-MIVB, modified by Quinten Lauwers.* Zie [docs/bronnen.md](docs/bronnen.md).

## Vereisten

**Oracle XE in Docker.** De image `gvenzl/oracle-xe` (Oracle XE 21.3.0) met de
pluggable database `XEPDB1` op poort 1521:

```powershell
docker run -d --name oracle -p 1521:1521 -e ORACLE_PASSWORD=<wachtwoord_system> gvenzl/oracle-xe@sha256:c2682a4216b0fe65537912c4a049c7e5c15a85bb7c94bb8137d5f2d2eef60603
docker logs -f oracle
```

De digest legt vast dat je exact de image krijgt waarmee dit project gebouwd is. Op
2 november 2026 wezen de tags `latest` en `21` naar diezelfde digest, maar een tag kan later veranderen.

De eerste start duurt enkele minuten. De databank is klaar wanneer in de logs
`DATABASE IS READY TO USE!` verschijnt. Daarna start je de container met `docker start oracle`.

**Oracle Instant Client** (voor de commando's in PowerShell). Download van oracle.com
deze drie pakketten, **alle drie in exact dezelfde versie** (hier 23.26), en pak ze
uit in dezelfde map:

- *Basic*: de basis
- *SQL\*Plus*: voor `sqlplus`
- *Tools*: voor `sqlldr` (SQL*Loader zit **niet** in het Basic-pakket)

Zet die map in de `PATH`. Controle: `sqlldr` en `sqlplus -v` werken in een nieuwe PowerShell.

**VS Code** met de extensie **Oracle SQL Developer for VS Code** (zoek in Extensions
op "Oracle SQL Developer"). Je hebt twee connecties naar `localhost:1521/XEPDB1` nodig:

- **Lokaal MIVB**: als `SYSTEM`
- **MIVB project**: als `MIVB` (die gebruiker bestaat pas na het eerste script)

**De repository** zelf:

```powershell
git clone https://github.com/QuintenLauwers2005/datamanagement-mivb.git
cd datamanagement-mivb
```

Open die map daarna in VS Code (File → Open Folder). De terminal in VS Code
(Terminal → New Terminal) start dan in de projectmap, en dat is nodig voor
`laden.ps1` en de securitytest.

### De connecties aanmaken

1. Klik links in VS Code op het icoon van SQL Developer (de database-cilinder).
2. Klik bij **Connections** op **+** (Create Connection).
3. Vul in:

   | Veld | Lokaal MIVB | MIVB project |
   |---|---|---|
   | Connection Name | `Lokaal MIVB` | `MIVB project` |
   | Username | `SYSTEM` | `MIVB` |
   | Password | het `ORACLE_PASSWORD` uit `docker run` | het wachtwoord dat je in 00 kiest |
   | Role | Default | Default |
   | Connection Type | Basic | Basic |
   | Hostname | `localhost` | `localhost` |
   | Port | `1521` | `1521` |
   | Type | Service Name | Service Name |
   | Service Name | `XEPDB1` | `XEPDB1` |

4. Klik op **Test**: je moet *Test passed* zien. Daarna **Save**.
5. Maak **MIVB project** pas aan na `00_users_en_rollen.sql`; daarvoor bestaat de
   gebruiker nog niet (ORA-01017).

Gebruik `XEPDB1` (de pluggable database) en niet `XE`: in `XE` (de container) bestaat
de gebruiker MIVB niet.

Een script uitvoeren: open het `.sql`-bestand, kies bovenaan de editor de juiste
connectie en druk op **F5** (Run Script). F5 voert het hele bestand uit; Ctrl+Enter
voert enkel de opdracht onder de cursor uit.

## Mapstructuur

```
data/raw/   GTFS-bestanden (niet in git)
docs/       datamodel, ERD en ontwerpkeuzes
load/       SQL*Loader control files en laden.ps1; logs in load/logs/
sql/        de bouwscripts, in volgorde genummerd
tests/      controlescripts per bouwstap
```

## Installatie

SQL-scripts open je in een worksheet en voer je uit als script (**F5**) met de
vermelde connectie. Voer ze uit in deze volgorde. Na elke stap kan je meteen de
bijhorende test draaien (kolom *Na* in de tabel bij [Tests](#tests)).

**Foutmeldingen "bestaat niet" zijn normaal.** Bovenaan de scripts staan gewone
`DROP`-opdrachten, zodat je elk script opnieuw kan draaien. Bestaat het object nog
niet (bv. bij de eerste installatie), dan geeft die DROP een fout en loopt het script
gewoon verder. Bij elk script staat in het commentaar welke fout verwacht is:

| Script | Normale fout als het object nog niet bestaat |
|---|---|
| 01, 02 | ORA-00942 (table or view does not exist) |
| 02, 06 | ORA-12003 (materialized view does not exist) |
| 04 | ORA-23401 bij het verversen van de materialized view, als 06 nog niet gedraaid heeft |
| 05 | ORA-01418 (specified index does not exist) |
| 08 | ORA-01918 (user does not exist), ORA-01919 (role does not exist) |

Elke andere fout is een echt probleem.

Vervang in 00 `<wachtwoord>` door je eigen wachtwoord, voer het uit, en sla het
bestand daarna **niet** op (of zet het terug), zodat het wachtwoord niet in git
belandt.

| Script | Connectie | Wat | Waarom op deze plaats |
|---|---|---|---|
| [00_users_en_rollen.sql](sql/00_users_en_rollen.sql) | Lokaal MIVB (SYSTEM) | maakt de projectgebruiker `MIVB`; vervang eerst `<wachtwoord>` | alle objecten komen in het schema MIVB |
| [01_staging_tabellen.sql](sql/01_staging_tabellen.sql) | MIVB project | staging-tabellen (alle kolommen VARCHAR2) | SQL*Loader laadt hierin |
| [02_model_tabellen.sql](sql/02_model_tabellen.sql) | MIVB project | het eigen datamodel met constraints en IDENTITY-kolommen | de tabellen moeten bestaan voor de transformatie (04) |
| [laden.ps1](load/laden.ps1) | PowerShell | laadt `data/raw` in de staging-tabellen | heeft de staging-tabellen uit 01 nodig |
| [04_transformatie.sql](sql/04_transformatie.sql) | MIVB project | staging → model (duurt ongeveer een minuut) | heeft geladen staging-data nodig |
| [05_indexen.sql](sql/05_indexen.sql) | MIVB project | indexen voor de use case | na het laden: inladen gaat sneller zonder indexen |
| [06_views.sql](sql/06_views.sql) | MIVB project | views en de materialized view `mv_actieve_dienst` | lezen uit de tabellen uit 02; 09 geeft rechten op deze views |
| [07_triggers.sql](sql/07_triggers.sql) | MIVB project | triggers op `storing` en `favoriete_halte` | heeft de tabellen `storing`, `favoriete_halte` en `halte` (02) nodig |
| [08_rollen_en_gebruikers.sql](sql/08_rollen_en_gebruikers.sql) | Lokaal MIVB (SYSTEM) | rollen en demogebruikers | de rollen moeten bestaan voordat 09 er rechten aan kan geven |
| [09_grants.sql](sql/09_grants.sql) | MIVB project | objectrechten per rol | heeft de views uit 06 en de rollen uit 08 nodig |

Het laadscript start je in PowerShell vanuit de projectmap. Het vraagt het
wachtwoord van MIVB. `-ExecutionPolicy Bypass` is nodig omdat Windows anders
het uitvoeren van een niet-ondertekend script kan blokkeren:

```powershell
powershell -ExecutionPolicy Bypass -File .\load\laden.ps1
```

Alle scripts zijn herhaalbaar. Let op drie afhankelijkheden:

- `02_model_tabellen.sql` dropt de modeltabellen en maakt ze opnieuw aan. Daarmee
  verdwijnt niet alleen de data, maar ook alles wat aan die tabellen vastzit: de
  indexen (05), de triggers (07) en de rechten (09). Ook de materialized view
  `mv_actieve_dienst` (06) ruimt 02 op, want die hangt van de tabellen af. Voer na
  02 dus altijd opnieuw uit: **04 → 05 → 06 → 07 → 09**, en pas daarna de tests.
  Zonder 05 geeft de performantietest heel andere cijfers.
- `04_transformatie.sql` ververst op het einde `mv_actieve_dienst`. Pas je de
  dienstregeling op een andere manier aan, ververs ze dan zelf met
  `EXEC DBMS_MVIEW.REFRESH('MV_ACTIEVE_DIENST', 'C')`; anders toont de app nog de
  oude diensten.
- `04_transformatie.sql` maakt de tabellen eerst leeg, ook favorieten en storingen.
  Voer daarna altijd `05_indexen.sql` opnieuw uit: dat bouwt de indexen vers en compact op.
- `08_rollen_en_gebruikers.sql` verwijdert de rollen en maakt ze opnieuw aan;
  voer daarna altijd `09_grants.sql` opnieuw uit.

### Enkel de structuur, zonder data

Om de structuur op te bouwen zonder de dataset te downloaden, sla je `laden.ps1`
en `04_transformatie.sql` over. Voer de andere scripts in dezelfde volgorde uit:
00, 01, 02, 05, 06, 07, 08, 09. Alle tabellen, constraints,
indexen, views, triggers, rollen en rechten bestaan dan, maar de tabellen zijn leeg.

Wat dan wel werkt:

- [02_controle_model.sql](tests/02_controle_model.sql): controleert de structuur via de data dictionary

Wat dan niet werkt, omdat het naar bestaande lijnen en haltes verwijst:

- de tests 01, 03, 04 en 05 geven geen of nulresultaten
- de tests 06 en 07 voegen storingen en favorieten toe voor lijn `1` en halte `0089`;
  zonder data mislukken die met ORA-02291 (parent key not found)
- test 09 kiest favorieten uit de bestaande haltes; zonder haltes voegt hij er
  geen toe en valt er niets te meten

### Opnieuw beginnen van nul

Als SYSTEM ruim je alles op met:

```sql
DROP USER mivb_app CASCADE;
DROP USER mivb_beheerder CASCADE;
DROP USER mivb_analist CASCADE;
DROP ROLE app_publiek;
DROP ROLE beheerder;
DROP ROLE analist;
DROP USER mivb CASCADE;
```

Sluit eerst elke sessie van die gebruikers: de connectie **MIVB project** in VS Code
(Disconnect) en elke open SQL*Plus-sessie van een demogebruiker. Anders faalt
`DROP USER` met ORA-01940 (cannot drop a user that is currently connected).

Daarna begin je opnieuw bij `00_users_en_rollen.sql`.

## Tests

Bij elke bouwstap hoort een controlescript in [tests/](tests/), uit te voeren als MIVB
met F5. Twee uitzonderingen: test 08 draait met **Lokaal MIVB** (SYSTEM), en test 07
draait in **SQL\*Plus** in de terminal (zie [De securitytest](#de-securitytest)).

| Script | Na | Controleert |
|---|---|---|
| [01_controle_staging.sql](tests/01_controle_staging.sql) | laden.ps1 | aantallen en inhoud van de staging-tabellen |
| [02_controle_model.sql](tests/02_controle_model.sql) | 02_model_tabellen | tabellen, constraints en identity-kolommen via de data dictionary |
| [03_controle_transformatie.sql](tests/03_controle_transformatie.sql) | 04_transformatie | aantallen staging tegenover model, omzettingen |
| [04_performantie_indexen.sql](tests/04_performantie_indexen.sql) | 05_indexen | uitvoeringsplan en tijd zonder en met index |
| [05_controle_views.sql](tests/05_controle_views.sql) | 06_views | resultaten van de views |
| [06_controle_triggers.sql](tests/06_controle_triggers.sql) | 07_triggers | eindtijd en teller van favorieten (met ROLLBACK) |
| [07_controle_security.sql](tests/07_controle_security.sql) | 09_grants | rechten per demogebruiker |
| [08_controle_identity_recht.sql](tests/08_controle_identity_recht.sql) | 00_users_en_rollen | of een identity-kolom het recht CREATE SEQUENCE nodig heeft (met connectie Lokaal MIVB, met twee tijdelijke gebruikers) |
| [09_performantie_teller.sql](tests/09_performantie_teller.sql) | 07_triggers | met 20.000 dummygebruikers: top 10 populairste haltes via COUNT tegenover via de teller, en de prijs van de trigger bij het inladen |
| [10_performantie_mv.sql](tests/10_performantie_mv.sql) | 06_views | de actieve diensten als gewone view tegenover als materialized view: schatting, plan, tijd, en wat er gebeurt als je vergeet te verversen |

### De securitytest

De securitytest logt in als elke demogebruiker en toont per stap het verwachte
resultaat (OK, ORA-01031 of ORA-00942). Voer hem uit in **SQL*Plus**, in een
PowerShell-terminal vanuit de projectmap (in VS Code: Terminal → New Terminal):

```powershell
sqlplus /nolog "@tests/07_controle_security.sql"
```

- Het wachtwoord van MIVB wordt een keer gevraagd via `&&mivb_pw`
  (`Enter value for mivb_pw:`) en daarna onthouden.
- De uitvoer wordt ook bewaard in `load/logs/security_test.txt`.
- Niet met F5 in VS Code: daar wordt de vraag naar het wachtwoord geannuleerd
  ("Substitution cancelled"). Het script blijft dan ingelogd als de vorige
  gebruiker, waardoor deel 5 (REVOKE en GRANT) niets test.

## Demogebruikers

| Gebruiker | Rol | Mag |
|---|---|---|
| `mivb_app` | app_publiek | vertrekken en storingen lezen via views, gebruikers en favorieten beheren |
| `mivb_beheerder` | beheerder | storingen invoeren en oplossen |
| `mivb_analist` | analist | alles lezen behalve persoonsgegevens, niets wijzigen |

De demowachtwoorden staan bewust in [08_rollen_en_gebruikers.sql](sql/08_rollen_en_gebruikers.sql),
zodat de tests zonder extra stappen werken. In een echte omgeving hoort dat niet.

## Documentatie

- [docs/use_case.md](docs/use_case.md): de use case
- [docs/ontwerpkeuzes.md](docs/ontwerpkeuzes.md): elke keuze met de reden erachter
- [docs/datamodel.md](docs/datamodel.md): het fysieke datamodel (Mermaid, rendert op GitHub)
- [docs/erd_conceptueel.drawio](docs/erd_conceptueel.drawio): het conceptuele ERD in Barker-notatie (openen met draw.io)
- [docs/erd_conceptueel.png](docs/erd_conceptueel.png): export van het conceptuele ERD
- [docs/bronnen.md](docs/bronnen.md): gebruikte bronnen
