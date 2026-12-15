# Ontwerpkeuzes

Bij elke keuze: wat ik gekozen heb en waarom. Aanvullen tijdens het bouwen.

## Waarom relationeel?

### De data en de eisen

- **De data is sterk verbonden.** Een rit komt langs veel haltes, en een halte krijgt veel ritten: rit en halte zijn veel-op-veel verbonden via doortocht (1,5 miljoen rijen). Daarnaast verwijzen ritten naar lijnen en dienstregelingen, en favorieten en storingen naar haltes en lijnen.
- **De kernvraag loopt dwars door de data.** "Welke vertrekken zijn er aan deze halte, op deze dag, vanaf dit uur?" combineert doortocht, rit, lijn en dienstregeling. Joins en een index op (halte_id, vertrek_sec) zijn daar precies voor gemaakt.
- **De dienstregeling is logica, geen lijst.** Welke rit op welke dag rijdt, volgt uit een weekpatroon met uitzonderingen. Relationeel rekent een (materialized) view dat één keer uit (`mv_actieve_dienst`).
- **De regels moeten in de databank zitten, niet in de app:** sleutels, CHECKs over meerdere kolommen, de teller van favorieten en rechten per kolom.

### Vergelijking met een documentmodel (MongoDB)

Er zijn drie manieren om de doortochten als documenten te bewaren (embedding of referencing):

| Model | Voordeel | Probleem voor de kernvraag |
|---|---|---|
| **Inbedden:** doortochten in elk rit-document (73.322 documenten, elk ±21 doortochten) | één rit met al zijn haltes is één document | multikey-index op `doortochten.halte_id` vindt de ritten, maar elk document moet openvouwen (`$unwind`), en je krijgt telkens de hele rit terug |
| **Verwijzen:** aparte collectie doortochten met een verwijzing naar de rit (1,5 miljoen documenten) | index op (halte_id, vertrek_sec) werkt goed; dit is in feite onze tabel doortocht | lijn, bestemming en dienstregeling zitten elders: ofwel `$lookup` (een join), ofwel die velden 1,5 miljoen keer kopiëren |
| **Per halte:** één document per halte met haar vertrekken | past precies bij de vraag | een drukke halte (Montgomery) heeft duizenden vertrekken per dag over 28 dagen: risico op de limiet van 16 MB per document, en elke rit staat dubbel bij elke halte |

In alle drie de modellen moet de logica van de dienstregeling in de app of in een aggregatiepipeline.

### Wat de relationele databank hier zelf afdwingt

| In dit project | In MongoDB |
|---|---|
| **Foreign keys** en ON DELETE CASCADE (recht op vergetelheid) | geen foreign keys; de app moet verwijzingen en het opruimen zelf bewaken |
| **CHECKs over meerdere kolommen** (`ck_storing_doel`, `ck_storing_eind` samen met de trigger voor de eindtijd) | JSON Schema-validatie controleert velden, maar regels over meerdere velden zijn moeilijker |
| **Materialized view** met eigen statistieken | views worden bij elke vraag opnieuw uitgerekend; iets gelijkaardigs moet je zelf bouwen met `$merge` |
| **Triggers** in de databank (de teller van favorieten) | geen triggers in de server; change streams zijn code buiten de databank, dus de teller komt in de app, waar hij vervalst kan worden |
| **Rechten per kolom** (`GRANT UPDATE (naam) ON gebruiker`) | rechten per database of collectie, niet per veld |

### Wanneer NoSQL wel beter zou zijn

- **Realtime data**, zoals de posities van voertuigen (GTFS-Realtime): veel schrijfacties per seconde, data die snel veroudert, geen joins of constraints nodig.
- **Een wisselende structuur**, bijvoorbeeld de feeds van veel vervoermaatschappijen met elk eigen extra velden.
- **Eén scherm is precies één document**, zoals de detailpagina van één rit, of een vooraf berekend vertrekbord per halte als cache voor de app.
- **Horizontaal schalen** over veel servers, bijvoorbeeld voor alle vervoersnetten van een land.

### Besluit

Deze data is sterk relationeel, de kernvraag heeft joins nodig, en de belangrijkste regels wil ik in de databank zelf afdwingen. Daarom is een relationele databank hier de betere keuze. Een documentdatabank zou pas zinvol zijn naast deze databank, voor realtime data of als cache.

## Dataset

- **Bron:** GTFS-dienstregeling van de MIVB (STIB/MIVB), gedownload via de Mobility Database (feed mdb-1088, versie van 17/03/2026, dienstregeling 16/03/2026 – 12/04/2026).
- **Waarom deze dataset:** echte, lokale data met een duidelijke relationele structuur. `stop_times` bevat ±1,56 miljoen rijen, genoeg om de impact van indexen meetbaar te maken.

## Wat ik overneem en wat niet

| GTFS-bestand | Keuze | Reden |
|---|---|---|
| routes, trips, stop_times, stops | Overgenomen | Kern van de use case |
| calendar, calendar_dates | Overgenomen | Nodig om te bepalen of een rit op een datum rijdt |
| translations | Verwerkt in `halte` (`naam_fr`, `naam_nl`) | Generieke vertaaltabel (EAV) is omslachtig om op te queryen; twee kolommen volstaan voor een tweetalige stad |
| agency | Weggelaten | Slechts één maatschappij: een tabel met één rij voegt niets toe |
| feed_info | Weggelaten (vermeld in documentatie) | Metadata over de export, geen applicatiedata |
| shapes | Weggelaten | Enkel nodig voor kaartweergave, valt buiten de use case |
| Lege kolommen (route_desc, route_url, stop_code, stop_desc, zone_id, stop_url) | Weggelaten | Bevatten geen data |
| pickup_type, drop_off_type, timepoint, block_id | Weggelaten | Niet nodig voor de use case |

## Datatypes

- **ID's als VARCHAR2, niet als NUMBER:** `stop_id` heeft voorloopnullen (`0089`) die als getal verloren gaan. `trip_id` lijkt een getal maar is een code: er wordt nooit mee gerekend.
- **Tijden als seconden sinds middernacht (NUMBER):** GTFS-tijden kunnen boven 24:00:00 gaan bij ritten na middernacht (bv. `25:10:00`). Een DATE of TIMESTAMP kan dat niet voorstellen. Seconden zijn bovendien makkelijk te vergelijken en te sorteren.
- **Datums als DATE:** GTFS levert `YYYYMMDD` als tekst; omgezet bij het importeren.
- **`route_type` naar een opzoektabel `vervoerstype`:** de codes 0/1/3 zijn betekenisloos zonder uitleg; een opzoektabel maakt het leesbaar en afdwingbaar via een foreign key.

## Eigen toevoegingen

- `gebruiker` en `favoriete_halte`: reizigers kunnen haltes bewaren (veel-op-veel via een koppeltabel).
- `storing`: beheerders melden storingen per lijn of halte. CHECK-constraint: minstens één van beide moet ingevuld zijn.
- `halte.aantal_favorieten`: bij hoeveel gebruikers een halte favoriet is, bijgehouden door een trigger (zie Triggers).

## Werkwijze import

