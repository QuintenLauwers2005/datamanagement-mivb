-- =====================================================================
-- 02_model_tabellen.sql
-- Uit te voeren als MIVB (connectie "MIVB project"), als script (F5)
--
-- Hier bouwen we het eigenlijke datamodel (zie docs/datamodel.md):
-- de nette tabellen waar de app en de analist mee werken, met de juiste
-- datatypes en regels die verhinderen dat er onzin in komt.
--
-- * Sleutels: we gebruiken gewoon de GTFS-codes (bv. halte 0089).
--   Enkel gebruiker en storing krijgen een volgnummer
--   (een IDENTITY-kolom, zie deel 2).
-- * Elke regel (constraint) krijgt een naam: pk_, fk_, uk_, ck_, nn_.
--   Zo zie je in een foutmelding meteen welke regel er misloopt.
-- * Oracle maakt zelf een index voor primaire en unieke sleutels, maar
--   niet voor foreign keys. Die voegen we toe in 05_indexen.sql.
-- =====================================================================

-- 0. Opruimen
--    Verwijdert de bestaande modeltabellen, zodat je het script opnieuw
--    kan draaien. CASCADE CONSTRAINTS ruimt ook de foreign keys mee op.
--    STORING_LOG staat er nog bij om de oude auditlog op te ruimen in een
--    databank die al een vorige versie van het project had.
--    De materialized view uit 06 hangt van deze tabellen af, dus die gaat
--    eerst weg. 06 maakt ze opnieuw.
BEGIN
  FOR m IN (SELECT mview_name FROM user_mviews WHERE mview_name = 'MV_ACTIEVE_DIENST') LOOP
    EXECUTE IMMEDIATE 'DROP MATERIALIZED VIEW ' || m.mview_name;
  END LOOP;
  FOR t IN (SELECT table_name FROM user_tables
            WHERE table_name IN ('STORING_LOG', 'STORING', 'FAVORIETE_HALTE',
                                 'GEBRUIKER', 'DOORTOCHT', 'RIT', 'HALTE',
                                 'DIENSTREGELING_UITZONDERING', 'DIENSTREGELING',
                                 'LIJN', 'VERVOERSTYPE')) LOOP
    EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' CASCADE CONSTRAINTS PURGE';
  END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- Deel 1: tabellen die gevuld worden met GTFS-data
-- ---------------------------------------------------------------------

-- 1. Vervoerstype: Tram, Metro of Bus
CREATE TABLE vervoerstype (
  type_id  NUMBER(2)    CONSTRAINT pk_vervoerstype PRIMARY KEY,
  naam     VARCHAR2(20) CONSTRAINT nn_vervoerstype_naam NOT NULL,
  CONSTRAINT uk_vervoerstype_naam UNIQUE (naam)
);

-- 2. Lijn: elke tram-, metro- of buslijn
--    Kleuren moeten een geldige hexcode van 6 tekens zijn (bv. FF0000).
CREATE TABLE lijn (
  lijn_id        VARCHAR2(10)  CONSTRAINT pk_lijn PRIMARY KEY,
  korte_naam     VARCHAR2(10)  CONSTRAINT nn_lijn_korte_naam NOT NULL,
  lange_naam_fr  VARCHAR2(100),
  lange_naam_nl  VARCHAR2(100),
  type_id        NUMBER(2)     CONSTRAINT nn_lijn_type NOT NULL,
  kleur          CHAR(6),
  tekstkleur     CHAR(6),
  CONSTRAINT fk_lijn_vervoerstype FOREIGN KEY (type_id) REFERENCES vervoerstype (type_id),
  CONSTRAINT ck_lijn_kleur        CHECK (REGEXP_LIKE(kleur, '^[0-9A-Fa-f]{6}$')),
  CONSTRAINT ck_lijn_tekstkleur   CHECK (REGEXP_LIKE(tekstkleur, '^[0-9A-Fa-f]{6}$'))
);

