-- Online Pharmacy Management System
-- 03: COMMIT, ROLLBACK and SAVEPOINT
-- Run with F5 after files 01 and 02, with auto-commit off.


SET DEFINE OFF
SET SERVEROUTPUT ON
SET AUTOCOMMIT OFF

-- Close any open transaction before the demonstration.
ROLLBACK;

-- Test 1: COMMIT makes a change permanent

-- Expected: 8
SELECT quantity_in_stock AS start_stock FROM medicine_batches WHERE batch_id = 3;

UPDATE medicine_batches SET quantity_in_stock = quantity_in_stock - 1 WHERE batch_id = 3;
COMMIT;

-- This ROLLBACK has nothing to undo, because the change is already committed.
ROLLBACK;

-- Expected: 7
SELECT quantity_in_stock AS stock_after_commit FROM medicine_batches WHERE batch_id = 3;


-- Test 2: ROLLBACK cancels an uncommitted change

UPDATE medicine_batches SET quantity_in_stock = quantity_in_stock - 5 WHERE batch_id = 3;

-- Expected: 2  (visible only inside this session)
SELECT quantity_in_stock AS uncommitted_stock FROM medicine_batches WHERE batch_id = 3;

ROLLBACK;

-- Expected: 7
SELECT quantity_in_stock AS stock_after_rollback FROM medicine_batches WHERE batch_id = 3;


-- Test 3: SAVEPOINT cancels only a part of the transaction
-- A customer orders Panadol and Vitamin C, then cancels only the Vitamin C.

DECLARE
    v_order NUMBER;
    v_lines NUMBER;
    v_total NUMBER;
BEGIN
    pkg_pharmacy_mgmt.create_order(1, 1, v_order);
    pkg_pharmacy_mgmt.add_order_item(v_order, 1, 1);        -- Panadol, 25

    SAVEPOINT after_first_item;

    pkg_pharmacy_mgmt.add_order_item(v_order, 5, 1);        -- Vitamin C, 30
    SELECT COUNT(*) INTO v_lines FROM order_details WHERE order_id = v_order;
    SELECT total_amount INTO v_total FROM orders WHERE order_id = v_order;
    DBMS_OUTPUT.PUT_LINE('Before ROLLBACK TO: items = ' || v_lines || ', total = ' || v_total);

    ROLLBACK TO after_first_item;                           -- cancels Vitamin C only

    SELECT COUNT(*) INTO v_lines FROM order_details WHERE order_id = v_order;
    SELECT total_amount INTO v_total FROM orders WHERE order_id = v_order;
    DBMS_OUTPUT.PUT_LINE('After ROLLBACK TO : items = ' || v_lines || ', total = ' || v_total);

    COMMIT;                                                 -- saves the order with Panadol only
    DBMS_OUTPUT.PUT_LINE('Order ' || v_order || ' committed.');
END;
/
-- Expected:  Before ROLLBACK TO: items = 2, total = 55
--            After ROLLBACK TO : items = 1, total = 25


-- Test 4: all steps succeed, or no step is saved
-- The first item is valid. The second item needs more stock than available.

DECLARE
    v_order  NUMBER;
    v_before NUMBER;
    v_orders NUMBER;
BEGIN
    v_before := fn_get_available_stock(1);

    BEGIN
        pkg_pharmacy_mgmt.create_order(2, 2, v_order);
        pkg_pharmacy_mgmt.add_order_item(v_order, 1, 3);    -- succeeds
        pkg_pharmacy_mgmt.add_order_item(v_order, 2, 500);  -- fails
        COMMIT;
    EXCEPTION
        WHEN pkg_pharmacy_mgmt.e_insufficient_stock THEN
            ROLLBACK;
            DBMS_OUTPUT.PUT_LINE('Order cancelled: ' || SQLERRM);
    END;

    SELECT COUNT(*) INTO v_orders FROM orders WHERE order_id = v_order;
    DBMS_OUTPUT.PUT_LINE('Saved orders = ' || v_orders || ' (expected 0)');
    DBMS_OUTPUT.PUT_LINE('Panadol stock before = ' || v_before ||
                         ', after = ' || fn_get_available_stock(1) || ' (expected: equal)');
END;
/


-- Cleanup: return to the original sample data
-- Deleting the order line fires TRG_ORDER_LINE, which restores the stock.

DELETE FROM order_details
 WHERE order_id IN (SELECT order_id FROM orders WHERE order_status = 'PENDING' AND order_id >= 100);
DELETE FROM orders WHERE order_status = 'PENDING' AND order_id >= 100;
UPDATE medicine_batches SET quantity_in_stock = 8 WHERE batch_id = 3;
COMMIT;

-- Expected: Panadol 238, Brufen 8, Vitamin C 299, and 3 orders.
SELECT medicine_name, valid_stock
  FROM v_valid_medicine_stock
 WHERE medicine_id IN (1, 2, 5)
 ORDER BY medicine_id;

SELECT COUNT(*) AS order_count FROM orders;
