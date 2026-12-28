-- Online Pharmacy Management System
-- 05: Backup, restore and verification of the PAYMENTS table
-- Run with F5 after files 01 and 02. It can be repeated.

-- 1. Backup. Expected: 3
CREATE TABLE payments_backup AS SELECT * FROM payments;

SELECT COUNT(*) AS backup_rows FROM payments_backup;


-- 2. Failure: the payments are deleted by mistake. Expected: 0
-- Only rows that exist in the backup are deleted.
DELETE FROM payments
 WHERE payment_id IN (SELECT payment_id FROM payments_backup);

COMMIT;

SELECT COUNT(*) AS rows_after_delete FROM payments;


-- 3. Restore. Expected: 3
INSERT INTO payments SELECT * FROM payments_backup;

COMMIT;

SELECT COUNT(*) AS rows_after_restore FROM payments;


-- 4. Verification: rows that are different between the two tables. Expected: 0
SELECT COUNT(*) AS different_rows
  FROM (
        SELECT * FROM payments
        MINUS
        SELECT * FROM payments_backup
       ) d;


-- 5. Cleanup
DROP TABLE payments_backup;
