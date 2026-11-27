-- =====================================================================
-- 07_triggers.sql
-- Uit te voeren als MIVB, NA 06_views.sql, als script (F5)
--
-- Een trigger is code die de database vanzelf uitvoert wanneer er iets
-- met een tabel gebeurt (rij toegevoegd, gewijzigd of verwijderd).
-- We maken er twee op de tabel storing:
--   1. trg_storing_eindtijd: vult de eindtijd in als een storing
--      opgelost wordt.
--   2. trg_storing_audit: schrijft elke wijziging in het logboek
--      (storing_log).
--
-- Volgorde bij een wijziging:
--   BEFORE-trigger (mag de nieuwe waarden nog aanpassen)
--   -> regels (constraints) worden gecontroleerd
--   -> rij wordt opgeslagen
--   -> AFTER-trigger (ziet de definitieve waarden)
--
-- Beide triggers lopen per rij (FOR EACH ROW) en kennen dus de oude
-- (:OLD) en nieuwe (:NEW) waarden. Een trigger zonder FOR EACH ROW loopt
-- maar één keer per opdracht en kent die waarden niet, dus daar heb je
-- niks aan voor een logboek per storing.
--
-- CREATE OR REPLACE: je kan het script opnieuw draaien.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Eindtijd automatisch invullen
--    Een opgeloste storing moet een eindtijd hebben (regel ck_storing_eind
--    uit 02). Dankzij deze trigger moet de beheerder enkel de status
--    aanpassen, de eindtijd komt er vanzelf bij.
--    * ACTIEF -> OPGELOST: eindtijd = nu
--    * OPGELOST -> ACTIEF (heropend): eindtijd weer leeg
--
--    Waarom BEFORE? Alleen dan kan je :NEW nog aanpassen, vóór de regel
--    gecontroleerd wordt.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_storing_eindtijd
BEFORE UPDATE OF status ON storing
FOR EACH ROW
BEGIN
  IF :NEW.status = 'OPGELOST' AND :OLD.status = 'ACTIEF' AND :NEW.eind_tijd IS NULL THEN
    -- opgelost: eindtijd = nu
    :NEW.eind_tijd := SYSTIMESTAMP;
  ELSIF :NEW.status = 'ACTIEF' AND :OLD.status = 'OPGELOST' THEN
    -- heropend: eindtijd weer leeg
    :NEW.eind_tijd := NULL;
  END IF;
END;
/

-- ---------------------------------------------------------------------
-- 2. Logboek bijhouden
--    Bij elke INSERT, UPDATE of DELETE op storing komt er een regel in
--    storing_log: welke storing, welke actie, oude en nieuwe status.
--
--    * INSERTING / UPDATING / DELETING vertellen welke actie het was,
--      zo kan één trigger alle drie afhandelen.
--    * Bij een INSERT is er geen oude rij, bij een DELETE geen nieuwe.
--      COALESCE neemt dus gewoon het id dat er wel is.
--    * log_id, wie en wanneer vullen we niet zelf in. log_id is een
--      IDENTITY-kolom, wie en wanneer zijn standaardwaarden (USER en
--      SYSTIMESTAMP). USER is degene die de wijziging deed, niet de
--      eigenaar van de trigger.
--
--    Waarom AFTER? De log mag pas geschreven worden als de wijziging zelf
--    gelukt is. En omdat alles in dezelfde transactie zit: wordt de
--    wijziging teruggedraaid (ROLLBACK), dan verdwijnt de logregel mee.
--    In het logboek staat dus enkel wat echt gebeurd is.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_storing_audit
AFTER INSERT OR UPDATE OR DELETE ON storing
FOR EACH ROW
DECLARE
  v_actie storing_log.actie%TYPE;
BEGIN
  IF INSERTING THEN
    v_actie := 'INSERT';
  ELSIF UPDATING THEN
    v_actie := 'UPDATE';
  ELSE
    v_actie := 'DELETE';
  END IF;

  INSERT INTO storing_log (storing_id, actie, oude_status, nieuwe_status)
  VALUES (COALESCE(:NEW.storing_id, :OLD.storing_id), v_actie, :OLD.status, :NEW.status);
END;
/
