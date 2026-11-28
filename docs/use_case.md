# Use case – MIVB reisinfo-databank

## Waarvoor wordt de databank gebruikt?

De databank is de backend van een reisinfo-app voor het Brusselse openbaar vervoer.
Ze bevat de echte dienstregeling van de MIVB (metro, tram en bus) en beantwoordt
de kernvraag van een reiziger: *welke vertrekken zijn er aan deze halte, op deze
dag, vanaf dit uur?*

De dienstregeling is een momentopname: de GTFS-feed van 16 maart tot 12 april 2026.
In een echte omgeving zou de MIVB-feed regelmatig opnieuw geladen worden, via
dezelfde staging en transformatie. Daarom is de import herhaalbaar.

Daarnaast kunnen reizigers hun favoriete haltes bewaren, en kunnen medewerkers van
de MIVB storingen melden per lijn of per halte. Analisten gebruiken dezelfde data
voor rapporten, bijvoorbeeld het aantal ritten per lijn per uur.

## Wie heeft toegang?

| Wie | Soort | Gebruikt de databank om |
|---|---|---|
| De reisinfo-app (`mivb_app`) | applicatie | vertrekken en storingen te tonen, reizigers te registreren en hun favorieten te bewaren |
| Beheerders (`mivb_beheerder`) | medewerkers | storingen in te voeren en op te lossen |
| Analisten (`mivb_analist`) | medewerkers | rapporten te maken over het aanbod |
| `MIVB` | eigenaar | het schema te bouwen, de dienstregeling in te laden en rechten op de objecten te geven |
| `SYSTEM` | DBA | de gebruikers en rollen aan te maken; dat vraagt systeemprivileges (CREATE USER, CREATE ROLE), die MIVB bewust niet heeft |

De reizigers zelf loggen niet in op de databank: zij gebruiken de app, en de app
spreekt de databank aan met één eigen account.

## Wat is de structuur?

Zie het conceptuele ERD ([erd_conceptueel.png](erd_conceptueel.png), of
[erd_conceptueel.drawio](erd_conceptueel.drawio) om te bewerken) en het fysieke
datamodel ([datamodel.md](datamodel.md)).

Het model bestaat uit twee delen:

- **De dienstregeling**, overgenomen uit GTFS. Een **lijn** (van een
  **vervoerstype**: tram, metro of bus) rijdt **ritten**. Een rit passeert een reeks
  **haltes**; elke passage is een **doortocht** met een aankomst- en vertrektijd.
  Op welke dagen een rit rijdt, staat in de **dienstregeling** met haar
  **uitzonderingen**. Een voorbeeld uit de data: op maandag 6 april 2026
  (Paasmaandag) vervallen alle 99 weekdagregelingen (type 2) en komen er 69
  zondagsregelingen bij (type 1). Dat zijn er evenveel als op een gewone zondag
  (69 op 22 maart): de MIVB rijdt die dag dus een zondagsdienst. Een halte kan bij een station horen.
- **De eigen toevoegingen.** Een **gebruiker** bewaart **favoriete haltes**
  (veel-op-veel). Een **storing** treft een lijn, een halte of allebei (minstens
  één van beide, afgedwongen met een CHECK-constraint). Per halte houdt de
  databank bij hoeveel gebruikers ze als favoriet bewaard hebben
  (`aantal_favorieten`), zodat de app populaire haltes kan tonen en de analist
  de populariteit ziet zonder te weten wie welke halte bewaart.

Daarnaast staan in het schema de **staging-tabellen** (`stg_...`): een ruwe kopie
van de GTFS-bestanden, met enkel VARCHAR2-kolommen. Ze dienen alleen voor de import;
de app en de andere gebruikers krijgen er geen rechten op.

## Welke features zijn nodig?

| Feature | Concept uit de les |
|---|---|
| Snel de vertrekken aan één halte opzoeken tussen 1,5 miljoen doortochten | Indexen |
| De app moet niet weten hoe dienstregelingen en uitzonderingen werken | Views (`v_vertrekken`, `v_actieve_storingen`, `v_ritten_per_lijn_per_uur`), alleen-lezen met `WITH READ ONLY`; de actieve diensten per dag als materialized view, ververst bij elke import |
| Een opgeloste storing krijgt automatisch een eindtijd (uitgebreide check samen met `ck_storing_eind`); per halte staat meteen hoeveel gebruikers ze als favoriet bewaren | Triggers |
| Elke gebruiker ziet en doet enkel wat hij nodig heeft | Security: rollen en rechten |

## Hoe zit het met de veiligheid?

Elke groep krijgt een eigen rol, volgens het principe van **least privilege**:

| Rol | Mag | Mag niet |
|---|---|---|
| `app_publiek` | vertrekken en actieve storingen lezen via views; gebruikers registreren, hun naam wijzigen en verwijderen; favorieten bewaren | de tabellen van de dienstregeling rechtstreeks lezen, een e-mailadres wijzigen, de teller van favorieten zelf aanpassen |
| `beheerder` | storingen invoeren en wijzigen | storingen verwijderen, gebruikersgegevens zien |
| `analist` | alle data lezen voor rapporten, ook hoe populair een halte is | persoonsgegevens (gebruikers en favorieten) zien, iets wijzigen |

- De app leest de **vertrekken en storingen enkel via views** (`v_vertrekken`,
  `v_actieve_storingen`); de onderliggende tabellen (rit, doortocht, dienstregeling,
  storing) ziet ze niet. Halte, lijn en vervoerstype leest ze rechtstreeks, en
  gebruiker en favoriete_halte beheert ze rechtstreeks.
- De views zijn **`WITH READ ONLY`**: wie er rechten op krijgt, kan er enkel mee
  lezen. Ook een fout uitgedeeld recht laat via een view geen wijziging toe.
- **Kolomrechten** beperken wat er gewijzigd mag worden (bijvoorbeeld enkel de naam van een gebruiker).
- De **teller van favorieten** wordt enkel door een trigger bijgewerkt en kan niet
  vervalst worden door de app: die heeft geen UPDATE-recht op halte. De eigenaar
  MIVB en de DBA (SYSTEM) kunnen dat wel; zij moeten dus vertrouwd worden.
- **Privacy:** persoonsgegevens zijn onzichtbaar voor analisten, en een gebruiker
  kan verwijderd worden (recht op vergetelheid); zijn favorieten verdwijnen mee.

Details en motivatie: [ontwerpkeuzes.md](ontwerpkeuzes.md), sectie Security.
