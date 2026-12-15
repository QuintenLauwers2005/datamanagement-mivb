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
--    Eerst alles weg, zodat je het script opnieuw kan draaien.
--    * De materialized view uit 06 hangt van deze tabellen af, dus die
--      gaat eerst weg. 06 maakt ze opnieuw.
--    * CASCADE CONSTRAINTS ruimt de foreign keys mee op, dus de volgorde
--      maakt niet uit. PURGE: meteen weg, niet eerst naar de prullenbak.
--    * De allereerste keer bestaat er nog niets. Dan geeft elke DROP een
--      foutmelding (ORA-12003 of ORA-00942). Dat is normaal: het script
--      loopt gewoon verder.
DROP MATERIALIZED VIEW mv_actieve_dienst;
DROP TABLE storing                     CASCADE CONSTRAINTS PURGE;
DROP TABLE favoriete_halte             CASCADE CONSTRAINTS PURGE;
DROP TABLE gebruiker                   CASCADE CONSTRAINTS PURGE;
DROP TABLE doortocht                   CASCADE CONSTRAINTS PURGE;
DROP TABLE rit                         CASCADE CONSTRAINTS PURGE;
DROP TABLE halte                       CASCADE CONSTRAINTS PURGE;
DROP TABLE dienstregeling_uitzondering CASCADE CONSTRAINTS PURGE;
DROP TABLE dienstregeling_dag          CASCADE CONSTRAINTS PURGE;
DROP TABLE dienstregeling              CASCADE CONSTRAINTS PURGE;
DROP TABLE lijn                        CASCADE CONSTRAINTS PURGE;
DROP TABLE vervoerstype                CASCADE CONSTRAINTS PURGE;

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

-- 3. Dienstregeling: in welke periode een dienst rijdt
--    Een dienst (service) is een groep ritten die op dezelfde dagen rijden,
--    bv. "weekdagdienst". De einddatum mag niet voor de startdatum liggen.
CREATE TABLE dienstregeling (
  service_id  VARCHAR2(10) CONSTRAINT pk_dienstregeling PRIMARY KEY,
  startdatum  DATE         NOT NULL,
  einddatum   DATE         NOT NULL,
  CONSTRAINT ck_dr_periode CHECK (einddatum >= startdatum)
);

-- 4. Dienstregeling_dag: op welke weekdagen een dienst rijdt
--    Eén rij per weekdag waarop er gereden wordt: 0 = maandag ... 6 = zondag.
--    Een weekdagdienst heeft dus 5 rijen, een zondagsdienst 1.
--    Waarom niet 7 kolommen maandag ... zondag met 0 of 1, zoals in GTFS?
--    * Zeven kolommen van hetzelfde soort is een herhalende groep: dat is
--      niet genormaliseerd.
--    * Met een rij per dag kan 06_views.sql gewoon joinen op het nummer van
--      de weekdag. Geen DECODE nodig om de juiste kolom te kiezen.
--    Verdwijnt de dienstregeling, dan gaan haar dagen mee (ON DELETE CASCADE).
CREATE TABLE dienstregeling_dag (
  service_id  VARCHAR2(10),
  weekdag     NUMBER(1),
  CONSTRAINT pk_dienstregeling_dag PRIMARY KEY (service_id, weekdag),
  CONSTRAINT fk_drd_dienstregeling FOREIGN KEY (service_id)
    REFERENCES dienstregeling (service_id) ON DELETE CASCADE,
  CONSTRAINT ck_drd_weekdag CHECK (weekdag BETWEEN 0 AND 6)
);

-- 5. Uitzonderingen op de dienstregeling (bv. feestdagen)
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

-- 6. Halte: haltes, perrons en stations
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

-- 7. Rit: één concrete rit van een lijn, in richting 0 of 1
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

-- 8. Doortocht: wanneer een rit aan een halte passeert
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

-- 9. Gebruiker van de app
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

-- 10. Favoriete haltes van een gebruiker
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

-- 11. Storing: een melding van een beheerder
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
-- 12. Beschrijvingen in de database zelf
--     Zo kan iemand anders later opzoeken wat een tabel of kolom betekent
--     (via USER_TAB_COMMENTS en USER_COL_COMMENTS).
-- ---------------------------------------------------------------------
COMMENT ON TABLE  lijn            IS 'Tram-, metro- en buslijnen van de MIVB (GTFS routes)';
COMMENT ON TABLE  halte           IS 'Haltes, perrons en stations (GTFS stops + vertalingen)';
COMMENT ON TABLE  rit             IS 'Een individuele rit van een lijn (GTFS trips)';
COMMENT ON TABLE  doortocht       IS 'Tijdstip waarop een rit een halte passeert (GTFS stop_times)';
COMMENT ON TABLE  dienstregeling  IS 'In welke periode een dienst rijdt (GTFS calendar)';
COMMENT ON TABLE  dienstregeling_dag IS 'Op welke weekdagen een dienst rijdt, 0 = maandag (GTFS calendar, monday ... sunday)';
COMMENT ON TABLE  dienstregeling_uitzondering IS 'Extra of geschrapte dagen (GTFS calendar_dates)';
COMMENT ON TABLE  storing         IS 'Storingen ingevoerd door beheerders';
COMMENT ON COLUMN doortocht.vertrek_sec IS 'Seconden sinds middernacht van de dienstdag; kan groter zijn dan 86400';
COMMENT ON COLUMN halte.station_id      IS 'Verwijst naar het station (locatietype 1) waartoe dit perron behoort';
COMMENT ON COLUMN halte.aantal_favorieten IS 'Bij hoeveel gebruikers deze halte favoriet is; bijgehouden door trg_favoriet_teller';
