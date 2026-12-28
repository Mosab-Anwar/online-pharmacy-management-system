-- Online Pharmacy Management System
-- 02: Functions, triggers, cursors, procedures and package
-- Run with F5 after file 01.
--
-- Order workflow:
--   PENDING -> PRESCRIPTION_REVIEW (if needed) -> CONFIRMED -> PREPARING -> SHIPPED -> DELIVERED
--   Rejected prescription -> CANCELLED, full return -> RETURNED
-- The procedures do not commit; the caller decides COMMIT or ROLLBACK.


SET DEFINE OFF
SET SERVEROUTPUT ON

-- 1. Functions

-- Sellable quantity of one medicine (the view already ignores expired batches).
CREATE OR REPLACE FUNCTION fn_get_available_stock(p_medicine_id IN NUMBER)
RETURN NUMBER IS
    v_stock NUMBER;
BEGIN
    SELECT valid_stock
      INTO v_stock
      FROM v_valid_medicine_stock
     WHERE medicine_id = p_medicine_id;
    RETURN v_stock;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RAISE_APPLICATION_ERROR(-20001, 'Medicine not found or inactive: ' || p_medicine_id);
END;
/

-- Number of order lines that still need an APPROVED prescription (0 = order may proceed).
CREATE OR REPLACE FUNCTION fn_prescription_missing(p_order_id IN NUMBER)
RETURN NUMBER IS
    v_count NUMBER;
BEGIN
    SELECT COUNT(*)
      INTO v_count
      FROM order_details d
      JOIN medicines m ON m.medicine_id = d.medicine_id
     WHERE d.order_id = p_order_id
       AND m.requires_prescription = 'Y'
       AND NOT EXISTS (SELECT 1
                         FROM prescriptions p
                        WHERE p.order_id = d.order_id
                          AND p.review_status = 'APPROVED');
    RETURN v_count;
END;
/


-- 2. Triggers

-- A CHECK constraint cannot use SYSDATE, so these two date rules need triggers.
CREATE OR REPLACE TRIGGER trg_check_customer_dob
BEFORE INSERT OR UPDATE OF date_of_birth ON customers
FOR EACH ROW
BEGIN
    IF :NEW.date_of_birth > SYSDATE THEN
        RAISE_APPLICATION_ERROR(-20007, 'Date of birth cannot be in the future.');
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_check_prescription_date
BEFORE INSERT OR UPDATE OF issue_date ON prescriptions
FOR EACH ROW
BEGIN
    IF :NEW.issue_date > SYSDATE THEN
        RAISE_APPLICATION_ERROR(-20008, 'Prescription issue date cannot be in the future.');
    END IF;
END;
/

-- Keeps batch stock and the order total correct for every INSERT, UPDATE or DELETE of a line.
CREATE OR REPLACE TRIGGER trg_order_line
BEFORE INSERT OR UPDATE OR DELETE ON order_details
FOR EACH ROW
DECLARE
    v_status orders.order_status%TYPE;
    v_active medicines.is_active%TYPE;
BEGIN
    SELECT order_status
      INTO v_status
      FROM orders
     WHERE order_id = NVL(:OLD.order_id, :NEW.order_id);

    IF v_status <> 'PENDING' OR :OLD.order_id <> :NEW.order_id THEN
        RAISE_APPLICATION_ERROR(-20004, 'Order lines can change only while the order is PENDING.');
    END IF;

    -- Undo the effect of the old line.
    IF UPDATING OR DELETING THEN
        UPDATE medicine_batches
           SET quantity_in_stock = quantity_in_stock + :OLD.quantity
         WHERE batch_id = :OLD.batch_id;

        UPDATE orders
           SET total_amount = total_amount - :OLD.line_total
         WHERE order_id = :OLD.order_id;
    END IF;

    -- Apply the effect of the new line.
    IF INSERTING OR UPDATING THEN
        SELECT is_active
          INTO v_active
          FROM medicines
         WHERE medicine_id = :NEW.medicine_id;

        IF v_active <> 'Y' THEN
            RAISE_APPLICATION_ERROR(-20002, 'This medicine is inactive.');
        END IF;

        -- Conditional UPDATE: checks and deducts the stock in one atomic statement.
        UPDATE medicine_batches
           SET quantity_in_stock = quantity_in_stock - :NEW.quantity
         WHERE batch_id = :NEW.batch_id
           AND expiry_date > TRUNC(SYSDATE)
           AND quantity_in_stock >= :NEW.quantity;

        IF SQL%ROWCOUNT = 0 THEN
            RAISE_APPLICATION_ERROR(-20003, 'Batch is expired or does not have enough stock.');
        END IF;

        :NEW.line_total := :NEW.quantity * :NEW.unit_price;

        UPDATE orders
           SET total_amount = total_amount + :NEW.line_total
         WHERE order_id = :NEW.order_id;
    END IF;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RAISE_APPLICATION_ERROR(-20005, 'The order or the medicine does not exist.');
