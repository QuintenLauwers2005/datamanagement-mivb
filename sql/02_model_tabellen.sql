-- =====================================================================
-- 02_model_tabellen.sql
-- Uitvoeren als: MIVB (connectie "MIVB project"), als script (F5)
--
-- Wat:    het eigenlijke datamodel (zie docs/datamodel.md): de tabellen
--         met de juiste datatypes en regels (constraints).
-- Let op: verwijdert eerst alle tabellen. Draai daarna opnieuw
--         04 -> 05 -> 06 -> 07 -> 09.
--
-- Leeswijzer constraints (elke regel heeft een naam, zo zie je in een
-- foutmelding meteen welke regel misloopt):
--   pk_  PRIMARY KEY   uniek en verplicht: identificeert de rij
--   fk_  FOREIGN KEY   moet verwijzen naar een bestaande rij in een andere tabel
--   uk_  UNIQUE        geen dubbels
--   ck_  CHECK         voorwaarde die altijd waar moet zijn
--   nn_  NOT NULL      verplicht in te vullen
--   ON DELETE CASCADE  verdwijnt de ouder, dan gaan deze rijen mee
-- =====================================================================

-- 0. Opruimen, zodat je het script opnieuw kan draaien
--    * Eerst de materialized view uit 06: die hangt van deze tabellen af.
--    * CASCADE CONSTRAINTS ruimt de foreign keys mee op: volgorde maakt niet uit.
--    * PURGE: meteen weg, niet eerst naar de prullenbak.
--    Eerste keer: ORA-12003 / ORA-00942 (bestaat niet). Normaal, het script loopt verder.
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
-- Deel 1: tabellen voor de GTFS-data
-- Sleutel = de code uit GTFS zelf (bv. halte 0089).
-- ---------------------------------------------------------------------

-- 1. Vervoerstype: 0 = Tram, 1 = Metro, 3 = Bus
CREATE TABLE vervoerstype (
  type_id  NUMBER(2)    CONSTRAINT pk_vervoerstype PRIMARY KEY,
  naam     VARCHAR2(20) CONSTRAINT nn_vervoerstype_naam NOT NULL,
  CONSTRAINT uk_vervoerstype_naam UNIQUE (naam)
);

-- 2. Lijn: elke tram-, metro- of buslijn
--    REGEXP_LIKE(kleur, '^[0-9A-Fa-f]{6}$'): precies 6 hextekens (bv. FF0000).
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
--    Een dienst (service) = een groep ritten die op dezelfde dagen rijden.
--    ck_dr_periode: de einddatum ligt niet voor de startdatum.
CREATE TABLE dienstregeling (
  service_id  VARCHAR2(10) CONSTRAINT pk_dienstregeling PRIMARY KEY,
  startdatum  DATE         NOT NULL,
  einddatum   DATE         NOT NULL,
  CONSTRAINT ck_dr_periode CHECK (einddatum >= startdatum)
);

-- 4. Dienstregeling_dag: op welke weekdagen een dienst rijdt
--    Eén rij per dag waarop er gereden wordt: 0 = maandag ... 6 = zondag.
--    Een weekdagdienst heeft dus 5 rijen, een zondagsdienst 1.
--    PK (service_id, weekdag): elke dag maar één keer per dienst.
--    Waarom geen 7 kolommen met 0/1 zoals GTFS? Dat is een herhalende
--    groep. Zo kan 06 gewoon joinen op het nummer van de weekdag.
CREATE TABLE dienstregeling_dag (
  service_id  VARCHAR2(10),
  weekdag     NUMBER(1),
  CONSTRAINT pk_dienstregeling_dag PRIMARY KEY (service_id, weekdag),
  CONSTRAINT fk_drd_dienstregeling FOREIGN KEY (service_id)
    REFERENCES dienstregeling (service_id) ON DELETE CASCADE,
  CONSTRAINT ck_drd_weekdag CHECK (weekdag BETWEEN 0 AND 6)
);

-- 5. Uitzonderingen op de dienstregeling (bv. feestdagen)
--    uitzonderingstype: 1 = extra dag, 2 = geschrapte dag.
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
--    * halte_id is tekst: als getal verdwijnt de voorloopnul (0089 -> 89).
--    * fk_halte_station verwijst naar dezelfde tabel: een perron hoort
--      bij een station, en dat station is ook een halte.
--    * locatietype: 0 = halte/perron, 1 = station, 2 = ingang,
--      3 = knooppunt, 4 = instapzone.
--    * aantal_favorieten: wordt bijgehouden door de trigger in 07.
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

-- 8. Doortocht: wanneer een rit aan een halte stopt (± 1,56 miljoen rijen)
--    * PK (rit_id, volgnummer): de hoeveelste halte van die rit.
--    * Tijden in seconden sinds middernacht. GTFS kent 27:58 (nachtrit van
--      de vorige dag); een DATE kan dat niet, een getal wel (= 100680 s).
--    * ck_doortocht_tijd: vertrek ligt niet voor aankomst.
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
-- Deel 2: eigen tabellen van de app
-- Hier bestaat geen code, dus krijgt elke rij een volgnummer:
--   GENERATED ALWAYS AS IDENTITY  Oracle nummert zelf 1, 2, 3, ...
--   ALWAYS: zelf een id meegeven mag niet (ORA-32795). Zo kan een
--           zelfgekozen id later niet botsen met een nummer van Oracle.
-- Gaten in de nummering (na een ROLLBACK) zijn geen probleem.
-- ---------------------------------------------------------------------

-- 9. Gebruiker van de app
--    ck_gebruiker_email: LIKE '_%@_%._%' = iets @ iets . iets
CREATE TABLE gebruiker (
  gebruiker_id   NUMBER(10)    GENERATED ALWAYS AS IDENTITY
                               CONSTRAINT pk_gebruiker PRIMARY KEY,
  email          VARCHAR2(255) CONSTRAINT nn_gebruiker_email NOT NULL,
  naam           VARCHAR2(100),
  aangemaakt_op  DATE          DEFAULT SYSDATE NOT NULL,
  CONSTRAINT uk_gebruiker_email UNIQUE (email),
  CONSTRAINT ck_gebruiker_email CHECK (email LIKE '_%@_%._%')
);

-- 10. Favoriete haltes: koppeltabel tussen gebruiker en halte (veel-op-veel)
--     PK (gebruiker_id, halte_id): dezelfde favoriet kan maar één keer.
--     CASCADE: verdwijnt de gebruiker, dan ook zijn favorieten.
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
--     * ck_storing_doel:   over een lijn, een halte of allebei.
--     * ck_storing_status: ACTIEF of OPGELOST.
--     * ck_storing_eind:   actief = geen eindtijd; opgelost = wel een
--                          eindtijd, niet voor de starttijd.
--                          De trigger in 07 vult die eindtijd zelf in.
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

-- 12. Beschrijvingen in de databank zelf
--     Op te zoeken via USER_TAB_COMMENTS en USER_COL_COMMENTS.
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