- Eerst ruwe import in staging-tabellen (alle kolommen VARCHAR2), daarna transformatie naar het eigen model met INSERT ... SELECT. Zo faalt de import niet op datatypes en zijn importeren en modelleren gescheiden.

## Resultaten controle staging (tests/01_controle_staging.sql)

| Controle | Resultaat | Gevolg voor het datamodel |
|---|---|---|
| Aantal rijen | 86 lijnen, 2.752 haltes, 73.322 ritten, 1.559.649 doortochten, 339 dienstregelingen, 538 uitzonderingen | Alles volledig geladen (stop_times = 1.559.650 regels min de header) |
| Max. lengte codes | route_id 2, service_id 9, trip_id 18, stop_id 7, stop_name 35 | Lengtes: lijn_id VARCHAR2(10), service_id VARCHAR2(10), rit_id VARCHAR2(20), halte_id VARCHAR2(10), namen VARCHAR2(100). Kleine marge voor latere versies van de dataset |
| Hoogste volgnummer in een rit | 40 | NUMBER(3) volstaat |
| Doortochten na middernacht | 51.497, laatste vertrek om 27:58:00 | Bevestigt de keuze voor seconden sinds middernacht: een DATE kan 27:58 niet voorstellen. 27:58:00 = 100.680 s, dus NUMBER(6) volstaat |
| service_id's enkel in calendar_dates | 0 | Foreign key van dienstregeling_uitzondering naar dienstregeling kan zonder uitzonderingen |
| Ontbrekende parent_stations | 0 | Zelfverwijzende foreign key op halte kan |
| Doortochten met onbekende rit of halte | 0 / 0 | Alle foreign keys op doortocht kunnen afgedwongen worden |
| Haltes met voorloopnul | 238 | Bevestigt VARCHAR2 voor halte_id |
| location_type | 2.439 haltes/perrons (0), 70 stations (1), 243 ingangen/uitgangen (2) | De eerste CHECK-constraint liet enkel 0 en 1 toe en weigerde daardoor de import. De constraint volgt nu de GTFS-specificatie (0–4), niet enkel de waarden die vandaag voorkomen, zodat een volgende versie van de dataset ook geldig blijft |
| Vertalingen | stop_name: 1.089 fr + 1.089 nl; route_long_name: 84 fr + 84 nl (van 86 lijnen); agency: genegeerd | Vertalingen hangen aan de naam (field_value), niet aan het id: veel haltes delen dezelfde naam (2.752 haltes, 1.089 namen). Koppelen via de naam. Zonder vertaling blijft naam_nl leeg (NULL); de views vallen dan terug op de Franse naam |

## Staging en import

- De GTFS-kolom `date` (calendar_dates) heet in staging `datum`, omdat DATE een gereserveerd woord is in Oracle.
- stop_times wordt geladen met SQL*Loader in `DIRECT=TRUE`-modus: direct path load schrijft rechtstreeks naar de datablokken en is veel sneller bij 1,5 miljoen rijen.
- De control files gebruiken `TRUNCATE`, zodat opnieuw laden geen dubbele rijen geeft.

## Vereenvoudiging na feedback van de docent

Bij de verdediging vond de docent sommige code omslachtig. Daarop is het volgende aangepast:

| Wat | Vroeger | Nu | Waarom |
|---|---|---|---|
| Weekdagen van een dienst | 7 kolommen `maandag` … `zondag` in `dienstregeling`, elk 0 of 1 (zoals GTFS) | aparte tabel `dienstregeling_dag (service_id, weekdag)`, één rij per dag waarop de dienst rijdt | 7 kolommen van hetzelfde soort is een herhalende groep; met een rij per dag volstaat een gewone join, zonder `DECODE` |
| Datums in de materialized view | geneste subqueries rond `CONNECT BY LEVEL` | `WITH periode AS (...), dagen AS (...)`: elke stap een naam | leesbaarder, zelfde resultaat |
| Vertalingen in 04 | 4 keer een `LEFT JOIN` op een subquery met `GROUP BY` | per kolom een korte subquery: "zoek de vertaling van deze naam" | korter; geen vertaling geeft gewoon NULL |
| Tijdomrekening in 04 | 6 keer `LPAD(...)` | `LPAD` één keer in een binnenste SELECT | minder herhaling |
| Opruimen bovenaan 01, 02, 04, 05, 06, 08 | PL/SQL-lussen over de data dictionary met `EXECUTE IMMEDIATE` (in 08 met collecties en foutcodes) | gewone `DROP`-opdrachten en `EXEC` | rechtstreeks leesbaar. Prijs: bestaat een object nog niet, dan geeft de DROP een onschuldige foutmelding (zie README). Oracle 21c kent nog geen `DROP ... IF EXISTS` (pas vanaf 23ai) |

De metingen in dit document zijn gedaan met de vorige versie. De meting van de materialized view (test 10) vergelijkt nu met een gewone view zonder `DECODE`; zie die sectie.

## Datamodel (sql/02_model_tabellen.sql)

- **Natuurlijke sleutels voor de GTFS-tabellen.** De GTFS-codes zijn uniek en stabiel binnen één dataset en blijven dus de primaire sleutel. Surrogaatsleutels overwogen: ze zouden `doortocht` en de indexen erop ruwweg 20 à 30 MB kleiner maken, maar elke koppeling bij de import vraagt dan een extra join op de GTFS-code. Bij deze datasetgrootte weegt die winst niet op tegen de extra complexiteit.
- **Surrogaatsleutels voor de eigen tabellen** (gebruiker, storing): daar bestaat geen natuurlijke code. Een e-mailadres kan veranderen en is daarom een UNIQUE-constraint, geen PK.
- **Weekdagen in een aparte tabel `dienstregeling_dag`** (service_id, weekdag), met weekdag 0 = maandag … 6 = zondag en een CHECK op 0–6. GTFS levert 7 kolommen met 0 of 1; dat is een herhalende groep. Met één rij per rijdende dag is de vraag "rijdt deze dienst op deze datum?" een gewone join op `datum - TRUNC(datum, 'IW')`. Oracle 21c heeft bovendien geen BOOLEAN-kolom in tabellen, dus 7 ja/nee-kolommen hadden elk een `NUMBER(1)` met een CHECK nodig. Prijs: een vraag als "rijdt deze dienst op maandag?" is nu een opzoeking in plaats van een kolom (zie test 05, query 9 en 10).
- **`lijn` krijgt `lange_naam_fr` en `lange_naam_nl`**, net zoals `halte`: de vertalingen bestaan voor beide.
- **Benoemde constraints** (pk_, fk_, uk_, ck_): een fout zoals `CK_STORING_DOEL violated` zegt meteen wat er mis is, en ze zijn herkenbaar in USER_CONSTRAINTS.
- **ON DELETE CASCADE enkel bij identificerende relaties** (rit → doortocht, dienstregeling → weekdagen en uitzonderingen, gebruiker → favoriete_halte): die rijen hebben geen betekenis zonder hun ouder. Bij de andere relaties niet: een lijn verwijderen waaraan nog ritten hangen moet geweigerd worden.
- **CHECK-constraints dwingen bedrijfsregels af in de database**, niet enkel in de applicatie: een storing heeft minstens een lijn of halte; een opgeloste storing heeft een eindtijd en een actieve niet; vertrek kan niet vóór aankomst liggen.
- **Foreign keys krijgen in Oracle geen automatische index** (PK en UNIQUE wel). Indexen op FK-kolommen zoals `doortocht.halte_id` komen bewust in 05_indexen.sql, zodat het effect meetbaar is.

