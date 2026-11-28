-- =====================================================================
-- 09_grants.sql
-- Uit te voeren als MIVB (connectie "MIVB project"), NA 08, als script (F5)
--
-- De rollen uit 08 mogen nu inloggen, maar zien nog niks. Hier geven we
-- elke rol precies wat ze nodig heeft, en niets meer (least privilege).
-- Dat moet als MIVB, want hij is de eigenaar van de tabellen en views.
--
-- * Waar het kan, geven we rechten op een view in plaats van op de tabel.
--   Zo zie je enkel wat de view toont.
-- * Geen recht op iets? Dan krijg je ORA-00942: Oracle doet alsof de
--   tabel niet eens bestaat.
-- * Enkel SELECT? Dan kan je lezen, maar krijg je een fout bij een UPDATE.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. app_publiek (de reisinfo-app)
-- ---------------------------------------------------------------------

-- Vertrekken en storingen enkel via de views, niet via de tabellen
GRANT SELECT ON v_vertrekken        TO app_publiek;
GRANT SELECT ON v_actieve_storingen TO app_publiek;

-- Haltes, lijnen en vervoerstypes zijn publieke info: gewoon lezen
GRANT SELECT ON halte        TO app_publiek;
GRANT SELECT ON lijn         TO app_publiek;
GRANT SELECT ON vervoerstype TO app_publiek;

-- Gebruikersaccounts
-- * Lezen, aanmaken en verwijderen. Verwijderen is nodig voor de GDPR
--   (recht om vergeten te worden): de favorieten gaan dan automatisch mee.
-- * Enkel de naam mag gewijzigd worden, niet het e-mailadres of het id.
-- * Voor het id is geen extra recht nodig: het is een IDENTITY-kolom.
--   Oracle gebruikt de teller daarachter zelf, met INSERT op de tabel
--   ben je klaar. (Bij een gewone sequence moest je daar wel SELECT op
--   geven.)
GRANT SELECT, INSERT, DELETE ON gebruiker TO app_publiek;
GRANT UPDATE (naam)          ON gebruiker TO app_publiek;

-- Favorieten: lezen, toevoegen en verwijderen
-- halte.aantal_favorieten past zich dan vanzelf aan (trigger in 07).
-- De app krijgt bewust GEEN UPDATE op halte: de trigger werkt met de
-- rechten van MIVB, dus de app kan de teller niet zelf vervalsen.
GRANT SELECT, INSERT, DELETE ON favoriete_halte TO app_publiek;

-- ---------------------------------------------------------------------
-- 2. beheerder (storingen beheren)
-- ---------------------------------------------------------------------

-- Storingen lezen en toevoegen
-- (storing_id is een IDENTITY-kolom, dus INSERT volstaat)
GRANT SELECT, INSERT ON storing TO beheerder;

-- Storingen wijzigen, maar niet elke kolom:
-- * storing_id niet: het is het id van de storing. (Als IDENTITY-kolom
--   met GENERATED ALWAYS kan niemand het wijzigen, maar we geven het
--   recht ook niet.)
-- * start_tijd niet: wanneer een storing begon, is een vast feit.
GRANT UPDATE (lijn_id, halte_id, omschrijving, status, eind_tijd)
      ON storing TO beheerder;

-- Bewust GEEN DELETE op storing: een storing wordt nooit verwijderd,
-- enkel op OPGELOST gezet. Zo blijft de historiek bewaard.

-- Lijnen en haltes opzoeken, en de lopende storingen bekijken
GRANT SELECT ON lijn                TO beheerder;
GRANT SELECT ON halte               TO beheerder;
GRANT SELECT ON v_actieve_storingen TO beheerder;

-- ---------------------------------------------------------------------
-- 3. analist (enkel lezen, geen persoonsgegevens)
--    Mag de rapport-view, de andere views en alle dienstregelings- en
--    storingstabellen lezen. Via halte.aantal_favorieten ziet hij ook hoe
--    populair een halte is, zonder te weten wie ze bewaard heeft.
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
GRANT SELECT ON dienstregeling_uitzondering TO analist;
GRANT SELECT ON storing                     TO analist;

-- Bewust GEEN rechten op gebruiker en favoriete_halte: dat zijn
-- persoonsgegevens, en die heeft een analist niet nodig.
