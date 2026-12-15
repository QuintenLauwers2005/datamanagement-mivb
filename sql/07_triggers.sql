-- =====================================================================
-- 07_triggers.sql
-- Uitvoeren als: MIVB, na 06_views.sql, als script (F5)
--
-- Wat:    een trigger = code die de databank vanzelf uitvoert als er iets
--         met een tabel gebeurt (rij toegevoegd, gewijzigd of verwijderd).
--         1. trg_storing_eindtijd: vult de eindtijd in bij een opgeloste storing.
--         2. trg_favoriet_teller:  houdt halte.aantal_favorieten bij.
-- Leeswijzer:
--   BEFORE ... ON tabel   loopt vóór de rij opgeslagen wordt: kan de nieuwe
--                         waarden nog aanpassen
--   AFTER ... ON tabel    loopt nadat de rij opgeslagen is (en de regels
--                         gecontroleerd zijn)
--   FOR EACH ROW          loopt per gewijzigde rij
--   :OLD / :NEW           de waarden van die rij vóór / na de wijziging
--   INSERTING, DELETING,  waar in de trigger: welke soort wijziging
--   UPDATING
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. trg_storing_eindtijd: eindtijd automatisch invullen
--    Regel ck_storing_eind (02): een opgeloste storing heeft een eindtijd.
--    Met deze trigger past de beheerder enkel de status aan:
--    * ACTIEF -> OPGELOST: eindtijd = nu (SYSTIMESTAMP)
--    * OPGELOST -> ACTIEF (heropend): eindtijd weer leeg
--    De regel weigert foute data, de trigger zorgt dat het vanzelf goed komt.
--    BEFORE: enkel dan kan je :NEW nog aanpassen, vóór de regel controleert.
--    UPDATE OF status: de trigger loopt enkel als de status gewijzigd wordt.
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
-- 2. trg_favoriet_teller: hoeveel gebruikers hebben deze halte als favoriet?
--    halte.aantal_favorieten is een opgeslagen telling (denormalisatie):
--    hetzelfde als SELECT COUNT(*) FROM favoriete_halte WHERE halte_id = ...
--    maar dan meteen klaar om te lezen.
--    * favoriet toegevoegd  -> +1 bij :NEW.halte_id
--    * favoriet verwijderd  -> -1 bij :OLD.halte_id
--    * halte_id gewijzigd   -> allebei: -1 bij de oude, +1 bij de nieuwe halte
--    Waarom +1/-1 en geen COUNT? Een rij-trigger mag zijn eigen tabel niet
--    lezen terwijl die wijzigt (ORA-04091), en +1 raakt maar één rij.
--    AFTER: we tellen enkel favorieten die echt opgeslagen zijn (na PK en FK).
--    Bij een ROLLBACK verdwijnt de +1 of -1 mee met de favoriet.
--    De trigger werkt met de rechten van MIVB: de app kan de teller niet
--    zelf aanpassen. Waarom de teller loont: tests/09_performantie_teller.sql
-- ---------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_favoriet_teller
AFTER INSERT OR DELETE OR UPDATE OF halte_id ON favoriete_halte
FOR EACH ROW
BEGIN
  IF INSERTING OR UPDATING THEN
    UPDATE halte
    SET    aantal_favorieten = aantal_favorieten + 1
    WHERE  halte_id = :NEW.halte_id;
  END IF;

  IF DELETING OR UPDATING THEN
    UPDATE halte
    SET    aantal_favorieten = aantal_favorieten - 1
    WHERE  halte_id = :OLD.halte_id;
  END IF;
END;
/

-- ---------------------------------------------------------------------
-- 3. De teller één keer gelijkzetten
--    De trigger telt enkel wijzigingen vanaf nu. Bestonden er al
--    favorieten, dan tellen we die hier één keer echt met COUNT(*).
--    Na 02 en 04 zijn er geen favorieten: alles wordt 0.
-- ---------------------------------------------------------------------
UPDATE halte h
SET    h.aantal_favorieten = (SELECT COUNT(*)
                              FROM   favoriete_halte f
                              WHERE  f.halte_id = h.halte_id);
COMMIT;