## IDENTITY-kolommen (sql/02_model_tabellen.sql)

- **IDENTITY-kolom voor de surrogaatsleutels** van gebruiker en storing (aangepast na de mail van de docent aan alle studenten; W. Hambrouck, persoonlijke communicatie, 22 november 2026): Oracle nummert zelf, een INSERT zonder id krijgt automatisch het volgende nummer. Een aparte sequence met `DEFAULT seq.NEXTVAL` doet niets meer dan dat, en is dus een omweg: een extra object om aan te maken, op te ruimen en rechten op te geven. Er is geen sequence in het project die meer doet dan nummeren, daarom is 03_sequences.sql geschrapt.
- **GENERATED ALWAYS en niet BY DEFAULT:** met ALWAYS kiest Oracle het id altijd zelf; een INSERT met een eigen id geeft ORA-32795. Met BY DEFAULT mag je zelf een id meegeven, maar dan kan dat later botsen met een nummer dat Oracle zelf uitdeelt (ORA-00001). Geen enkele toepassing heeft een reden om zelf een id te kiezen, en de tabellen worden nooit uit een andere bron met bestaande id's geladen. ALWAYS sluit die fout dus volledig uit. Dat Oracle dan ORA-32795 geeft, test het project niet apart: dat garandeert Oracle zelf.
- **Geen extra rechten nodig om rijen toe te voegen:** wie INSERT heeft op de tabel, kan rijen toevoegen. Bij een `DEFAULT seq.NEXTVAL` is dat anders: volgens de documentatie van CREATE TABLE heeft wie zo'n DEFAULT gebruikt "the INSERT privilege on the table and the SELECT privilege on the sequence" nodig. Een identity-kolom mag niet gecombineerd worden met een DEFAULT, en voor de interne sequence vermeldt de documentatie geen apart recht. tests/07_controle_security.sql bevestigt dat in de praktijk (zie 09_grants.sql).
- **CREATE SEQUENCE blijft nodig voor MIVB:** de documentatie van CREATE TABLE noemt bij de vereisten enkel het recht CREATE TABLE. In de praktijk klopt dat niet: een gebruiker met enkel CREATE SESSION en CREATE TABLE krijgt ORA-01031 (insufficient privileges) bij een CREATE TABLE met een identity-kolom; met CREATE SEQUENCE erbij lukt dezelfde opdracht wel. Oracle maakt voor de identity-kolom intern een sequence aan, en daarvoor gebruikt hij het recht van de eigenaar. Getest met twee tijdelijke gebruikers in tests/08_controle_identity_recht.sql (Oracle Database 21c XE). Daarom houdt 00_users_en_rollen.sql CREATE SEQUENCE in de rechten van MIVB, ook al maakt het project zelf geen sequences meer aan. Wie daarna rijen toevoegt, heeft dat recht niet nodig (zie hieronder).
- **Interne sequence:** Oracle maakt per identity-kolom een systeemsequence (ISEQ$$_...), zichtbaar in USER_TAB_IDENTITY_COLS. Die hoort bij de tabel en verdwijnt mee bij een DROP TABLE, zodat het opruimblok van 02 volstaat.
- **Gaten in de nummering:** ook een identity-kolom houdt standaard 20 nummers in het geheugen klaar (CACHE 20), en een teruggedraaide insert geeft zijn nummer niet terug. Na een herstart of ROLLBACK kunnen er dus gaten zijn. Geen probleem: een surrogaatsleutel moet uniek zijn, niet aaneensluitend.

## Transformatie (sql/04_transformatie.sql)

- **Van staging naar model met INSERT ... SELECT**, met de omzetting naar de juiste datatypes in de SELECT. Fouten in de data komen zo als duidelijke Oracle-fout boven, in plaats van stil verkeerde waarden in te laden.
- **Tijden:** `'HH:MM:SS'` wordt `uur*3600 + minuut*60 + seconde`. Een binnenste SELECT maakt met LPAD eerst van `4:26:00` een `04:26:00`, zodat de buitenste SELECT met SUBSTR op vaste posities kan knippen.
- **Weekdagen:** voor elke 1 in de kolommen monday … sunday komt er een rij in `dienstregeling_dag`: zeven korte SELECTs, onder elkaar geplakt met UNION ALL. Test 03 controleert dat het aantal enen (839) gelijk is aan het aantal rijen.
- **Decimaalteken:** de coördinaten gebruiken een punt. Met Belgische instellingen verwacht Oracle een komma, daarom zet het script `NLS_NUMERIC_CHARACTERS` voor de sessie vast.
- **Vertalingen:** opgezocht via de originele tekst (`field_value`), met per taal een korte subquery in de SELECT. Is er geen vertaling, dan geeft die NULL en komt de halte of lijn toch mee (een gewone JOIN zou ze laten wegvallen). `MAX(translation)` garandeert één waarde per naam, ook als een naam ooit twee vertalingen zou hebben. Een ontbrekende vertaling blijft NULL: "geen vertaling bekend" is iets anders dan "de Nederlandse naam is gelijk aan de Franse". De views vullen het op met COALESCE.
- **Haltes in twee stappen:** eerst alle haltes zonder station, daarna `station_id` invullen met een UPDATE. Bij de zelfverwijzing moet het station al bestaan voor een perron ernaar kan verwijzen; zo speelt de volgorde van de rijen geen rol.
- **Herhaalbaar:** het script maakt de tabellen eerst leeg, kinderen voor ouders. `doortocht` met TRUNCATE (snel, geen undo, kan omdat geen enkele tabel ernaar verwijst); de andere met DELETE, omdat TRUNCATE niet mag op een tabel waarnaar een foreign key verwijst.
- **Geen `APPEND`-hint voor doortocht:** een direct-path insert wordt door Oracle genegeerd zolang er foreign keys op de tabel staan. Constraints tijdelijk uitschakelen zou sneller zijn, maar dan controleert de database de data niet bij het laden.
- **De primaire sleutel van doortocht herbouwen na het laden** (`ALTER INDEX pk_doortocht REBUILD`): tijdens het laden groeit die rij per rij met half gevulde blokken. Gemeten: van 104 naar 56 MB. De andere indexen maakt 05 daarna vers aan; daarom moet 05 na elke 04 opnieuw.
- **Statistieken verzamelen na het laden** (`DBMS_STATS.GATHER_SCHEMA_STATS`): de optimizer baseert zijn uitvoeringsplan op statistieken. Zonder actuele statistieken zijn de EXPLAIN PLAN-metingen bij de indexen niet betrouwbaar.

## Indexen (sql/05_indexen.sql)