-- 3. Dienstregeling: op welke weekdagen en in welke periode er gereden wordt
--    Per weekdag een 1 (rijdt) of 0 (rijdt niet).
--    De einddatum mag niet voor de startdatum liggen.
CREATE TABLE dienstregeling (
  service_id  VARCHAR2(10) CONSTRAINT pk_dienstregeling PRIMARY KEY,
  maandag     NUMBER(1) NOT NULL CONSTRAINT ck_dr_maandag   CHECK (maandag   IN (0, 1)),
  dinsdag     NUMBER(1) NOT NULL CONSTRAINT ck_dr_dinsdag   CHECK (dinsdag   IN (0, 1)),
  woensdag    NUMBER(1) NOT NULL CONSTRAINT ck_dr_woensdag  CHECK (woensdag  IN (0, 1)),
  donderdag   NUMBER(1) NOT NULL CONSTRAINT ck_dr_donderdag CHECK (donderdag IN (0, 1)),
  vrijdag     NUMBER(1) NOT NULL CONSTRAINT ck_dr_vrijdag   CHECK (vrijdag   IN (0, 1)),
  zaterdag    NUMBER(1) NOT NULL CONSTRAINT ck_dr_zaterdag  CHECK (zaterdag  IN (0, 1)),
  zondag      NUMBER(1) NOT NULL CONSTRAINT ck_dr_zondag    CHECK (zondag    IN (0, 1)),
  startdatum  DATE      NOT NULL,
  einddatum   DATE      NOT NULL,
  CONSTRAINT ck_dr_periode CHECK (einddatum >= startdatum)
);

-- 4. Uitzonderingen op de dienstregeling (bv. feestdagen)
--    Type 1 = extra dag, type 2 = geschrapte dag.
--    Een uitzondering hoort altijd bij een dienstregeling. Verdwijnt die,
--    dan gaan de uitzonderingen mee (ON DELETE CASCADE).
CREATE TABLE dienstregeling_uitzondering (
  service_id         VARCHAR2(10),
  datum              DATE,
  uitzonderingstype  NUMBER(1) NOT NULL,
  CONSTRAINT pk_dr_uitzondering PRIMARY KEY (service_id, datum),
  CONSTRAINT fk_dru_dienstregeling FOREIGN KEY (service_id)
    REFERENCES dienstregeling (service_id) ON DELETE CASCADE,
  CONSTRAINT ck_dru_type CHECK (uitzonderingstype IN (1, 2))
);

-- 5. Halte: haltes, perrons en stations
--    * halte_id is tekst, anders verdwijnt de voorloopnul (0089 -> 89).
--    * station_id verwijst naar een andere halte: een perron hoort bij
--      een station, en dat station staat ook in deze tabel.
--    * locatietype (GTFS): 0 = halte/perron, 1 = station, 2 = ingang,
--      3 = knooppunt, 4 = instapzone.
--    * Coördinaten moeten binnen de geldige grenzen liggen.
--    * aantal_favorieten: bij hoeveel gebruikers deze halte favoriet is.
--      Dat is een berekend veld: je zou het ook telkens kunnen tellen in
--      favoriete_halte. Een trigger (07_triggers.sql) houdt het bij, zodat
--      het altijd klopt zonder te tellen. Het mag nooit negatief zijn.
CREATE TABLE halte (
  halte_id      VARCHAR2(10)  CONSTRAINT pk_halte PRIMARY KEY,
  naam_fr       VARCHAR2(100) CONSTRAINT nn_halte_naam_fr NOT NULL,
  naam_nl       VARCHAR2(100),
  breedtegraad  NUMBER(9,6)   CONSTRAINT nn_halte_lat NOT NULL,
  lengtegraad   NUMBER(9,6)   CONSTRAINT nn_halte_lon NOT NULL,
  locatietype   NUMBER(1)     DEFAULT 0 NOT NULL,
  station_id    VARCHAR2(10),
  aantal_favorieten NUMBER(10) DEFAULT 0 NOT NULL,
  CONSTRAINT fk_halte_station FOREIGN KEY (station_id) REFERENCES halte (halte_id),
  CONSTRAINT ck_halte_type    CHECK (locatietype IN (0, 1, 2, 3, 4)),
  CONSTRAINT ck_halte_lat     CHECK (breedtegraad BETWEEN -90 AND 90),
  CONSTRAINT ck_halte_lon     CHECK (lengtegraad BETWEEN -180 AND 180),
  CONSTRAINT ck_halte_fav     CHECK (aantal_favorieten >= 0)
);