END;
/

-- No order can proceed without an approved prescription, even by a direct UPDATE.
CREATE OR REPLACE TRIGGER trg_order_rx_guard
BEFORE UPDATE OF order_status ON orders
FOR EACH ROW
WHEN (NEW.order_status IN ('CONFIRMED', 'PREPARING', 'SHIPPED', 'DELIVERED'))
BEGIN
    IF fn_prescription_missing(:NEW.order_id) > 0 THEN
        RAISE_APPLICATION_ERROR(-20006, 'This order needs an approved prescription first.');
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_log_order_status
AFTER UPDATE OF order_status ON orders
FOR EACH ROW
WHEN (OLD.order_status <> NEW.order_status)
BEGIN
    INSERT INTO order_status_log (log_id, order_id, old_status, new_status, changed_by)
    VALUES (seq_order_status_log.NEXTVAL, :NEW.order_id, :OLD.order_status, :NEW.order_status, USER);
END;
/


-- 3. Procedure with explicit cursors

CREATE OR REPLACE PROCEDURE sp_print_inventory_alerts IS
    CURSOR c_low_stock IS
        SELECT medicine_name, valid_stock, reorder_level
          FROM v_valid_medicine_stock
         WHERE stock_status = 'LOW STOCK'
         ORDER BY medicine_name;
    r_low c_low_stock%ROWTYPE;

    CURSOR c_expiry IS
        SELECT m.medicine_name, b.batch_number, b.quantity_in_stock, b.expiry_date
          FROM medicine_batches b
          JOIN medicines m ON m.medicine_id = b.medicine_id
         WHERE b.quantity_in_stock > 0
           AND b.expiry_date <= TRUNC(SYSDATE) + 60
         ORDER BY b.expiry_date;
BEGIN
    DBMS_OUTPUT.PUT_LINE('--- LOW STOCK ---');
    OPEN c_low_stock;
    LOOP
        FETCH c_low_stock INTO r_low;
        EXIT WHEN c_low_stock%NOTFOUND;
        DBMS_OUTPUT.PUT_LINE(r_low.medicine_name || ': ' || r_low.valid_stock ||
                             ' left (reorder level ' || r_low.reorder_level || ')');
    END LOOP;
    CLOSE c_low_stock;

    DBMS_OUTPUT.PUT_LINE('--- EXPIRED OR EXPIRING WITHIN 60 DAYS ---');
    FOR r IN c_expiry LOOP      -- a cursor FOR loop opens, fetches and closes automatically
        DBMS_OUTPUT.PUT_LINE(r.medicine_name || ' / ' || r.batch_number || ' / qty ' ||
                             r.quantity_in_stock || ' / ' || TO_CHAR(r.expiry_date, 'YYYY-MM-DD') ||
                             CASE WHEN r.expiry_date <= TRUNC(SYSDATE) THEN ' / EXPIRED' END);
    END LOOP;
END;
/


-- 4. Package (all business operations of the pharmacy)

CREATE OR REPLACE PACKAGE pkg_pharmacy_mgmt AS
    -- Named exception, so callers can write: WHEN pkg_pharmacy_mgmt.e_insufficient_stock THEN ...
    e_insufficient_stock EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_insufficient_stock, -20003);

    -- 1) Ordering
    PROCEDURE create_order(p_customer_id IN NUMBER, p_address_id IN NUMBER, p_order_id OUT NUMBER);
    PROCEDURE add_order_item(p_order_id IN NUMBER, p_medicine_id IN NUMBER, p_quantity IN NUMBER);
    PROCEDURE confirm_order(
        p_order_id       IN NUMBER,
        p_payment_method IN VARCHAR2,
        p_doctor_name    IN VARCHAR2 DEFAULT NULL,
        p_issue_date     IN DATE     DEFAULT NULL);

    -- 2) Prescription review
    PROCEDURE review_prescription(
        p_prescription_id IN NUMBER,
        p_decision        IN VARCHAR2,
        p_reviewed_by     IN VARCHAR2,
        p_notes           IN VARCHAR2 DEFAULT NULL);

    -- 3) Payment, preparation and delivery
    PROCEDURE record_payment(
        p_payment_id      IN NUMBER,
        p_new_status      IN VARCHAR2,
        p_transaction_ref IN VARCHAR2 DEFAULT NULL);
    PROCEDURE prepare_order(p_order_id IN NUMBER, p_courier_name IN VARCHAR2, p_tracking_number IN VARCHAR2);
    PROCEDURE update_delivery(p_order_id IN NUMBER, p_new_status IN VARCHAR2);

    -- 4) Returns
    PROCEDURE request_return(
        p_order_detail_id IN NUMBER,
        p_quantity        IN NUMBER,
        p_reason          IN VARCHAR2,
        p_return_id       OUT NUMBER);
    PROCEDURE review_return(
        p_return_id      IN NUMBER,
        p_decision       IN VARCHAR2,
        p_is_restockable IN VARCHAR2 DEFAULT NULL);