- **Kernindex `idx_doortocht_halte_vertrek` op (halte_id, vertrek_sec)** voor de hoofdvraag van de app: de volgende vertrekken aan een halte.
  - halte_id eerst, omdat daarop met `=` gezocht wordt; vertrek_sec tweede, omdat daarop een bereik (`>=`) en de sortering slaan. Binnen één halte staan de tijden dan al gesorteerd in de index, zodat Oracle kan stoppen na 10 rijen zonder aparte SORT-stap.
  - Omgekeerde volgorde (vertrek_sec, halte_id) werkt veel slechter: binnen eenzelfde tijdstip staan alle haltes door elkaar.
  - Dient tegelijk als index op de foreign key `fk_doortocht_halte`, omdat halte_id de eerste kolom is.
- **Indexen op foreign keys:** Oracle maakt ze niet automatisch. Zonder index is een join op die kolom een full table scan, en bij een DELETE of UPDATE van de ouderrij vergrendelt Oracle de volledige kindtabel. Geen extra index waar de FK al de eerste kolom van een PK is (doortocht.rit_id, favoriete_halte.gebruiker_id, dienstregeling_uitzondering.service_id, dienstregeling_dag.service_id).
- **Bewust geen index** op haltenamen (2.752 rijen: een full scan is al snel), op vertrek_sec alleen, en op kolommen met weinig verschillende waarden (richting, status).
- **Prijs van een index:** extra opslag en tragere schrijfoperaties, omdat elke INSERT/UPDATE/DELETE ook de index moet bijwerken. Daarom enkel indexen die een concrete query uit de use case ondersteunen.

### Meting (tests/04_performantie_indexen.sql)

Dezelfde kernquery voor 50 haltes, tweede ronde gemeten (data al in het geheugen):

| Situatie | Toegangspad (EXPLAIN PLAN) | Geschatte kost | Tijd voor 50 zoekopdrachten |
|---|---|---|---|
| A. Geen index | TABLE ACCESS FULL op doortocht, HASH JOIN, WINDOW SORT | 2648 | 1,04 s |
| B. Index op halte_id | INDEX RANGE SCAN, daarna sorteren van alle ±540 doortochten (WINDOW SORT) | 327 | 0,09 s |
| C. Index op (halte_id, vertrek_sec) | INDEX RANGE SCAN zonder sortering, stopt na 10 rijen (WINDOW NOSORT STOPKEY); NESTED LOOPS via PK_RIT | 34 | < 0,01 s |

- **B → C:** bij B haalt Oracle alle doortochten van de halte op en sorteert ze; bij C staan ze al in volgorde in de index en stopt Oracle na 10 rijen (STOPKEY). Dit toont dat de volgorde van de kolommen in de index ertoe doet.
- **Ook de join verandert:** bij A en B joint Oracle met RIT via een HASH JOIN (full scan van 73.322 ritten), omdat het ±540 rijen verwacht. Bij C zijn het er nog 10, en kiest de optimizer NESTED LOOPS met een opzoeking per rit via PK_RIT. De optimizer kiest zijn aanpak op basis van het verwachte aantal rijen.
- **Tijden:** zonder index lijkt 1 s voor 50 zoekopdrachten nog snel, omdat de tabel volledig in het geheugen zit. Het verschil zit in de kost (factor 78) en in schaalbaarheid: met veel gelijktijdige gebruikers betekent A een full scan van 1,5 miljoen rijen per zoekopdracht.

Grootte: tabel doortocht 72 MB, idx_doortocht_halte_vertrek 37 MB, pk_doortocht 104 MB na het laden en 56 MB na `ALTER INDEX ... REBUILD`.
- Het grootste deel van het verschil komt door het laden: de PK bestond al en groeide rij per rij, met half gevulde blokken na elke splitsing. De andere index werd achteraf in één keer gebouwd en is daardoor compact. Daarom herbouwt 04_transformatie.sql de primaire sleutel van doortocht na het laden.
- Het resterende verschil (56 tegenover 37 MB) komt door de lange natuurlijke sleutel (rit_id, tot 18 tekens). Surrogaatsleutels zouden naar schatting 35–45 MB besparen; bewust niet gedaan, omdat dat ruim binnen de limieten valt en de import eenvoudiger houdt.

### Uitvoeringsplan van de kernquery via v_vertrekken (D5)

Dezelfde kernquery, maar nu via de view `v_vertrekken` (halte 0089, 18/03, vanaf 8:00).

*Deze analyse gebeurde met de eerste versie: v_actieve_dienst was toen een gewone view, en de weekdagen stonden nog in 7 kolommen, gekozen met een `DECODE`. Ze verklaart waarom de materialized view en later de tabel `dienstregeling_dag` er gekomen zijn.*

**Wat ik zag.** EXPLAIN PLAN koos een plan zonder de kernindex (plan hash 2578046037, kost 510): Oracle begon bij `v_actieve_dienst`, zocht alle ritten van die diensten via `IDX_RIT_SERVICE` en controleerde per rit via `PK_DOORTOCHT` of hij langs halte 0089 komt.

**Hoe ik de oorzaak zocht.**
- *Nieuwe statistieken?* `USER_TABLES.LAST_ANALYZED` toonde dat de automatische statistiekenjob van Oracle (onderhoudsvenster van zaterdag 31/10) de tabellen opnieuw geanalyseerd had, met nieuwe histogrammen op o.a. `RIT.SERVICE_ID`. Met `DBMS_STATS.RESTORE_TABLE_STATS` de statistieken van 28/10 teruggezet: hetzelfde plan. De nieuwe statistieken waren dus niet de oorzaak.
- *Ontbreekt de index?* Nee: `USER_INDEXES` toont hem als VALID en VISIBLE.
- *Kiest de optimizer bewust?* Ja: met een hint (`INDEX(v_vertrekken.d idx_doortocht_halte_vertrek)`) gebruikt het plan de index, maar met een hogere geschatte kost (580 tegenover 510).

**De oorzaak: een verkeerde schatting in `v_actieve_dienst`.** Het werkelijke plan (`DBMS_XPLAN.DISPLAY_CURSOR` met `ALLSTATS LAST`) toont geschatte (E-Rows) naast echte (A-Rows) aantallen:

| Stap | Geschat | Echt |
|---|---|---|
| diensten volgens het weekpatroon (filter met `DECODE` op de weekdag) | 1 | 90 |
| `v_actieve_dienst` (na uitzonderingen) | 13 | 75 |

Oracle kan uit de statistieken niet afleiden hoeveel diensten er op een bepaalde weekdag rijden: de `DECODE` verbergt dat. Met 13 diensten lijkt de weg via `IDX_RIT_SERVICE` goedkoop; met de echte 75 zijn dat ±18.000 ritten om te controleren.

**De meting.** Beide plannen voor 50 haltes, tweede ronde: zonder hint 0,15 s, met hint 0,16 s, telkens 480 rijen. Geen verschil.

**Waarom geen verschil: een adaptief plan.** Het werkelijke plan (plan hash 3025061342) is een *adaptive plan*. Op drie plaatsen telt een STATISTICS COLLECTOR tijdens de uitvoering het echte aantal rijen. Omdat er 75 diensten kwamen in plaats van 13, schakelde Oracle om: de weg via `IDX_RIT_SERVICE` werd niet gebruikt, wel `IDX_DOORTOCHT_HALTE_VERTREK`, een full scan van RIT en HASH JOINs. Het plan uit EXPLAIN PLAN is dus nooit uitgevoerd.