-- 6. Rit: één concrete rit van een lijn, in richting 0 of 1
CREATE TABLE rit (
  rit_id      VARCHAR2(20)  CONSTRAINT pk_rit PRIMARY KEY,
  lijn_id     VARCHAR2(10)  CONSTRAINT nn_rit_lijn NOT NULL,
  service_id  VARCHAR2(10)  CONSTRAINT nn_rit_service NOT NULL,
  bestemming  VARCHAR2(100),
  richting    NUMBER(1)     CONSTRAINT nn_rit_richting NOT NULL,
  CONSTRAINT fk_rit_lijn           FOREIGN KEY (lijn_id)    REFERENCES lijn (lijn_id),
  CONSTRAINT fk_rit_dienstregeling FOREIGN KEY (service_id) REFERENCES dienstregeling (service_id),
  CONSTRAINT ck_rit_richting       CHECK (richting IN (0, 1))
);

-- 7. Doortocht: wanneer een rit aan een halte passeert
--    De grootste tabel (ongeveer 1,56 miljoen rijen).
--    Tijden staan in seconden sinds middernacht. GTFS kent tijden zoals
--    27:58 (een nachtrit die nog bij de vorige dag hoort). Een DATE kan
--    dat niet aan, een getal wel: 27:58 = 100 680 seconden.
--    Vertrek mag niet voor aankomst liggen.
CREATE TABLE doortocht (
  rit_id        VARCHAR2(20),
  volgnummer    NUMBER(3),
  halte_id      VARCHAR2(10) CONSTRAINT nn_doortocht_halte NOT NULL,
  aankomst_sec  NUMBER(6)    CONSTRAINT nn_doortocht_aankomst NOT NULL,
  vertrek_sec   NUMBER(6)    CONSTRAINT nn_doortocht_vertrek NOT NULL,
  CONSTRAINT pk_doortocht PRIMARY KEY (rit_id, volgnummer),
  CONSTRAINT fk_doortocht_rit   FOREIGN KEY (rit_id)   REFERENCES rit (rit_id) ON DELETE CASCADE,
  CONSTRAINT fk_doortocht_halte FOREIGN KEY (halte_id) REFERENCES halte (halte_id),
  CONSTRAINT ck_doortocht_tijd  CHECK (aankomst_sec >= 0 AND vertrek_sec >= aankomst_sec)
);

-- ---------------------------------------------------------------------
-- Deel 2: eigen tabellen van de reisinfo-app
-- Deze data komt niet uit GTFS, dus er is geen code die we als sleutel
-- kunnen gebruiken. Daarom krijgt elke rij een volgnummer.
--
-- Dat volgnummer is een IDENTITY-kolom: Oracle nummert zelf 1, 2, 3, ...
-- Je hoeft het id dus nooit mee te geven bij een INSERT.
--
-- GENERATED ALWAYS (en niet BY DEFAULT): Oracle kiest het id ALTIJD zelf.
-- Probeer je toch een id mee te geven, dan krijg je een fout (ORA-32795).
-- Waarom? Met BY DEFAULT mag je wel zelf een id kiezen. Kies je bv. 5,
-- dan botst dat later als Oracle zelf aan 5 komt (ORA-00001). Wij hebben
-- nooit een reden om zelf een id te kiezen, dus sluiten we dat uit.
--
-- Achter de schermen maakt Oracle per identity-kolom een eigen teller
-- (te zien in USER_TAB_IDENTITY_COLS). Die verdwijnt mee met de tabel.
-- Er kunnen gaten in de nummering zitten (bv. na een ROLLBACK of een
-- herstart). Geen probleem: een id moet uniek zijn, niet mooi op rij.
-- ---------------------------------------------------------------------

-- 8. Gebruiker van de app
--    E-mail is verplicht, uniek en moet op een e-mailadres lijken.
CREATE TABLE gebruiker (
  gebruiker_id   NUMBER(10)    GENERATED ALWAYS AS IDENTITY
                               CONSTRAINT pk_gebruiker PRIMARY KEY,
  email          VARCHAR2(255) CONSTRAINT nn_gebruiker_email NOT NULL,
  naam           VARCHAR2(100),
  aangemaakt_op  DATE          DEFAULT SYSDATE NOT NULL,
  CONSTRAINT uk_gebruiker_email UNIQUE (email),
  CONSTRAINT ck_gebruiker_email CHECK (email LIKE '_%@_%._%')
);