END pkg_pharmacy_mgmt;
/

CREATE OR REPLACE PACKAGE BODY pkg_pharmacy_mgmt AS

    -- Private helper: locks the order row and returns its status.
    -- Every operation locks the order first, so two users cannot process it together.
    FUNCTION lock_order(p_order_id IN NUMBER) RETURN VARCHAR2 IS
        v_status orders.order_status%TYPE;
    BEGIN
        SELECT order_status
          INTO v_status
          FROM orders
         WHERE order_id = p_order_id
           FOR UPDATE;
        RETURN v_status;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20010, 'Order not found: ' || p_order_id);
    END lock_order;

    -- Ordering

    PROCEDURE create_order(p_customer_id IN NUMBER, p_address_id IN NUMBER, p_order_id OUT NUMBER) IS
        e_parent_not_found EXCEPTION;
        PRAGMA EXCEPTION_INIT(e_parent_not_found, -2291);
    BEGIN
        p_order_id := seq_orders.NEXTVAL;

        INSERT INTO orders (order_id, customer_id, address_id)
        VALUES (p_order_id, p_customer_id, p_address_id);
    EXCEPTION
        WHEN e_parent_not_found THEN
            RAISE_APPLICATION_ERROR(-20011, 'Customer not found, or the address does not belong to this customer.');
    END create_order;

    -- Sells from the batch that expires first. Uses more than one batch if needed.
    PROCEDURE add_order_item(p_order_id IN NUMBER, p_medicine_id IN NUMBER, p_quantity IN NUMBER) IS
        CURSOR c_batches IS
            SELECT batch_id, quantity_in_stock
              FROM medicine_batches
             WHERE medicine_id = p_medicine_id
               AND expiry_date > TRUNC(SYSDATE)
               AND quantity_in_stock > 0
             ORDER BY expiry_date, batch_id
               FOR UPDATE OF quantity_in_stock;
        r_batch  c_batches%ROWTYPE;
        v_price  medicines.unit_price%TYPE;
        v_status orders.order_status%TYPE;
        v_needed NUMBER := p_quantity;
        v_take   NUMBER;
    BEGIN
        SAVEPOINT before_item;

        IF p_quantity IS NULL OR p_quantity <= 0 OR p_quantity <> TRUNC(p_quantity) THEN
            RAISE_APPLICATION_ERROR(-20012, 'Quantity must be a positive whole number.');
        END IF;

        v_status := lock_order(p_order_id);     -- TRG_ORDER_LINE checks that it is PENDING

        SELECT unit_price
          INTO v_price
          FROM medicines
         WHERE medicine_id = p_medicine_id;

        OPEN c_batches;
        LOOP
            FETCH c_batches INTO r_batch;
            EXIT WHEN c_batches%NOTFOUND OR v_needed = 0;

            IF v_needed < r_batch.quantity_in_stock THEN
                v_take := v_needed;
            ELSE
                v_take := r_batch.quantity_in_stock;
            END IF;

            INSERT INTO order_details
                (order_detail_id, order_id, medicine_id, batch_id, quantity, unit_price)
            VALUES
                (seq_order_details.NEXTVAL, p_order_id, p_medicine_id, r_batch.batch_id, v_take, v_price);

            v_needed := v_needed - v_take;
        END LOOP;
        CLOSE c_batches;

        IF v_needed > 0 THEN
            RAISE_APPLICATION_ERROR(-20003, 'Insufficient stock. Missing quantity: ' || v_needed);
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            ROLLBACK TO before_item;
            RAISE_APPLICATION_ERROR(-20001, 'Medicine not found: ' || p_medicine_id);
        WHEN OTHERS THEN
            ROLLBACK TO before_item;
            RAISE;
    END add_order_item;

    -- Creates the pending payment and moves the order to CONFIRMED or PRESCRIPTION_REVIEW.
    PROCEDURE confirm_order(
        p_order_id       IN NUMBER,
        p_payment_method IN VARCHAR2,
        p_doctor_name    IN VARCHAR2 DEFAULT NULL,
        p_issue_date     IN DATE     DEFAULT NULL) IS
        v_total orders.total_amount%TYPE;
    BEGIN
        SAVEPOINT before_confirm;

        IF lock_order(p_order_id) <> 'PENDING' THEN
            RAISE_APPLICATION_ERROR(-20013, 'Only a PENDING order can be confirmed.');
        END IF;

        SELECT total_amount INTO v_total FROM orders WHERE order_id = p_order_id;
        IF v_total = 0 THEN
            RAISE_APPLICATION_ERROR(-20014, 'The order has no items.');
        END IF;

        INSERT INTO payments (payment_id, order_id, payment_method, amount)
        VALUES (seq_payments.NEXTVAL, p_order_id, p_payment_method, v_total);

        IF fn_prescription_missing(p_order_id) > 0 THEN
            IF p_doctor_name IS NULL OR p_issue_date IS NULL THEN
                RAISE_APPLICATION_ERROR(-20015, 'This order needs a prescription: enter doctor name and issue date.');
            END IF;

            INSERT INTO prescriptions (prescription_id, order_id, doctor_name, issue_date)
            VALUES (seq_prescriptions.NEXTVAL, p_order_id, p_doctor_name, p_issue_date);

            UPDATE orders SET order_status = 'PRESCRIPTION_REVIEW' WHERE order_id = p_order_id;
        ELSE
            UPDATE orders SET order_status = 'CONFIRMED' WHERE order_id = p_order_id;
        END IF;
    EXCEPTION
        WHEN OTHERS THEN
            ROLLBACK TO before_confirm;
            RAISE;
    END confirm_order;

    -- Prescription review

    PROCEDURE review_prescription(
        p_prescription_id IN NUMBER,
        p_decision        IN VARCHAR2,
        p_reviewed_by     IN VARCHAR2,
        p_notes           IN VARCHAR2 DEFAULT NULL) IS
        v_order_id prescriptions.order_id%TYPE;
    BEGIN
        IF p_decision IS NULL OR p_decision NOT IN ('APPROVED', 'REJECTED') OR p_reviewed_by IS NULL THEN
            RAISE_APPLICATION_ERROR(-20016, 'Enter APPROVED or REJECTED, and the reviewer name.');
        END IF;

        SELECT order_id INTO v_order_id FROM prescriptions WHERE prescription_id = p_prescription_id;

        IF lock_order(v_order_id) <> 'PRESCRIPTION_REVIEW' THEN
            RAISE_APPLICATION_ERROR(-20017, 'This order is not waiting for a prescription review.');
        END IF;

        UPDATE prescriptions
           SET review_status = p_decision,
               reviewed_by   = p_reviewed_by,
               review_date   = SYSDATE,
               review_notes  = p_notes
         WHERE prescription_id = p_prescription_id;

        IF p_decision = 'APPROVED' THEN
            UPDATE orders SET order_status = 'CONFIRMED' WHERE order_id = v_order_id;
        ELSE
            -- Cancel the order: release the reserved stock and close the payment.
            FOR r IN (SELECT batch_id, quantity FROM order_details WHERE order_id = v_order_id) LOOP
                UPDATE medicine_batches
                   SET quantity_in_stock = quantity_in_stock + r.quantity
                 WHERE batch_id = r.batch_id;
            END LOOP;

            UPDATE payments
               SET payment_status = CASE payment_status WHEN 'PAID' THEN 'REFUNDED' ELSE 'FAILED' END
             WHERE order_id = v_order_id
               AND payment_status IN ('PENDING', 'PAID');

            UPDATE orders SET order_status = 'CANCELLED' WHERE order_id = v_order_id;
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20018, 'Prescription not found: ' || p_prescription_id);
    END review_prescription;

    -- Payment, preparation and delivery

    -- Records a result only. The project is not connected to a real payment gateway.
    -- After a FAILED payment, the next attempt is a new row in PAYMENTS.
    PROCEDURE record_payment(
        p_payment_id      IN NUMBER,
        p_new_status      IN VARCHAR2,
        p_transaction_ref IN VARCHAR2 DEFAULT NULL) IS
        v_order_id     payments.order_id%TYPE;
        v_order_status orders.order_status%TYPE;
    BEGIN
        IF p_new_status IS NULL OR p_new_status NOT IN ('PAID', 'FAILED') THEN
            RAISE_APPLICATION_ERROR(-20019, 'Payment result must be PAID or FAILED.');
        END IF;

        SELECT order_id INTO v_order_id FROM payments WHERE payment_id = p_payment_id;
        v_order_status := lock_order(v_order_id);

        UPDATE payments
           SET payment_status  = p_new_status,
               payment_date    = CASE WHEN p_new_status = 'PAID' THEN SYSDATE END,
               transaction_ref = p_transaction_ref
         WHERE payment_id = p_payment_id
           AND payment_status = 'PENDING';

        IF SQL%ROWCOUNT = 0 THEN
            RAISE_APPLICATION_ERROR(-20020, 'Only a PENDING payment can be updated.');
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20021, 'Payment not found: ' || p_payment_id);
    END record_payment;

    PROCEDURE prepare_order(p_order_id IN NUMBER, p_courier_name IN VARCHAR2, p_tracking_number IN VARCHAR2) IS
        v_ready NUMBER;
    BEGIN
        IF lock_order(p_order_id) <> 'CONFIRMED' THEN
            RAISE_APPLICATION_ERROR(-20022, 'Only a CONFIRMED order can be prepared.');
        END IF;

        -- Cash on delivery is collected later; other methods must be PAID now.
        SELECT COUNT(*)
          INTO v_ready
          FROM payments
         WHERE order_id = p_order_id
           AND (payment_status = 'PAID'
                OR (payment_method = 'CASH_ON_DELIVERY' AND payment_status = 'PENDING'));

        IF v_ready = 0 THEN
            RAISE_APPLICATION_ERROR(-20023, 'The order is not paid yet.');
        END IF;

        INSERT INTO deliveries (delivery_id, order_id, courier_name, tracking_number)
        VALUES (seq_deliveries.NEXTVAL, p_order_id, p_courier_name, p_tracking_number);

        UPDATE orders SET order_status = 'PREPARING' WHERE order_id = p_order_id;
    EXCEPTION
        WHEN DUP_VAL_ON_INDEX THEN
            RAISE_APPLICATION_ERROR(-20024, 'This tracking number is already used.');
    END prepare_order;

    -- Allowed: PENDING or FAILED -> OUT_FOR_DELIVERY -> DELIVERED or FAILED.
    PROCEDURE update_delivery(p_order_id IN NUMBER, p_new_status IN VARCHAR2) IS
        v_order_status orders.order_status%TYPE;
        v_old_status   deliveries.delivery_status%TYPE;
    BEGIN
        v_order_status := lock_order(p_order_id);

        SELECT delivery_status INTO v_old_status FROM deliveries WHERE order_id = p_order_id;

        IF v_old_status IN ('PENDING', 'FAILED') AND p_new_status = 'OUT_FOR_DELIVERY' THEN
            UPDATE deliveries
               SET delivery_status = p_new_status, shipped_date = SYSDATE
             WHERE order_id = p_order_id;
            UPDATE orders SET order_status = 'SHIPPED' WHERE order_id = p_order_id;

        ELSIF v_old_status = 'OUT_FOR_DELIVERY' AND p_new_status = 'DELIVERED' THEN
            UPDATE deliveries
               SET delivery_status = p_new_status, delivered_date = SYSDATE
             WHERE order_id = p_order_id;
            UPDATE payments         -- the courier collected the cash
               SET payment_status = 'PAID', payment_date = SYSDATE
             WHERE order_id = p_order_id
               AND payment_method = 'CASH_ON_DELIVERY'
               AND payment_status = 'PENDING';
            UPDATE orders SET order_status = 'DELIVERED' WHERE order_id = p_order_id;

        ELSIF v_old_status = 'OUT_FOR_DELIVERY' AND p_new_status = 'FAILED' THEN
            UPDATE deliveries SET delivery_status = p_new_status WHERE order_id = p_order_id;

        ELSE
            RAISE_APPLICATION_ERROR(-20025, 'Delivery cannot change from ' || v_old_status ||
                                            ' to ' || p_new_status || '.');
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20026, 'No delivery exists for order ' || p_order_id);
    END update_delivery;

    -- Returns

    PROCEDURE request_return(
        p_order_detail_id IN NUMBER,
        p_quantity        IN NUMBER,
        p_reason          IN VARCHAR2,
        p_return_id       OUT NUMBER) IS
        v_order_id  order_details.order_id%TYPE;
        v_remaining NUMBER;
    BEGIN
        SELECT order_id, quantity
          INTO v_order_id, v_remaining
          FROM order_details
         WHERE order_detail_id = p_order_detail_id;

        IF lock_order(v_order_id) <> 'DELIVERED' THEN
            RAISE_APPLICATION_ERROR(-20027, 'Only a DELIVERED order can be returned.');
        END IF;

        -- Units already requested or approved cannot be returned again.
        SELECT v_remaining - NVL(SUM(quantity_returned), 0)
          INTO v_remaining
          FROM returns
         WHERE order_detail_id = p_order_detail_id
           AND return_status <> 'REJECTED';

        IF p_quantity IS NULL OR p_quantity < 1 OR p_quantity > v_remaining
           OR p_quantity <> TRUNC(p_quantity) THEN
            RAISE_APPLICATION_ERROR(-20028, 'Invalid return quantity. Remaining returnable units: ' || v_remaining);
        END IF;

        p_return_id := seq_returns.NEXTVAL;

        INSERT INTO returns (return_id, order_id, order_detail_id, return_reason, quantity_returned)
        VALUES (p_return_id, v_order_id, p_order_detail_id, p_reason, p_quantity);
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20029, 'Order line not found: ' || p_order_detail_id);
    END request_return;

    -- APPROVED: records the refund and, when restockable = 'Y', puts the units back in stock.
    PROCEDURE review_return(
        p_return_id      IN NUMBER,
        p_decision       IN VARCHAR2,
        p_is_restockable IN VARCHAR2 DEFAULT NULL) IS
        v_order_id     returns.order_id%TYPE;
        v_order_status orders.order_status%TYPE;
        v_status       returns.return_status%TYPE;
        v_quantity     returns.quantity_returned%TYPE;
        v_batch_id     order_details.batch_id%TYPE;
        v_price        order_details.unit_price%TYPE;
        v_refunded     NUMBER;
    BEGIN
        SELECT order_id INTO v_order_id FROM returns WHERE return_id = p_return_id;
        v_order_status := lock_order(v_order_id);

        SELECT r.return_status, r.quantity_returned, d.batch_id, d.unit_price
          INTO v_status, v_quantity, v_batch_id, v_price
          FROM returns r
          JOIN order_details d ON d.order_detail_id = r.order_detail_id
         WHERE r.return_id = p_return_id;

        IF v_status <> 'REQUESTED' THEN
            RAISE_APPLICATION_ERROR(-20030, 'This return was already reviewed.');
        END IF;

        IF p_decision = 'REJECTED' THEN
            UPDATE returns SET return_status = 'REJECTED' WHERE return_id = p_return_id;

        ELSIF p_decision = 'APPROVED' AND p_is_restockable IN ('Y', 'N') THEN
            IF p_is_restockable = 'Y' THEN
                UPDATE medicine_batches
                   SET quantity_in_stock = quantity_in_stock + v_quantity
                 WHERE batch_id = v_batch_id
                   AND expiry_date > TRUNC(SYSDATE);

                IF SQL%ROWCOUNT = 0 THEN
                    RAISE_APPLICATION_ERROR(-20031, 'An expired batch cannot be restocked. Use N.');
                END IF;
            END IF;

            UPDATE returns
               SET return_status  = 'APPROVED',
                   is_restockable = p_is_restockable,
                   refund_amount  = v_quantity * v_price
             WHERE return_id = p_return_id;

            -- When the whole order value is refunded, close the order and the payment.
            SELECT SUM(refund_amount)
              INTO v_refunded
              FROM returns
             WHERE order_id = v_order_id;

            UPDATE orders
               SET order_status = 'RETURNED'
             WHERE order_id = v_order_id
               AND total_amount = v_refunded;

            IF SQL%ROWCOUNT = 1 THEN
                UPDATE payments
                   SET payment_status = 'REFUNDED'
                 WHERE order_id = v_order_id
                   AND payment_status = 'PAID';
            END IF;
        ELSE
            RAISE_APPLICATION_ERROR(-20032, 'Enter REJECTED, or APPROVED with restockable Y or N.');
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20033, 'Return not found: ' || p_return_id);
    END review_return;

