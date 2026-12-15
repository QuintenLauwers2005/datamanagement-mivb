-- =====================================================================
-- 09_grants.sql
-- Uitvoeren als: MIVB (connectie "MIVB project"), na 08, als script (F5)
--
-- Wat:    geeft elke rol precies wat ze nodig heeft, niets meer
--         (least privilege). Objectrechten: iets mogen DOEN met een tabel
--         of view.
-- Waarom als MIVB: hij is de eigenaar van de tabellen en views.
-- Leeswijzer:
--   GRANT SELECT ON x TO rol           mag x lezen
--   GRANT UPDATE (kolom) ON x TO rol   mag enkel die kolom(men) wijzigen
--   geen enkel recht op x  -> ORA-00942: Oracle doet alsof x niet bestaat
--   wel lezen, niet wijzigen -> ORA-01031: insufficient privileges
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. app_publiek (de reisinfo-app)
-- ---------------------------------------------------------------------

-- Vertrekken en storingen enkel via de views, niet via de tabellen
GRANT SELECT ON v_vertrekken        TO app_publiek;
GRANT SELECT ON v_actieve_storingen TO app_publiek;

-- Haltes, lijnen en vervoerstypes zijn publieke info
GRANT SELECT ON halte        TO app_publiek;
GRANT SELECT ON lijn         TO app_publiek;
GRANT SELECT ON vervoerstype TO app_publiek;

-- Gebruikersaccounts
-- * DELETE: recht om vergeten te worden (GDPR); de favorieten gaan mee (CASCADE).
-- * UPDATE (naam): enkel de naam, niet het e-mailadres.
-- * Voor het id is geen extra recht nodig: IDENTITY doet dat zelf.
GRANT SELECT, INSERT, DELETE ON gebruiker TO app_publiek;
GRANT UPDATE (naam)          ON gebruiker TO app_publiek;

-- Favorieten: lezen, toevoegen en verwijderen
-- Bewust GEEN UPDATE op halte: de teller-trigger (07) werkt met de
-- rechten van MIVB, de app kan de teller dus niet zelf vervalsen.
GRANT SELECT, INSERT, DELETE ON favoriete_halte TO app_publiek;

-- ---------------------------------------------------------------------
-- 2. beheerder (storingen beheren)
-- ---------------------------------------------------------------------

-- Storingen lezen en toevoegen
GRANT SELECT, INSERT ON storing TO beheerder;

-- Storingen wijzigen, maar niet storing_id en start_tijd
-- (wanneer een storing begon, is een vast feit)
GRANT UPDATE (lijn_id, halte_id, omschrijving, status, eind_tijd)
      ON storing TO beheerder;

-- Bewust GEEN DELETE op storing: een storing wordt opgelost, niet
-- verwijderd. Zo blijft de geschiedenis bewaard.

-- Lijnen en haltes opzoeken, en de lopende storingen bekijken
GRANT SELECT ON lijn                TO beheerder;
GRANT SELECT ON halte               TO beheerder;
GRANT SELECT ON v_actieve_storingen TO beheerder;

-- ---------------------------------------------------------------------
-- 3. analist (enkel lezen, geen persoonsgegevens)
--    Via halte.aantal_favorieten ziet hij hoe populair een halte is,
--    zonder te weten wie ze bewaart.
-- ---------------------------------------------------------------------
GRANT SELECT ON v_ritten_per_lijn_per_uur   TO analist;
GRANT SELECT ON v_vertrekken                TO analist;
GRANT SELECT ON v_actieve_dienst            TO analist;
GRANT SELECT ON vervoerstype                TO analist;
GRANT SELECT ON lijn                        TO analist;
GRANT SELECT ON halte                       TO analist;
GRANT SELECT ON rit                         TO analist;
GRANT SELECT ON doortocht                   TO analist;
GRANT SELECT ON dienstregeling              TO analist;
GRANT SELECT ON dienstregeling_dag          TO analist;
GRANT SELECT ON dienstregeling_uitzondering TO analist;
GRANT SELECT ON storing                     TO analist;

-- Bewust GEEN rechten op gebruiker en favoriete_halte: dat zijn
-- persoonsgegevens, die heeft een analist niet nodig.