**Besluiten.**
- EXPLAIN PLAN is een voorspelling vooraf. Wat er echt gebeurt, toont pas `DISPLAY_CURSOR` met `ALLSTATS LAST`; een lagere kost op papier is geen sneller plan. Meten blijft nodig.
- Via de view duurt de kernquery 0,15 s voor 50 haltes, tegenover < 0,01 s in situatie C rechtstreeks op de tabellen. Het verschil zit niet in de index, maar in `v_actieve_dienst`, die bij elke vraag de datums (`CONNECT BY`), weekdagen en uitzonderingen opnieuw berekent.
- Het adaptieve plan ving de verkeerde schatting hier op, maar dat is niet gegarandeerd bij andere queries. **Opgelost** met een materialized view: zie de sectie Materialized view mv_actieve_dienst.
- Bijkomende controle van de view-logica: aan halte 0089 zijn er 462 doortochten, waarvan 231 overblijven na de controle op een volgende halte. Montgomery is het eindpunt van tram 39 en 44: de helft zijn aankomsten, waar je niet meer kan opstappen, en die laat de view terecht weg.
- Voor `DISPLAY_CURSOR` moet MIVB de cursor cache (`v$sql`) kunnen lezen. Daarvoor kreeg MIVB tijdelijk `SELECT_CATALOG_ROLE` (als SYSTEM), en daarna weer ingetrokken: least privilege, ook voor de eigenaar.

## Views (sql/06_views.sql)

- **Waarom views:** ze verbergen de complexiteit van het model. De app hoeft niet te weten hoe dienstregelingen, uitzonderingen en seconden sinds middernacht werken. Ze zijn ook de basis voor de beveiliging: gebruikers krijgen rechten op views, niet op de tabellen.
- **Vier views:**
  - `v_actieve_dienst`: de lijst (datum, service_id) uit de materialized view `mv_actieve_dienst`, die de periode, de weekdagen (`dienstregeling_dag`) en de uitzonderingen omrekent. Bouwsteen voor de andere views.
  - `v_vertrekken`: hoofdview van de app, alle vertrekken per halte en dienstdag met lijn, bestemming en echt vertrekmoment.
  - `v_ritten_per_lijn_per_uur`: rapport voor de analist.
  - `v_actieve_storingen`: lopende storingen met leesbare namen, zonder de opgeloste storingen.
- **Geen view "vertrekken van vandaag":** de dataset loopt van 16/03 tot 12/04/2026, dus een filter op SYSDATE zou nu niets tonen. De views werken voor elke datum; de app geeft de datum mee. In een echte omgeving wordt de GTFS-feed wekelijks vernieuwd, en valt vandaag altijd binnen de periode.
- **Weekdag via `datum - TRUNC(datum, 'IW')`:** geeft 0 (maandag) tot 6 (zondag), onafhankelijk van de taalinstellingen. `TO_CHAR(datum, 'D')` hangt af van NLS_TERRITORY: in België is maandag 1, in de VS is zondag 1.
- **Datums genereren met `CONNECT BY LEVEL`:** één rij per dag tussen de vroegste start- en laatste einddatum, zonder een aparte kalendertabel. De query staat in stappen met `WITH`: `periode` (eerste en laatste dag) en `dagen` (`eerste + LEVEL - 1`, herhaald tot `laatste - eerste + 1` rijen).
- **UNION in plaats van UNION ALL** in v_actieve_dienst: een dienst die volgens de weekdagen rijdt en ook als extra dag vermeld staat, mag maar één keer voorkomen.
- **Eindhalte weggelaten in v_vertrekken:** de laatste halte van een rit is een aankomst, geen vertrek. Bij de eerste test toonde Montgomery trams 39 en 44 met bestemming MONTGOMERY: ritten die daar eindigen. Een doortocht telt enkel als vertrek als er voor dezelfde rit een doortocht met een hoger volgnummer bestaat (`EXISTS`); die controle gebruikt de primaire sleutel (rit_id, volgnummer), zichtbaar als INDEX RANGE SCAN op PK_DOORTOCHT in het plan. Een eerste versie gebruikte `NOT EXISTS` en hield daardoor net enkel de eindhaltes over; de controlequery toonde dat meteen.
- **Echt vertrekmoment = dienstdag + vertrek_sec / 86400:** GTFS-tijden tellen vanaf het begin van de dienstdag. 27:58 op 18/03 wordt zo correct 19/03 om 03:58.
- **De app filtert op vertrek_sec, niet op vertrekmoment:** vertrekmoment is een berekende kolom, en een voorwaarde daarop kan de index op (halte_id, vertrek_sec) niet gebruiken.
- **View merging, maar niet overal:** v_vertrekken wordt door de optimizer samengevoegd met de query, waardoor de index op (halte_id, vertrek_sec) gebruikt wordt. v_actieve_dienst niet: een view met UNION en CONNECT BY kan niet uitgeschreven worden en wordt apart berekend (VIEW V_ACTIEVE_DIENST in het plan). Daardoor moet Oracle alle ±540 doortochten van de halte ophalen en sorteren (kost 570, tegenover 34 zonder dienstregeling in test C, en 2648 zonder index). Dat is ondertussen opgelost met de materialized view mv_actieve_dienst (zie die sectie).
- **WITH READ ONLY:** via de views kan niemand data wijzigen. Wijzigingen gebeuren enkel rechtstreeks op de tabellen, door wie daar rechten voor heeft.
- **v_ritten_per_lijn_per_uur is geen materialized view:** het rapport aggregeert over 1,5 miljoen doortochten en duurt een tot enkele seconden. Voor een rapport is dat aanvaardbaar. Een materialized view zou het resultaat opslaan en enkel bij een nieuwe import verversen; dat is het alternatief als het rapport vaak opgevraagd wordt.
- **Beperking, bewust niet opgelost:** net na middernacht moet de app eigenlijk twee dienstdagen combineren (de nachtritten van gisteren met tijden > 24:00, en de eerste ritten van vandaag). De view maakt dat mogelijk, maar de logica hoort in de query van de app.

## Materialized view mv_actieve_dienst (sql/06_views.sql)

**Het probleem (eerste versie).** v_actieve_dienst was een gewone view. Bij elke vraag van de app rekende Oracle opnieuw de datums uit (`CONNECT BY`), de weekdagen en de uitzonderingen. Bovendien schatte hij het aantal diensten op een dag veel te laag: EXPLAIN PLAN verwacht **3 tot 13** diensten op 18/03 (afhankelijk van de statistieken, zie de meting en D5), terwijl er **75** rijden. De `DECODE` op de weekdag verbergt dat voor de optimizer. Met zo weinig diensten lijkt de weg via IDX_RIT_SERVICE goedkoop. Daardoor liet Oracle de kernindex IDX_DOORTOCHT_HALTE_VERTREK soms links liggen, en ook als hij ze wel gebruikte, haalde hij alle ±540 doortochten op en sorteerde ze (geen STOPKEY).

