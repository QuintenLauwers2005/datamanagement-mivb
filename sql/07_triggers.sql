-- =====================================================================
-- 07_triggers.sql
-- Uit te voeren als MIVB, NA 06_views.sql, als script (F5)
--
-- Een trigger is code die de database vanzelf uitvoert wanneer er iets
-- met een tabel gebeurt (rij toegevoegd, gewijzigd of verwijderd).
-- We maken er twee:
--   1. trg_storing_eindtijd (op storing): vult de eindtijd in als een
--      storing opgelost wordt.
--   2. trg_favoriet_teller (op favoriete_halte): houdt per halte bij
--      bij hoeveel gebruikers ze favoriet is (halte.aantal_favorieten).
--
-- Volgorde bij een wijziging:
--   BEFORE-trigger (mag de nieuwe waarden nog aanpassen)
--   -> regels (constraints) worden gecontroleerd
--   -> rij wordt opgeslagen
--   -> AFTER-trigger (ziet de definitieve waarden)
--
-- Beide triggers lopen per rij (FOR EACH ROW) en kennen dus de oude
-- (:OLD) en nieuwe (:NEW) waarden. Een trigger zonder FOR EACH ROW loopt
-- maar één keer per opdracht en kent die waarden niet. Voor de teller
-- moeten we per rij weten over welke halte het gaat, dus dat volstaat niet.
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
--    Dit is een bedrijfsregel over twee kolommen (status en eind_tijd):
--    een uitgebreide check, samen afgedwongen door de regel en de trigger.
--    De regel weigert foute data, de trigger zorgt dat het goed komt.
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
-- 2. Teller van favorieten per halte
--    Wat? halte.aantal_favorieten is een berekend veld: hetzelfde als
--      SELECT COUNT(*) FROM favoriete_halte WHERE halte_id = ...
--    In plaats van dat telkens te tellen, past deze trigger het getal aan
--    bij elke wijziging:
--      * favoriet toegevoegd  -> +1 bij die halte
--      * favoriet verwijderd  -> -1 bij die halte
--      * halte_id gewijzigd   -> -1 bij de oude, +1 bij de nieuwe halte
--
--    Waarom hier en niet op doortocht? Favorieten veranderen tijdens het
--    gebruik van de app, telkens één rij tegelijk. Doortocht verandert
--    enkel bij de import van 1,5 miljoen rijen: daar zou een trigger per
--    rij het laden net veel trager maken.
--
--    Waarom nuttig?
--      * De app kan "populaire haltes" tonen zonder te tellen.
--      * De analist ziet hoe populair een halte is via de tabel halte,
--        zonder toegang tot favoriete_halte (dat zijn persoonsgegevens:
--        wie welke halte bewaart).
--
--    Goed om te weten:
--      * Werkt ook bij ON DELETE CASCADE: wordt een gebruiker verwijderd,
--        dan verdwijnen zijn favorieten, en voor elke rij loopt de trigger.
--      * aantal = aantal + 1 gebeurt in één opdracht. Oracle vergrendelt
--        die halte even, dus twee gebruikers tegelijk kunnen geen telling
--        "verliezen".
--      * De trigger werkt met de rechten van MIVB. De app hoeft dus geen
--        UPDATE-recht op halte te hebben, en kan de teller niet zelf
--        vervalsen.
--      * Bij een ROLLBACK verdwijnt de aanpassing samen met de favoriet.
--
--    Waarom AFTER? We passen niets aan aan de favoriet zelf, we tellen
--    enkel wat echt opgeslagen is (na de controle van PK en FK).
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
-- 3. Teller één keer gelijkzetten
--    De trigger telt enkel wijzigingen vanaf nu. Bestonden er al
--    favorieten voor de trigger er was, dan tellen we die hier één keer
--    echt. Na 02 en 04 zijn er geen favorieten, dan wordt alles gewoon 0.
-- ---------------------------------------------------------------------
UPDATE halte h
SET    h.aantal_favorieten = (SELECT COUNT(*)
                              FROM   favoriete_halte f
                              WHERE  f.halte_id = h.halte_id);
COMMIT;