-- 9. Favoriete haltes van een gebruiker
--    Koppeltabel: een gebruiker heeft meerdere favorieten, een halte kan
--    bij meerdere gebruikers favoriet zijn. Wordt een gebruiker verwijderd,
--    dan gaan zijn favorieten mee (ON DELETE CASCADE).
--    Elke toegevoegde of verwijderde favoriet past halte.aantal_favorieten
--    aan, via een trigger (07_triggers.sql).
CREATE TABLE favoriete_halte (
  gebruiker_id   NUMBER(10),
  halte_id       VARCHAR2(10),
  toegevoegd_op  DATE DEFAULT SYSDATE NOT NULL,
  CONSTRAINT pk_favoriete_halte PRIMARY KEY (gebruiker_id, halte_id),
  CONSTRAINT fk_fav_gebruiker FOREIGN KEY (gebruiker_id)
    REFERENCES gebruiker (gebruiker_id) ON DELETE CASCADE,
  CONSTRAINT fk_fav_halte FOREIGN KEY (halte_id) REFERENCES halte (halte_id)
);

-- 10. Storing: een melding van een beheerder
--     * Gaat over een lijn, een halte of allebei (minstens één van de twee).
--     * Status is ACTIEF of OPGELOST.
--     * Actief = nog geen eindtijd. Opgelost = wel een eindtijd, en die
--       ligt niet voor de starttijd.
CREATE TABLE storing (
  storing_id    NUMBER(10)    GENERATED ALWAYS AS IDENTITY
                              CONSTRAINT pk_storing PRIMARY KEY,
  lijn_id       VARCHAR2(10),
  halte_id      VARCHAR2(10),
  omschrijving  VARCHAR2(500) CONSTRAINT nn_storing_omschrijving NOT NULL,
  start_tijd    TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL,
  eind_tijd     TIMESTAMP,
  status        VARCHAR2(10)  DEFAULT 'ACTIEF' NOT NULL,
  CONSTRAINT fk_storing_lijn  FOREIGN KEY (lijn_id)  REFERENCES lijn (lijn_id),
  CONSTRAINT fk_storing_halte FOREIGN KEY (halte_id) REFERENCES halte (halte_id),
  CONSTRAINT ck_storing_doel   CHECK (lijn_id IS NOT NULL OR halte_id IS NOT NULL),
  CONSTRAINT ck_storing_status CHECK (status IN ('ACTIEF', 'OPGELOST')),
  CONSTRAINT ck_storing_eind CHECK (
       (status = 'ACTIEF'   AND eind_tijd IS NULL)
    OR (status = 'OPGELOST' AND eind_tijd IS NOT NULL AND eind_tijd >= start_tijd))
);

-- ---------------------------------------------------------------------
-- 11. Beschrijvingen in de database zelf
--     Zo kan iemand anders later opzoeken wat een tabel of kolom betekent
--     (via USER_TAB_COMMENTS en USER_COL_COMMENTS).
-- ---------------------------------------------------------------------
COMMENT ON TABLE  lijn            IS 'Tram-, metro- en buslijnen van de MIVB (GTFS routes)';
COMMENT ON TABLE  halte           IS 'Haltes, perrons en stations (GTFS stops + vertalingen)';
COMMENT ON TABLE  rit             IS 'Een individuele rit van een lijn (GTFS trips)';
COMMENT ON TABLE  doortocht       IS 'Tijdstip waarop een rit een halte passeert (GTFS stop_times)';
COMMENT ON TABLE  dienstregeling  IS 'Op welke weekdagen en in welke periode ritten rijden (GTFS calendar)';
COMMENT ON TABLE  dienstregeling_uitzondering IS 'Extra of geschrapte dagen (GTFS calendar_dates)';
COMMENT ON TABLE  storing         IS 'Storingen ingevoerd door beheerders';
COMMENT ON COLUMN doortocht.vertrek_sec IS 'Seconden sinds middernacht van de dienstdag; kan groter zijn dan 86400';
COMMENT ON COLUMN halte.station_id      IS 'Verwijst naar het station (locatietype 1) waartoe dit perron behoort';
COMMENT ON COLUMN halte.aantal_favorieten IS 'Bij hoeveel gebruikers deze halte favoriet is; bijgehouden door trg_favoriet_teller';
