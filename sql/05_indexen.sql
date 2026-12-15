-- =====================================================================
-- 05_indexen.sql
-- Uit te voeren als MIVB, NA 04_transformatie.sql, als script (F5)
--
-- Een index werkt zoals de index achteraan een boek: in plaats van elke
-- pagina te lezen, spring je meteen naar de juiste plek.
--
-- Oracle maakt zelf een index voor primaire en unieke sleutels, maar niet
-- voor foreign keys. Hier voegen we de indexen toe die we echt nodig hebben.
-- Niet overal een index zetten: ze nemen plaats in, en bij elke wijziging
-- moet ook de index bijgewerkt worden.
--
-- Het bewijs dat ze helpen: tests/04_performantie_indexen.sql
-- =====================================================================

-- 0. Opruimen
--    Verwijdert de bestaande indexen, zodat je het script opnieuw kan
--    draaien en de indexen vers (en compact) opgebouwd worden.
--    Kom je van 02, dan zijn ze al weg: ze verdwijnen mee met de tabellen.
--    Dan geeft elke DROP een foutmelding (ORA-01418). Dat is normaal: het
--    script loopt verder.
DROP INDEX idx_doortocht_halte_vertrek;
DROP INDEX idx_rit_lijn;
DROP INDEX idx_rit_service;
DROP INDEX idx_halte_station;
DROP INDEX idx_fav_halte;
DROP INDEX idx_storing_lijn;
DROP INDEX idx_storing_halte;

-- ---------------------------------------------------------------------
-- 1. De belangrijkste index: volgende vertrekken aan een halte
--    De app vraagt vooral: "wat vertrekt er hierna aan halte X?"
--      WHERE halte_id = :halte AND vertrek_sec >= :nu ORDER BY vertrek_sec
--
--    * halte_id eerst: daar zoeken we exact op (=).
--    * vertrek_sec tweede: binnen één halte staan de tijden dan al op
--      volgorde. Oracle springt naar "nu" en leest gewoon verder, zonder
--      apart te sorteren.
--    * Andersom (vertrek_sec, halte_id) zou slecht werken: dan staan alle
--      haltes door elkaar.
--    * Omdat halte_id vooraan staat, dient deze index ook voor de foreign
--      key naar halte. Een aparte index daarop is niet nodig.
-- ---------------------------------------------------------------------
CREATE INDEX idx_doortocht_halte_vertrek ON doortocht (halte_id, vertrek_sec);

-- ---------------------------------------------------------------------
-- 2. Indexen op foreign keys
--    Waarom?
--    * Joins over die kolom gaan sneller.
--    * Verwijder of wijzig je een rij in de oudertabel, dan moet Oracle
--      in de kindtabel nakijken of er nog iets naar verwijst. Zonder index
--      leest hij de hele kindtabel en blokkeert hij die even.
--
--    Deze foreign keys hebben GEEN extra index nodig, want ze staan al
--    vooraan in een primaire sleutel of in de index hierboven:
--    * doortocht.rit_id                       -> pk_doortocht
--    * dienstregeling_uitzondering.service_id -> pk_dr_uitzondering
--    * favoriete_halte.gebruiker_id           -> pk_favoriete_halte
--    * doortocht.halte_id                     -> idx_doortocht_halte_vertrek
-- ---------------------------------------------------------------------

-- Alle ritten van een lijn
CREATE INDEX idx_rit_lijn ON rit (lijn_id);

-- Welke ritten rijden volgens een dienstregeling (vertrekken van vandaag)
CREATE INDEX idx_rit_service ON rit (service_id);

-- Alle perrons en ingangen van een station
CREATE INDEX idx_halte_station ON halte (station_id);

-- Favorieten per halte opzoeken
-- (de primaire sleutel begint met gebruiker_id, dus die helpt hier niet)
-- Nodig voor de foreign key naar halte, en voor het gelijkzetten van
-- halte.aantal_favorieten in 07_triggers.sql. Het aantal zelf hoeft de
-- app niet meer te tellen: dat houdt de trigger bij.
CREATE INDEX idx_fav_halte ON favoriete_halte (halte_id);

-- Storingen op een lijn of halte opzoeken
CREATE INDEX idx_storing_lijn  ON storing (lijn_id);
CREATE INDEX idx_storing_halte ON storing (halte_id);

-- ---------------------------------------------------------------------
-- 3. Bewust GEEN index op:
--    * haltenamen: maar 2.752 haltes, alles doorlezen gaat al razendsnel.
--    * enkel vertrek_sec: zonder halte erbij raak je nog altijd duizenden
--      rijen van alle haltes.
--    * kolommen met maar een paar waarden, zoals richting (0/1) of
--      status: een index helpt daar nauwelijks.
-- ---------------------------------------------------------------------