END pkg_pharmacy_mgmt;
/


-- 5. Object check

-- Expected: no rows. Any row here is a compilation error.
SELECT name, type, line, position, text
  FROM user_errors
 ORDER BY name, type, sequence;

-- Expected: 10 rows, all VALID
-- (2 functions, 1 procedure, 1 package, 1 package body, 5 triggers).
SELECT object_type, object_name, status
  FROM user_objects
 WHERE object_type IN ('FUNCTION', 'PROCEDURE', 'PACKAGE', 'PACKAGE BODY', 'TRIGGER')
 ORDER BY object_type, object_name;


-- 6. Functional tests
-- Uses the sample data of file 01 and ends with ROLLBACK, so nothing is saved.
-- Expected: every line starts with PASS.

BEGIN
    sp_print_inventory_alerts;
END;
/

DECLARE
    v_order   NUMBER;
    v_payment NUMBER;
    v_rx      NUMBER;
    v_line    NUMBER;
    v_return  NUMBER;
    v_before  NUMBER;

    PROCEDURE check_that(p_test VARCHAR2, p_ok BOOLEAN) IS
    BEGIN
        DBMS_OUTPUT.PUT_LINE(CASE WHEN p_ok THEN 'PASS - ' ELSE 'FAIL - ' END || p_test);
    END;

    -- Runs a call that must fail with one specific application error.
    PROCEDURE must_fail(p_test VARCHAR2, p_code NUMBER, p_call VARCHAR2) IS
    BEGIN
        EXECUTE IMMEDIATE 'BEGIN ' || p_call || ' END;';
        DBMS_OUTPUT.PUT_LINE('FAIL - ' || p_test || ': no error was raised');
    EXCEPTION
        WHEN OTHERS THEN
            check_that(p_test || ' (' || SQLCODE || ')', SQLCODE = p_code);
    END;

    FUNCTION order_status(p_id NUMBER) RETURN VARCHAR2 IS
        v_status orders.order_status%TYPE;
    BEGIN
        SELECT order_status INTO v_status FROM orders WHERE order_id = p_id;
        RETURN v_status;
    END;

    FUNCTION payment_status(p_id NUMBER) RETURN VARCHAR2 IS
        v_status payments.payment_status%TYPE;
    BEGIN
        SELECT MAX(payment_status) INTO v_status FROM payments WHERE order_id = p_id;
        RETURN v_status;
    END;
