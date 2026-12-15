-- =====================================================================
-- 05_indexen.sql
-- Uitvoeren als: MIVB, na 04_transformatie.sql, als script (F5)
--
-- Wat:    de indexen die de app echt nodig heeft.
--         Een index = het register achteraan een boek: in plaats van elke
--         pagina te lezen, spring je meteen naar de juiste plek.
-- Waarom: Oracle maakt zelf een index voor PK en UNIQUE, maar niet voor
--         foreign keys. Niet overal een index: ze nemen plaats in, en elke
--         INSERT/UPDATE/DELETE moet ook de index bijwerken.
-- Bewijs: tests/04_performantie_indexen.sql
-- =====================================================================

-- 0. Opruimen, zodat de indexen vers (en compact) opgebouwd worden
--    Na 02 zijn ze al weg: ORA-01418 (bestaat niet). Normaal, het script loopt verder.
DROP INDEX idx_doortocht_halte_vertrek;
DROP INDEX idx_rit_lijn;
DROP INDEX idx_rit_service;
DROP INDEX idx_halte_station;
DROP INDEX idx_fav_halte;
DROP INDEX idx_storing_lijn;
DROP INDEX idx_storing_halte;

-- ---------------------------------------------------------------------
-- 1. De kernindex: de volgende vertrekken aan een halte
--    De app vraagt:
--      WHERE halte_id = :halte AND vertrek_sec >= :nu ORDER BY vertrek_sec
--    * halte_id eerst: daarop zoek je exact (=).
--    * vertrek_sec tweede: binnen één halte staan de tijden al op
--      volgorde. Oracle springt naar "nu", leest verder en stopt na 10
--      rijen, zonder te sorteren (STOPKEY in het plan).
--    * Omgekeerd (vertrek_sec, halte_id) werkt slecht: dan staan binnen
--      één tijdstip alle haltes door elkaar.
--    * Dient ook als index op de foreign key naar halte (halte_id staat vooraan).
-- ---------------------------------------------------------------------
CREATE INDEX idx_doortocht_halte_vertrek ON doortocht (halte_id, vertrek_sec);

-- ---------------------------------------------------------------------
-- 2. Indexen op foreign keys
--    * Joins over die kolom gaan sneller.
--    * Verwijder je een ouderrij, dan kijkt Oracle in de kindtabel of er
--      nog iets naar verwijst. Zonder index leest hij die hele tabel.
--    Geen extra index nodig waar de FK al vooraan in een andere index
--    staat: doortocht.rit_id (pk_doortocht), favoriete_halte.gebruiker_id
--    (pk_favoriete_halte), dienstregeling_uitzondering.service_id en
--    dienstregeling_dag.service_id (hun PK), doortocht.halte_id (deel 1).
-- ---------------------------------------------------------------------

-- Alle ritten van een lijn
CREATE INDEX idx_rit_lijn ON rit (lijn_id);

-- Alle ritten van een dienst
CREATE INDEX idx_rit_service ON rit (service_id);

-- Alle perrons en ingangen van een station
CREATE INDEX idx_halte_station ON halte (station_id);

-- Favorieten per halte (de PK begint met gebruiker_id, helpt hier dus niet)
CREATE INDEX idx_fav_halte ON favoriete_halte (halte_id);

-- Storingen per lijn of halte
CREATE INDEX idx_storing_lijn  ON storing (lijn_id);
CREATE INDEX idx_storing_halte ON storing (halte_id);

-- ---------------------------------------------------------------------
-- 3. Bewust GEEN index op:
--    * haltenamen: maar 2.752 haltes, alles doorlezen is al snel.
--    * enkel vertrek_sec: zonder halte raak je nog duizenden rijen.
--    * kolommen met weinig waarden (richting 0/1, status): helpt nauwelijks.
-- ---------------------------------------------------------------------
