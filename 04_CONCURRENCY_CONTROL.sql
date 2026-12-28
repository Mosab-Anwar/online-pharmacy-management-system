-- Online Pharmacy Management System
-- 04: Concurrency control (two sessions)
--
-- Problem:   two customers try to buy the last unit of a medicine at the same time.
--            If both read "1 available", both can buy it and the stock is oversold.
-- Technique: row-level locking with SELECT ... FOR UPDATE and a conditional UPDATE.
--
-- This file is not run as one script. Use two sessions:
--   1. In the SQL Developer extension create two connections to the same schema:
--      PHARMACY_A and PHARMACY_B (same user, host, port and service).
--   2. Right-click each connection and choose Open SQL Worksheet.
--   3. Run step 0 in both. The session numbers must be different.
--   4. Copy each step to the worksheet written beside it, select it and press F5.
--      Follow the order of the steps. Auto-commit must be off in both.


-- Step 0 - sessions A and B
-- Prove that these are two different sessions.
SELECT SYS_CONTEXT('USERENV', 'SID')            AS session_number,
       SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA') AS schema_name
  FROM DUAL;


-- Step 1 - session A
-- Create a test batch that has only one unit.
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, expiry_date)
VALUES (999, 2, 'LAST-UNIT', 1, TRUNC(SYSDATE) + 30);

COMMIT;


-- Step 2 - session A
-- Customer A reads the stock and locks the row.
-- Expected: 1
SELECT quantity_in_stock
  FROM medicine_batches
 WHERE batch_id = 999
   FOR UPDATE;


-- Step 3 - session B
-- Prove that the row is locked.
-- Expected: ORA-00054 (resource busy) immediately, because of NOWAIT.
SELECT quantity_in_stock
  FROM medicine_batches
 WHERE batch_id = 999
   FOR UPDATE NOWAIT;


-- Step 4 - session B
-- Customer B tries to buy the same unit.
-- Expected: the statement waits and shows no result yet. Leave it running.
SELECT quantity_in_stock
  FROM medicine_batches
 WHERE batch_id = 999
   FOR UPDATE;


-- Step 5 - session A
-- Customer A buys the unit. Session B is still waiting.
-- Expected: 1 row updated
UPDATE medicine_batches
   SET quantity_in_stock = quantity_in_stock - 1
 WHERE batch_id = 999
   AND quantity_in_stock >= 1;

COMMIT;


-- Step 6 - session B
-- The COMMIT of session A releases the lock.
-- Look at session B: step 4 finishes by itself and shows 0, not the old value 1.
-- Now customer B tries to buy.
-- Expected: 0 rows updated, so customer B cannot buy the unit.
UPDATE medicine_batches
   SET quantity_in_stock = quantity_in_stock - 1
 WHERE batch_id = 999
   AND quantity_in_stock >= 1;

ROLLBACK;


-- Step 7 - any session
-- Final proof: the stock is 0 and never negative.
-- Expected: batch LAST-UNIT = 0, and negative_batches = 0
SELECT batch_number, quantity_in_stock FROM medicine_batches WHERE batch_id = 999;

SELECT COUNT(*) AS negative_batches FROM medicine_batches WHERE quantity_in_stock < 0;


-- Step 8 - session A
-- Cleanup. To repeat the test, start again from step 1.
DELETE FROM medicine_batches WHERE batch_id = 999;

COMMIT;


-- Why session B cannot oversell:
--   1. FOR UPDATE gives session A an exclusive lock on the row.
--   2. Session B waits, so it cannot decide using the old value.
--   3. After A commits, B reads the new committed value: 0.
--   4. The condition quantity_in_stock >= 1 is false, so no row is updated.
--   5. CHECK (quantity_in_stock >= 0) is the last protection in the table.
--
-- The project uses the same technique in PKG_PHARMACY_MGMT.ADD_ORDER_ITEM
-- (cursor with FOR UPDATE) and in TRG_ORDER_LINE (conditional UPDATE).
-- The second customer gets ORA-20003: Insufficient stock.