**Het ontwerp.**
- **Materialized view:** `mv_actieve_dienst` bewaart het resultaat (2.117 rijen: ±28 dagen × ±75 diensten) in een echte tabel. Daarop heeft Oracle echte statistieken, en hoeft hij bij een vraag niets meer uit te rekenen. `v_actieve_dienst` blijft bestaan als dunne view erop, zodat de rechten van de analist en test 05 blijven werken. `v_vertrekken` en `v_ritten_per_lijn_per_uur` lezen rechtstreeks uit de materialized view.
- **REFRESH ON DEMAND, niet ON COMMIT:** de dienstregeling verandert alleen bij een import. ON COMMIT zou na elke commit op de basistabellen verversen, wat buiten de import nooit nodig is. Daarom ververst `04_transformatie.sql` de materialized view zelf, na het inladen en vóór het verzamelen van de statistieken (stap 7b).
- **REFRESH COMPLETE, niet FAST:** volgens `DBMS_MVIEW.EXPLAIN_MVIEW` kan alleen COMPLETE (REFRESH_COMPLETE = T, alle REFRESH_FAST_... = F). De reden die Oracle geeft is vaag ("the reason why the capability is disabled has escaped analysis"). De documentatie (Data Warehousing Guide, General Restrictions on Fast Refresh) is wel duidelijk: een materialized view met fast refresh "cannot contain a [START WITH ...] CONNECT BY clause" en "cannot contain nested queries that have ANY, ALL, or NOT EXISTS". Onze query bevat beide. Daarnaast gebruikt ze UNION; de documentatie beschrijft fast refresh enkel voor UNION ALL. Dat is geen probleem: alles opnieuw uitrekenen duurde 0,14 à 0,24 s.
- **Unieke index op (datum, service_id):** die bewaakt dat elke dienst maar één keer per dag voorkomt. De app zoekt altijd op één datum, en het plan gebruikt de index (INDEX UNIQUE SCAN op UK_MV_ACTIEVE_DIENST).
- **Statistieken:** 06 verzamelt ze meteen na het aanmaken, en 04 doet het na het verversen (stap 7c). Precies daardoor klopt de schatting: 76 verwacht tegenover 75 echt.
- **Rechten:** MIVB had het systeemrecht CREATE MATERIALIZED VIEW niet. Dat geeft SYSTEM in `00_users_en_rollen.sql`, want MIVB heeft geen admin-rechten en kan zichzelf geen recht geven. De andere gebruikers hebben geen rechten op de materialized view nodig: ze lezen via de views van MIVB.
- **Waarom geen gewone tabel die 04 vult?** Dat zou even snel zijn, maar dan staat de logica (weekpatroon en uitzonderingen) als INSERT ... SELECT in het importscript, los van de rest. Een materialized view houdt de definitie en het resultaat samen, Oracle kent de afhankelijkheid van de basistabellen, en verversen is één aanroep (`DBMS_MVIEW.REFRESH`).
- **Sinds de vereenvoudiging** staat de `DECODE` er niet meer in: de query joint op `dienstregeling_dag`. De materialized view blijft: het resultaat staat klaar en heeft echte statistieken. Of een gewone view zonder `DECODE` nu ook goed geschat wordt, meet test 10 (zie hieronder).
- **Verband met de teller:** dit is ook denormalisatie voor performantie, maar dan berekend op het moment van de import en niet met een trigger per rij. Bij 1,5 miljoen doortochten zou een trigger per rij het inladen fors vertragen (vergelijk de meting in tests/09_performantie_teller.sql).

### Meting (tests/10_performantie_mv.sql)

De oude situatie is tijdelijk nagebootst met twee views die op `_oud` eindigen, net zoals test 04 de indexen even weghaalt.

*De metingen hieronder zijn gedaan met de eerste versie, waarin de gewone view nog een `DECODE` op 7 weekdagkolommen had. Sinds de vereenvoudiging bouwt test 10 de gewone view na met de join op `dienstregeling_dag`; de nieuwe cijfers volgen na de volgende herinstallatie.*

- **Hetzelfde resultaat:** beide versies geven dezelfde 2.117 paren van datum en dienst (0 verschillen in beide richtingen), en voor Montgomery op 18/03 vanaf 8:00 telkens 231 vertrekken.

De test is twee keer uitgevoerd: een eerste keer op de bestaande databank, en een tweede keer na een volledige herinstallatie van nul (12 december 2026).

| | Oud, eerste meting | Oud, na herinstallatie | Nieuw (materialized view, beide metingen) |
|---|---|---|---|
| Geschatte diensten op 18/03 (echt: 75) | 3 | 13 | 76 |
| Plan van de kernquery | via IDX_RIT_SERVICE en PK_DOORTOCHT, **zonder** kernindex, WINDOW SORT | INDEX RANGE SCAN op de kernindex, maar alle ±540 doortochten ophalen en sorteren (WINDOW SORT, **geen** STOPKEY) | INDEX RANGE SCAN op **IDX_DOORTOCHT_HALTE_VERTREK**, WINDOW NOSORT STOPKEY, UK_MV_ACTIEVE_DIENST |
| Geschatte kost | 510 | 580 | 137 |
| Tijd voor 50 haltes (tweede ronde, 480 rijen) | 2,63 s | 0,18 s | 0,01 s |

- **De kernindex wordt altijd gebruikt,** en Oracle kan stoppen na 10 rijen (STOPKEY), zoals in situatie C van test 04.
- **Instabiel tegenover stabiel:** de oude view gaf drie verschillende tijden: 0,15 s (D5), 2,63 s (eerste meting) en 0,18 s (na herinstallatie). Haar plan hangt af van de statistieken van dat moment en van het adaptieve plan, dat tijdens de uitvoering kan omschakelen. Waarom het telkens anders uitkwam, heb ik niet onderzocht (daarvoor is `DISPLAY_CURSOR` nodig). Wel bleef de schatting altijd fout (3 of 13 in plaats van 75). De materialized view gaf beide keren exact hetzelfde: schatting 76, STOPKEY, kost 137, 0,01 s. De grootste winst is dus een voorspelbaar plan. Ook tegenover de snelste oude meting (0,15 s) is de nieuwe versie ruim tien keer sneller.

**De prijs.**
- **Opslag:** 128 KB voor de tabel en 128 KB voor de index. Dat is het minimum dat Oracle per segment reserveert, dus verwaarloosbaar.
- **Verouderde data als je vergeet te verversen.** De test schrapt tijdelijk één dienst op 18/03:

| Moment | Oude view | Materialized view |
|---|---|---|
| Startpunt | 75 | 75 |
| Dienst geschrapt, niet ververst | 74 | **75** (verouderd) |
| Na `DBMS_MVIEW.REFRESH` | 74 | 74 |
| Teruggezet en ververst | 75 | 75 |