BEGIN
    -- A) Normal order: create, add items, confirm, pay, prepare, deliver.
    v_before := fn_get_available_stock(1);
    pkg_pharmacy_mgmt.create_order(1, 1, v_order);
    pkg_pharmacy_mgmt.add_order_item(v_order, 1, 45);
    SELECT COUNT(*) INTO v_line FROM order_details WHERE order_id = v_order;
    check_that('45 Panadol use 2 batches, first expiry first', v_line = 2);
    check_that('stock is reduced by 45', fn_get_available_stock(1) = v_before - 45);
    SELECT total_amount INTO v_line FROM orders WHERE order_id = v_order;
    check_that('order total is 1125', v_line = 1125);

    pkg_pharmacy_mgmt.confirm_order(v_order, 'CREDIT_CARD');
    check_that('order without prescription is CONFIRMED', order_status(v_order) = 'CONFIRMED');
    must_fail('unpaid card order cannot be prepared', -20023,
        'pkg_pharmacy_mgmt.prepare_order(' || v_order || ', ''Bosta'', ''T-1'');');
    SELECT payment_id INTO v_payment FROM payments WHERE order_id = v_order;
    pkg_pharmacy_mgmt.record_payment(v_payment, 'PAID', 'TEST-REF-1');
    pkg_pharmacy_mgmt.prepare_order(v_order, 'Bosta', 'T-1');
    pkg_pharmacy_mgmt.update_delivery(v_order, 'OUT_FOR_DELIVERY');
    pkg_pharmacy_mgmt.update_delivery(v_order, 'DELIVERED');
    check_that('paid order is DELIVERED', order_status(v_order) = 'DELIVERED');
    SELECT COUNT(*) INTO v_line FROM order_status_log WHERE order_id = v_order;
    check_that('4 status changes are logged', v_line = 4);

    -- B) Returns: partial return with restock, then the rest without restock.
    SELECT MIN(order_detail_id) INTO v_line FROM order_details WHERE order_id = v_order;
    v_before := fn_get_available_stock(1);
    pkg_pharmacy_mgmt.request_return(v_line, 40, 'Not needed', v_return);
    must_fail('same units cannot be returned twice', -20028,
        'DECLARE x NUMBER; BEGIN pkg_pharmacy_mgmt.request_return(' || v_line || ', 1, ''Again'', x); END;');
    pkg_pharmacy_mgmt.review_return(v_return, 'APPROVED', 'Y');
    check_that('approved return puts 40 units back', fn_get_available_stock(1) = v_before + 40);
    check_that('partial return keeps payment PAID', payment_status(v_order) = 'PAID');
    pkg_pharmacy_mgmt.request_return(v_line + 1, 5, 'Damaged', v_return);
    pkg_pharmacy_mgmt.review_return(v_return, 'APPROVED', 'N');
    check_that('damaged units are not restocked', fn_get_available_stock(1) = v_before + 40);
    check_that('full return gives RETURNED and REFUNDED',
               order_status(v_order) = 'RETURNED' AND payment_status(v_order) = 'REFUNDED');

    -- C) Prescription approved, cash on delivery.
    pkg_pharmacy_mgmt.create_order(2, 2, v_order);
    pkg_pharmacy_mgmt.add_order_item(v_order, 3, 1);
    must_fail('prescription data is required', -20015,
        'pkg_pharmacy_mgmt.confirm_order(' || v_order || ', ''CASH_ON_DELIVERY'');');
    pkg_pharmacy_mgmt.confirm_order(v_order, 'CASH_ON_DELIVERY', 'Dr. Test', SYSDATE - 1);
    check_that('order waits for review', order_status(v_order) = 'PRESCRIPTION_REVIEW');
    must_fail('unapproved order cannot be prepared', -20022,
        'pkg_pharmacy_mgmt.prepare_order(' || v_order || ', ''Bosta'', ''T-2'');');
    must_fail('direct UPDATE cannot skip the approval', -20006,
        'UPDATE orders SET order_status = ''CONFIRMED'' WHERE order_id = ' || v_order || ';');
    SELECT prescription_id INTO v_rx FROM prescriptions WHERE order_id = v_order;
    pkg_pharmacy_mgmt.review_prescription(v_rx, 'APPROVED', 'Ph. Hala');
    pkg_pharmacy_mgmt.prepare_order(v_order, 'Aramex', 'T-2');
    pkg_pharmacy_mgmt.update_delivery(v_order, 'OUT_FOR_DELIVERY');
    pkg_pharmacy_mgmt.update_delivery(v_order, 'DELIVERED');
    check_that('cash is PAID on delivery',
               order_status(v_order) = 'DELIVERED' AND payment_status(v_order) = 'PAID');

    -- D) Prescription rejected: order cancelled and stock released.
    v_before := fn_get_available_stock(3);
    pkg_pharmacy_mgmt.create_order(3, 3, v_order);
    pkg_pharmacy_mgmt.add_order_item(v_order, 3, 2);
    pkg_pharmacy_mgmt.confirm_order(v_order, 'WALLET', 'Dr. Test', SYSDATE - 1);
    SELECT prescription_id INTO v_rx FROM prescriptions WHERE order_id = v_order;
    pkg_pharmacy_mgmt.review_prescription(v_rx, 'REJECTED', 'Ph. Hala', 'Not readable');
    check_that('rejected prescription cancels order and payment',
               order_status(v_order) = 'CANCELLED' AND payment_status(v_order) = 'FAILED');
    check_that('rejected prescription releases stock', fn_get_available_stock(3) = v_before);

    -- E) Invalid input.
    must_fail('address of another customer', -20011,
        'DECLARE x NUMBER; BEGIN pkg_pharmacy_mgmt.create_order(1, 2, x); END;');
    pkg_pharmacy_mgmt.create_order(4, 4, v_order);
    must_fail('more than available stock', -20003,
        'pkg_pharmacy_mgmt.add_order_item(' || v_order || ', 2, 9);');
    check_that('failed item leaves stock unchanged', fn_get_available_stock(2) = 8);
    must_fail('zero quantity', -20012,
        'pkg_pharmacy_mgmt.add_order_item(' || v_order || ', 2, 0);');
    must_fail('expired batch, direct INSERT', -20003,
        'INSERT INTO order_details (order_detail_id, order_id, medicine_id, batch_id, quantity, unit_price) ' ||
        'VALUES (900, ' || v_order || ', 3, 5, 1, 120);');
    must_fail('unknown medicine', -20001,
        'pkg_pharmacy_mgmt.add_order_item(' || v_order || ', 777, 1);');
    must_fail('future prescription date', -20008,
        'INSERT INTO prescriptions (prescription_id, order_id, doctor_name, issue_date) ' ||
        'VALUES (900, ' || v_order || ', ''Dr. X'', SYSDATE + 5);');
    must_fail('future date of birth', -20007,
        'UPDATE customers SET date_of_birth = SYSDATE + 5 WHERE customer_id = 1;');

    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('Tests finished. All test changes were rolled back.');
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('FAIL - unexpected error, everything rolled back: ' || SQLERRM);
END;
/
