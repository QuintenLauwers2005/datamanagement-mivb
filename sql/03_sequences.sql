-- =====================================================================
-- 03_sequences.sql
-- Uit te voeren als MIVB, NA 02_model_tabellen.sql, als script (F5)
--
-- Een sequence is een teller: elke keer je erom vraagt, geeft hij het
-- volgende nummer. We maken er drie, voor de tabellen die geen eigen
-- code hebben: gebruiker, storing en storing_log.
-- De GTFS-tabellen hebben dat niet nodig, die gebruiken al hun GTFS-code
-- als sleutel.
-- =====================================================================

-- 0. Opruimen
--    Verwijdert de bestaande sequences, zodat je het script opnieuw kan
--    draaien.
BEGIN
  FOR s IN (SELECT sequence_name FROM user_sequences
            WHERE sequence_name IN ('SEQ_GEBRUIKER', 'SEQ_STORING', 'SEQ_STORING_LOG')) LOOP
    EXECUTE IMMEDIATE 'DROP SEQUENCE ' || s.sequence_name;
  END LOOP;
END;
/

-- 1. De drie tellers aanmaken
--    * Beginnen bij 1 en tellen telkens 1 op.
--    * NOCYCLE: begint nooit opnieuw van voor, dus geen dubbele nummers.
--    * CACHE 20: Oracle houdt 20 nummers klaar in het geheugen, dat is
--      sneller. Na een herstart kunnen er wel nummers overgeslagen
--      worden. Geen probleem: een id moet uniek zijn, niet mooi op rij.
CREATE SEQUENCE seq_gebruiker   START WITH 1 INCREMENT BY 1 NOCYCLE CACHE 20;
CREATE SEQUENCE seq_storing     START WITH 1 INCREMENT BY 1 NOCYCLE CACHE 20;
CREATE SEQUENCE seq_storing_log START WITH 1 INCREMENT BY 1 NOCYCLE CACHE 20;

-- 2. De tellers koppelen aan de id-kolommen
--    Als standaardwaarde (DEFAULT): voeg je een rij toe zonder id, dan
--    krijgt die automatisch het volgende nummer.
ALTER TABLE gebruiker   MODIFY (gebruiker_id DEFAULT seq_gebruiker.NEXTVAL);
ALTER TABLE storing     MODIFY (storing_id   DEFAULT seq_storing.NEXTVAL);
ALTER TABLE storing_log MODIFY (log_id       DEFAULT seq_storing_log.NEXTVAL);