- **Oracle waarschuwt niet:** `USER_MVIEWS.STALENESS` bleef de hele tijd UNKNOWN, ook toen de materialized view aantoonbaar verouderd was. Voor zo'n complexe materialized view houdt Oracle dat niet bij. Verversen moet dus vast in het importscript zitten (04, stap 7b), en wie de dienstregeling op een andere manier aanpast, moet zelf `DBMS_MVIEW.REFRESH` uitvoeren (staat in de README).

## Triggers (sql/07_triggers.sql)

- **Twee rij-triggers (FOR EACH ROW):**
  - `trg_storing_eindtijd` (BEFORE UPDATE OF status, op storing): vult de eindtijd in wanneer een storing op OPGELOST gezet wordt, en maakt ze weer leeg bij heropenen.
  - `trg_favoriet_teller` (AFTER INSERT OR DELETE OR UPDATE OF halte_id, op favoriete_halte): houdt `halte.aantal_favorieten` bij, +1 of -1 per favoriet.
- **BEFORE voor de eindtijd:** enkel in een BEFORE-trigger kan :NEW nog aangepast worden voor de rij weggeschreven wordt. De constraint ck_storing_eind eist een eindtijd bij een opgeloste storing; dankzij de trigger volstaat het dat de beheerder enkel de status wijzigt. De constraint blijft de echte garantie, de trigger maakt het gebruiksvriendelijk.
- **Waarom de eindtijd-trigger blijft en de auditlog niet:** dit is een bedrijfsregel over twee kolommen (een opgeloste storing heeft een eindtijd, een actieve niet), dus een uitgebreide check die samen met `ck_storing_eind` afgedwongen wordt (enkel zulke checks, afgedwongen door views of triggers, tellen als nieuw concept; gewone PK, FK en constraints zijn basiskennis; W. Hambrouck, persoonlijke communicatie, 22 november 2026). De status en de eindtijd kunnen zo nooit met elkaar in tegenspraak zijn. De auditlog was geen regel, maar enkel extra boekhouding zonder nood in de use case (zie hieronder).
- **De auditlog is geschrapt** (na de mail van de docent aan alle studenten; W. Hambrouck, persoonlijke communicatie, 22 november 2026). Vroeger schreef `trg_storing_audit` elke INSERT, UPDATE en DELETE op storing weg in een tabel storing_log. Er was geen concrete audit-nood in de use case: niemand moet nagaan wie een storing wanneer wijzigde, en het belangrijkste feit (wanneer een storing opgelost is) staat al in eind_tijd. Een tabel die elke mogelijke wijziging bijhoudt, voegde dus vooral complexiteit toe.
- **In de plaats: een berekend veld voor performantie.** `halte.aantal_favorieten` is wat `SELECT COUNT(*) FROM favoriete_halte WHERE halte_id = ...` zou geven. De trigger houdt het bij, zodat de app populaire haltes kan tonen zonder te tellen.
- **Waarom op favoriete_halte en niet op doortocht:** favorieten veranderen tijdens het gebruik van de app, telkens één rij per keer. Doortocht verandert enkel bij de import van 1,5 miljoen rijen; daar zou een trigger per rij het laden fors vertragen. Voor statische data die zwaar geaggregeerd wordt (zoals v_ritten_per_lijn_per_uur of v_actieve_dienst), past eerder een materialized view die bij de import ververst wordt (zie Views).
- **Bijkomend voordeel voor de privacy:** de analist ziet hoe populair een halte is via de tabel halte, zonder rechten op favoriete_halte, waarin staat wie welke halte bewaart.
- **AFTER voor de teller:** de trigger past de favoriet zelf niet aan, maar een andere tabel. Hij telt enkel wat de controles (PK, FK) doorstaan heeft. Mislukt een INSERT toch (bv. een dubbele favoriet, ORA-00001), dan draait Oracle de hele opdracht terug, ook de aanpassing door de trigger (getest in tests/06_controle_triggers.sql).
- **Rij-trigger en geen statement-trigger:** een statement-trigger loopt één keer per opdracht en kent :OLD en :NEW niet, dus weet niet over welke halte het gaat. Eén INSERT ... SELECT van twee favorieten moet de teller met 2 verhogen (getest).
- **ON DELETE CASCADE:** wordt een gebruiker verwijderd, dan verdwijnen zijn favorieten via de cascade, en ook dan loopt de trigger per rij. De teller blijft dus kloppen bij het recht op vergetelheid (getest).
- **+1/-1 in plaats van opnieuw tellen:** `aantal_favorieten = aantal_favorieten + 1` raakt één rij via de primaire sleutel. Omdat het in één opdracht gebeurt, vergrendelt Oracle die halte; twee gebruikers tegelijk kunnen geen telling verliezen.
- **Eenmalig gelijkzetten:** 07_triggers.sql telt na het aanmaken van de trigger één keer alle bestaande favorieten. Zo klopt de teller ook als de trigger er pas komt nadat er al favorieten zijn.
- **Definer rights:** de trigger werkt met de rechten van MIVB. De app heeft geen UPDATE-recht op halte nodig en kan de teller dus niet zelf vervalsen (getest in tests/07_controle_security.sql). Een CHECK-constraint (`ck_halte_fav`) verbiedt een negatieve teller.
- **In dezelfde transactie:** bij een ROLLBACK verdwijnt de aanpassing van de teller samen met de favoriet.

### Meting (tests/09_performantie_teller.sql)

Of de teller iets oplevert, moest in de praktijk getest worden ("zoals altijd moet je die dingen in de praktijk testen"; W. Hambrouck, persoonlijke communicatie, 22 november 2026). Met een lege favoriete_halte valt er niets te winnen, dus maakt de test dummydata: 20.000 gebruikers die elk 25 keer een halte kiezen, scheef verdeeld zodat sommige haltes veel populairder zijn (Montgomery ±17.000, Simonis ±7.700, ...). Na het weghalen van dubbels zijn dat ±470.000 favorieten. Na afloop verdwijnt alles weer.

**De winst: de 10 populairste haltes opvragen.** Tweede ronde gemeten, net als bij de indexen:

| Manier | Toegangspad (EXPLAIN PLAN) | Geschatte kost | Tijd voor 50 keer de top 10 |
|---|---|---|---|
| A. Tellen (`COUNT(*) ... GROUP BY` op favoriete_halte) | alle 470K favorieten lezen (TABLE ACCESS FULL op favoriete_halte; na de herinstallatie INDEX FAST FULL SCAN op idx_fav_halte), HASH JOIN met halte, HASH GROUP BY, WINDOW SORT | 7021 / 7017 | 1,00 s, 1,03 s en 1,63 s |
| B. Teller lezen (`halte.aantal_favorieten`) | TABLE ACCESS FULL op halte (2.752 rijen), WINDOW SORT | 8 | 0,00 s tot 0,01 s |

- Beide manieren gaven telkens exact dezelfde top 10, en na het inladen klopte de teller bij alle 2.752 haltes (`haltes_fout = 0`).
- B is ongeveer 100 keer sneller in tijd en ongeveer 900 keer goedkoper in geschatte kost. Belangrijker is de schaalbaarheid: A hangt af van het aantal favorieten en wordt trager naarmate de app meer gebruikers krijgt, B hangt enkel af van het aantal haltes.
- Na de herinstallatie las Oracle bij A de index op halte_id (INDEX FAST FULL SCAN) in plaats van de tabel: kleiner, maar nog steeds alle 470.000 favorieten. De conclusie blijft dezelfde.
- Voor de favorieten van één halte is het verschil kleiner, omdat idx_fav_halte die al snel vindt (niet gemeten). De winst zit vooral in de rangschikking over alle haltes.

**De prijs: favorieten inladen.** Dezelfde ±470.000 favorieten in één INSERT ... SELECT, eerst met de trigger uit, daarna met de trigger aan. Vier runs (de vierde na de herinstallatie):

| Run | Zonder trigger | Met trigger |
|---|---|---|
| 1 | 15,68 s | 44,33 s |
| 2 | 25,09 s | 40,55 s |
| 3 | 21,76 s | 41,12 s |
| 4 | 27,75 s | 36,84 s |

- Met de trigger duurt massaal inladen ongeveer 1,3 à 3 keer langer: per favoriet doet Oracle ook nog een UPDATE op halte. De tijden zonder trigger schommelen tussen de runs, de tijden met trigger zijn stabieler (±37–44 s).
- In de app komt een favoriet één voor één binnen; daar is die extra UPDATE via de primaire sleutel niet merkbaar. Dit bevestigt waarom de teller op favoriete_halte staat en niet op doortocht: bij de import van 1,5 miljoen doortochten zou die vertraging wel voelbaar zijn.
- Daarom zet de test de trigger zelf uit bij het opruimen van de dummydata, en zet daarna de teller in één keer gelijk. Bij een grote eenmalige import is dat de betere aanpak.

**Fout in de eerste versie van de meting.** De eerste run gaf voor A "0,00 s voor 50 keer", wat onmogelijk is voor een GROUP BY over 470.000 rijen. Oorzaak: de procedure vergeleek `p_manier = 'A'`, maar kreeg de tekst `'A. Tellen ...'` mee, waardoor ook bij A de query van B liep. Na de correctie (`LIKE 'A%'`) gaf A 1,00 s. Een verdacht resultaat dus eerst nakijken voor je het gelooft.

## Security (sql/08_rollen_en_gebruikers.sql en sql/09_grants.sql)

- **Drie rollen, drie demogebruikers:**

| Rol | Gebruiker | Wie | Mag |
|---|---|---|---|
| app_publiek | mivb_app | de reisinfo-app | vertrekken en actieve storingen lezen (via views), haltes en lijnen lezen, gebruikers registreren/verwijderen, naam wijzigen, favorieten bewaren |
| beheerder | mivb_beheerder | medewerker storingen | storingen invoeren en wijzigen (niet verwijderen), lijnen en haltes opzoeken |
| analist | mivb_analist | rapportering | alles lezen behalve persoonsgegevens, niets wijzigen |

- **Twee scripts, twee gebruikers:** rollen en gebruikers aanmaken vraagt systeemprivileges (CREATE ROLE, CREATE USER), dus dat doet SYSTEM. Objectrechten geeft MIVB, de eigenaar van de objecten. MIVB zelf heeft geen DBA-rechten.
- **Rollen in plaats van rechten per gebruiker:** een tweede beheerder krijgt met één `GRANT beheerder TO ...` alle juiste rechten, en een wijziging aan de rol geldt meteen voor iedereen met die rol.
- **Least privilege:** elke rol krijgt enkel wat zijn taak vraagt. De demogebruikers hebben als systeemprivilege enkel CREATE SESSION, en geen QUOTA: ze bezitten zelf niets.
- **Views als beveiligingslaag:** de app krijgt geen rechten op doortocht, rit of dienstregeling, enkel op v_vertrekken. Ze kan de logica (actieve dienst, eindhalte weglaten) dus niet omzeilen, en ziet enkel de kolommen die de view toont. De views zijn bovendien `WITH READ ONLY`: zelfs als iemand per vergissing INSERT of UPDATE op een view zou krijgen, kan er via de view niets gewijzigd worden.
- **Kolomrechten:** de app mag van gebruiker enkel de naam wijzigen, niet het e-mailadres. De beheerder mag storing_id en start_tijd van een storing niet wijzigen.
- **Geen DELETE op storing voor de beheerder:** een storing wordt opgelost, niet verwijderd, zodat de historiek bewaard blijft.
- **Teller niet te vervalsen:** de app mag favorieten toevoegen en verwijderen, maar heeft geen UPDATE-recht op halte. De trigger past halte.aantal_favorieten aan met de rechten van zijn eigenaar (definer rights).
- **Geen rechten op sequences nodig:** de id's zijn IDENTITY-kolommen. INSERT op de tabel volstaat; bij een `DEFAULT seq.NEXTVAL` zou de gebruiker ook SELECT op die sequence nodig hebben. Dat het werkt, toont tests/07_controle_security.sql: de app voegt een gebruiker toe en de beheerder een storing.
- **Privacy:** de analist ziet gebruiker en favoriete_halte niet: e-mailadressen zijn persoonsgegevens die hij voor rapporten niet nodig heeft. De app mag een gebruiker verwijderen (recht op vergetelheid, GDPR); de favorieten verdwijnen mee via ON DELETE CASCADE.
- **ORA-00942 tegenover ORA-01031:** zonder enig recht op een object meldt Oracle dat het niet bestaat (ORA-00942), zodat een gebruiker zelfs niet te weten komt welke tabellen er zijn. Met SELECT maar zonder bv. UPDATE volgt ORA-01031 (insufficient privileges).
- **Objecten met schemanaam (mivb.v_vertrekken):** de andere gebruikers verwijzen naar de objecten met de naam van het schema ervoor. Alternatieven zijn synoniemen, of `ALTER SESSION SET CURRENT_SCHEMA = mivb` bij het inloggen; voor drie demogebruikers niet nodig.
- **Demowachtwoorden in het script:** bewust, zodat de tests zonder extra stappen werken. In een echte omgeving horen wachtwoorden niet in een script, en zou het app-account bijvoorbeeld via een wallet inloggen.

## Securitytest (`07_controle_security.sql`)

Het script logt achtereenvolgens in als elke demogebruiker (`mivb_app`, `mivb_beheerder` en `mivb_analist`) en controleert per stap of de verwachte uitkomst optreedt: **OK** (actie mag), **ORA-01031** (object is zichtbaar maar de actie mag niet) of **ORA-00942** (geen enkel recht → object is onzichtbaar).

In plaats van `ACCEPT ... HIDE` gebruikt het script de substitutievariabele `&&mivb_pw`. Het voordeel is dat SQL*Plus het wachtwoord slechts één keer vraagt en daarna hergebruikt bij elke `CONNECT`. Het nadeel is dat het wachtwoord in de SQL*Plus-sessie zichtbaar blijft (in tegenstelling tot `HIDE`).

Bij de `REVOKE` en `GRANT` in sectie 5 staat `mivb.` voor de viewnaam (`mivb.v_actieve_storingen`). Dit is nodig omdat die statements als de eigenaar (MIVB) worden uitgevoerd, maar de objectnaam anders niet eenduidig is wanneer de huidige schema-context niet MIVB is.
